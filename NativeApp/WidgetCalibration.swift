import SwiftUI
import Charts
import AppKit

enum CalibrationPhaseProgress {
    static var labels: [String] { ["100%", "10%", "100%", AppText.WidgetCalibration.limit] }
    static func activeStep(for phase: String) -> Int? {
        switch phase {
        case "InitialChargeToFull": return 0
        case "DischargeToThreshold": return 1
        case "ChargeToFull", "HoldAfterFull": return 2
        case "DischargeAfterHold", "RestoreAndFinish": return 3
        default: return nil
        }
    }
}

/// What controls the calibration card offers for a phase. The helper's own `canPause`/`canCancel`
/// flags are authoritative when present; the phase fallback keeps older helpers usable. The error
/// phase used to show an enabled Pause button even though the daemon reports `canPause: false`,
/// and it gave no reason beyond "Needs attention" (relay7 R7-7).
struct CalibrationControlState: Equatable {
    var showsPause: Bool
    var showsStop: Bool
    var showsStoppedDetail: Bool
    static func resolve(active: Bool, failed: Bool, canPause: Bool?, canStop: Bool?) -> Self {
        .init(showsPause: canPause ?? (active && !failed),
              showsStop: canStop ?? active,
              showsStoppedDetail: failed)
    }
}


/// What to say when the Start button is unavailable. The helper's capabilities reset to all
/// false when it is unreachable, so a missing helper must not be reported as missing hardware.
enum CalibrationAvailability {
    static func unavailableReason(ready: Bool, supported: Bool) -> String? {
        if !ready { return AppText.ActionCopy.installOrUpdateHelperFirst }
        if !supported { return AppText.ActionCopy.calibrationUnavailableHardware }
        return nil
    }
}

struct CalibrationWidget: View {
    @ObservedObject var model: BatteryModel
    @State private var confirming = false
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.cardHue) private var cardHue
    var body: some View {
        let phase = model.calibrationPhase
        let activeStep = CalibrationPhaseProgress.activeStep(for: phase)
        let controls = CalibrationControlState.resolve(active: model.calibrationActive,
                                                       failed: model.calibrationStopped || model.calibrationReadFailed,
                                                       canPause: model.calibration["canPause"] as? Bool,
                                                       canStop: model.calibration["canCancel"] as? Bool)
        let card = Contrast.cardBackground(hue: cardHue, dark: colorScheme == .dark)
        // The step capsules are the value's visual encoding, so they read against the card at
        // 3:1. Raw accent hues fall below 2:1 on light cards; the shared readable path deepens
        // them only as far as needed. The active step is also taller and semibold, so status
        // never depends on colour alone.
        let stepFill = Contrast.readable(Contrast.RGB(model.accentColor), on: card, minimum: Contrast.graphic, dark: colorScheme == .dark).color
        CareCard(title: AppText.WidgetCalibration.calibrationMode, symbol: "slider.vertical.3") {
            Text(model.calibrationActive ? model.calibrationPhaseTitle : AppText.WidgetCalibration.chargeFullyDischargeTo10ChargeFully).dsFont(style: .caption).foregroundStyle(.secondary)
            if let activeStep {
                let steps = CalibrationPhaseProgress.labels
                HStack(alignment: .top, spacing: DS.Space.xs) {
                    ForEach(Array(steps.enumerated()), id: \.offset) { idx, label in
                        VStack(spacing: 3) {
                            Capsule()
                                .fill(idx < activeStep ? stepFill.opacity(0.55) : idx == activeStep ? stepFill : Color.primary.opacity(0.12))
                                .frame(height: idx == activeStep ? 5 : 4)
                            Text(label)
                                .dsFont(style: .caption2, weight: idx == activeStep ? .semibold : .regular).monospacedDigit()
                                .foregroundStyle(idx <= activeStep ? .primary : .secondary)
                        }
                    }
                }
                .accessibilityElement(children: .ignore)
                .accessibilityLabel(AppText.WidgetCalibration.progressLabel)
                .accessibilityValue(AppText.WidgetCalibration.progressValue(step: activeStep + 1, count: steps.count, stage: steps[activeStep]))
            }
            if model.calibrationActive {
                if model.calibrationReadFailed {
                    Text(AppText.WidgetCalibration.stateUnavailableDetail)
                        .dsFont(style: .caption)
                        .readableForeground(.orange)
                        .fixedSize(horizontal: false, vertical: true)
                } else if controls.showsStoppedDetail {
                    Text(AppText.WidgetCalibration.stoppedDetail)
                        .dsFont(style: .caption)
                        .readableForeground(.orange)
                        .fixedSize(horizontal: false, vertical: true)
                }
                HStack {
                    if controls.showsPause {
                        Button(model.calibration["paused"] as? Bool == true ? AppText.WidgetCalibration.resume : AppText.WidgetCalibration.pause) { Task { await model.backendDaemonSetting(model.calibration["paused"] as? Bool == true ? "/calibration/resume" : "/calibration/pause", method: DaemonHTTPMethod.post, body: nil) } }
                    }
                    if controls.showsStop {
                        Button(AppText.Common.stop) { Task { await model.backendDaemonSetting("/calibration/cancel", method: DaemonHTTPMethod.post, body: nil) } }
                    }
                }.disabled(model.busy || model.careValues["systemOverride"] as? Bool == true)
            } else {
                Button(AppText.WidgetCalibration.startCalibration) { confirming = true }
                    .disabled(!model.ready || !model.capabilities.calibration || model.busy)
                if let reason = CalibrationAvailability.unavailableReason(ready: model.ready, supported: model.capabilities.calibration) {
                    Text(reason).dsFont(style: .caption).foregroundStyle(.secondary)
                }
            }
        }.alert(AppText.WidgetCalibration.startCalibrationConfirmation, isPresented: $confirming) {
            Button(AppText.Common.cancel, role: .cancel) {}; Button(AppText.WidgetCalibration.start) { Task { await model.run(.init(action: .calibration)) } }
        } message: { Text(AppText.WidgetCalibration.keepThePowerAdapterConnectedTheFull) }
    }
}
