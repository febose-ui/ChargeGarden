import SwiftUI
import AppKit
import ServiceManagement

// Presentation and policy-facing model values. Stored state, polling and persistence remain in
// Model.swift; these computed values only interpret that state for views and commands.

extension BatteryModel {
    /// Low Power Mode support is affirmative helper evidence. Missing/older-helper data is
    /// unknown, not permission to present the control as available.
    var lowPowerSupported: Bool { powerModes["lowSupported"] as? Bool == true }
    var lowPowerSupportKnown: Bool { powerModes["lowSupported"] as? Bool != nil }
    /// ChargeGarden (through its helper) is currently keeping the Mac awake.
    var sleepPreventedByChargeGarden: Bool {
        (careValues["manualSleep"] as? Bool ?? false) || (care?.ownsAdapter == true && care?.keepAwakeDuringDischarge == true) || calibrationActive
            || (config["preventSystemSleep"] as? Bool == true && battery.charging && battery.physicalAdapter)
    }
    /// "Allow Display Sleep and Screen Saver: Never" holds a display assertion while sleep is prevented.
    func updateDisplayAssertion() {
        awake.update(system: false, display: SleepPolicy.holdDisplay(neverSleepDisplay: state.preferences.keepDisplayAwake, sleepPrevented: sleepPreventedByChargeGarden))
    }
    var directControl: Bool { ready && capabilities.chargeControlMode == "legacy" }
    var canChangeChargeModes: Bool {
        ready && gardenReady && !batteryHardwareMissing && !busy && !calibrationActive && careValues["systemOverride"] as? Bool != true
    }
    var canSetChargeLimit: Bool { canChangeChargeModes && capabilities.chargingControl }
    var chargeLimitRange: ClosedRange<Int> { (state.preferences.allowBelow80 ? 20 : 80)...100 }
    /// Top Up temporarily changes the helper's effective limit. Its restore limit is the user's setting.
    var chargeLimitTarget: Int {
        if let care, care.topUp, (20...100).contains(care.restoreLimit) { return care.restoreLimit }
        return currentLimit
    }
    var activeSailingBand: ClosedRange<Double>? {
        guard !calibrationActive, care?.topUp != true else { return nil }
        return SailingBand.range(upper: Double(currentLimit), delta: config["lowerLimitDelta"] as? Int ?? 0)
    }
    /// Inputs for the shared rules in Policy.swift, from the latest battery and helper readings.
    var policyInputs: ChargePolicy.Inputs {
        ChargePolicy.Inputs(percent: battery.percent, charging: battery.charging, physicalAdapter: battery.physicalAdapter, externalPower: battery.plugged, batteryWatts: battery.watts,
                            limit: currentLimit, sailingDelta: config["lowerLimitDelta"] as? Int ?? 0,
                            topUp: care?.topUp == true, heatHeld: care?.heatHeld == true, paused: care?.paused == true,
                            discharging: care?.ownsAdapter == true, calibrating: calibrationActive, helperAvailable: ready && gardenReady,
                            batteryMissing: batteryHardwareMissing, chargeControlSupported: !chargeControlUnsupported,
                            available: battery.available, sourceKnown: battery.sourceKnown, chargingKnown: battery.chargingKnown,
                            systemWatts: battery.systemWatts, adapterCapacityWatts: battery.adapterMaxWatts > 0 ? battery.adapterMaxWatts : nil)
    }
    var liveState: ChargePolicy.LiveState { ChargePolicy.liveState(policyInputs) }
    var shortcutState: String { ChargePolicy.shortcutState(policyInputs) }
    /// Presentation-only Status card/tooltip content. The policy sentence is unchanged in meaning
    /// for explicit modes; this adds the shared readout freshness and the observed source title.
    var statusReadout: StatusReadout {
        StatusReadout(inputs: policyInputs, powerSource: powerSourceReadout, modeTitle: modeStatusTitle,
                      readout: readout, status: readoutStatus())
    }
    var statusExplanation: String { statusReadout.explanation }
    private var modeStatusTitle: String? {
        if calibrationReadFailed { return AppText.WidgetCalibration.stateUnavailable }
        if calibrationActive { return AppText.ActionCopy.calibrationPrefix + " · " + calibrationPhaseTitle }
        if let care, !care.status.isEmpty, (care.topUp || care.paused || care.heatHeld || care.ownsAdapter) {
            return AppText.ActionCopy.careStatus(care.status)
        }
        return nil
    }
    var statusTitle: String { statusReadout.title }
    /// Whether the charge limit is actually applied. Only the connected helper applies it; an
    /// older helper that answers still does. Presentation only: never feeds a charge decision.
    var chargeControlUnsupported: Bool { capabilities.chargeControlMode == "unsupported" && !capabilities.chargingControl }
    var limitEnforcement: LimitEnforcement {
        if ready && chargeControlUnsupported { return .unsupported }
        return ready ? .enforced : helperUnreachable ? .notEnforced : .connecting
    }
    var statusAccessibilityTitle: String { statusReadout.accessibilityTitle }
    var statusIsPowerSource: Bool { statusReadout.isPowerSource }
    var temperatureText: String { temperatureText(battery.temperature) }
    func temperatureText(_ celsius: Double?) -> String { TemperatureFormat.text(celsius, fahrenheit: state.preferences.temperatureFahrenheit) }
}

extension BatteryModel {
    /// Unknown calibration state is treated as active for charge-control safety: the app must not
    /// start a conflicting mode while the helper may still be running a calibration. The card and
    /// status line use `calibrationReadFailed` to describe that conservativeness honestly.
    var calibrationActive: Bool { calibrationReadFailed || (calibration["phase"] as? String ?? "Idle") != "Idle" }
    /// The helper's phase identifier, read once so views do not compare raw protocol strings.
    var calibrationPhase: String { calibration["phase"] as? String ?? "Idle" }
    /// The daemon sets the Error phase when a calibration could not finish; the card explains it
    /// and offers only the controls the helper allows (relay7 R7-7).
    var calibrationStopped: Bool { calibrationPhase == "Error" }

    var calibrationPhaseTitle: String {
        calibrationReadFailed ? AppText.WidgetCalibration.stateUnavailable : AppText.ActionCopy.calibrationPhase(calibration["phase"] as? String ?? "Idle")
    }
}
