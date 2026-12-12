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
enum TaskHistoryTitleOrigin: String, Codable {
    case user, application
}
struct TaskHistory: Codable, Identifiable {
    var id = UUID()
    var date = Date()
    var title: String
    var result: String
    var success: Bool
    /// New entries record whether the title is user-editable schedule text or app-generated copy.
    /// Legacy rows have no provenance, so display localization must stay conservative there.
    var titleOrigin: TaskHistoryTitleOrigin?
}
struct AutomationRequest: Equatable {
    let action: CareAction
    let target: Int
    init(action: CareAction, target: Int = 80) { self.action = action; self.target = target }
    init(url: URL) throws {
        guard let parts = URLComponents(url: url, resolvingAgainstBaseURL: false),
              parts.scheme == "chargegarden", parts.host == "action",
              parts.user == nil, parts.password == nil, parts.port == nil,
              parts.path.isEmpty, parts.fragment == nil else { throw AutomationError.invalidURL }
        // Validate the canonical spelling, not only URLComponents' decoded view. Action names and
        // numeric targets never need escapes; rejecting percent-encoding, empty pairs and unknown
        // or repeated keys prevents a hostile link from hiding extra semantics beside a valid one.
        guard let query = parts.percentEncodedQuery, !query.isEmpty, !query.contains("%") else { throw AutomationError.invalidURL }
        var names: [String] = []
        var targets: [String] = []
        for pair in query.split(separator: "&", omittingEmptySubsequences: false) {
            guard let equals = pair.firstIndex(of: "=") else { throw AutomationError.invalidURL }
            let key = String(pair[..<equals]), value = String(pair[pair.index(after: equals)...])
            guard !key.isEmpty, !value.isEmpty else { throw AutomationError.invalidURL }
            switch key {
            case "name": names.append(value)
            case "target": targets.append(value)
            default: throw AutomationError.invalidURL
            }
        }
        guard names.count == 1, let action = CareAction(rawValue: names[0]) else { throw AutomationError.invalidURL }
        let target: Int
        if action.needsTarget {
            guard targets.count == 1, let parsed = Int(targets[0]), (20...100).contains(parsed) else { throw AutomationError.invalidTarget }
            target = parsed
        } else {
            guard targets.isEmpty else { throw AutomationError.invalidURL }
            target = 80
        }
        self.init(action: action, target: target)
    }
    var url: URL {
        var c = URLComponents(); c.scheme = "chargegarden"; c.host = "action"
        c.queryItems = [.init(name: "name", value: action.rawValue)] + (action.needsTarget ? [.init(name: "target", value: String(target))] : [])
        return c.url!
    }
}
enum AutomationError: LocalizedError {
    case invalidURL, invalidTarget, helperUnavailable, unsupported(String), command(String), daemon(DaemonErrorCode)
    var errorDescription: String? {
        switch self {
        case .invalidURL: return AppText.ActionCopy.invalidAutomationURL
        case .invalidTarget: return AppText.ActionCopy.invalidTarget
        case .helperUnavailable: return AppText.ActionCopy.installOrUpdateHelperFirst
        case .unsupported(let value), .command(let value): return value
        case .daemon(let code): return DaemonErrorCopy.text(code)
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
    var lastError: DaemonErrorCode?
    init() {}
    /// Tolerant decoding: older and newer helpers add or drop fields; missing ones keep their defaults.
    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        func v<T: Decodable>(_ key: CodingKeys, _ fallback: T) -> T { (try? c.decodeIfPresent(T.self, forKey: key)) ?? fallback }
        version = v(.version, 0); heatEnabled = v(.heatEnabled, false); maxTemperature = v(.maxTemperature, 35)
        automaticDischarge = v(.automaticDischarge, false); dischargeTarget = v(.dischargeTarget, 0); topUp = v(.topUp, false)
        restoreLimit = v(.restoreLimit, 80); paused = v(.paused, false); heatHeld = v(.heatHeld, false); ownsAdapter = v(.ownsAdapter, false)
        keepAwakeDuringDischarge = v(.keepAwakeDuringDischarge, false); blinkDuringDischarge = v(.blinkDuringDischarge, false)
        magSafeOffDuringSleep = v(.magSafeOffDuringSleep, false); status = v(.status, "")
        let rawLastError: String = v(.lastError, "")
        lastError = rawLastError.isEmpty ? nil : .legacy(rawLastError)
    }
    private enum CodingKeys: String, CodingKey {
        case version, heatEnabled, maxTemperature, automaticDischarge, dischargeTarget, topUp, restoreLimit, paused, heatHeld, ownsAdapter, keepAwakeDuringDischarge, blinkDuringDischarge, magSafeOffDuringSleep, status, lastError
    }
}
