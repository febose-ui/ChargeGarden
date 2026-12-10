import SwiftUI
import Charts
import AppKit

/// Width of the numeric target field. Three-digit targets need more room than the ordinary
/// two-digit 80–99 values, especially once Dynamic Type scales the monospaced digits.
enum ChargeTargetFieldLayout {
    static func width(text: String, typeScale: CGFloat) -> CGFloat {
        let digits = text.filter(\.isNumber).count
        let base: CGFloat = digits >= 3 ? 34 : 26
        return base * typeScale
    }
}

/// Why a charge action cannot run. Pure so the tooltip, VoiceOver hint and tests share the same
/// order: a missing helper or a calibration outranks a transient busy flag, and a capability
/// reason (firmware control, no adapter, target not below the level) outranks "wait".
enum ChargeActionAvailability {
    enum Blocker: Equatable {
        case none, helper, calibration, calibrationStopped, firmware, noAdapter, target, busy
    }
    static func topUpBlocker(ready: Bool, gardenReady: Bool, busy: Bool, calibrating: Bool, calibrationStopped: Bool, physicalAdapter: Bool) -> Blocker {
        if !ready || !gardenReady { return .helper }
        if calibrationStopped { return .calibrationStopped }
        if calibrating { return .calibration }
        if !physicalAdapter { return .noAdapter }
        if busy { return .busy }
        return .none
    }
    static func dischargeBlocker(ready: Bool, gardenReady: Bool, busy: Bool, calibrating: Bool, calibrationStopped: Bool,
                                 adapterControl: Bool, physicalAdapter: Bool, targetBelowLevel: Bool) -> Blocker {
        if !ready || !gardenReady { return .helper }
        if calibrationStopped { return .calibrationStopped }
        if calibrating { return .calibration }
        if !adapterControl { return .firmware }
        if !physicalAdapter { return .noAdapter }
        if !targetBelowLevel { return .target }
        if busy { return .busy }
        return .none
    }
    static func stopBlocker(ready: Bool, gardenReady: Bool, busy: Bool, calibrating: Bool, calibrationStopped: Bool, directControl: Bool) -> Blocker {
        if !ready || !gardenReady { return .helper }
        if calibrationStopped { return .calibrationStopped }
        if calibrating { return .calibration }
        if !directControl { return .firmware }
        if busy { return .busy }
        return .none
    }
    enum Action { case topUp, discharge, stop }
    static func message(_ blocker: Blocker, for action: Action) -> String? {
        switch blocker {
        case .none: return nil
        case .helper: return AppText.ActionCopy.installOrUpdateHelperFirst
        case .calibration: return AppText.EnhancementsPresets.unavailableDuringCalibration
        case .calibrationStopped: return AppText.EnhancementsPresets.unavailableCalibrationStopped
        case .firmware: return action == .stop ? AppText.WidgetCharge.directControlUnavailable : AppText.ActionCopy.firmwareNoAdapterControl
        case .noAdapter: return action == .topUp ? AppText.ActionCopy.topUpNeedsAdapter : AppText.ActionCopy.dischargeNeedsAdapter
        case .target: return AppText.WidgetCharge.targetMustBeBelowLevel
        case .busy: return AppText.ActionCopy.anotherChargingOperation
        }
    }
}

struct ChargeWidget: View {
    @ObservedObject var model: BatteryModel
    var compact = false
    /// The Dashboard's lead card: status, headline numbers and the charge controls in one place.
    var hero = false
    @State private var enteredLimit: String?
    @State private var commandError: String?
    @State private var confirmingDischarge = false
    @State private var dischargeTarget = 0
    @FocusState private var targetFocused: Bool
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize

    var levelReadout: ChargeLevelReadout { model.chargeLevelReadout }
    var body: some View {
        Group {
            if compact {
                compactControls
            } else if hero {
                heroControls
            } else {
                fullControls
            }
        }
        .onChange(of: model.chargeLimitTarget) { _, target in
            if parsedTarget == target { enteredLimit = nil }
        }
        .alert(AppText.WidgetCharge.dischargeConfirmation(target: dischargeTarget), isPresented: $confirmingDischarge) {
            Button(AppText.Common.cancel, role: .cancel) {}
            Button(AppText.WidgetCharge.discharge) { runChargeAction(.discharge, target: dischargeTarget) }
        } message: { Text(AppText.WidgetCharge.theHelperRestoresAdapterPowerWhenThe) }
    }

    private var targetText: String { enteredLimit ?? String(model.chargeLimitTarget) }
    private var parsedTarget: Int? { ChargePolicy.typedTarget(targetText, in: model.chargeLimitRange) }
    private var canApply: Bool {
        guard model.canSetChargeLimit, let parsedTarget else { return false }
        return parsedTarget != model.chargeLimitTarget
    }
    private var sailingLower: Double? { model.activeSailingBand?.lowerBound }
    private var mode: BatteryVisualMode {
        BatteryVisualMode.resolve(state: model.liveState, topUp: model.care?.topUp == true, calibrating: model.calibrationActive)
    }

    private var compactControls: some View {
        VStack(alignment: .leading, spacing: PopoverLayout.rowSpacing) {
            batteryBar
            Group {
                if PopoverLayout.stacksControls(for: dynamicTypeSize) {
                    VStack(alignment: .leading, spacing: PopoverLayout.rowSpacing) {
                        limitSlider
                        targetControls
                    }
                } else {
                    HStack(spacing: DS.Space.s) {
                        limitSlider
                        targetControls
                    }
                }
            }
            .frame(minHeight: PopoverLayout.controlRowHeight)
            actions
            modeNotes
        }
        .controlSize(.small)
        .padding(DS.Space.m)
        .cardSurface(hue: model.stateHue)
    }

    private var fullControls: some View {
        CareCard(title: AppText.WidgetCharge.chargeLimit, symbol: "battery.75percent") {
            ViewThatFits(in: .horizontal) {
                HStack(spacing: 18) {
                    chargeSummary.frame(minWidth: 185, idealWidth: 205, alignment: .leading)
                    Divider().frame(height: 78)
                    fullTargetControls.frame(minWidth: 330)
                }
                VStack(alignment: .leading, spacing: DS.Space.m) {
                    chargeSummary
                    fullTargetControls
                }
            }
            modeNotes
        }
    }

    private var heroControls: some View {
        let status = model.statusReadout
        return VStack(alignment: .leading, spacing: DS.Space.l) {
            HStack(alignment: .center, spacing: DS.Space.xl) {
                ChargeRing(model: model, size: 116, tint: model.stateHue)
                    .background {
                        Circle()
                            .fill(RadialGradient(colors: [model.stateHue.opacity(0.30), model.stateHue.opacity(0)], center: .center, startRadius: 30, endRadius: 92))
                            .frame(width: 184, height: 184)
                            .allowsHitTesting(false)
                            .accessibilityHidden(true)
                    }
                VStack(alignment: .leading, spacing: 6) {
                    ActiveModesStrip(model: model)
                    Text(status.title)
                        .font(DS.Font.heroStatus)
                        .fixedSize(horizontal: false, vertical: true)
                    Text(status.explanation)
                        .dsFont(style: .callout)
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
                Spacer(minLength: 0)
            }
            .accessibilityElement(children: .contain)
            DashboardStats(model: model)
            Divider().opacity(0.7)
            ViewThatFits(in: .horizontal) {
                HStack(alignment: .top, spacing: DS.Space.xl) {
                    VStack(alignment: .leading, spacing: 10) {
                        HeroSectionLabel(title: AppText.WidgetCharge.chargeLimitLabel)
                        HStack(spacing: 10) { limitSlider; targetControls }
                    }
                    .frame(minWidth: 300)
                    VStack(alignment: .leading, spacing: 10) {
                        HeroSectionLabel(title: AppText.WidgetCharge.presets)
                        ChargePresetBar(model: model, apply: applyLimit)
                    }
                    .frame(minWidth: 260)
                }
                VStack(alignment: .leading, spacing: 10) {
                    HeroSectionLabel(title: AppText.WidgetCharge.chargeLimitLabel)
                    HStack(spacing: 10) { limitSlider; targetControls }
                    ChargePresetBar(model: model, apply: applyLimit)
                }
            }
            actions
            modeNotes
        }
        .environment(\.cardHue, model.stateHue)
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(DS.Space.xl)
        .background { HeroBackdrop(hue: model.stateHue) }
        .cardSurface(hue: model.stateHue)
        .animation(reduceMotion ? nil : Motion.gentle, value: model.liveState)
    }

    private var chargeSummary: some View {
        HStack(spacing: DS.Space.m) {
            ChargeRing(model: model)
            VStack(alignment: .leading, spacing: DS.Space.xs) {
                Text(model.statusTitle)
                    .dsFont(style: .subheadline, weight: .semibold)
                    .fixedSize(horizontal: false, vertical: true)
                if let sailingLower {
                    Text(AppText.WidgetCharge.sailingRange(lower: Int(sailingLower), upper: model.currentLimit))
                        .dsFont(style: .caption).foregroundStyle(.secondary)
                }
            }
        }
    }

    private var fullTargetControls: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 10) {
                limitSlider
                targetControls
            }
            ChargePresetBar(model: model, apply: applyLimit)
            actions
        }
    }

    private var batteryBar: some View {
        AnimatedBatteryBar(
            percent: model.battery.percent,
            limit: Double(model.currentLimit),
            sailingLower: sailingLower,
            mode: mode,
            color: model.accentColor,
            animate: model.uiVisible,
            height: PopoverLayout.meterRowHeight,
            compact: true,
            available: levelReadout.available,
            powerSourceKnown: !model.powerSourceReadout.isNeutral
        )
    }

    private var limitSlider: some View {
        let lower = Double(model.chargeLimitRange.lowerBound)
        let upper = Double(model.chargeLimitRange.upperBound)
        let value = Binding(
            get: { min(upper, max(lower, Double(parsedTarget ?? model.chargeLimitTarget))) },
            set: { value in
                enteredLimit = String(Int(value.rounded()))
                commandError = nil
            }
        )
        return Slider(value: value, in: lower...upper, onEditingChanged: { editing in
            if !editing { applyTypedLimit() }
        })
        .disabled(!model.canSetChargeLimit)
        .accessibilityLabel(AppText.WidgetCharge.chargeLimitSlider)
        .accessibilityValue(AppText.WidgetCharge.percentAccessibility(Int(value.wrappedValue)))
        .settingsSearchAnchor("charge-limit")
    }

    private var targetControls: some View {
        HStack(spacing: 6) {
            HStack(spacing: DS.Space.xxs) {
                TextField(AppText.WidgetCharge.target, text: Binding(
                    get: { targetText },
                    set: {
                        enteredLimit = $0
                        commandError = nil
                    }
                ))
                .textFieldStyle(.plain)
                .monospacedDigit()
                .multilineTextAlignment(.trailing)
                .dsFont(size: DS.Font.pageSubtitleSize)
                .frame(width: ChargeTargetFieldLayout.width(text: targetText, typeScale: DS.Font.typeScale(dynamicTypeSize)))
                .accessibilityLabel(AppText.WidgetCharge.chargeLimitPercentage)
                .focused($targetFocused)
                .onSubmit(applyTypedLimit)
                Text("%")
                    .dsFont(size: DS.Font.pageSubtitleSize)
                    .foregroundStyle(.secondary)
                    .accessibilityHidden(true)
            }
            .padding(.horizontal, DS.Inset.miniChipHorizontal)
            .padding(.vertical, DS.Inset.rowVerticalTight)
            .background(Color.primary.opacity(0.055), in: RoundedRectangle(cornerRadius: DS.Radius.chip))
            .overlay {
                RoundedRectangle(cornerRadius: DS.Radius.chip)
                    .strokeBorder(targetFieldBorder)
                    .allowsHitTesting(false)
            }
            .disabled(!model.canSetChargeLimit)
            Button(AppText.Common.apply, action: applyTypedLimit)
                .buttonStyle(PillButtonStyle(color: Hue.settings))
                .disabled(!canApply)
                .accessibilityLabel(AppText.WidgetCharge.applyChargeLimit)
        }
        .fixedSize()
    }

    private var targetFieldBorder: Color {
        if enteredLimit != nil && parsedTarget == nil { return .orange }
        return targetFocused ? model.accentColor : Color.primary.opacity(0.14)
    }

    private func applyTypedLimit() {
        guard canApply, let parsedTarget else { return }
        applyLimit(parsedTarget)
    }

    private func applyLimit(_ target: Int) {
        guard model.canSetChargeLimit, model.chargeLimitRange.contains(target) else { return }
        commandError = nil
        guard target != model.chargeLimitTarget else { enteredLimit = nil; return }
        enteredLimit = String(target)
        Task {
            commandError = await model.run(.init(action: .setLimit, target: target))
            if commandError == nil && enteredLimit == String(target) { enteredLimit = nil }
        }
    }

    private func runChargeAction(_ action: CareAction, target: Int = 80) {
        commandError = nil
        Task { commandError = await model.run(.init(action: action, target: target)) }
    }

    private var actions: some View {
        // Pack as many actions per row as fit (relay5). The old all-or-nothing switch put each
        // action on its own row as soon as one row overflowed, so the Portuguese popover spent
        // three ragged rows (~60 pt) on three short buttons and pushed the status card below the
        // fold. Order is unchanged, so VoiceOver and Tab still read Top Up, Discharge, Stop.
        FlowLayout(spacing: 6, lineSpacing: 6) { chargeActions }
    }

    @ViewBuilder private var chargeActions: some View {
        let discharging = (model.care?.dischargeTarget ?? 0) > 0 || model.care?.ownsAdapter == true
        let toppingUp = model.care?.topUp == true
        let topUpBlocker = ChargeActionAvailability.topUpBlocker(ready: model.ready, gardenReady: model.gardenReady, busy: model.busy,
                                                                 calibrating: model.calibrationActive, calibrationStopped: model.calibrationStopped,
                                                                 physicalAdapter: toppingUp || model.battery.physicalAdapter)
        let topUpReason = ChargeActionAvailability.message(topUpBlocker, for: .topUp)
        let topUpHelp = topUpReason ?? (toppingUp ? AppText.WidgetCharge.restoreYourRegularChargeLimit : AppText.WidgetCharge.chargeTo100Once)
        Button { runChargeAction(toppingUp ? .resume : .topUp) } label: {
            Label(toppingUp ? AppText.WidgetCharge.cancelTopUp : AppText.WidgetCharge.topUp, systemImage: toppingUp ? "xmark" : "bolt.fill")
        }
            .buttonStyle(PillButtonStyle(color: toppingUp ? Hue.settings : Hue.charge, prominent: !toppingUp))
            .disabled(topUpBlocker != .none)
            .help(topUpHelp)
            .accessibilityHint(topUpHelp)
            .settingsSearchAnchor("top-up")
        if discharging {
            // Stopping a discharge is a care action, not a direct pause: the firmware-control
            // restriction that hides Pause Charging does not apply.
            let blocker = ChargeActionAvailability.stopBlocker(ready: model.ready, gardenReady: model.gardenReady, busy: model.busy,
                                                               calibrating: model.calibrationActive, calibrationStopped: model.calibrationStopped,
                                                               directControl: true)
            Button {
                commandError = nil
                Task { commandError = await model.changeCare(["action": "cancel", "automaticDischarge": false]) }
            } label: { Label(AppText.WidgetCharge.stopDischarge, systemImage: "stop.fill") }
            .buttonStyle(PillButtonStyle(color: Hue.power, prominent: true))
            .disabled(blocker != .none)
            .disabledHelp(ChargeActionAvailability.message(blocker, for: .stop))
        } else {
            if model.care?.automaticDischarge != true {
                let blocker = ChargeActionAvailability.dischargeBlocker(ready: model.ready, gardenReady: model.gardenReady, busy: model.busy,
                                                                        calibrating: model.calibrationActive, calibrationStopped: model.calibrationStopped,
                                                                        adapterControl: model.capabilities.adapterControl,
                                                                        physicalAdapter: model.battery.physicalAdapter,
                                                                        targetBelowLevel: parsedTarget.map { $0 < model.battery.percent } ?? false)
                Button {
                    guard let parsedTarget else { return }
                    dischargeTarget = parsedTarget
                    confirmingDischarge = true
                } label: { Label(AppText.WidgetCharge.dischargeAction, systemImage: "arrow.down.circle.fill") }
                .buttonStyle(PillButtonStyle(color: Hue.power))
                .disabled(blocker != .none)
                .disabledHelp(ChargeActionAvailability.message(blocker, for: .discharge))
            }
            if !toppingUp {
                let paused = model.care?.paused == true
                let blocker = ChargeActionAvailability.stopBlocker(ready: model.ready, gardenReady: model.gardenReady, busy: model.busy,
                                                                   calibrating: model.calibrationActive, calibrationStopped: model.calibrationStopped,
                                                                   directControl: model.directControl)
                Button { runChargeAction(paused ? .resume : .stopCharging) } label: {
                    Label(paused ? AppText.WidgetCharge.resumeCharging : AppText.WidgetCharge.stopCharging, systemImage: paused ? "play.fill" : "pause.fill")
                }
                    .buttonStyle(PillButtonStyle(color: paused ? Hue.charge : Hue.settings))
                    .disabled(blocker != .none)
                    .disabledHelp(ChargeActionAvailability.message(blocker, for: .stop))
            }
        }
    }

    @ViewBuilder private var modeNotes: some View {
        if enteredLimit != nil && parsedTarget == nil {
            Text(AppText.WidgetCharge.wholeNumberRange(lower: model.chargeLimitRange.lowerBound, upper: model.chargeLimitRange.upperBound))
                .dsFont(style: .caption).foregroundStyle(.secondary)
        } else if let commandError {
            Label(commandError, systemImage: "exclamationmark.circle")
                .dsFont(style: .caption).readableForeground(.orange)
                .fixedSize(horizontal: false, vertical: true)
        }
        if enteredLimit == nil && !model.chargeLimitRange.contains(model.chargeLimitTarget) {
            Text(AppText.WidgetCharge.newChargeLimitsMustBe80Or).dsFont(style: .caption).foregroundStyle(.secondary)
        }
        if model.care?.topUp == true { Text(AppText.WidgetCharge.limitReturnsAfterUnplug(target: model.chargeLimitTarget)).dsFont(style: .caption).foregroundStyle(.secondary) }
        if model.careValues["systemOverride"] as? Bool == true { Label(AppText.WidgetCharge.macOSIsRunningABatteryCalibration, systemImage: "apple.logo").dsFont(style: .caption).readableForeground(.orange) }
    }
}

extension BatteryModel {
    /// The colour of what the battery is doing right now, used by the hero, popover header and
    /// sidebar: green charging, teal holding, amber plugged-in drain, blue on battery.
    var stateHue: Color {
        if !battery.available { return Hue.settings }
        // Not the calm "holding" teal when nothing is applying the limit.
        if limitEnforcement == .notEnforced { return Hue.settings }
        if calibrationActive { return Hue.cycles }
        if care?.heatHeld == true { return Hue.heat }
        if care?.topUp == true { return Hue.charge }
        if powerSourceReadout.isNeutral { return Hue.settings }
        switch liveState {
        case .charging: return Hue.charge
        case .holding: return Hue.adapter
        case .pluggedDischarging: return Hue.power
        case .onBattery: return Hue.time
        }
    }
}
