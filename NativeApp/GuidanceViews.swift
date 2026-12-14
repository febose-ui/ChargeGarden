import SwiftUI
import AppKit

enum LimitEnforcement: Equatable { case enforced, connecting, notEnforced, unsupported }

/// What every surface says when the helper cannot apply the limit, so the dashboard, the
/// popover and the menu bar use the same words and the same one next step.
enum LimitEnforcementCopy {
    static func title(limit: Int) -> String { AppText.Guidance.limitNotAppliedTitle(limit: limit) }
    static var detail: String { AppText.Guidance.helperUnavailableDetail }
    static var compactSummary: String { AppText.Guidance.helperCompactSummary }
    static var worksTitle: String { AppText.Guidance.helperWorksTitle }
    static var worksDetail: String { AppText.Guidance.helperWorksDetail }
    static var pausedTitle: String { AppText.Guidance.helperPausedTitle }
    static var pausedDetail: String { AppText.Guidance.helperPausedDetail }
    static var action: String { AppText.Guidance.installHelper }
    static var menuDescription: String { AppText.Guidance.limitNotEnforcedChargingHelperNotConnected }
    static func menuToolTip(limit: Int) -> String { AppText.Guidance.missingHelperToolTip(limit: limit, action: action) }
    static var unsupportedTitle: String { AppText.Guidance.unsupportedTitle }
    static var unsupportedDetail: String { AppText.Guidance.unsupportedDetail }
    static var unsupportedCompactSummary: String { AppText.Guidance.unsupportedCompactSummary }
    static var unsupportedPausedDetail: String { AppText.Guidance.unsupportedPausedDetail }
    static var unsupportedMenuDescription: String { AppText.Guidance.unsupportedMenuDescription }
}

/// One calm fact row in the helper-unavailable card: what still works, or what is paused.
private struct HelperAvailabilityFact: View {
    var symbol: String
    var title: String
    var detail: String
    var color: Color
    var body: some View {
        HStack(alignment: .top, spacing: DS.Space.s) {
            Image(systemName: symbol)
                .dsFont(size: DS.Font.captionSize, weight: .semibold)
                .readableForeground(color)
                .frame(width: 16, alignment: .center)
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: DS.Space.xxs) {
                Text(title)
                    .dsFont(size: DS.Font.captionSize, weight: .semibold)
                Text(detail)
                    .dsFont(size: DS.Font.captionSize)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .accessibilityElement(children: .combine)
    }
}

/// A permanent hardware-absence card, distinct from a retryable telemetry failure. It has no
/// install/retry button because neither can add a battery; the useful action is simply to keep
/// using the desktop Mac normally on adapter power.
struct NoBatteryBanner: View {
    @ObservedObject var model: BatteryModel
    var compact = false
    var body: some View {
        if model.batteryHardwareMissing {
            VStack(alignment: .leading, spacing: compact ? DS.Space.s : DS.Space.m) {
                HStack(alignment: .top, spacing: DS.Space.s) {
                    SymbolTile(symbol: "battery.0", size: compact ? 20 : 24, color: Hue.settings)
                    VStack(alignment: .leading, spacing: DS.Space.xxs) {
                        Text(AppText.Guidance.noBatteryTitle)
                            .dsFont(size: compact ? DS.Font.compactCardTitleSize : DS.Font.cardTitleSize, weight: .semibold)
                            .fixedSize(horizontal: false, vertical: true)
                        Text(AppText.Guidance.noBatteryDetail)
                            .dsFont(size: compact ? DS.Font.caption2Size : DS.Font.captionSize)
                            .foregroundStyle(.secondary)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                }
                Text(AppText.Guidance.noBatteryAction)
                    .dsFont(size: compact ? DS.Font.caption2Size : DS.Font.captionSize)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(compact ? DS.Space.m : DS.Space.l)
            .cardSurface(hue: Hue.settings)
            .accessibilityElement(children: .contain)
        }
    }
}

/// The one banner shown while the limit is not enforced. It is deliberately informational rather
/// than a red/orange alarm: macOS is a safe fallback, the card says what still works and what is
/// paused, and there is exactly one next step. A missing helper offers the existing confirmed
/// install flow; affirmative unsupported firmware instead opens macOS's own battery settings.
struct HelperMissingBanner: View {
    @ObservedObject var model: BatteryModel
    var compact = false
    @State private var confirming = false
    var body: some View {
        if model.limitEnforcement == .notEnforced || model.limitEnforcement == .unsupported {
            content(unsupported: model.limitEnforcement == .unsupported)
        }
    }

    @ViewBuilder private func content(unsupported: Bool) -> some View {
        let worksTitle = LimitEnforcementCopy.worksTitle
        let worksDetail = LimitEnforcementCopy.worksDetail
        let pausedTitle = unsupported ? AppText.FeatureDirectory.unavailableOnThisMac : LimitEnforcementCopy.pausedTitle
        let pausedDetail = unsupported ? LimitEnforcementCopy.unsupportedPausedDetail : LimitEnforcementCopy.pausedDetail
        VStack(alignment: .leading, spacing: compact ? DS.Space.s : DS.Space.m) {
            HStack(alignment: .top, spacing: DS.Space.s) {
                SymbolTile(symbol: unsupported ? "bolt.slash" : "bolt.shield", size: compact ? 20 : 24, color: Hue.settings)
                VStack(alignment: .leading, spacing: 3) {
                    Text(unsupported ? LimitEnforcementCopy.unsupportedTitle : LimitEnforcementCopy.title(limit: model.currentLimit))
                        .dsFont(size: compact ? DS.Font.compactCardTitleSize : DS.Font.cardTitleSize, weight: .semibold)
                        .fixedSize(horizontal: false, vertical: true)
                    Text(unsupported ? LimitEnforcementCopy.unsupportedDetail : LimitEnforcementCopy.detail)
                        .dsFont(size: compact ? DS.Font.caption2Size : DS.Font.captionSize)
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
            if compact {
                Text(unsupported ? LimitEnforcementCopy.unsupportedCompactSummary : LimitEnforcementCopy.compactSummary)
                    .dsFont(size: DS.Font.caption2Size)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            } else {
                ViewThatFits(in: .horizontal) {
                    HStack(alignment: .top, spacing: DS.Space.l) {
                        HelperAvailabilityFact(symbol: "checkmark.circle", title: worksTitle, detail: worksDetail, color: Hue.charge)
                        HelperAvailabilityFact(symbol: "pause.circle", title: pausedTitle, detail: pausedDetail, color: Hue.settings)
                    }
                    VStack(alignment: .leading, spacing: DS.Space.s) {
                        HelperAvailabilityFact(symbol: "checkmark.circle", title: worksTitle, detail: worksDetail, color: Hue.charge)
                        HelperAvailabilityFact(symbol: "pause.circle", title: pausedTitle, detail: pausedDetail, color: Hue.settings)
                    }
                }
            }
            HStack {
                if unsupported {
                    Button { model.openBatterySettings() } label: { Label(AppText.Common.openBatterySettings, systemImage: "gearshape") }
                        .buttonStyle(PillButtonStyle(color: model.accentColor, prominent: true))
                        .controlSize(compact ? .small : .regular)
                } else {
                    Button { confirming = true } label: { Label(LimitEnforcementCopy.action, systemImage: "arrow.down.circle") }
                        .buttonStyle(PillButtonStyle(color: model.accentColor, prominent: true))
                        .controlSize(compact ? .small : .regular)
                        .disabled(model.busy || !model.battery.available)
                }
                Spacer(minLength: 0)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(compact ? DS.Space.m : DS.Space.l)
        .cardSurface(hue: Hue.settings)
        .accessibilityElement(children: .contain)
        .alert(AppText.Guidance.installOrUpdateChargingHelper, isPresented: $confirming) {
            Button(AppText.Common.cancel, role: .cancel) {}
            Button(AppText.Common.installUpdate) { Task { await model.install() } }
        } message: { Text(BatteryModel.helperV4Explanation) }
    }
}

struct NoticeBanners: View {
    @ObservedObject var model: BatteryModel
    @Environment(\.accessibilityReduceMotionEffective) private var reduce
    var body: some View {
        ForEach(model.notices) { notice in
            VStack(alignment: .leading, spacing: DS.Space.s) {
                // banners slide in when a conflict appears and fade when it clears
                HStack(alignment: .top) {
                    Label(notice.title, systemImage: notice.kind == .reconnectCable ? "cable.connector" : notice.kind == .macOSLimit ? "apple.logo" : "exclamationmark.triangle.fill").dsFont(style: .headline).readableForeground(.orange)
                    Spacer()
                    if notice.kind == .overLimit { Button { model.dismissNotice(notice) } label: { Image(systemName: "xmark") }.buttonStyle(.borderless).help(AppText.Guidance.dismiss).accessibilityLabel(AppText.Guidance.dismissNotification) }
                }
                Text(notice.text).dsFont(style: .caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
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
    var body: some View {
        if let policy = model.macOSPolicy {
            Label(AppText.Guidance.macOSLimitingInline(limit: policy.limit, source: policy.source), systemImage: "exclamationmark.triangle").dsFont(style: .caption).readableForeground(model.macOSLimitConflict == nil ? nil : .orange)
            if model.macOSLimitConflict == nil { Text(AppText.Guidance.macOSOverrideExplanation(currentLimit: model.currentLimit, policyLimit: policy.limit)).dsFont(style: .caption).foregroundStyle(.secondary) }
        } else {
            // Small coloured status text on a card: the raw accent is a light fill colour that
            // falls well below readable contrast on light cards, so this goes through the same
            // contrast-checked ink path as every tinted pill.
            Label(AppText.Guidance.macOSIsnTLimitingChargingRightNow, systemImage: "checkmark.circle").dsFont(style: .caption)
                .readableForeground(model.accentColor)
        }
        Text(AppText.Guidance.macOSRecordsOptimizedBatteryChargingOnlyWhile).dsFont(style: .caption).foregroundStyle(.secondary)
        Button(AppText.Common.openBatterySettings) { model.openBatterySettings() }
    }
}

struct OnboardingView: View {
    @ObservedObject var model: BatteryModel
    @Environment(\.dismiss) private var dismiss
    @Environment(\.accessibilityReduceMotionEffective) private var reduceMotion
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    /// Render/check seam: production leaves this zero and walks the flow interactively;
    /// offscreen evidence injects a step so every page can be reviewed without a pointer.
    var initialStep = 0
    @State private var step: Int
    init(model: BatteryModel, initialStep: Int = 0) {
        _model = ObservedObject(wrappedValue: model)
        self.initialStep = initialStep
        _step = State(initialValue: initialStep)
    }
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
                .accessibilityElement(children: .ignore)
                .accessibilityLabel(AppText.Guidance.setupProgress)
                .accessibilityValue(AppText.Guidance.setupStep(step: step + 1, count: last + 1))
            ScrollView {
                Group {
                    switch step {
                case 0:
                    Label(AppText.Guidance.welcomeToChargegarden, systemImage: "leaf.fill").dsFont(style: .largeTitle, weight: .bold).readableForeground(model.accentColor)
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
                            Text(AppText.Guidance.holdACustomChargeLimitWithSailing).dsFont(style: .caption).foregroundStyle(.secondary)
                                .fixedSize(horizontal: false, vertical: true)
                        }
                        HStack(spacing: DS.Space.s) {
                            SymbolTile(symbol: "calendar.badge.clock", size: 20, color: Hue.automation)
                            Text(AppText.Guidance.automateLimitsCalibrationAndLowPowerMode).dsFont(style: .caption).foregroundStyle(.secondary)
                                .fixedSize(horizontal: false, vertical: true)
                        }
                        HStack(spacing: DS.Space.s) {
                            SymbolTile(symbol: "bolt.horizontal", size: 20, color: Hue.power)
                            Text(AppText.Guidance.keepSleepMagsafeLedAndLivePower).dsFont(style: .caption).foregroundStyle(.secondary)
                                .fixedSize(horizontal: false, vertical: true)
                        }
                    }
                    .padding(DS.Inset.callout)
                    .background(Color.accentColor.opacity(0.06), in: RoundedRectangle(cornerRadius: DS.Radius.card, style: .continuous))
                    .overlay(RoundedRectangle(cornerRadius: DS.Radius.card, style: .continuous).stroke(Color.primary.opacity(0.08), lineWidth: 1))
                case 1:
                    Text(AppText.Guidance.firstThingsFirstInstallTheHelper).dsFont(style: .title2, weight: .bold)
                    Text(AppText.Guidance.toControlChargingChargegardenNeedsASmall)
                    Text(BatteryModel.helperV4Explanation).dsFont(style: .caption).foregroundStyle(.secondary)
                    Text(AppText.Guidance.youCanRemoveTheHelperAtAny).dsFont(style: .caption).foregroundStyle(.secondary)
                    if model.gardenReady { Label(AppText.Guidance.helperInstalledAndConnected, systemImage: "checkmark.circle.fill").readableForeground(model.accentColor) }
                    else { Button(model.ready ? AppText.Guidance.updateHelper : AppText.Guidance.installHelper) { Task { await model.install() } }.disabled(model.busy || !model.battery.available).buttonStyle(.borderedProminent) }
                case 2:
                    Text(AppText.Guidance.macOSChargingSettings).dsFont(style: .title2, weight: .bold)
                    Text(AppText.Guidance.macOSHasItsOwnChargeLimitAnd)
                    MacOSPolicyStatus(model: model)
                case 3:
                    Text(AppText.Guidance.quickSetupSurvey).dsFont(style: .title2, weight: .bold)
                    Text(AppText.Guidance.howOftenDoYouUseYourMac)
                    choices(SetupPlan.usages.map { ($0.id, $0.title, $0.detail) }, selection: $usage)
                case 4:
                    Text(AppText.Guidance.chooseYourPreferredPopoverStyle).dsFont(style: .title2, weight: .bold)
                    Text(AppText.Guidance.thisIsWhatOpensWhenYouClick).dsFont(style: .caption).foregroundStyle(.secondary)
                    choices(PopoverPreset.all.map { ($0.id, $0.title, $0.detail) }, selection: $preset)
                default:
                    Text(results.isEmpty ? AppText.Guidance.chargegardenWillBeSetUpWithThese : AppText.Guidance.chargegardenIsNowSetUp).dsFont(style: .title2, weight: .bold)
                    ForEach(results.isEmpty ? plan.summary : results, id: \.self) { Label($0, systemImage: results.isEmpty ? "circle.fill" : "checkmark").dsFont(style: .callout) }
                    if results.isEmpty { Text(AppText.Guidance.youCanChangeAnyOfTheseLater).dsFont(style: .caption).foregroundStyle(.secondary) }
                }
                }.frame(maxWidth: .infinity, alignment: .leading)
                    .transition(Motion.Transition.page)
            }
            .id(step)
            HStack {
                if results.isEmpty { footerButton(AppText.Guidance.skipSetup) { finish() } }
                Spacer()
                if step > 0 && results.isEmpty { footerButton(AppText.Common.back) { Motion.run(reduceMotion) { step -= 1 } } }
                if step < last {
                    footerButton(step == 0 ? AppText.Guidance.getStarted : step == 2 ? AppText.Guidance.startSurvey : AppText.Guidance.continueSetup, prominent: true) { Motion.run(reduceMotion) { step += 1 } }
                        .keyboardShortcut(.defaultAction)
                } else if results.isEmpty {
                    footerButton(AppText.Guidance.applySettings, prominent: true) { applying = true; Task { results = await model.applySetup(plan); applying = false } }
                        .disabled(applying || model.busy)
                } else {
                    footerButton(AppText.Common.done, prominent: true) { finish() }
                        .keyboardShortcut(.defaultAction)
                }
                if applying { ProgressView().controlSize(.small) }
            }
        }.padding(DS.Layout.onboardingPadding).frame(width: 560, height: dynamicTypeSize.isAccessibilitySize ? 640 : 470)
    }
    /// Footer buttons use explicit scaled labels: native bordered-button titles ignore the
    /// inherited font, and at accessibility sizes the onboarding actions must scale too.
    @ViewBuilder private func footerButton(_ title: String, prominent: Bool = false, action: @escaping () -> Void) -> some View {
        if prominent {
            Button(action: action) { Text(title).dsFont(size: DS.Font.pageSubtitleSize) }.buttonStyle(.borderedProminent)
        } else {
            Button(action: action) { Text(title).dsFont(size: DS.Font.pageSubtitleSize) }.buttonStyle(.bordered)
        }
    }
    func choices(_ items: [(String, String, String)], selection: Binding<String>) -> some View {
        VStack(spacing: DS.Space.s) {
            ForEach(items, id: \.0) { item in
                Button { selection.wrappedValue = item.0 } label: {
                    HStack {
                        VStack(alignment: .leading, spacing: DS.Space.xxs) { Text(item.1).dsFont(style: .headline); Text(item.2).dsFont(style: .caption).foregroundStyle(.secondary) }
                        Spacer()
                        Image(systemName: selection.wrappedValue == item.0 ? "checkmark.circle.fill" : "circle").readableForeground(model.accentColor).accessibilityHidden(true)
                    }.padding(DS.Space.m).contentShape(Rectangle())
                    .background(selection.wrappedValue == item.0 ? model.accentColor.opacity(0.12) : Color.primary.opacity(0.04), in: RoundedRectangle(cornerRadius: DS.Radius.picker))
                    .animation(reduceMotion ? nil : Motion.gentle, value: selection.wrappedValue)
                }
                .buttonStyle(SpringButtonStyle())
                .accessibilityAddTraits(selection.wrappedValue == item.0 ? .isSelected : [])
            }
        }
    }
    func finish() { model.customize { $0.onboardingCompleted = true }; dismiss() }
}
