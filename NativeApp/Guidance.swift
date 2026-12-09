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
        do {
            try replaceSettings(updated, backupExtension: "before-reset")
            message = AppText.Guidance.settingsReset(target: fresh.target)
        } catch { message = AppText.Guidance.settingsWereNotReset + error.localizedDescription }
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
        do { _ = try await backend.cli(["lower-limit-delta", String(appliedSailing)]); results.append(appliedSailing > 0 ? AppText.Guidance.sailingRangeSet(lower: plan.target - appliedSailing, upper: plan.target) : AppText.Guidance.sailingOff) }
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

enum LimitEnforcement: Equatable { case enforced, connecting, notEnforced }

/// What every surface says when the helper cannot apply the limit, so the dashboard, the
/// popover and the menu bar use the same words and the same one next step.
enum LimitEnforcementCopy {
    static func title(limit: Int) -> String { AppText.Guidance.limitNotAppliedTitle(limit: limit) }
    static var detail: String { AppText.Guidance.theChargingHelperIsnTInstalledOr }
    static var action: String { AppText.Guidance.installHelper }
    static var menuDescription: String { AppText.Guidance.limitNotEnforcedChargingHelperNotConnected }
    static func menuToolTip(limit: Int) -> String { AppText.Guidance.missingHelperToolTip(limit: limit, action: action) }
}

/// The one banner shown while the limit is not enforced, with its one next step. The install
/// itself is the existing confirmed flow; macOS asks for the password, never this view.
struct HelperMissingBanner: View {
    @ObservedObject var model: BatteryModel
    var compact = false
    @State private var confirming = false
    var body: some View {
        if model.limitEnforcement == .notEnforced {
            VStack(alignment: .leading, spacing: compact ? 6 : DS.Space.s) {
                HStack(alignment: .top, spacing: DS.Space.s) {
                    SymbolTile(symbol: "exclamationmark.triangle.fill", size: compact ? 20 : 24, color: Hue.heat)
                    VStack(alignment: .leading, spacing: 3) {
                        Text(LimitEnforcementCopy.title(limit: model.currentLimit))
                            .font(compact ? DS.Font.compactCardTitle : DS.Font.cardTitle)
                            .fixedSize(horizontal: false, vertical: true)
                        Text(LimitEnforcementCopy.detail)
                            .font(.caption).foregroundStyle(.secondary)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                }
                Button { confirming = true } label: { Label(LimitEnforcementCopy.action, systemImage: "arrow.down.circle") }
                    .buttonStyle(PillButtonStyle(color: Hue.heat, prominent: true))
                    .controlSize(compact ? .small : .regular)
                    .disabled(model.busy || !model.battery.available)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(compact ? DS.Space.m : DS.Space.l)
            .cardSurface(hue: Hue.heat)
            .accessibilityElement(children: .contain)
            .alert(AppText.Guidance.installOrUpdateChargingHelper, isPresented: $confirming) {
                Button(AppText.Common.cancel, role: .cancel) {}
                Button(AppText.Common.installUpdate) { Task { await model.install() } }
            } message: { Text(BatteryModel.helperV4Explanation) }
        }
    }
}

struct NoticeBanners: View {
    @ObservedObject var model: BatteryModel
    @Environment(\.accessibilityReduceMotion) private var reduce
    var body: some View {
        ForEach(model.notices) { notice in
            VStack(alignment: .leading, spacing: 8) {
                // banners slide in when a conflict appears and fade when it clears
                HStack(alignment: .top) {
                    Label(notice.title, systemImage: notice.kind == .reconnectCable ? "cable.connector" : notice.kind == .macOSLimit ? "apple.logo" : "exclamationmark.triangle.fill").font(.headline).foregroundStyle(.orange)
                    Spacer()
                    if notice.kind == .overLimit { Button { model.dismissNotice(notice) } label: { Image(systemName: "xmark") }.buttonStyle(.borderless).help(AppText.Guidance.dismiss).accessibilityLabel(AppText.Guidance.dismissNotification) }
                }
                Text(notice.text).font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                HStack {
                    if notice.kind == .macOSLimit { Button(AppText.Common.openBatterySettings) { model.openBatterySettings() } }
                    if notice.kind == .overLimit && model.care?.automaticDischarge != true && model.capabilities.adapterControl && model.battery.physicalAdapter {
                        Button(AppText.Guidance.dischargeTo(limit: model.currentLimit)) { Task { model.launchNotice = nil; await model.run(.init(action: .discharge, target: model.currentLimit)) } }.disabled(!model.gardenReady || model.busy)
                    }
                }
            }
            .padding(DS.Inset.callout).frame(maxWidth: .infinity, alignment: .leading)
            .background(Color.orange.opacity(0.1), in: RoundedRectangle(cornerRadius: DS.Radius.card))
            .transition(reduce ? AnyTransition.opacity : Motion.Transition.banner)
            .animation(reduce ? nil : Motion.banner, value: model.notices.map(\.id))
        }
    }
}
struct MacOSPolicyStatus: View {
    @ObservedObject var model: BatteryModel
    @Environment(\.colorScheme) private var colorScheme
    var body: some View {
        if let policy = model.macOSPolicy {
            Label(AppText.Guidance.macOSLimitingInline(limit: policy.limit, source: policy.source), systemImage: "exclamationmark.triangle").font(.caption).foregroundStyle(model.macOSLimitConflict == nil ? Color.secondary : Color.orange)
            if model.macOSLimitConflict == nil { Text(AppText.Guidance.macOSOverrideExplanation(currentLimit: model.currentLimit, policyLimit: policy.limit)).font(.caption).foregroundStyle(.secondary) }
        } else {
            // Small coloured status text on a card: the raw accent is a light fill colour that
            // falls well below readable contrast on light cards, so this goes through the same
            // contrast-checked ink path as every tinted pill.
            Label(AppText.Guidance.macOSIsnTLimitingChargingRightNow, systemImage: "checkmark.circle").font(.caption)
                .foregroundStyle(Contrast.ink(model.accentColor, on: Contrast.card(dark: colorScheme == .dark), dark: colorScheme == .dark).color)
        }
        Text(AppText.Guidance.macOSRecordsOptimizedBatteryChargingOnlyWhile).font(.caption).foregroundStyle(.secondary)
        Button(AppText.Common.openBatterySettings) { model.openBatterySettings() }
    }
}

struct OnboardingView: View {
    @ObservedObject var model: BatteryModel
    @Environment(\.dismiss) private var dismiss
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var step = 0
    @State private var usage = "mixed"
    @State private var preset = "minimalist"
    @State private var results: [String] = []
    @State private var applying = false
    private let last = 5
    var plan: SetupPlan { .recommend(usage: usage, popoverPreset: preset) }
    var body: some View {
        VStack(alignment: .leading, spacing: 18) {
            HStack { ForEach(0...last, id: \.self) { i in Capsule().fill(i <= step ? model.accentColor : Color.primary.opacity(0.12)).frame(height: 4) } }
                .animation(reduceMotion ? nil : Motion.gentle, value: step)
            Group {
                switch step {
                case 0:
                    Label(AppText.Guidance.welcomeToChargegarden, systemImage: "leaf.fill").font(.largeTitle.bold()).foregroundStyle(model.accentColor)
                    Text(AppText.Guidance.chargegardenKeepsYourBatteryAtAHealthy)
                    VStack(alignment: .leading, spacing: 10) {
                        AnimatedBatteryBar(
                            percent: model.battery.available ? model.battery.percent : 80,
                            limit: 80,
                            sailingLower: 75,
                            mode: .holding,
                            color: model.accentColor,
                            animate: !reduceMotion,
                            height: 22,
                            compact: false
                        )
                        HStack(spacing: DS.Space.s) {
                            SymbolTile(symbol: "battery.75percent", size: 20, color: Hue.charge)
                            Text(AppText.Guidance.holdACustomChargeLimitWithSailing).font(.caption).foregroundStyle(.secondary)
                        }
                        HStack(spacing: DS.Space.s) {
                            SymbolTile(symbol: "calendar.badge.clock", size: 20, color: Hue.automation)
                            Text(AppText.Guidance.automateLimitsCalibrationAndLowPowerMode).font(.caption).foregroundStyle(.secondary)
                        }
                        HStack(spacing: DS.Space.s) {
                            SymbolTile(symbol: "bolt.horizontal", size: 20, color: Hue.power)
                            Text(AppText.Guidance.keepSleepMagsafeLedAndLivePower).font(.caption).foregroundStyle(.secondary)
                        }
                    }
                    .padding(DS.Inset.callout)
                    .background(Color.accentColor.opacity(0.06), in: RoundedRectangle(cornerRadius: DS.Radius.card, style: .continuous))
                    .overlay(RoundedRectangle(cornerRadius: DS.Radius.card, style: .continuous).stroke(Color.primary.opacity(0.08), lineWidth: 1))
                case 1:
                    Text(AppText.Guidance.firstThingsFirstInstallTheHelper).font(.title2.bold())
                    Text(AppText.Guidance.toControlChargingChargegardenNeedsASmall)
                    Text(BatteryModel.helperV4Explanation).font(.caption).foregroundStyle(.secondary)
                    Text(AppText.Guidance.youCanRemoveTheHelperAtAny).font(.caption).foregroundStyle(.secondary)
                    if model.gardenReady { Label(AppText.Guidance.helperInstalledAndConnected, systemImage: "checkmark.circle.fill").foregroundStyle(model.accentColor) }
                    else { Button(model.ready ? AppText.Guidance.updateHelper : AppText.Guidance.installHelper) { Task { await model.install() } }.disabled(model.busy || !model.battery.available).buttonStyle(.borderedProminent) }
                case 2:
                    Text(AppText.Guidance.macOSChargingSettings).font(.title2.bold())
                    Text(AppText.Guidance.macOSHasItsOwnChargeLimitAnd)
                    MacOSPolicyStatus(model: model)
                case 3:
                    Text(AppText.Guidance.quickSetupSurvey).font(.title2.bold())
                    Text(AppText.Guidance.howOftenDoYouUseYourMac)
                    choices(SetupPlan.usages.map { ($0.id, $0.title, $0.detail) }, selection: $usage)
                case 4:
                    Text(AppText.Guidance.chooseYourPreferredPopoverStyle).font(.title2.bold())
                    Text(AppText.Guidance.thisIsWhatOpensWhenYouClick).font(.caption).foregroundStyle(.secondary)
                    choices(PopoverPreset.all.map { ($0.id, $0.title, $0.detail) }, selection: $preset)
                default:
                    Text(results.isEmpty ? AppText.Guidance.chargegardenWillBeSetUpWithThese : AppText.Guidance.chargegardenIsNowSetUp).font(.title2.bold())
                    ForEach(results.isEmpty ? plan.summary : results, id: \.self) { Label($0, systemImage: results.isEmpty ? "circle.fill" : "checkmark").font(.callout) }
                    if results.isEmpty { Text(AppText.Guidance.youCanChangeAnyOfTheseLater).font(.caption).foregroundStyle(.secondary) }
                }
            }.frame(maxWidth: .infinity, alignment: .leading)
                .id(step)
                .transition(Motion.Transition.page)
            Spacer(minLength: 0)
            HStack {
                if results.isEmpty { Button(AppText.Guidance.skipSetup) { finish() } }
                Spacer()
                if step > 0 && results.isEmpty { Button(AppText.Common.back) { Motion.run(reduceMotion) { step -= 1 } } }
                if step < last { Button(step == 0 ? AppText.Guidance.getStarted : step == 2 ? AppText.Guidance.startSurvey : AppText.Guidance.continueSetup) { Motion.run(reduceMotion) { step += 1 } }.buttonStyle(.borderedProminent).keyboardShortcut(.defaultAction) }
                else if results.isEmpty { Button(AppText.Guidance.applySettings) { applying = true; Task { results = await model.applySetup(plan); applying = false } }.buttonStyle(.borderedProminent).disabled(applying || model.busy) }
                else { Button(AppText.Common.done) { finish() }.buttonStyle(.borderedProminent).keyboardShortcut(.defaultAction) }
                if applying { ProgressView().controlSize(.small) }
            }
        }.padding(DS.Layout.onboardingPadding).frame(width: 560, height: 470)
    }
    func choices(_ items: [(String, String, String)], selection: Binding<String>) -> some View {
        VStack(spacing: 8) {
            ForEach(items, id: \.0) { item in
                Button { selection.wrappedValue = item.0 } label: {
                    HStack {
                        VStack(alignment: .leading, spacing: 2) { Text(item.1).font(.headline); Text(item.2).font(.caption).foregroundStyle(.secondary) }
                        Spacer()
                        Image(systemName: selection.wrappedValue == item.0 ? "checkmark.circle.fill" : "circle").foregroundStyle(model.accentColor).accessibilityHidden(true)
                    }.padding(DS.Space.m).contentShape(Rectangle())
                    .background(selection.wrappedValue == item.0 ? model.accentColor.opacity(0.12) : Color.primary.opacity(0.04), in: RoundedRectangle(cornerRadius: DS.Radius.picker))
                    .animation(reduceMotion ? nil : Motion.gentle, value: selection.wrappedValue)
                }.buttonStyle(SpringButtonStyle())
            }
        }
    }
    func finish() { model.customize { $0.onboardingCompleted = true }; dismiss() }
}
