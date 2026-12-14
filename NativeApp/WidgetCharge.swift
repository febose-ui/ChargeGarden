import SwiftUI
import Charts
import AppKit

/// Width of the numeric target field. Measure the actual monospaced digits rather than using a
/// tight character count: an editable text field also needs interior cursor/scroll room, and a
/// too-tight width makes AppKit clip the same value differently while Dynamic Type geometry settles.
enum ChargeTargetFieldLayout {
    static let editingSlack: CGFloat = 14
    static let editingVerticalSlack: CGFloat = 6
    static func font(typeScale: CGFloat) -> NSFont {
        NSFont.monospacedDigitSystemFont(ofSize: DS.Font.pageSubtitleSize * typeScale, weight: .regular)
    }
    static func width(text: String, typeScale: CGFloat) -> CGFloat {
        let digits = max(2, text.filter(\.isNumber).count)
        let sample = String(repeating: "8", count: digits)
        let advance = (sample as NSString).size(withAttributes: [.font: font(typeScale: typeScale)]).width
        return ceil(advance) + editingSlack
    }
    static func height(typeScale: CGFloat) -> CGFloat {
        let metrics = font(typeScale: typeScale)
        return ceil(metrics.ascender - metrics.descender) + editingVerticalSlack
    }
}

struct ChargeWidget: View {
    @ObservedObject var model: BatteryModel
    var compact = false
    /// The Dashboard's lead card: status, headline numbers and the charge controls in one place.
    var hero = false
    @State var enteredLimit: String?
    @State var commandError: String?
    @State var confirmingDischarge = false
    @State var dischargeTarget = 0
    @State private var targetFocused = false
    @Environment(\.accessibilityReduceMotionEffective) private var reduceMotion
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    @Environment(\.colorScheme) private var colorScheme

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
    var parsedTarget: Int? { ChargePolicy.typedTarget(targetText, in: model.chargeLimitRange) }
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
                            .fill(RadialGradient(colors: [model.stateHue.opacity(colorScheme == .dark ? SurfaceTint.heroRingGlowDark : SurfaceTint.heroRingGlowLight), model.stateHue.opacity(0)], center: .center, startRadius: 30, endRadius: 92))
                            .frame(width: 184, height: 184)
                            .allowsHitTesting(false)
                            .accessibilityHidden(true)
                    }
                VStack(alignment: .leading, spacing: 6) {
                    ActiveModesStrip(model: model).equatable()
                    Text(status.title)
                        .dsFont(size: DS.Font.heroStatusSize, weight: .bold, design: .rounded)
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
                    .frame(minWidth: 320)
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
                ChargeTargetTextField(
                    placeholder: AppText.WidgetCharge.target,
                    text: Binding(
                        get: { targetText },
                        set: {
                            enteredLimit = $0
                            commandError = nil
                        }
                    ),
                    typeScale: DS.Font.typeScale(dynamicTypeSize),
                    accessibilityLabel: AppText.WidgetCharge.chargeLimitPercentage,
                    focused: $targetFocused,
                    onSubmit: applyTypedLimit
                )
                .frame(width: ChargeTargetFieldLayout.width(text: targetText, typeScale: DS.Font.typeScale(dynamicTypeSize)), height: ChargeTargetFieldLayout.height(typeScale: DS.Font.typeScale(dynamicTypeSize)))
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
        return targetFocused ? model.accentColor : Color.primary.opacity(DS.strokeOpacity(0.14, increaseContrast: DS.increaseContrast))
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

    func runChargeAction(_ action: CareAction, target: Int = 80) {
        commandError = nil
        Task { commandError = await model.run(.init(action: action, target: target)) }
    }

}

extension BatteryModel {
    /// The colour of what the battery is doing right now, used by the hero, popover header and
    /// sidebar: green charging, teal holding, amber plugged-in drain, blue on battery.
    var stateHue: Color {
        if !battery.available { return Hue.settings }
        // Not the calm "holding" teal when nothing is applying the limit.
        if limitEnforcement == .notEnforced || limitEnforcement == .unsupported || batteryHardwareMissing { return Hue.settings }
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
