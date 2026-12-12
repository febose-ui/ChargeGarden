import Foundation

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
}
struct StateStore {
    let url: URL
    static var standard: Self { Self(url: FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Library/Application Support/ChargeGarden/state.json")) }
    private static let defaultPreferences: [String: Any] = {
        guard let data = try? JSONEncoder().encode(Preferences()),
              let dict = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any] else { return [:] }
        return dict
    }()
    func load() throws -> SavedState {
        guard FileManager.default.fileExists(atPath: url.path) else { return SavedState() }
        let savedData = try Data(contentsOf: url)
        guard var saved = try JSONSerialization.jsonObject(with: savedData) as? [String: Any] else { throw AutomationError.command(CopyText.tr("Settings file is not a dictionary.")) }
        var preferences = Self.defaultPreferences
        for (key, value) in saved["preferences"] as? [String: Any] ?? [:] { preferences[key] = value }
        let oldPreferences = saved["preferences"] as? [String: Any] ?? [:]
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
            // Known keys must remain present with their default: the synthesized Preferences
            // decoder has no per-key defaulting. Unknown future keys are simply omitted.
            if let fallback = Self.defaultPreferences[key] { preferences[key] = fallback } else { preferences.removeValue(forKey: key) }
        }
        saved["preferences"] = preferences
        if let rows = saved["schedules"] as? [Any] {
            saved["schedules"] = rows.compactMap { row -> Any? in
                guard let object = row as? [String: Any], Self.decodedRow(ScheduledTask.self, from: object) != nil else { return nil }
                return object
            }
        } else { saved["schedules"] = [Any]() }
        if let rows = saved["history"] as? [Any] {
            saved["history"] = rows.compactMap { row -> Any? in
                guard var object = row as? [String: Any] else { return nil }
                if Self.decodedRow(TaskHistory.self, from: object) != nil { return object }
                // Provenance was added after legacy rows; a future provenance enum must not erase
                // the user's otherwise readable history entry.
                object.removeValue(forKey: "titleOrigin")
                return Self.decodedRow(TaskHistory.self, from: object) == nil ? nil : object
            }
        } else { saved["history"] = [Any]() }
        return try JSONDecoder().decode(SavedState.self, from: JSONSerialization.data(withJSONObject: saved))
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
    func save(_ state: SavedState, explicitlyReplacing: Bool = false) throws {
        if !explicitlyReplacing {
            do { _ = try load() }
            catch {
                throw AutomationError.command(CopyText.tr("The existing settings file could not be read and was preserved. Restore a backup or reset Settings to replace it."))
            }
        }
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        let encoder = JSONEncoder(); encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        try encoder.encode(state).write(to: url, options: .atomic)
    }
}

/// Preserve the exact bytes of a damaged persistence file before recovered operation can replace
/// them. The original file itself is never edited in place; the sidecar is the forensic copy.
enum PersistenceRecovery {
    static func quarantine(file url: URL, data: Data) -> URL? {
        guard !data.isEmpty else { return nil }
        let formatter = DateFormatter()
        formatter.calendar = Calendar(identifier: .gregorian)
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.dateFormat = "yyyyMMdd-HHmmss"
        let name = url.lastPathComponent + ".corrupt-" + formatter.string(from: Date()) + "-" + UUID().uuidString.prefix(8)
        let target = url.deletingLastPathComponent().appendingPathComponent(name)
        do {
            try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
            try data.write(to: target, options: .atomic)
            return target
        } catch { return nil }
    }
}
