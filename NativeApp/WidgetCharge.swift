import SwiftUI
import Charts
import AppKit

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
                VStack(alignment: .leading, spacing: 12) {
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
                        .font(.callout)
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
        HStack(spacing: 12) {
            ChargeRing(model: model)
            VStack(alignment: .leading, spacing: 4) {
                Text(model.statusTitle)
                    .font(.subheadline.weight(.semibold))
                    .fixedSize(horizontal: false, vertical: true)
                if let sailingLower {
                    Text(AppText.WidgetCharge.sailingRange(lower: Int(sailingLower), upper: model.currentLimit))
                        .font(.caption).foregroundStyle(.secondary)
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
            HStack(spacing: 2) {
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
                .frame(width: max(26, 26 * DS.Font.typeScale(dynamicTypeSize)))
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
        ViewThatFits(in: .horizontal) {
            HStack(spacing: 6) { chargeActions }
                .fixedSize(horizontal: true, vertical: false)
            VStack(alignment: .leading, spacing: 6) { chargeActions }
        }
    }

    @ViewBuilder private var chargeActions: some View {
        let discharging = (model.care?.dischargeTarget ?? 0) > 0 || model.care?.ownsAdapter == true
        let toppingUp = model.care?.topUp == true
        Button { runChargeAction(toppingUp ? .resume : .topUp) } label: {
            Label(toppingUp ? AppText.WidgetCharge.cancelTopUp : AppText.WidgetCharge.topUp, systemImage: toppingUp ? "xmark" : "bolt.fill")
        }
            .buttonStyle(PillButtonStyle(color: toppingUp ? Hue.settings : Hue.charge, prominent: !toppingUp))
            .disabled(!model.canChangeChargeModes || (!toppingUp && !model.battery.physicalAdapter))
            .help(toppingUp ? AppText.WidgetCharge.restoreYourRegularChargeLimit : AppText.WidgetCharge.chargeTo100Once)
            .settingsSearchAnchor("top-up")
        if discharging {
            Button {
                commandError = nil
                Task { commandError = await model.changeCare(["action": "cancel", "automaticDischarge": false]) }
            } label: { Label(AppText.WidgetCharge.stopDischarge, systemImage: "stop.fill") }
            .buttonStyle(PillButtonStyle(color: Hue.power, prominent: true))
            .disabled(!model.canChangeChargeModes)
        } else {
            if model.care?.automaticDischarge != true {
                Button {
                    guard let parsedTarget else { return }
                    dischargeTarget = parsedTarget
                    confirmingDischarge = true
                } label: { Label(AppText.WidgetCharge.dischargeAction, systemImage: "arrow.down.circle.fill") }
                .buttonStyle(PillButtonStyle(color: Hue.power))
                .disabled(!model.canSetChargeLimit || !model.capabilities.adapterControl || !model.battery.physicalAdapter
                          || (parsedTarget ?? 100) >= model.battery.percent)
            }
            if !toppingUp {
                let paused = model.care?.paused == true
                Button { runChargeAction(paused ? .resume : .stopCharging) } label: {
                    Label(paused ? AppText.WidgetCharge.resumeCharging : AppText.WidgetCharge.stopCharging, systemImage: paused ? "play.fill" : "pause.fill")
                }
                    .buttonStyle(PillButtonStyle(color: paused ? Hue.charge : Hue.settings))
                    .disabled(!model.canChangeChargeModes || !model.directControl)
            }
        }
    }

    @ViewBuilder private var modeNotes: some View {
        if enteredLimit != nil && parsedTarget == nil {
            Text(AppText.WidgetCharge.wholeNumberRange(lower: model.chargeLimitRange.lowerBound, upper: model.chargeLimitRange.upperBound))
                .font(.caption).foregroundStyle(.secondary)
        } else if let commandError {
            Label(commandError, systemImage: "exclamationmark.circle")
                .font(.caption).foregroundStyle(.orange)
                .fixedSize(horizontal: false, vertical: true)
        }
        if enteredLimit == nil && !model.chargeLimitRange.contains(model.chargeLimitTarget) {
            Text(AppText.WidgetCharge.newChargeLimitsMustBe80Or).font(.caption).foregroundStyle(.secondary)
        }
        if model.care?.topUp == true { Text(AppText.WidgetCharge.limitReturnsAfterUnplug(target: model.chargeLimitTarget)).font(.caption).foregroundStyle(.secondary) }
        if model.careValues["systemOverride"] as? Bool == true { Label(AppText.WidgetCharge.macOSIsRunningABatteryCalibration, systemImage: "apple.logo").font(.caption).foregroundStyle(.orange) }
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

/// The hero's colour field: a diagonal wash of the state colour with a soft glow behind the ring.

struct HeroBackdrop: View {
    var hue: Color
    @Environment(\.colorScheme) private var colorScheme
    var body: some View {
        let dark = colorScheme == .dark
        ZStack(alignment: .topLeading) {
            RoundedRectangle(cornerRadius: DS.Radius.card, style: .continuous)
                .fill(LinearGradient(colors: [hue.opacity(dark ? 0.30 : 0.20), Hue.deep(hue).opacity(dark ? 0.10 : 0.05), .clear],
                                     startPoint: .topLeading, endPoint: .bottomTrailing))
            Circle()
                .fill(RadialGradient(colors: [hue.opacity(dark ? 0.45 : 0.32), hue.opacity(0)], center: .center, startRadius: 4, endRadius: 150))
                .frame(width: 300, height: 300)
                .offset(x: -70, y: -90)
                .blur(radius: 6)
        }
        .clipShape(RoundedRectangle(cornerRadius: DS.Radius.card, style: .continuous))
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }
}

/// Small-caps label over a group of controls; VoiceOver reads the plain title. Its grey is
/// chosen against the surface it sits on (the card's tint, or the window) to reach 4.5:1.

struct HeroSectionLabel: View {
    var title: String
    var onWindow = false
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.cardHue) private var cardHue
    var body: some View {
        let dark = colorScheme == .dark
        let background = onWindow ? Contrast.window(dark: dark) : Contrast.cardBackground(hue: cardHue, dark: dark)
        Text(title.uppercased()).font(DS.Font.sectionLabel).kerning(0.6)
            .foregroundStyle(Contrast.muted(on: background, dark: dark).color)
            .accessibilityLabel(title).accessibilityAddTraits(.isHeader)
    }
}
/// The hero's headline numbers. Every value comes from the same readouts the menu bar uses, so
/// an unknown value is a dash, never a zero, and a retained time estimate is not shown as live.

struct DashboardStats: View {
    @ObservedObject var model: BatteryModel
    var body: some View {
        let battery = model.battery
        let sailing = model.activeSailingBand.map { Int($0.lowerBound) }
        let time = model.systemTimeEstimateReadout().menuText
        let pluggedIn = battery.available && battery.sourceKnown && battery.plugged
        let timeValue = time != "—" ? time : (pluggedIn ? AppText.WidgetCharge.onPower : "—")
        let timeDetail: String? = time != "—" ? nil : (pluggedIn ? AppText.WidgetCharge.noTimeEstimate : nil)
        let health = model.metric("health")
        let cycles = model.metric("cycles")
        let mac = model.metric("system")
        let adapter = model.metric("adapterPower")
        let heat = model.care?.heatEnabled == true ? AppText.WidgetCharge.heatLimit(model.temperatureText(model.care?.maxTemperature)) : nil
        LazyVGrid(columns: Array(repeating: GridItem(.flexible(minimum: 110), spacing: DS.Space.s), count: 5), spacing: DS.Space.s) {
            StatTile(label: AppText.WidgetCharge.limit, value: DisplayFormat.percent(Double(model.currentLimit)),
                     detail: model.limitEnforcement == .notEnforced ? AppText.WidgetCharge.notEnforced : sailing.map { AppText.WidgetCharge.sailsFrom($0) } ?? AppText.WidgetCharge.chargingStopsHere,
                     symbol: "battery.75percent", color: Hue.charge)
            StatTile(label: AppText.WidgetCharge.time, value: timeValue, detail: timeDetail, symbol: "clock.fill", color: Hue.time)
            StatTile(label: AppText.WidgetCharge.health, value: health, detail: cycles == "—" ? nil : AppText.WidgetCharge.cyclesDetail(cycles), symbol: "heart.fill", color: Hue.health)
            StatTile(label: AppText.WidgetCharge.temperature, value: model.metric("temperature"), detail: heat, symbol: "thermometer.medium", color: Hue.heat)
            StatTile(label: AppText.WidgetCharge.macPower, value: mac, detail: adapter == "—" ? nil : AppText.WidgetCharge.adapterDetail(adapter), symbol: "bolt.fill", color: Hue.power)
        }
    }
}

extension BatteryModel {
    /// Presentation-only health rows from the last successful snapshot. A later failed refresh
    /// keeps those values and changes only the note to "Last known"; a valid level-only sample
    /// leaves each missing health field unavailable instead of showing its 0/"Unknown" default.
    var healthReadout: BatteryHealthReadout {
        BatteryHealthReadout(snapshot: battery, lastFullCharge: metric("lastFull"),
                             lastKnown: battery.available && readoutAttemptFailed)
    }
}
