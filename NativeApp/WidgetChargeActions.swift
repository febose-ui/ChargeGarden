import SwiftUI
import AppKit

/// Charge-care actions and explanatory notes, split from `WidgetCharge.swift` along the action
/// seam. The main file keeps target editing and card composition; this extension only chooses
/// which care actions are available and how they are presented. Behaviour is intentionally
/// unchanged, including action order for keyboard and VoiceOver users.
extension ChargeWidget {
    var actions: some View {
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
                                                                 physicalAdapter: toppingUp || model.battery.physicalAdapter,
                                                                 chargingControl: model.capabilities.chargingControl,
                                                                 batteryMissing: model.batteryHardwareMissing)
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
                                                               directControl: true, batteryMissing: model.batteryHardwareMissing)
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
                                                                        targetBelowLevel: parsedTarget.map { $0 < model.battery.percent } ?? false,
                                                                        batteryMissing: model.batteryHardwareMissing)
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
                let blocker = paused
                    ? ChargeActionAvailability.resumeBlocker(ready: model.ready, gardenReady: model.gardenReady, busy: model.busy,
                                                             calibrating: model.calibrationActive, calibrationStopped: model.calibrationStopped,
                                                             batteryMissing: model.batteryHardwareMissing)
                    : ChargeActionAvailability.stopBlocker(ready: model.ready, gardenReady: model.gardenReady, busy: model.busy,
                                                            calibrating: model.calibrationActive, calibrationStopped: model.calibrationStopped,
                                                            directControl: model.directControl, batteryMissing: model.batteryHardwareMissing)
                Button { runChargeAction(paused ? .resume : .stopCharging) } label: {
                    Label(paused ? AppText.WidgetCharge.resumeCharging : AppText.WidgetCharge.stopCharging, systemImage: paused ? "play.fill" : "pause.fill")
                }
                    .buttonStyle(PillButtonStyle(color: paused ? Hue.charge : Hue.settings))
                    .disabled(blocker != .none)
                    .disabledHelp(ChargeActionAvailability.message(blocker, for: .stop))
            }
        }
    }

    @ViewBuilder var modeNotes: some View {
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
