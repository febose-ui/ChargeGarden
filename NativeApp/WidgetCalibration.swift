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


struct CalibrationWidget: View {
    @ObservedObject var model: BatteryModel
    @State private var confirming = false
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.cardHue) private var cardHue
    var body: some View {
        let phase = model.calibration["phase"] as? String ?? "Idle"
        let activeStep = CalibrationPhaseProgress.activeStep(for: phase)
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
                HStack {
                    Button(model.calibration["paused"] as? Bool == true ? AppText.WidgetCalibration.resume : AppText.WidgetCalibration.pause) { Task { await model.backendSetting(["calibration", model.calibration["paused"] as? Bool == true ? "resume" : "pause"]) } }
                    Button(AppText.Common.stop) { Task { await model.backendSetting(["calibration", "cancel"]) } }
                }.disabled(model.busy || model.careValues["systemOverride"] as? Bool == true)
            } else {
                Button(AppText.WidgetCalibration.startCalibration) { confirming = true }
                    .disabled(!model.ready || !model.capabilities.calibration || model.busy)
                if !model.capabilities.calibration {
                    Text(AppText.ActionCopy.calibrationUnavailableHardware).dsFont(style: .caption).foregroundStyle(.secondary)
                }
            }
        }.alert(AppText.WidgetCalibration.startCalibrationConfirmation, isPresented: $confirming) {
            Button(AppText.Common.cancel, role: .cancel) {}; Button(AppText.WidgetCalibration.start) { Task { await model.run(.init(action: .calibration)) } }
        } message: { Text(AppText.WidgetCalibration.keepThePowerAdapterConnectedTheFull) }
    }
}
