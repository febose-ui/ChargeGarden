import SwiftUI
import AppKit

struct ChargeReferenceSettings: View {
    @ObservedObject var model: BatteryModel
    @State private var maxTemperature = 35.0
    @State private var sailing = 5
    /// One longevity-profile fact: the tinted symbol tile anchors it, the caption carries the words.
    static func longevityFact(symbol: String, color: Color, text: String) -> some View {
        HStack(spacing: DS.Space.s) {
            SymbolTile(symbol: symbol, size: 20, color: color)
            Text(text).dsFont(style: .caption)
        }
    }
    var body: some View {
        ChargeWidget(model: model)
        CareCard(title: AppText.ReferenceLayout.batteryLongevity, symbol: "heart.fill") {
            let active = model.longevityProfileActive
            Label(active ? AppText.ReferenceLayout.longevityProfileActive : AppText.ReferenceLayout.prioritizeBatteryLongevity, systemImage: active ? "checkmark.circle.fill" : "leaf")
            VStack(alignment: .leading, spacing: DS.Space.s) {
                Self.longevityFact(symbol: "battery.75percent", color: Hue.charge, text: AppText.ReferenceLayout.text50chargelimit)
                Self.longevityFact(symbol: "paperplane", color: Hue.adapter, text: AppText.ReferenceLayout.longevitySailingRange)
                Self.longevityFact(symbol: "thermometer.medium", color: Hue.heat, text: AppText.ReferenceLayout.text35cheatprotection)
                Self.longevityFact(symbol: "leaf.fill", color: Hue.power, text: AppText.ReferenceLayout.lowPowerModeOnBatteryAndAdapter)
            }
            Text(AppText.ReferenceLayout.normalSleepStaysAvailableTheBatteryReaches).dsFont(style: .caption).foregroundStyle(.secondary)
            Text(AppText.ReferenceLayout.thisTradesPortableRuntimeAndPeakPerformance).dsFont(style: .caption).foregroundStyle(.secondary)
            if !active {
                Button(AppText.ReferenceLayout.applyLongevityProfile) { Task { await model.enableLongevityProfile() } }.disabled(!model.gardenReady || !model.directControl || model.busy || model.calibrationActive)
                    .settingsSearchAnchor("longevity")
            }
        }
        CareCard(title: AppText.ReferenceLayout.chargeControl, symbol: "bolt.badge.a") {
            MacOSPolicyStatus(model: model)
            Toggle(AppText.ReferenceLayout.allowChargeLimitsBelow80, isOn: model.preference(\.allowBelow80))
                .settingsSearchAnchor("below80")
            Text(AppText.ReferenceLayout.allowsLowerLimitsThatFurtherReduceCharge).dsFont(style: .caption).foregroundStyle(.secondary)
            Toggle(AppText.ReferenceLayout.automaticDischarge, isOn: Binding(get: { model.care?.automaticDischarge ?? false }, set: { value in Task { await model.changeCare(["automaticDischarge": value]) } })).disabled(!model.gardenReady || !model.capabilities.adapterControl || model.busy)
                .settingsSearchAnchor("discharge")
            Text(AppText.ReferenceLayout.whenTheBatteryIsAboveYourLimit).dsFont(style: .caption).foregroundStyle(.secondary)
            Toggle(AppText.ReferenceLayout.sailingMode, isOn: Binding(get: { (model.config["lowerLimitDelta"] as? Int ?? 0) > 0 }, set: { value in Task { await model.setSailing(value ? sailing : 0) } }))
                .disabled(!canEditSailing)
                .settingsSearchAnchor("sailing")
            HStack {
                ScaledStepper(title: AppText.ReferenceLayout.sailingLevel(sailing), value: $sailing, range: 1...maximumSailing)
                Button(AppText.Common.apply) { Task { await model.setSailing(sailing) } }
                    .disabled(sailing == model.config["lowerLimitDelta"] as? Int)
                    .accessibilityLabel(AppText.ReferenceLayout.applySailingRange)
            }
            .disabled(!canEditSailing)
            Text(AppText.ReferenceLayout.sailingPausesMicroChargingUntilTheLower).dsFont(style: .caption).foregroundStyle(.secondary)
            Toggle(AppText.ReferenceLayout.heatProtection, isOn: Binding(get: { model.care?.heatEnabled ?? false }, set: { value in Task { await model.changeCare(["heatEnabled": value, "maxTemperature": maxTemperature]) } })).disabled(!model.gardenReady || !model.directControl || model.busy)
                .settingsSearchAnchor("heat")
            Text(AppText.ReferenceLayout.pausesChargingWhenTheBatteryReachesYour).dsFont(style: .caption).foregroundStyle(.secondary)
            HStack {
                ScaledStepper(title: AppText.ReferenceLayout.maximumTemperature(maxTemperature, fahrenheit: model.state.preferences.temperatureFahrenheit), value: $maxTemperature, range: 25...45)
                // Same commit-a-pending-value interaction as the sailing stepper: same label,
                // same unchanged-value guard.
                Button(AppText.Common.apply) { Task { await model.changeCare(["maxTemperature": maxTemperature]) } }
                    .disabled(maxTemperature == model.care?.maxTemperature)
                    .accessibilityLabel(AppText.ReferenceLayout.applyMaximumTemperature)
            }
            .disabled(!model.gardenReady || model.busy)
        }
        CalibrationWidget(model: model)
            .settingsSearchAnchor("calibration")
        CareCard(title: AppText.ReferenceLayout.afterMacosCalibration, symbol: "apple.logo") {
            ScaledMenuPicker(title: AppText.ReferenceLayout.whenMacosFinishesChargingToFull, selection: Binding(get: { model.careValues["afterMacOSCalibration"] as? String ?? "discharge" }, set: { mode in Task { await model.changeCare(["afterMacOSCalibration": mode]) } }), options: [
                (title: AppText.ReferenceLayout.dischargeToChargeLimit, value: "discharge"),
                (title: AppText.ReferenceLayout.continueCalibration, value: "continue")
            ]).disabled(!model.gardenReady || model.busy)
                .settingsSearchAnchor("after-calibration")
            Text(AppText.ReferenceLayout.macOSAutomaticCalibrationOwnsChargingUntilIts).dsFont(style: .caption).foregroundStyle(.secondary)
        }
        .task { maxTemperature = model.care?.maxTemperature ?? 35; syncSailing() }
        .onChange(of: model.care?.maxTemperature) { _, value in if let value { maxTemperature = value } }
        .onChange(of: model.config["lowerLimitDelta"] as? Int) { _, _ in syncSailing() }
        .onChange(of: model.chargeLimitTarget) { _, _ in syncSailing() }
    }
    private var canEditSailing: Bool { model.canSetChargeLimit && model.care?.topUp != true && model.chargeLimitTarget > 20 }
    private var maximumSailing: Int { min(30, max(1, model.chargeLimitTarget - 20)) }
    private func syncSailing() {
        let current = model.config["lowerLimitDelta"] as? Int ?? 0
        sailing = min(current > 0 ? current : sailing, maximumSailing)
    }
}

struct MagSafeSettingsPage: View {
    @ObservedObject var model: BatteryModel
    var body: some View {
        CareCard(title: AppText.ReferenceLayout.magSafeLed, symbol: "lightbulb") {
            let mode = model.config["controlMagSafeLED"] as? String ?? "disabled"
            let setting = MagSafeSettings.setting(mode: mode, offDuringSleep: model.care?.magSafeOffDuringSleep ?? false)
            let indicate = MagSafeSettings.indicate(mode: mode, remembered: model.state.preferences.magSafeIndicate)
            let unavailable = !model.capabilities.magSafeLED || model.busy
            Toggle(AppText.ReferenceLayout.indicateChargeLimit, isOn: Binding(get: { indicate }, set: { value in Task { await model.applyMagSafeSettings(indicate: value, setting: setting) } })).disabled(unavailable)
                .settingsSearchAnchor("magsafe-indicate")
            Text(AppText.ReferenceLayout.greenOnceYourChargeLimitIsReached).dsFont(style: .caption).foregroundStyle(.secondary)
            Toggle(AppText.ReferenceLayout.blinkOrangeDuringDischarge, isOn: Binding(get: { model.care?.blinkDuringDischarge ?? false }, set: { value in Task { await model.changeCare(["blinkDuringDischarge": value]) } })).disabled(!model.gardenReady || unavailable || !indicate)
                .settingsSearchAnchor("magsafe-blink")
            Text(AppText.ReferenceLayout.blinksOrangeWhileAControlledDischargeIs).dsFont(style: .caption).foregroundStyle(.secondary)
            ScaledMenuPicker(title: AppText.ReferenceLayout.ledSetting, selection: Binding(get: { setting }, set: { (value: MagSafeSettings.LEDSetting) in Task { await model.applyMagSafeSettings(indicate: indicate, setting: value) } }), options: MagSafeSettings.LEDSetting.allCases.map { (title: $0.title, value: $0) })
            .disabled(unavailable || !model.gardenReady)
            .settingsSearchAnchor("magsafe-led")
            if !model.capabilities.magSafeLED { Text(AppText.ReferenceLayout.thisMacHasNoMagsafeLedChargegarden).dsFont(style: .caption).foregroundStyle(.secondary) }
            else if !model.helperCurrent { Text(AppText.ReferenceLayout.updateTheHelperForTheFullColour).dsFont(style: .caption).readableForeground(.orange) }
        }
    }
}
