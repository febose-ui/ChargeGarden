import SwiftUI
import Charts
import AppKit

enum CalibrationPhaseProgress {
    static let labels = ["100%", "10%", "100%", "Limit"]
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
        CareCard(title: "Calibration Mode", symbol: "slider.vertical.3") {
            Text(model.calibrationActive ? model.calibrationPhaseTitle : "Charge fully → discharge to 10% → charge fully → return to limit").font(.caption).foregroundStyle(.secondary)
            if let activeStep {
                HStack(spacing: 4) {
                    ForEach(Array(CalibrationPhaseProgress.labels.enumerated()), id: \.offset) { idx, label in
                        VStack(spacing: 3) {
                            Capsule()
                                .fill(idx < activeStep ? model.accentColor.opacity(0.65) : idx == activeStep ? model.accentColor : Color.primary.opacity(0.12))
                                .frame(height: 4)
                            Text(label)
                                .font(.caption2.weight(idx == activeStep ? .semibold : .regular).monospacedDigit())
                                .foregroundStyle(idx <= activeStep ? .primary : .secondary)
                        }
                    }
                }
            }
            if model.calibrationActive {
                HStack {
                    Button(model.calibration["paused"] as? Bool == true ? "Resume" : "Pause") { Task { await model.backendSetting(["calibration", model.calibration["paused"] as? Bool == true ? "resume" : "pause"]) } }
                    Button("Stop") { Task { await model.backendSetting(["calibration", "cancel"]) } }
                }.disabled(model.busy || model.careValues["systemOverride"] as? Bool == true)
            } else { Button("Start Calibration…") { confirming = true }.disabled(!model.ready || !model.capabilities.calibration || model.busy) }
        }.alert("Start Calibration?", isPresented: $confirming) {
            Button("Cancel", role: .cancel) {}; Button("Start") { Task { await model.run(.init(action: .calibration)) } }
        } message: { Text("Keep the power adapter connected. The full cycle can take several hours.") }
    }
}
