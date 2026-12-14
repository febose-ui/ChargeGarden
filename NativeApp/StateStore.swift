import Foundation
import Darwin

// Persisted application state, split from Core.swift (relay7 R7-18): the Preferences surface,
// the on-disk document and the store that loads, migrates and atomically saves it. Domain models
// (actions, schedules, history, capabilities) stay in Core.swift.

struct Preferences: Codable {
    var target = 80
    var iconStyle = "status"
    var theme = "dark"
    var accent = "green"
    var temperatureFahrenheit = false
    var copyLanguage = "system"
    var stopOnQuit = false
    var perUserLimits = true
    /// Set when ChargeGarden stopped charging because it quit with "Stop Charging when App Closed".
    var pausedForQuit = false
    var keepDisplayAwake = false
    var includeBackground = false
    var widgetOrder = ["specs", "health", "healthGauge", "adapter", "levelGraph", "cyclesGraph", "temperatureGraph", "powerGraph", "healthGraph", "flow", "powerMode", "activity", "calibration", "sleep"]
    var hiddenWidgets: [String] = []
    var menuItems = ["percentage"]
    /// Menu bar items whose icon the user hid (spec: click an item to hide the icon next to its value).
    var hiddenItemIcons: [String] = []
    var menuSpacing = 5.0
    /// Each menu bar value as its own status item (spec: Menu Bar Customization), so it can be
    /// ⌘-dragged on its own. Off by default: one shared item is cheaper to redraw.
    var separateMenuItems = false
    var updateInterval = 10.0
    var rightClickAction = "popover"
    var lowPowerTint = true
    var showDockIcon = true
    var restoreWindowLayout = true
    var showOnStartup = true
    var reduceTransparency = false
    var popupAnimation = true
    var allowBelow80 = true
    var muteDuringDisplaySleep = false
    var lockWhenLidClosed = false
    var sleepBatteryThreshold = 20
    var sleepOnUnplug = false
    /// "Indicate Charge Limit" remembered while the LED Setting is Always Off.
    var magSafeIndicate = false
    var manualSleepDurationMinutes = 0
    var graphMinutes = 60
    var remainingAverageMinutes = 15
    var backgroundDashboardUpdates = true
    var energyUsageThreshold = "medium"
    var compactPowerMode = false
    var specificationFields = ["hardware", "voltage", "capacity", "cycles", "health", "temperature"]
    var onboardingCompleted = false
    var showOnboardingAfterReset = true
    /// The popover's own widget list (spec: Popover Customization). Separate from the dashboard grid.
    var popoverWidgets = ["status", "flow", "specs"]
    var popoverShowPercentage = true
    var systemNotifications = true
}
struct SavedState: Codable {
    var preferences = Preferences()
    var schedules: [ScheduledTask] = []
    var history: [TaskHistory] = []
    var preservation = StatePreservation()

    init() {}

    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        preferences = try container.decodeIfPresent(Preferences.self, forKey: .preferences) ?? Preferences()
        schedules = try container.decodeIfPresent([ScheduledTask].self, forKey: .schedules) ?? []
        history = try container.decodeIfPresent([TaskHistory].self, forKey: .history) ?? []
    }

    func encode(to encoder: Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        try container.encode(preferences, forKey: .preferences)
        try container.encode(schedules, forKey: .schedules)
        try container.encode(history, forKey: .history)
    }

    private enum CodingKeys: String, CodingKey {
        case preferences, schedules, history
    }
}
struct StatePreservedRow {
    var index: Int
    var value: Any
}
struct StatePreservation {
    var schemaVersion: Int?
    var unknownRootFields: [String: Any] = [:]
    var unknownPreferenceFields: [String: Any] = [:]
    var unknownScheduleFields: [String: [Int: [String: Any]]] = [:]
    var unknownHistoryFields: [String: [Int: [String: Any]]] = [:]
    var hiddenScheduleRows: [StatePreservedRow] = []
    var hiddenHistoryRows: [StatePreservedRow] = []
    var incompatiblePreferenceFields: [String: Any] = [:]
    var incompatiblePreferencesContainer: Any?
    var incompatibleSchedulesContainer: Any?
    var incompatibleHistoryContainer: Any?
    var preferenceBaseline: [String: Any]?
    var scheduleBaseline: [Any]?
    var historyBaseline: [Any]?
}
struct StateStore {
    let url: URL
    static var standard: Self { Self(url: FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Library/Application Support/ChargeGarden/state.json")) }
    static let currentSchemaVersion = 1
    private static let rootKeys: Set<String> = ["schemaVersion", "preferences", "schedules", "history"]
    static let preservedContainerRootKey = "chargegardenPreservedContainers"
    private static let retiredPreferenceKeys: Set<String> = ["urlActionAllowlist"]
    private static let scheduleKeys: Set<String> = ["id", "name", "action", "target", "start", "nextRun", "repeatRule", "weekdays", "enabled", "catchUp"]
    private static let historyKeys: Set<String> = ["id", "date", "title", "result", "success", "titleOrigin"]
    private static let defaultPreferences: [String: Any] = {
        guard let data = try? JSONEncoder().encode(Preferences()),
              let dict = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any] else { return [:] }
        return dict
    }()
    func load() throws -> SavedState {
        guard FileManager.default.fileExists(atPath: url.path) else { return SavedState() }
        let savedData = try Data(contentsOf: url)
        guard var saved = try JSONSerialization.jsonObject(with: savedData) as? [String: Any] else { throw AutomationError.command(CopyText.tr("Settings file is not a dictionary.")) }
        var preservation = StatePreservation()
        if let version = Self.integerValue(saved["schemaVersion"]), version > Self.currentSchemaVersion { preservation.schemaVersion = version }
        for (key, value) in saved where !Self.rootKeys.contains(key) { preservation.unknownRootFields[key] = value }

        if let rawPreferences = saved["preferences"], !(rawPreferences is [String: Any]) {
            preservation.incompatiblePreferencesContainer = rawPreferences
        }
        if let rawSchedules = saved["schedules"], !(rawSchedules is [Any]) {
            preservation.incompatibleSchedulesContainer = rawSchedules
        }
        if let rawHistory = saved["history"], !(rawHistory is [Any]) {
            preservation.incompatibleHistoryContainer = rawHistory
        }
        let oldPreferences = saved["preferences"] as? [String: Any] ?? [:]
        var preferences = Self.defaultPreferences
        for (key, value) in oldPreferences {
            if Self.retiredPreferenceKeys.contains(key) { continue }
            if Self.defaultPreferences[key] != nil { preferences[key] = value }
            else { preservation.unknownPreferenceFields[key] = value }
        }
        if oldPreferences["menuItems"] == nil {
            var items: [String] = []
            if oldPreferences["menuPercentage"] as? Bool ?? true { items.append("percentage") }
            if oldPreferences["menuHardware"] as? Bool ?? false { items.append("hardware") }
            if oldPreferences["menuTemperature"] as? Bool ?? false { items.append("temperature") }
            if oldPreferences["menuWatts"] as? Bool ?? false { items.append("power") }
            preferences["menuItems"] = items
        }
        if oldPreferences["hiddenWidgets"] == nil {
            var hidden: [String] = []
            if oldPreferences["showFlow"] as? Bool == false { hidden.append("flow") }
            if oldPreferences["showSpecs"] as? Bool == false { hidden.append("specs") }
            if oldPreferences["showActivity"] as? Bool == false { hidden.append("activity") }
            preferences["hiddenWidgets"] = hidden
        }
        // Icons beside menu bar values used to be opt-in; they are now shown unless hidden.
        if oldPreferences["hiddenItemIcons"] == nil, let items = preferences["menuItems"] as? [String] {
            let shown = oldPreferences["menuItemIcons"] as? [String] ?? []
            preferences["hiddenItemIcons"] = items.filter { !shown.contains($0) }
        }
        if let style = oldPreferences["iconStyle"] as? String, style == "ios" { preferences["iconStyle"] = "battery" }
        if let action = oldPreferences["rightClickAction"] as? String {
            preferences["rightClickAction"] = ["pause": "toggleCharging", "topUp": "context"][action] ?? action
        }
        // The popover used to mirror the dashboard (or a locked preset); give it its own list.
        if oldPreferences["popoverWidgets"] == nil {
            let preset = oldPreferences["popoverPreset"] as? String ?? "dashboard"
            let presets = ["minimalist": ["status", "flow", "specs"], "health": ["status", "flow", "activity", "healthGraph", "specs"], "power": ["status", "flow", "activity", "powerMode", "levelGraph", "specs", "powerGraph"]]
            if let list = presets[preset] { preferences["popoverWidgets"] = list }
            else {
                let order = preferences["widgetOrder"] as? [String] ?? [], hidden = preferences["hiddenWidgets"] as? [String] ?? []
                preferences["popoverWidgets"] = ["status"] + order.filter { !hidden.contains($0) && $0 != "charge" && $0 != "calibration" && $0 != "status" }
            }
        }
        // The Health Gauge is new: place it beside the existing health card once, then leave the
        // user's widget order alone so a later removal is respected.
        if var order = preferences["widgetOrder"] as? [String], !order.contains("healthGauge") {
            let anchor = order.firstIndex(of: "health") ?? -1
            order.insert("healthGauge", at: anchor >= 0 ? anchor + 1 : order.count)
            preferences["widgetOrder"] = order
        }
        // Settings saved before onboarding existed belong to people who already set the app up.
        if oldPreferences["onboardingCompleted"] == nil { preferences["onboardingCompleted"] = true }
        // Forward compatibility: a newer version may write a value shape or enum case this build
        // does not know. Drop only that value/row instead of making every setting unreadable.
        for (key, value) in Array(preferences) where !Self.preferenceValueCompatible(key, value) {
            if oldPreferences[key] != nil { preservation.incompatiblePreferenceFields[key] = value }
            if let fallback = Self.defaultPreferences[key] { preferences[key] = fallback } else { preferences.removeValue(forKey: key) }
        }
        saved["preferences"] = preferences
        saved["schedules"] = Self.decodeScheduleRows(saved["schedules"], preservation: &preservation)
        saved["history"] = Self.decodeHistoryRows(saved["history"], preservation: &preservation)
        preservation.preferenceBaseline = preferences
        preservation.scheduleBaseline = saved["schedules"] as? [Any] ?? []
        preservation.historyBaseline = saved["history"] as? [Any] ?? []
        var decoded = try JSONDecoder().decode(SavedState.self, from: JSONSerialization.data(withJSONObject: saved))
        decoded.preservation = preservation
        return decoded
    }
    private static func decodeScheduleRows(_ value: Any?, preservation: inout StatePreservation) -> [Any] {
        guard let rows = value as? [Any] else { return [Any]() }
        var visible: [Any] = []
        var occurrences: [String: Int] = [:]
        for (index, row) in rows.enumerated() {
            guard let object = row as? [String: Any], decodedRow(ScheduledTask.self, from: object) != nil else {
                preservation.hiddenScheduleRows.append(StatePreservedRow(index: index, value: row))
                continue
            }
            let unknown = object.filter { !scheduleKeys.contains($0.key) }
            if let id = rowIdentity(object) {
                let occurrence = occurrences[id, default: 0]
                occurrences[id] = occurrence + 1
                if !unknown.isEmpty { preservation.unknownScheduleFields[id, default: [:]][occurrence] = unknown }
            }
            visible.append(object)
        }
        return visible
    }
    private static func decodeHistoryRows(_ value: Any?, preservation: inout StatePreservation) -> [Any] {
        guard let rows = value as? [Any] else { return [Any]() }
        var visible: [Any] = []
        var occurrences: [String: Int] = [:]
        for (index, row) in rows.enumerated() {
            guard let object = row as? [String: Any] else {
                preservation.hiddenHistoryRows.append(StatePreservedRow(index: index, value: row))
                continue
            }
            var visibleObject = object
            var unknown = object.filter { !historyKeys.contains($0.key) }
            if decodedRow(TaskHistory.self, from: object) == nil {
                var stripped = object
                stripped.removeValue(forKey: "titleOrigin")
                guard object["titleOrigin"] != nil, decodedRow(TaskHistory.self, from: stripped) != nil else {
                    preservation.hiddenHistoryRows.append(StatePreservedRow(index: index, value: row))
                    continue
                }
                // Provenance was added after legacy rows; a future provenance enum must not erase
                // the user's otherwise readable history entry.
                if let origin = object["titleOrigin"] { unknown["titleOrigin"] = origin }
                visibleObject = stripped
            }
            if let id = rowIdentity(object) {
                let occurrence = occurrences[id, default: 0]
                occurrences[id] = occurrence + 1
                if !unknown.isEmpty { preservation.unknownHistoryFields[id, default: [:]][occurrence] = unknown }
            }
            visible.append(visibleObject)
        }
        return visible
    }
    private static func rowIdentity(_ object: [String: Any]) -> String? {
        guard let raw = object["id"] as? String, let id = UUID(uuidString: raw) else { return nil }
        return id.uuidString
    }
    private static func jsonValuesEqual(_ lhs: Any?, _ rhs: Any?) -> Bool {
        if lhs == nil && rhs == nil { return true }
        if lhs is NSNull && rhs is NSNull { return true }
        guard let lhs, let rhs else { return false }
        if let left = lhs as? String { return left == rhs as? String }
        if let left = lhs as? [String: Any], let right = rhs as? [String: Any] {
            return left.count == right.count && left.allSatisfy { key, value in jsonValuesEqual(value, right[key]) }
        }
        if let left = lhs as? [Any], let right = rhs as? [Any] {
            return left.count == right.count && zip(left, right).allSatisfy { jsonValuesEqual($0, $1) }
        }
        if let left = lhs as? NSNumber, let right = rhs as? NSNumber {
            return CFGetTypeID(left) == CFGetTypeID(right) && left == right
        }
        return false
    }
    private static func decodedSavedState(_ object: [String: Any]) -> SavedState? {
        guard JSONSerialization.isValidJSONObject(object), let data = try? JSONSerialization.data(withJSONObject: object) else { return nil }
        return try? JSONDecoder().decode(SavedState.self, from: data)
    }
    private static func preferenceValueCompatible(_ key: String, _ value: Any) -> Bool {
        var trial = defaultPreferences
        trial[key] = value
        return decodedSavedState(["preferences": trial, "schedules": [Any](), "history": [Any]()]) != nil
    }
    private static func decodedRow<T: Decodable>(_ type: T.Type, from object: [String: Any]) -> T? {
        guard JSONSerialization.isValidJSONObject(object), let data = try? JSONSerialization.data(withJSONObject: object) else { return nil }
        return try? JSONDecoder().decode(T.self, from: data)
    }
    private static func integerValue(_ value: Any?) -> Int? {
        guard let number = value as? NSNumber, CFGetTypeID(number) != CFBooleanGetTypeID() else { return nil }
        let double = number.doubleValue
        guard double.isFinite, double.rounded() == double, double >= Double(Int.min), double <= Double(Int.max) else { return nil }
        return number.intValue
    }
    private func encodedObject(for state: SavedState) throws -> [String: Any] {
        let encoder = JSONEncoder(); encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        let typedData = try encoder.encode(state)
        guard var root = (try JSONSerialization.jsonObject(with: typedData)) as? [String: Any] else { throw AutomationError.command(CopyText.tr("Settings file is not a dictionary.")) }
        let preservation = state.preservation
        root["schemaVersion"] = preservation.schemaVersion ?? Self.currentSchemaVersion
        for (key, value) in preservation.unknownRootFields where root[key] == nil { root[key] = value }
        if let original = preservation.incompatiblePreferencesContainer,
           Self.jsonValuesEqual(root["preferences"], preservation.preferenceBaseline) {
            root["preferences"] = original
        } else {
            if let original = preservation.incompatiblePreferencesContainer {
                Self.moveAsideContainer(in: &root, section: "preferences", original: original)
            }
            if var preferences = root["preferences"] as? [String: Any] {
                for (key, value) in preservation.unknownPreferenceFields where preferences[key] == nil { preferences[key] = value }
                for (key, value) in preservation.incompatiblePreferenceFields
                where Self.jsonValuesEqual(preferences[key], preservation.preferenceBaseline?[key]) {
                    preferences[key] = value
                }
                root["preferences"] = preferences
            }
        }
        if let original = preservation.incompatibleSchedulesContainer,
           Self.jsonValuesEqual(root["schedules"], preservation.scheduleBaseline) {
            root["schedules"] = original
        } else {
            if let original = preservation.incompatibleSchedulesContainer {
                Self.moveAsideContainer(in: &root, section: "schedules", original: original)
            }
            root["schedules"] = Self.mergedRows(root["schedules"], unknownFields: preservation.unknownScheduleFields, hidden: preservation.hiddenScheduleRows)
        }
        if let original = preservation.incompatibleHistoryContainer,
           Self.jsonValuesEqual(root["history"], preservation.historyBaseline) {
            root["history"] = original
        } else {
            if let original = preservation.incompatibleHistoryContainer {
                Self.moveAsideContainer(in: &root, section: "history", original: original)
            }
            root["history"] = Self.mergedRows(root["history"], unknownFields: preservation.unknownHistoryFields, hidden: preservation.hiddenHistoryRows)
        }
        return root
    }
    private static func moveAsideContainer(in root: inout [String: Any], section: String, original: Any) {
        var containers = root[preservedContainerRootKey] as? [String: Any] ?? [:]
        containers[section] = original
        root[preservedContainerRootKey] = containers
    }
    private static func mergedRows(_ value: Any?, unknownFields: [String: [Int: [String: Any]]], hidden: [StatePreservedRow]) -> [Any] {
        guard let rows = value as? [Any] else { return [Any]() }
        var output: [Any] = []
        var occurrences: [String: Int] = [:]
        for row in rows {
            guard var object = row as? [String: Any] else { output.append(row); continue }
            if let id = rowIdentity(object) {
                let occurrence = occurrences[id, default: 0]
                occurrences[id] = occurrence + 1
                if let unknown = unknownFields[id]?[occurrence] {
                    for (key, value) in unknown where object[key] == nil { object[key] = value }
                }
            }
            output.append(object)
        }
        for row in hidden.sorted(by: { $0.index < $1.index }) {
            output.insert(row.value, at: max(0, min(row.index, output.count)))
        }
        return output
    }
    func save(_ state: SavedState, explicitlyReplacing: Bool = false) throws {
        if !explicitlyReplacing, FileManager.default.fileExists(atPath: url.path) {
            do { _ = try load() }
            catch {
                guard let damaged = try? Data(contentsOf: url) else {
                    throw AutomationError.command(CopyText.tr("The existing settings file could not be read and was preserved. Restore a backup or reset Settings to replace it."))
                }
                if PersistenceRecovery.quarantine(file: url, data: damaged) == nil {
                    throw AutomationError.command(CopyText.tr("The existing settings file could not be read and was preserved. Restore a backup or reset Settings to replace it."))
                }
            }
        }
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        let object = try encodedObject(for: state)
        guard JSONSerialization.isValidJSONObject(object) else { throw AutomationError.command(CopyText.tr("Settings file is not a dictionary.")) }
        let data = try JSONSerialization.data(withJSONObject: object, options: [.prettyPrinted, .sortedKeys])
        try DurableAtomicWriter.write(data, to: url)
    }
}

enum DurableAtomicWriter {
    static func write(_ data: Data, to url: URL, permissionSource: URL? = nil) throws {
        let files = FileManager.default
        let directory = url.deletingLastPathComponent()
        try files.createDirectory(at: directory, withIntermediateDirectories: true)
        let temporary = directory.appendingPathComponent("." + url.lastPathComponent + ".tmp-" + UUID().uuidString)
        defer { try? files.removeItem(at: temporary) }
        try data.write(to: temporary, options: [])
        try copyPermissions(from: permissionSource ?? url, to: temporary)
        try sync(temporary)
        try replace(temporary, with: url)
        try sync(directory)
    }
    private static func copyPermissions(from source: URL, to destination: URL) throws {
        // A first-time write has no source mode to preserve. When a source does exist, mode
        // preservation is part of the durability contract: propagate metadata failures rather
        // than silently replacing a protected file with broader default permissions.
        guard FileManager.default.fileExists(atPath: source.path) else { return }
        let attributes = try FileManager.default.attributesOfItem(atPath: source.path)
        guard let mode = attributes[.posixPermissions] as? NSNumber else { throw CocoaError(.fileReadUnknown) }
        try FileManager.default.setAttributes([.posixPermissions: mode.intValue], ofItemAtPath: destination.path)
    }
    private static func replace(_ temporary: URL, with destination: URL) throws {
        try temporary.path.withCString { source in
            try destination.path.withCString { target in
                if rename(source, target) != 0 { throw posixError(errno) }
            }
        }
    }
    private static func sync(_ url: URL) throws {
        var descriptor: Int32 = -1
        url.path.withCString { path in
            descriptor = open(path, O_RDONLY)
        }
        guard descriptor >= 0 else { throw posixError(errno) }
        var syncResult: Int32
        repeat { syncResult = fsync(descriptor) } while syncResult != 0 && errno == EINTR
        let syncError = errno
        var closeResult: Int32
        repeat { closeResult = close(descriptor) } while closeResult != 0 && errno == EINTR
        let closeError = errno
        if syncResult != 0 { throw posixError(syncError) }
        if closeResult != 0 { throw posixError(closeError) }
    }
    private static func posixError(_ code: Int32) -> NSError {
        NSError(domain: NSPOSIXErrorDomain, code: Int(code))
    }
}

/// Preserve the exact bytes of a damaged persistence file before recovered operation can replace
/// them. The original file itself is never edited in place; the sidecar is the forensic copy.
enum PersistenceRecovery {
    static func quarantine(file url: URL, data: Data) -> URL? {
        let formatter = DateFormatter()
        formatter.calendar = Calendar(identifier: .gregorian)
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.dateFormat = "yyyyMMdd-HHmmss"
        let name = url.lastPathComponent + ".corrupt-" + formatter.string(from: Date()) + "-" + UUID().uuidString.prefix(8)
        let target = url.deletingLastPathComponent().appendingPathComponent(name)
        do {
            try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
            try DurableAtomicWriter.write(data, to: target, permissionSource: url)
            return target
        } catch { return nil }
    }
}
