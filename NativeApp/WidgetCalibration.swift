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
    var body: some View {
        let phase = model.calibration["phase"] as? String ?? "Idle"
        let activeStep = CalibrationPhaseProgress.activeStep(for: phase)
        CareCard(title: AppText.WidgetCalibration.calibrationMode, symbol: "slider.vertical.3") {
            Text(model.calibrationActive ? model.calibrationPhaseTitle : AppText.WidgetCalibration.chargeFullyDischargeTo10ChargeFully).dsFont(style: .caption).foregroundStyle(.secondary)
            if let activeStep {
                HStack(spacing: DS.Space.xs) {
                    ForEach(Array(CalibrationPhaseProgress.labels.enumerated()), id: \.offset) { idx, label in
                        VStack(spacing: 3) {
                            Capsule()
                                .fill(idx < activeStep ? model.accentColor.opacity(0.65) : idx == activeStep ? model.accentColor : Color.primary.opacity(0.12))
                                .frame(height: 4)
                            Text(label)
                                .dsFont(style: .caption2, weight: idx == activeStep ? .semibold : .regular).monospacedDigit()
                                .foregroundStyle(idx <= activeStep ? .primary : .secondary)
                        }
                    }
                }
            }
            if model.calibrationActive {
                HStack {
                    Button(model.calibration["paused"] as? Bool == true ? AppText.WidgetCalibration.resume : AppText.WidgetCalibration.pause) { Task { await model.backendSetting(["calibration", model.calibration["paused"] as? Bool == true ? "resume" : "pause"]) } }
                    Button(AppText.Common.stop) { Task { await model.backendSetting(["calibration", "cancel"]) } }
                }.disabled(model.busy || model.careValues["systemOverride"] as? Bool == true)
            } else { Button(AppText.WidgetCalibration.startCalibration) { confirming = true }.disabled(!model.ready || !model.capabilities.calibration || model.busy) }
        }.alert(AppText.WidgetCalibration.startCalibrationConfirmation, isPresented: $confirming) {
            Button(AppText.Common.cancel, role: .cancel) {}; Button(AppText.WidgetCalibration.start) { Task { await model.run(.init(action: .calibration)) } }
        } message: { Text(AppText.WidgetCalibration.keepThePowerAdapterConnectedTheFull) }
    }
}
