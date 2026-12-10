import Foundation

enum CareAction: String, Codable, CaseIterable, Identifiable {
    case setLimit, topUp, pause, resume, discharge, calibration, lowPowerOn, lowPowerOff, highPowerOn, highPowerOff, stopCharging
    case ledGreen, ledOrange, ledBlink, ledOff, ledAutomatic
    var id: String { rawValue }
    var title: String {
        switch self {
        case .setLimit: return CopyText.tr("Set charge limit")
        case .topUp: return CopyText.tr("Top up to 100%")
        case .pause: return CopyText.tr("Pause charging (limit = current %)")
        case .resume: return CopyText.tr("Start charging / cancel Top Up or Discharge")
        case .stopCharging: return CopyText.tr("Stop charging")
        case .discharge: return CopyText.tr("Discharge to")
        case .calibration: return CopyText.tr("Start calibration")
        case .lowPowerOn: return CopyText.tr("Enable Low Power Mode")
        case .lowPowerOff: return CopyText.tr("Disable Low Power Mode")
        case .highPowerOn: return CopyText.tr("Enable High Power Mode")
        case .highPowerOff: return CopyText.tr("Disable High Power Mode")
        case .ledGreen: return CopyText.tr("Set MagSafe LED: Green")
        case .ledOrange: return CopyText.tr("Set MagSafe LED: Orange")
        case .ledBlink: return CopyText.tr("Set MagSafe LED: Orange (blinking)")
        case .ledOff: return CopyText.tr("Set MagSafe LED: Off")
        case .ledAutomatic: return CopyText.tr("Set MagSafe LED: back to automatic")
        }
    }
    var needsTarget: Bool { self == .setLimit || self == .discharge }
    /// The seven Schedule actions from the spec, plus High Power Mode where the Mac has it.
    static func scheduleActions(highPower: Bool) -> [CareAction] {
        [.setLimit, .calibration, .topUp, .pause, .discharge, .lowPowerOn, .lowPowerOff] + (highPower ? [.highPowerOn, .highPowerOff] : [])
    }
    var changesPowerModeOnly: Bool { [.lowPowerOn, .lowPowerOff, .highPowerOn, .highPowerOff].contains(self) }
    /// The colour a "Set MagSafe LED" action asks the helper for ("" hands it back to the automatic colour).
    var ledColor: String? {
        switch self {
        case .ledGreen: return "green"
        case .ledOrange: return "orange"
        case .ledBlink: return "blink"
        case .ledOff: return "off"
        case .ledAutomatic: return ""
        default: return nil
        }
    }
    /// Actions that don't change charging, so they may run while calibration or macOS owns charging.
    var leavesChargingAlone: Bool { changesPowerModeOnly || ledColor != nil }
}
enum RepeatRule: String, CaseIterable, Codable, Identifiable {
    case once, daily, weekdays, weekly, fortnightly, monthly, yearly
    var id: String { rawValue }
    var title: String {
        switch self {
        case .once: return CopyText.tr("Don't repeat")
        case .daily: return CopyText.tr("Daily")
        case .weekdays: return CopyText.tr("Weekdays")
        case .weekly: return CopyText.tr("Weekly")
        case .fortnightly: return CopyText.tr("Every 2 weeks")
        case .monthly: return CopyText.tr("Monthly")
        case .yearly: return CopyText.tr("Yearly")
        }
    }
}
struct ScheduledTask: Codable, Identifiable, Equatable {
    var id = UUID()
    var name = CopyText.tr("Charge limit")
    var action = CareAction.setLimit
    var target = 80
    var start = Date().addingTimeInterval(3600)
    var nextRun = Date().addingTimeInterval(3600)
    var repeatRule = RepeatRule.daily
    var weekdays: Set<Int> = []
    var enabled = true
    var catchUp = false
    /// One compact action line for schedule rows, URL previews and tests.
    var actionSummary: String {
        action.title + (action.needsTarget ? " · " + DisplayFormat.percent(Double(target)) : "")
    }
    /// The repeat rule as a person reads it, including the selected weekdays for a weekly task.
    var repeatSummary: String {
        guard repeatRule == .weekly else { return repeatRule.title }
        let selected = weekdays.isEmpty ? [CopyCalendar.current.component(.weekday, from: start)] : weekdays.sorted()
        let names = selected.compactMap { day in
            (1...7).contains(day) ? CopyCalendar.current.shortWeekdaySymbols[day - 1] : nil
        }
        return names.isEmpty ? repeatRule.title : CopyText.format("Weekly · {days}", values: ["days": names.joined(separator: ", ")])
    }
    var catchUpSummary: String { catchUp ? CopyText.tr("Catches up once") : CopyText.tr("Skips missed runs") }
    func next(after date: Date, calendar: Calendar = CopyCalendar.current) -> Date? {
        let time = calendar.dateComponents([.hour, .minute], from: start)
        switch repeatRule {
        case .once: return nil
        case .daily:
            return calendar.nextDate(after: date, matching: time, matchingPolicy: .nextTime)
        case .weekdays, .weekly:
            let selected = repeatRule == .weekdays ? Set(2...6) : (weekdays.isEmpty ? [calendar.component(.weekday, from: start)] : weekdays)
            return selected.compactMap { weekday in
                var match = time; match.weekday = weekday
                return calendar.nextDate(after: date, matching: match, matchingPolicy: .nextTime)
            }.min()
        case .fortnightly:
            var result = calendar.date(byAdding: .day, value: 14, to: start)!
            if result <= date {
                let days = calendar.dateComponents([.day], from: start, to: date).day ?? 0
                result = calendar.date(byAdding: .day, value: (days / 14 + 1) * 14, to: start)!
                if result <= date { result = calendar.date(byAdding: .day, value: 14, to: result)! }
            }
            return result
        case .monthly, .yearly:
            let anchorDay = calendar.component(.day, from: start)
            let anchorMonth = calendar.component(.month, from: start)
            var components = calendar.dateComponents([.year, .month], from: date)
            for _ in 0..<25 {
                if repeatRule == .yearly { components.month = anchorMonth }
                guard let monthStart = calendar.date(from: components), let days = calendar.range(of: .day, in: .month, for: monthStart) else { return nil }
                var candidate = components
                candidate.day = min(anchorDay, days.count); candidate.hour = time.hour; candidate.minute = time.minute
                if let result = calendar.date(from: candidate), result > date { return result }
                if repeatRule == .yearly { components.year = (components.year ?? 2000) + 1 }
                else { components = calendar.dateComponents([.year, .month], from: calendar.date(byAdding: .month, value: 1, to: monthStart)!) }
            }
            return nil
        }
    }
}
struct TaskHistory: Codable, Identifiable {
    var id = UUID()
    var date = Date()
    var title: String
    var result: String
    var success: Bool
}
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
        saved["preferences"] = preferences
        if saved["schedules"] == nil { saved["schedules"] = [Any]() }
        if saved["history"] == nil { saved["history"] = [Any]() }
        return try JSONDecoder().decode(SavedState.self, from: JSONSerialization.data(withJSONObject: saved))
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
struct AutomationRequest: Equatable {
    let action: CareAction
    let target: Int
    init(action: CareAction, target: Int = 80) { self.action = action; self.target = target }
    init(url: URL) throws {
        guard url.scheme == "chargegarden", url.host == "action", let parts = URLComponents(url: url, resolvingAgainstBaseURL: false) else { throw AutomationError.invalidURL }
        let items = parts.queryItems ?? []
        guard let raw = items.first(where: { $0.name == "name" })?.value, let action = CareAction(rawValue: raw) else { throw AutomationError.invalidURL }
        let targetString = items.first(where: { $0.name == "target" })?.value
        let target = targetString.flatMap(Int.init) ?? (action.needsTarget ? -1 : 80)
        guard !action.needsTarget || (20...100).contains(target) else { throw AutomationError.invalidTarget }
        self.init(action: action, target: target)
    }
    var url: URL {
        var c = URLComponents(); c.scheme = "chargegarden"; c.host = "action"
        c.queryItems = [.init(name: "name", value: action.rawValue)] + (action.needsTarget ? [.init(name: "target", value: String(target))] : [])
        return c.url!
    }
}
enum AutomationError: LocalizedError {
    case invalidURL, invalidTarget, helperUnavailable, unsupported(String), command(String)
    var errorDescription: String? {
        switch self {
        case .invalidURL: return AppText.ActionCopy.invalidAutomationURL
        case .invalidTarget: return AppText.ActionCopy.invalidTarget
        case .helperUnavailable: return AppText.ActionCopy.installOrUpdateHelperFirst
        case .unsupported(let value), .command(let value): return value
        }
    }
}
struct Capabilities: Decodable, Equatable {
    var chargingControl = false
    var chargeControlMode = "unknown"
    var sleepHooks = false
    var magSafeLED = false
    var adapterControl = false
    var calibration = false
}
struct GardenStatus: Decodable {
    var version = 0
    var heatEnabled = false
    var maxTemperature = 35.0
    var automaticDischarge = false
    var dischargeTarget = 0
    var topUp = false
    var restoreLimit = 80
    var paused = false
    var heatHeld = false
    var ownsAdapter = false
    var keepAwakeDuringDischarge = false
    var blinkDuringDischarge = false
    var magSafeOffDuringSleep = false
    var status = ""
    var lastError = ""
    init() {}
    /// Tolerant decoding: older and newer helpers add or drop fields; missing ones keep their defaults.
    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        func v<T: Decodable>(_ key: CodingKeys, _ fallback: T) -> T { (try? c.decodeIfPresent(T.self, forKey: key)) ?? fallback }
        version = v(.version, 0); heatEnabled = v(.heatEnabled, false); maxTemperature = v(.maxTemperature, 35)
        automaticDischarge = v(.automaticDischarge, false); dischargeTarget = v(.dischargeTarget, 0); topUp = v(.topUp, false)
        restoreLimit = v(.restoreLimit, 80); paused = v(.paused, false); heatHeld = v(.heatHeld, false); ownsAdapter = v(.ownsAdapter, false)
        keepAwakeDuringDischarge = v(.keepAwakeDuringDischarge, false); blinkDuringDischarge = v(.blinkDuringDischarge, false)
        magSafeOffDuringSleep = v(.magSafeOffDuringSleep, false); status = v(.status, ""); lastError = v(.lastError, "")
    }
    private enum CodingKeys: String, CodingKey {
        case version, heatEnabled, maxTemperature, automaticDischarge, dischargeTarget, topUp, restoreLimit, paused, heatHeld, ownsAdapter, keepAwakeDuringDischarge, blinkDuringDischarge, magSafeOffDuringSleep, status, lastError
    }
}
