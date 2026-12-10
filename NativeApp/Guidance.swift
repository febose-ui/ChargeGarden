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
    var source: String { isManualLimit ? "Charge Limit in System Settings → Battery → Charging" : "Optimized Battery Charging or another macOS charging policy" }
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
    static let helperV4Explanation = "This installs the latest helper (v4). It adds the full MagSafe LED colour rules — green once your limit is reached, orange while charging or discharging, and the correct colours during sleep, Top Up, Heat Protection and Calibration — keeps Discharge running with the lid closed in clamshell mode, and uses quieter info-level logging with rotation. macOS will ask for your administrator password; ChargeGarden never sees or stores it."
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
            list.append(.init(kind: .reconnectCable, title: "Reconnect your charging cable", text: "Your battery is charging beyond the charge limit because macOS is running its own battery calibration. Unplug and reconnect the charging cable to give charge control back to ChargeGarden."))
        }
        if let policy = macOSLimitConflict {
            list.append(.init(kind: .macOSLimit, title: "macOS is limiting charging to \(policy.limit)%", text: "\(policy.source) can stop charging at \(policy.limit)%, but ChargeGarden's helper controls charging directly and may override it — live testing showed Top Up charging past the cap. For predictable Top Up and Calibration, set macOS's Charge Limit to 100% and turn off Optimized Battery Charging in System Settings → Battery."))
        }
        if let launchNotice { list.append(launchNotice) }
        return list
    }
    static func chargedOverLimit(percent: Int, limit: Int, topUp: Bool, calibrating: Bool, systemOverride: Bool) -> Bool {
        // Holding at a limit can read one point high; two or more is a real overshoot.
        limit < 100 && percent >= limit + 2 && !topUp && !calibrating && !systemOverride
    }
    func overLimitNotice(percent: Int, limit: Int) -> AppNotice {
        let follow = care?.automaticDischarge == true ? "Automatic Discharge will bring the battery back down to \(limit)%." : "Charging stays paused until the battery falls below \(limit)%. Use Discharge to get there sooner."
        return .init(kind: .overLimit, title: "Your Mac charged above the limit", text: "When ChargeGarden opened, the battery was at \(percent)%, above your \(limit)% limit. This can happen while the Mac is shut down, before the helper was set up or during macOS calibration, and isn't necessarily a problem. ChargeGarden can't pause charging while your Mac is powered off. " + follow)
    }
    func dismissNotice(_ notice: AppNotice) { if notice.kind == .overLimit { launchNotice = nil } }
    func openBatterySettings() { NSWorkspace.shared.open(URL(string: "x-apple.systempreferences:com.apple.preference.battery")!) }

    func clearTaskHistory() { state.history = []; persist(); message = "Task history cleared." }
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
            message = "Settings reset to defaults. Your \(fresh.target)% limit, schedules and the helper's battery-care settings were kept."
        } catch { message = "Settings were not reset: " + error.localizedDescription }
    }
}

// MARK: - Popover presets

/// Starting points for the popover (spec: Popover Customization → Example setups). Applying one
/// replaces the popover's widget list, which stays fully editable afterwards.
struct PopoverPreset: Identifiable {
    let id: String, title: String, detail: String, widgets: [String]
    static let all: [Self] = [
        .init(id: "minimalist", title: "Minimalist", detail: "Status, Power Flow and the essential battery values", widgets: ["status", "flow", "specs"]),
        .init(id: "health", title: "Health Focused", detail: "Status, Power Flow, high-usage apps, the Maximum Capacity graph and battery values", widgets: ["status", "flow", "activity", "healthGraph", "specs"]),
        .init(id: "power", title: "Power User", detail: "Status, Power Flow, high-usage apps, Power Mode, Battery Level graph, battery values and Power Consumption graph", widgets: ["status", "flow", "activity", "powerMode", "levelGraph", "specs", "powerGraph"])
    ]
    static func find(_ id: String) -> Self { all.first { $0.id == id } ?? all[0] }
}

// MARK: - Quick Setup Survey

struct SetupPlan: Equatable {
    var usage: String
    var target: Int
    var sailing: Int
    var heatProtection = true
    var popoverPreset: String
    static let usages: [(id: String, title: String, detail: String)] = [
        ("home", "Mostly Home", "Plugged in at a desk most of the day"),
        ("mixed", "A Bit of Both", "Some days at a desk, some days out"),
        ("go", "On the Go", "Often unplugged for long stretches")
    ]
    static func recommend(usage: String, popoverPreset: String) -> SetupPlan {
        switch usage {
        case "home": return .init(usage: usage, target: 60, sailing: 5, popoverPreset: popoverPreset)
        case "go": return .init(usage: usage, target: 90, sailing: 3, popoverPreset: popoverPreset)
        default: return .init(usage: usage, target: 75, sailing: 5, popoverPreset: popoverPreset)
        }
    }
    var summary: [String] {
        var lines = ["Charge limit: \(target)%", "Sailing range: \(target - sailing)–\(target)%"]
        if heatProtection { lines.append("Heat protection: pause charging at 35 °C") }
        lines.append("Popover style: " + PopoverPreset.find(popoverPreset).title)
        if usage == "go" { lines.append("Tip: use Top Up the night before a long trip") }
        return lines
    }
}

extension BatteryModel {
    /// Applies the survey result. Returns one line per step so the summary shows what happened.
    func applySetup(_ plan: SetupPlan) async -> [String] {
        customize { $0.popoverPreset = plan.popoverPreset; $0.popoverWidgets = PopoverPreset.find(plan.popoverPreset).widgets; if plan.target < 80 { $0.allowBelow80 = true }; $0.onboardingCompleted = true }
        guard gardenReady else {
            customize { $0.target = plan.target }
            return ["Saved \(plan.target)% as your limit. It's applied when the helper is installed; set sailing and heat protection in Charge Control afterwards."]
        }
        var results: [String] = []
        do { try await perform(.init(action: .setLimit, target: plan.target)); results.append("Charge limit set to \(plan.target)%") }
        catch { results.append("Charge limit not changed: " + error.localizedDescription) }
        // The delta the helper accepts is capped by the target's own room (target-20); report
        // the range it actually created, not the width — "Sailing range set to 5%" read like
        // a limit of 5%.
        let appliedSailing = min(plan.sailing, max(0, plan.target - 20))
        do { _ = try await backend.cli(["lower-limit-delta", String(appliedSailing)]); results.append(appliedSailing > 0 ? "Sailing range set to \(plan.target - appliedSailing)–\(plan.target)%" : "Sailing off") }
        catch { results.append("Sailing range not changed: " + error.localizedDescription) }
        if plan.heatProtection {
            if directControl {
                do { _ = try await backend.request("/garden", payload: ["heatEnabled": true, "maxTemperature": 35.0]); results.append("Heat protection on at 35 °C") }
                catch { results.append("Heat protection not changed: " + error.localizedDescription) }
            } else { results.append("Heat protection needs direct charge control, which this Mac's firmware doesn't offer") }
        }
        await refresh()
        log("Quick Setup", results.joined(separator: " · "), success: !results.contains { $0.contains("not changed") })
        return results
    }
}

// MARK: - Views

enum LimitEnforcement: Equatable { case enforced, connecting, notEnforced }

/// What every surface says when the helper cannot apply the limit, so the dashboard, the
/// popover and the menu bar use the same words and the same one next step.
enum LimitEnforcementCopy {
    static func title(limit: Int) -> String { "Your \(limit)% limit isn't being applied" }
    static let detail = "The charging helper isn't installed or isn't responding, so macOS charges the battery as usual. Installing it needs your administrator password."
    static let action = "Install Helper…"
    static let menuDescription = "limit not enforced, charging helper not connected"
    static func menuToolTip(limit: Int) -> String { "\(title(limit: limit)): the charging helper isn't connected. Open ChargeGarden and choose \(action)" }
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
            .alert("Install or Update Charging Helper?", isPresented: $confirming) {
                Button("Cancel", role: .cancel) {}
                Button("Install / Update") { Task { await model.install() } }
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
                    if notice.kind == .overLimit { Button { model.dismissNotice(notice) } label: { Image(systemName: "xmark") }.buttonStyle(.borderless).help("Dismiss") }
                }
                Text(notice.text).font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                HStack {
                    if notice.kind == .macOSLimit { Button("Open Battery Settings") { model.openBatterySettings() } }
                    if notice.kind == .overLimit && model.care?.automaticDischarge != true && model.capabilities.adapterControl && model.battery.physicalAdapter {
                        Button("Discharge to \(model.currentLimit)%") { Task { model.launchNotice = nil; await model.run(.init(action: .discharge, target: model.currentLimit)) } }.disabled(!model.gardenReady || model.busy)
                    }
                }
            }
            .padding(14).frame(maxWidth: .infinity, alignment: .leading)
            .background(Color.orange.opacity(0.1), in: RoundedRectangle(cornerRadius: 14))
            .transition(reduce ? AnyTransition.opacity : Motion.Transition.banner)
            .animation(reduce ? nil : Motion.banner, value: model.notices.map(\.id))
        }
    }
}
struct MacOSPolicyStatus: View {
    @ObservedObject var model: BatteryModel
    @Environment(\.colorScheme) private var colorScheme
    var body: some View {
        let dark = colorScheme == .dark
        // The success line sits on the tinted Charge Control card. The bright accent itself is
        // only a graphic colour in light mode, so deepen it until it reaches text contrast.
        let ok = Contrast.ink(Hue.charge, on: Contrast.cardBackground(hue: Hue.charge, dark: dark), dark: dark).color
        if let policy = model.macOSPolicy {
            Label("macOS is limiting charging to \(policy.limit)% (\(policy.source)).", systemImage: "exclamationmark.triangle").font(.caption).foregroundStyle(model.macOSLimitConflict == nil ? Color.secondary : Color.orange)
            if model.macOSLimitConflict == nil { Text("That doesn't affect your current \(model.currentLimit)% limit. ChargeGarden's helper can override this cap, so Top Up or Calibration may charge past \(policy.limit)% — set macOS's Charge Limit to 100% for predictable behaviour.").font(.caption).foregroundStyle(.secondary) }
        } else {
            Label("macOS isn't limiting charging right now.", systemImage: "checkmark.circle").font(.caption).foregroundStyle(ok)
        }
        Text("macOS records Optimized Battery Charging only while it is holding the battery, so make sure it's off in System Settings → Battery.").font(.caption).foregroundStyle(.secondary)
        Button("Open Battery Settings") { model.openBatterySettings() }
    }
}

struct OnboardingView: View {
    @ObservedObject var model: BatteryModel
    @Environment(\.dismiss) private var dismiss
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.colorScheme) private var colorScheme
    @State private var step: Int
    @State private var usage = "mixed"
    @State private var preset = "minimalist"
    @State private var results: [String] = []
    @State private var applying = false
    /// Step count is static so snapshot renderers can capture every step, not just the first.
    static let stepCount = 6
    private var last: Int { Self.stepCount - 1 }

    init(model: BatteryModel, initialStep: Int = 0) {
        self.model = model
        _step = State(initialValue: initialStep)
    }
    var plan: SetupPlan { .recommend(usage: usage, popoverPreset: preset) }
    var body: some View {
        VStack(spacing: 0) {
            progress
            // Balance short steps in the body instead of leaving a hole above the pinned footer;
            // taller steps simply overflow into the scroll view.
            GeometryReader { geo in
                ScrollViewReader { proxy in
                    ScrollView {
                        VStack(alignment: .leading, spacing: 0) {
                            Color.clear.frame(height: 0).id("top")
                            stepContent
                                .frame(maxWidth: .infinity, alignment: .leading)
                                .padding(.top, DS.Space.l)
                                .padding(.bottom, DS.Space.s)
                        }
                        .frame(minHeight: geo.size.height, alignment: .center)
                    }
                    .scrollIndicators(.automatic)
                    .onChange(of: step) { _, _ in proxy.scrollTo("top", anchor: .top) }
                }
            }
            footer
        }
        .padding(.horizontal, DS.Space.xl)
        .padding(.top, DS.Space.l)
        .padding(.bottom, DS.Space.l)
        .frame(width: 560, height: 470)
        .background(alignment: .top) {
            // A quiet wash of the brand colour behind the header; the sheet itself stays neutral.
            LinearGradient(colors: [model.accentColor.opacity(colorScheme == .dark ? 0.16 : 0.09), .clear],
                           startPoint: .top, endPoint: .bottom)
                .frame(height: 220)
                .allowsHitTesting(false)
                .accessibilityHidden(true)
        }
    }

    /// Segmented stepper: completed steps are a softer tint, the current step is solid.
    private var progress: some View {
        let dark = colorScheme == .dark
        let track = Color.primary.opacity(dark ? 0.16 : 0.10)
        let fill = Contrast.readable(Contrast.RGB(model.accentColor), on: Contrast.window(dark: dark), minimum: Contrast.graphic, dark: dark).color
        return HStack(spacing: 6) {
            ForEach(0...last, id: \.self) { index in
                Capsule()
                    .fill(index > step ? track : fill.opacity(index == step ? 1 : 0.55))
                    .frame(height: 5)
            }
        }
        .animation(reduceMotion ? nil : Motion.gentle, value: step)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Setup progress")
        .accessibilityValue("Step \(step + 1) of \(last + 1)")
    }

    @ViewBuilder private var stepContent: some View {
        Group {
            switch step {
            case 0: welcome
            case 1: installStep
            case 2: macSettingsStep
            case 3: usageStep
            case 4: popoverStep
            default: summaryStep
            }
        }
        .id(step)
        .transition(Motion.Transition.page)
    }

    private var welcome: some View {
        VStack(alignment: .leading, spacing: DS.Space.m) {
            OnboardingStepHeader(symbol: "leaf.fill", title: "Welcome to ChargeGarden", color: model.accentColor)
            Text("ChargeGarden keeps your battery at a healthy charge level instead of always at 100%. This short setup installs the helper, checks macOS's own charging settings and picks settings that suit how you use your Mac.")
                .font(.callout)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
            VStack(alignment: .leading, spacing: DS.Space.m) {
                AnimatedBatteryBar(
                    percent: model.battery.available ? model.battery.percent : 80,
                    limit: 80,
                    sailingLower: 75,
                    mode: .holding,
                    color: model.accentColor,
                    animate: !reduceMotion,
                    height: 24,
                    compact: false
                )
                VStack(alignment: .leading, spacing: 10) {
                    capability("battery.75percent", Hue.charge, "Hold a custom charge limit with Sailing & Heat Protection")
                    capability("calendar.badge.clock", Hue.automation, "Automate limits, calibration, and Low Power Mode via Schedules & Shortcuts")
                    capability("bolt.horizontal", Hue.power, "Keep sleep, MagSafe LED, and live power telemetry under your control")
                }
            }
            .padding(DS.Space.l)
            .frame(maxWidth: .infinity, alignment: .leading)
            .cardSurface(hue: model.accentColor)
        }
    }

    private func capability(_ symbol: String, _ color: Color, _ text: String) -> some View {
        HStack(alignment: .center, spacing: DS.Space.s) {
            SymbolTile(symbol: symbol, size: 22, color: color)
            Text(text)
                .font(.callout)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
            Spacer(minLength: 0)
        }
        .accessibilityElement(children: .combine)
    }

    private var installStep: some View {
        VStack(alignment: .leading, spacing: DS.Space.m) {
            OnboardingStepHeader(symbol: "shippingbox.fill", title: "First things first: install the helper", color: model.accentColor)
            Text("To control charging, ChargeGarden needs a small helper that runs in the background. It talks to macOS and the battery hardware to manage the charge limit, Discharge, Heat Protection and the rest. It uses very little energy and keeps your limit while ChargeGarden is closed.")
                .font(.callout)
                .fixedSize(horizontal: false, vertical: true)
            VStack(alignment: .leading, spacing: DS.Space.s) {
                Text(BatteryModel.helperV4Explanation).fixedSize(horizontal: false, vertical: true)
                Text("You can remove the helper at any time from General → Setup → Remove charging helper…, or as the README describes.").fixedSize(horizontal: false, vertical: true)
            }
            .font(.caption)
            .foregroundStyle(.secondary)
            .padding(DS.Space.m)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(DS.insetFill(dark: colorScheme == .dark), in: RoundedRectangle(cornerRadius: DS.Radius.tile, style: .continuous))
            if model.gardenReady {
                installedChip
            } else {
                Button { Task { await model.install() } } label: {
                    Label(model.ready ? "Update Helper…" : "Install Helper…", systemImage: "arrow.down.circle.fill")
                }
                .buttonStyle(PillButtonStyle(color: model.accentColor, prominent: true))
                .disabled(model.busy || !model.battery.available)
            }
        }
    }

    private var installedChip: some View {
        let dark = colorScheme == .dark
        let background = Contrast.tinted(model.accentColor, alpha: Contrast.pillAlpha, context: nil, dark: dark)
        let ink = Contrast.ink(model.accentColor, on: background, dark: dark)
        return Label("Helper installed and connected", systemImage: "checkmark.circle.fill")
            .font(.callout.weight(.semibold))
            .foregroundStyle(ink.color)
            .padding(.horizontal, 10)
            .padding(.vertical, 6)
            .background(background.color, in: Capsule())
            .accessibilityElement(children: .combine)
    }

    private var macSettingsStep: some View {
        VStack(alignment: .leading, spacing: DS.Space.m) {
            OnboardingStepHeader(symbol: "apple.logo", title: "macOS charging settings", color: model.accentColor)
            Text("macOS has its own Charge Limit and Optimized Battery Charging. When one is active, the two controllers can conflict: macOS may hold charging back while ChargeGarden's helper can still override that hold. For predictable control, set macOS's Charge Limit to 100% and turn off Optimized Battery Charging.")
                .font(.callout)
                .fixedSize(horizontal: false, vertical: true)
            VStack(alignment: .leading, spacing: DS.Space.s) {
                MacOSPolicyStatus(model: model)
            }
            .padding(DS.Space.l)
            .frame(maxWidth: .infinity, alignment: .leading)
            .cardSurface()
        }
    }

    private var usageStep: some View {
        VStack(alignment: .leading, spacing: DS.Space.m) {
            OnboardingStepHeader(symbol: "slider.horizontal.3", title: "Quick Setup Survey", color: model.accentColor)
            Text("How often do you use your Mac on the go?")
                .font(.callout.weight(.medium))
                .fixedSize(horizontal: false, vertical: true)
            choices(SetupPlan.usages.map { ($0.id, $0.title, $0.detail) }, selection: $usage)
        }
    }

    private var popoverStep: some View {
        VStack(alignment: .leading, spacing: DS.Space.m) {
            OnboardingStepHeader(symbol: "rectangle.3.group", title: "Choose your preferred popover style", color: model.accentColor)
            Text("This is what opens when you click the menu bar icon. You can change it any time under Popover.")
                .font(.caption)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
            choices(PopoverPreset.all.map { ($0.id, $0.title, $0.detail) }, selection: $preset)
        }
    }

    private var summaryStep: some View {
        let lines = results.isEmpty ? plan.summary : results
        return VStack(alignment: .leading, spacing: DS.Space.m) {
            OnboardingStepHeader(symbol: results.isEmpty ? "checkmark.seal" : "checkmark.seal.fill",
                                 title: results.isEmpty ? "ChargeGarden will be set up with these settings:" : "ChargeGarden is now set up",
                                 color: model.accentColor)
            SettingsGroup {
                ForEach(Array(lines.enumerated()), id: \.offset) { index, line in
                    summaryRow(line, index: index, count: lines.count)
                }
            }
            if results.isEmpty {
                Text("You can change any of these later in Charge Control and Popover.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
    }

    private func summaryRow(_ line: String, index: Int, count: Int) -> some View {
        let dark = colorScheme == .dark
        let planned = results.isEmpty
        let failed = !planned && (line.localizedCaseInsensitiveContains("not changed") || line.localizedCaseInsensitiveContains("needs direct charge control"))
        let hue = failed ? Hue.heat : model.accentColor
        let ink = Contrast.readable(Contrast.RGB(hue), on: Contrast.card(dark: dark), minimum: Contrast.graphic, dark: dark).color
        return HStack(alignment: .top, spacing: DS.Space.s) {
            Image(systemName: failed ? "exclamationmark.triangle.fill" : planned ? "circle.fill" : "checkmark.circle.fill")
                .font(.system(size: planned ? 7 : 12, weight: .semibold))
                .foregroundStyle(ink)
                .frame(width: 16)
                .padding(.top, planned ? 5 : 2)
                .accessibilityHidden(true)
            Text(line)
                .font(.callout)
                .fixedSize(horizontal: false, vertical: true)
            Spacer(minLength: 0)
        }
        .padding(.horizontal, DS.Space.m)
        .padding(.vertical, 9)
        .overlay(alignment: .bottom) {
            if index < count - 1 {
                Rectangle().fill(DS.hairline(dark: dark)).frame(height: 1)
            }
        }
        .accessibilityElement(children: .combine)
    }

    private var footer: some View {
        VStack(spacing: 0) {
            Rectangle().fill(DS.hairline(dark: colorScheme == .dark)).frame(height: 1)
            HStack(spacing: DS.Space.s) {
                if results.isEmpty {
                    Button("Skip Setup") { finish() }
                        .buttonStyle(PillButtonStyle(color: Hue.settings))
                }
                Spacer(minLength: DS.Space.s)
                if step > 0 && results.isEmpty {
                    Button { Motion.run(reduceMotion) { step -= 1 } } label: {
                        Label("Back", systemImage: "chevron.left")
                    }
                    .buttonStyle(PillButtonStyle(color: model.accentColor))
                }
                if step < last {
                    Button { Motion.run(reduceMotion) { step += 1 } } label: {
                        Label(step == 0 ? "Get Started" : step == 2 ? "Start Survey" : "Continue", systemImage: "arrow.right")
                    }
                    .buttonStyle(PillButtonStyle(color: model.accentColor, prominent: true))
                    .keyboardShortcut(.defaultAction)
                } else if results.isEmpty {
                    Button { applying = true; Task { results = await model.applySetup(plan); applying = false } } label: {
                        Label("Apply Settings", systemImage: "checkmark.circle")
                    }
                    .buttonStyle(PillButtonStyle(color: model.accentColor, prominent: true))
                    .disabled(applying || model.busy)
                    .keyboardShortcut(.defaultAction)
                } else {
                    Button { finish() } label: {
                        Label("Done", systemImage: "checkmark")
                    }
                    .buttonStyle(PillButtonStyle(color: model.accentColor, prominent: true))
                    .keyboardShortcut(.defaultAction)
                }
                // Keep the footer from shifting when the apply task starts.
                ProgressView()
                    .controlSize(.small)
                    .frame(width: 16)
                    .opacity(applying ? 1 : 0)
                    .accessibilityHidden(!applying)
            }
            .padding(.top, DS.Space.m)
        }
    }

    private func choices(_ items: [(String, String, String)], selection: Binding<String>) -> some View {
        VStack(spacing: DS.Space.s) {
            ForEach(items, id: \.0) { item in
                OnboardingChoice(title: item.1,
                                 detail: item.2,
                                 isSelected: selection.wrappedValue == item.0,
                                 accent: model.accentColor) {
                    selection.wrappedValue = item.0
                }
            }
        }
    }

    func finish() { model.customize { $0.onboardingCompleted = true }; dismiss() }
}

/// The title block every onboarding step shares: a coloured symbol tile and one wrapping title.
private struct OnboardingStepHeader: View {
    var symbol: String
    var title: String
    var color: Color
    var body: some View {
        HStack(alignment: .center, spacing: DS.Space.m) {
            SymbolTile(symbol: symbol, size: 36, color: color)
            Text(title)
                .font(.title2.bold())
                .fixedSize(horizontal: false, vertical: true)
                .accessibilityAddTraits(.isHeader)
            Spacer(minLength: 0)
        }
    }
}

/// A radio-style survey option. The whole card is one button with one accessible name; the
/// detail line becomes its hint and the selected state is exposed as a trait, not just colour.
private struct OnboardingChoice: View {
    var title: String
    var detail: String
    var isSelected: Bool
    var accent: Color
    var action: () -> Void
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var hovered = false
    var body: some View {
        let dark = colorScheme == .dark
        let selectedFill = Contrast.tinted(accent, alpha: (dark: 0.16, light: 0.10), context: nil, dark: dark)
        let checkInk = Contrast.ink(accent, on: selectedFill, dark: dark).color
        let fill: Color = isSelected ? accent.opacity(dark ? 0.16 : 0.10)
            : hovered ? Color.primary.opacity(dark ? 0.06 : 0.035) : DS.insetFill(dark: dark)
        let border: Color = isSelected ? accent.opacity(dark ? 0.65 : 0.55) : DS.hairline(dark: dark)
        Button(action: action) {
            HStack(alignment: .center, spacing: DS.Space.m) {
                VStack(alignment: .leading, spacing: 2) {
                    Text(title).font(.subheadline.weight(.semibold))
                    Text(detail).font(.caption).foregroundStyle(.secondary)
                }
                .fixedSize(horizontal: false, vertical: true)
                Spacer(minLength: DS.Space.s)
                Image(systemName: isSelected ? "checkmark.circle.fill" : "circle")
                    .font(.system(size: 16, weight: .semibold))
                    .foregroundStyle(isSelected ? checkInk : Color.secondary.opacity(0.7))
                    .accessibilityHidden(true)
            }
            .padding(DS.Space.m)
            .frame(maxWidth: .infinity, alignment: .leading)
            .contentShape(Rectangle())
            .background(fill, in: RoundedRectangle(cornerRadius: DS.Radius.control, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: DS.Radius.control, style: .continuous)
                .strokeBorder(border, lineWidth: 1))
        }
        .buttonStyle(SpringButtonStyle())
        .accessibilityLabel(title)
        .accessibilityHint(detail)
        .accessibilityAddTraits(isSelected ? .isSelected : [])
        .onHover { hovered = $0 }
        .animation(reduceMotion ? nil : Motion.gentle, value: hovered)
        .animation(reduceMotion ? nil : Motion.gentle, value: isSelected)
    }
}
