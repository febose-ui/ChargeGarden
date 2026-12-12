import SwiftUI
import AppKit
#if !SELF_TEST
import UserNotifications
#endif

// MARK: - macOS's own charging policy (Charge Limit / Optimized Battery Charging)

/// The charging cap macOS itself is enforcing. powerd keeps its active policies in a world-readable
/// preferences file (an NSKeyedArchiver list of `ChargeCtrlPolicy` objects); reading it needs no
/// administrator rights and no private framework. Policies from an earlier boot are ignored.
struct MacOSChargePolicy: Equatable {
    var limit: Int
    var reason: String
    /// macOS 26's Charge Limit slider records "manualChargeLimit"; anything else is a dynamic
    /// policy such as Optimized Battery Charging.
    var isManualLimit: Bool { reason.localizedCaseInsensitiveContains("manual") }
    var source: String { isManualLimit ? AppText.Guidance.chargeLimitInSystemSettingsBatteryCharging : AppText.Guidance.optimizedBatteryChargingOrAnotherMacosCharging }
    static let standardURL = URL(fileURLWithPath: "/Library/Preferences/com.apple.powerd.charging.plist")

    static func read(url: URL = standardURL, bootSession: String? = currentBootSession()) -> MacOSChargePolicy? {
        guard let data = try? Data(contentsOf: url) else { return nil }
        return parse(data, bootSession: bootSession)
    }
    static func parse(_ data: Data, bootSession: String?) -> MacOSChargePolicy? {
        guard let plist = (try? PropertyListSerialization.propertyList(from: data, format: nil)) as? [String: Any] else { return nil }
        if let saved = plist["bootSessionUUID"] as? String, let bootSession, saved != bootSession { return nil }
        guard let archived = plist["policies"] as? Data, let unarchiver = try? NSKeyedUnarchiver(forReadingFrom: archived) else { return nil }
        unarchiver.requiresSecureCoding = false
        unarchiver.setClass(ChargePolicyRecord.self, forClassName: "ChargeCtrlPolicy")
        let root = unarchiver.decodeObject(forKey: NSKeyedArchiveRootObjectKey)
        unarchiver.finishDecoding()
        let records = (root as? [Any] ?? []).compactMap { $0 as? ChargePolicyRecord }
        return records.filter { !$0.terminated && (1..<100).contains($0.limit) }.min { $0.limit < $1.limit }.map { .init(limit: $0.limit, reason: $0.reason) }
    }
    private static let cachedBootSession: String? = {
        var size = 0
        guard sysctlbyname("kern.bootsessionuuid", nil, &size, nil, 0) == 0, size > 0 else { return nil }
        var buffer = [CChar](repeating: 0, count: size)
        guard sysctlbyname("kern.bootsessionuuid", &buffer, &size, nil, 0) == 0 else { return nil }
        return String(cString: buffer)
    }()
    static func currentBootSession() -> String? { cachedBootSession }
}
/// Stand-in for powerd's private `ChargeCtrlPolicy` class; also encodes so checks can build fixtures.
@objc(ChargeGardenChargePolicyRecord) final class ChargePolicyRecord: NSObject, NSCoding {
    let limit: Int, reason: String, terminated: Bool
    init(limit: Int, reason: String, terminated: Bool) { self.limit = limit; self.reason = reason; self.terminated = terminated }
    init?(coder: NSCoder) {
        limit = coder.decodeInteger(forKey: "soclimit")
        reason = coder.decodeObject(forKey: "reason") as? String ?? ""
        terminated = coder.decodeBool(forKey: "terminated")
    }
    func encode(with coder: NSCoder) { coder.encode(limit, forKey: "soclimit"); coder.encode(reason, forKey: "reason"); coder.encode(terminated, forKey: "terminated") }
}

// MARK: - Notices and macOS notifications

extension BatteryModel {
    /// Shown before the administrator prompt when installing or updating the helper, so the password
    /// request is explained rather than surprising. Helper v4 is the version bundled with this build.
    static var helperV4Explanation: String { AppText.Guidance.thisInstallsTheLatestHelperV4It }
}

struct AppNotice: Identifiable, Equatable {
    enum Kind: String { case overLimit, reconnectCable, macOSLimit }
    var kind: Kind
    var title: String
    var text: String
    var id: String { kind.rawValue }
}

/// System notifications for blocked actions and important events. Authorization is requested on
/// first use; nothing is posted when the user turned notifications off in ChargeGarden or macOS.
@MainActor enum Notifier {
    static func post(_ title: String, _ body: String, id: String = UUID().uuidString) {
        #if !SELF_TEST
        guard Bundle.main.bundleIdentifier != nil, BatteryModel.shared.state.preferences.systemNotifications else { return }
        UNUserNotificationCenter.current().requestAuthorization(options: [.alert, .sound]) { granted, _ in
            guard granted else { return }
            let content = UNMutableNotificationContent(); content.title = title; content.body = body
            UNUserNotificationCenter.current().add(UNNotificationRequest(identifier: "chargegarden." + id, content: content, trigger: nil))
        }
        #endif
    }
}

extension BatteryModel {
    /// Builds the error for an action macOS or the hardware cannot do right now and tells the user
    /// with a notification, as these often come from Shortcuts, schedules or the menu bar.
    func blocked(_ title: String, _ text: String) -> AutomationError {
        Notifier.post(title, text, id: title)
        return .unsupported(text)
    }
    var currentLimit: Int { config["limit"] as? Int ?? state.preferences.target }
    var needsCableReconnect: Bool {
        careValues["systemOverride"] as? Bool == true && battery.charging && battery.percent >= currentLimit && currentLimit < 100
    }
    /// macOS's own cap only matters when ChargeGarden wants to charge past it.
    var macOSLimitConflict: MacOSChargePolicy? {
        guard let policy = macOSPolicy else { return nil }
        let wanted = care?.topUp == true || calibrationActive ? 100 : currentLimit
        return wanted > policy.limit ? policy : nil
    }
    var notices: [AppNotice] {
        var list: [AppNotice] = []
        if needsCableReconnect {
            list.append(.init(kind: .reconnectCable, title: AppText.Guidance.reconnectYourChargingCable, text: AppText.Guidance.yourBatteryIsChargingBeyondTheCharge))
        }
        if let policy = macOSLimitConflict {
            list.append(.init(kind: .macOSLimit, title: AppText.Guidance.macOSLimitingTitle(limit: policy.limit), text: AppText.Guidance.macOSLimitingDetail(source: policy.source, limit: policy.limit)))
        }
        if let launchNotice { list.append(launchNotice) }
        return list
    }
    static func chargedOverLimit(percent: Int, limit: Int, topUp: Bool, calibrating: Bool, systemOverride: Bool) -> Bool {
        // Holding at a limit can read one point high; two or more is a real overshoot.
        limit < 100 && percent >= limit + 2 && !topUp && !calibrating && !systemOverride
    }
    func overLimitNotice(percent: Int, limit: Int) -> AppNotice {
        let follow = care?.automaticDischarge == true ? AppText.Guidance.automaticDischargeFollow(limit: limit) : AppText.Guidance.pausedFollow(limit: limit)
        return .init(kind: .overLimit, title: AppText.Guidance.chargedAboveTitle, text: AppText.Guidance.chargedAboveDetail(percent: percent, limit: limit, follow: follow))
    }
    func dismissNotice(_ notice: AppNotice) { if notice.kind == .overLimit { launchNotice = nil } }
    func openBatterySettings() { NSWorkspace.shared.open(URL(string: "x-apple.systempreferences:com.apple.preference.battery")!) }

    func clearTaskHistory() { state.history = []; persist(); message = AppText.Guidance.taskHistoryCleared }
    /// Resets app preferences to defaults. The charge limit is kept because it mirrors the helper's
    /// active target; schedules, history and helper-side battery-care settings are untouched.
    func resetSettings() {
        var updated = state
        var fresh = Preferences()
        fresh.target = state.preferences.target
        fresh.showOnboardingAfterReset = state.preferences.showOnboardingAfterReset
        fresh.onboardingCompleted = !state.preferences.showOnboardingAfterReset
        updated.preferences = fresh
        updated.preservation.unknownPreferenceFields = [:]
        updated.preservation.incompatiblePreferenceFields = [:]
        updated.preservation.incompatiblePreferencesContainer = nil
        if var containers = updated.preservation.unknownRootFields[StateStore.preservedContainerRootKey] as? [String: Any] {
            containers.removeValue(forKey: "preferences")
            updated.preservation.unknownRootFields[StateStore.preservedContainerRootKey] = containers.isEmpty ? nil : containers
        }
        do {
            try replaceSettings(updated, backupExtension: "before-reset")
            message = AppText.Guidance.settingsReset(target: fresh.target)
        } catch { message = AppText.Guidance.settingsWereNotReset + AppText.ActionCopy.settingsSaveFailure(error) }
    }
}

// MARK: - Popover presets

/// Starting points for the popover (spec: Popover Customization → Example setups). Applying one
/// replaces the popover's widget list, which stays fully editable afterwards.
struct PopoverPreset: Identifiable {
    let id: String, title: String, detail: String, widgets: [String]
    static var all: [Self] { [
        .init(id: "minimalist", title: AppText.Guidance.minimalist, detail: AppText.Guidance.statusPowerFlowAndTheEssentialBattery, widgets: ["status", "flow", "specs"]),
        .init(id: "health", title: AppText.Guidance.healthFocused, detail: AppText.Guidance.statusPowerFlowHighUsageAppsThe, widgets: ["status", "flow", "activity", "healthGraph", "specs"]),
        .init(id: "power", title: AppText.Guidance.powerUser, detail: AppText.Guidance.statusPowerFlowHighUsageAppsPower, widgets: ["status", "flow", "activity", "powerMode", "levelGraph", "specs", "powerGraph"])
    ] }
    static func find(_ id: String) -> Self { all.first { $0.id == id } ?? all[0] }
}

// MARK: - Quick Setup Survey

struct SetupPlan: Equatable {
    var usage: String
    var target: Int
    var sailing: Int
    var heatProtection = true
    var popoverPreset: String
    static var usages: [(id: String, title: String, detail: String)] { [
        ("home", AppText.Guidance.mostlyHome, AppText.Guidance.pluggedInAtADeskMostOf),
        ("mixed", AppText.Guidance.aBitOfBoth, AppText.Guidance.someDaysAtADeskSomeDays),
        ("go", AppText.Guidance.onTheGo, AppText.Guidance.oftenUnpluggedForLongStretches)
    ] }
    static func recommend(usage: String, popoverPreset: String) -> SetupPlan {
        switch usage {
        case "home": return .init(usage: usage, target: 60, sailing: 5, popoverPreset: popoverPreset)
        case "go": return .init(usage: usage, target: 90, sailing: 3, popoverPreset: popoverPreset)
        default: return .init(usage: usage, target: 75, sailing: 5, popoverPreset: popoverPreset)
        }
    }
    var summary: [String] {
        var lines = [AppText.Guidance.setupChargeLimit(target: target), AppText.Guidance.setupSailingRange(lower: target - sailing, upper: target)]
        if heatProtection { lines.append(AppText.Guidance.heatProtectionPauseChargingAt35C) }
        lines.append(AppText.Guidance.popoverStyle + PopoverPreset.find(popoverPreset).title)
        if usage == "go" { lines.append(AppText.Guidance.tipUseTopUpTheNightBefore) }
        return lines
    }
}

extension BatteryModel {
    /// Applies the survey result. Returns one line per step so the summary shows what happened.
    func applySetup(_ plan: SetupPlan) async -> [String] {
        customize { $0.popoverWidgets = PopoverPreset.find(plan.popoverPreset).widgets; if plan.target < 80 { $0.allowBelow80 = true }; $0.onboardingCompleted = true }
        guard gardenReady else {
            customize { $0.target = plan.target }
            return [AppText.Guidance.setupSavedLimit(target: plan.target)]
        }
        var results: [String] = []
        do { try await perform(.init(action: .setLimit, target: plan.target)); results.append(AppText.Guidance.chargeLimitSet(target: plan.target)) }
        catch { results.append(AppText.Guidance.chargeLimitNotChanged + error.localizedDescription) }
        // The delta the helper accepts is capped by the target's own room (target-20); report
        // the range it actually created, not the width — "Sailing range set to 5%" read like
        // a limit of 5%.
        let appliedSailing = min(plan.sailing, max(0, plan.target - 20))
        do { _ = try await backend.rawRequest("/lower-limit-delta", method: DaemonHTTPMethod.put, body: Data(String(appliedSailing).utf8)); results.append(appliedSailing > 0 ? AppText.Guidance.sailingRangeSet(lower: plan.target - appliedSailing, upper: plan.target) : AppText.Guidance.sailingOff) }
        catch { results.append(AppText.Guidance.sailingRangeNotChanged + error.localizedDescription) }
        if plan.heatProtection {
            if directControl {
                do { _ = try await backend.request("/garden", payload: ["heatEnabled": true, "maxTemperature": 35.0]); results.append(AppText.Guidance.heatProtectionOnAt35C) }
                catch { results.append(AppText.Guidance.heatProtectionNotChanged + error.localizedDescription) }
            } else { results.append(AppText.Guidance.heatProtectionNeedsDirectChargeControlWhich) }
        }
        await refresh()
        log(AppText.Guidance.quickSetup, results.joined(separator: " · "), success: !results.contains { $0.contains(AppText.Guidance.notChanged) })
        return results
    }
}

// MARK: - Views
