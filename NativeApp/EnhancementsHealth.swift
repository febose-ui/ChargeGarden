import SwiftUI
import AppKit

// MARK: - Battery health

/// Pure grading rules so the health card can be checked without rendering SwiftUI.
enum BatteryHealth {
    enum Grade: String { case excellent, good, fair, poor
        var title: String { switch self { case .excellent: return "Excellent"; case .good: return "Good"; case .fair: return "Fair"; case .poor: return "Poor" } }
        var symbol: String { switch self { case .excellent, .good: return "checkmark.circle.fill"; case .fair: return "exclamationmark.circle.fill"; case .poor: return "xmark.circle.fill" } }
        var color: Color { switch self { case .excellent: return .green; case .good: return Color(red: 0.55, green: 0.85, blue: 0.45); case .fair: return .orange; case .poor: return .red } }
    }
    /// A zero reading means "no data", not a dead battery — never grade it as Poor.
    static func hasReading(maximumCapacity: Int, available: Bool) -> Bool { available && maximumCapacity > 0 }
    static func grade(maximumCapacity: Int, cycles: Int) -> Grade {
        if maximumCapacity >= 90 && cycles <= 600 { return .excellent }
        if maximumCapacity >= 80 { return .good }
        if maximumCapacity >= 70 { return .fair }
        return .poor
    }
}

/// Animated circular gauge for maximum capacity — the health summary front and centre.
struct BatteryHealthGauge: View {
    @ObservedObject var model: BatteryModel
    @Environment(\.accessibilityReduceMotion) private var reduce
    @State private var appeared = false
    var body: some View {
        let raw = model.battery.maximumHealth
        let available = BatteryHealth.hasReading(maximumCapacity: raw, available: model.battery.available)
        let health = min(100, max(0, raw))
        let cycles = model.battery.cycles
        let cyclesReported = model.battery.cycleCountReported
        let conditionReported = model.battery.conditionReported
        let grade = BatteryHealth.grade(maximumCapacity: health, cycles: cycles)
        let target = appeared && available ? Double(health) / 100 : 0
        let liveAnimate = model.uiVisible && !reduce
        CareCard(title: "Health at a Glance", symbol: "heart.circle.fill") {
            HStack(spacing: 18) {
                ZStack {
                    Circle().stroke(Color.primary.opacity(0.10), lineWidth: 9)
                    if available {
                        Circle()
                            .trim(from: 0, to: target)
                            .stroke(LinearGradient(gradient: Gradient(colors: [grade.color.opacity(0.45), grade.color]), startPoint: .bottomLeading, endPoint: .topTrailing),
                                    style: StrokeStyle(lineWidth: 9, lineCap: .round))
                            .rotationEffect(.degrees(-90))
                            .shadow(color: grade.color.opacity(liveAnimate ? 0.32 : 0), radius: 5)
                            .animation(reduce ? nil : Motion.gauge, value: target)
                        if target > 0.02 {
                            Circle()
                                .fill(.white.opacity(0.9))
                                .frame(width: 5, height: 5)
                                .shadow(color: grade.color, radius: 3)
                                .offset(y: -38.5)
                                .rotationEffect(.degrees(target * 360))
                                .animation(reduce ? nil : Motion.gauge, value: target)
                        }
                    } else {
                        Circle().stroke(Color.secondary.opacity(0.25), style: StrokeStyle(lineWidth: 9, lineCap: .round))
                    }
                    VStack(spacing: 0) {
                        Text(available ? "\(health)%" : "—")
                            .font(.title2.weight(.semibold)).monospacedDigit()
                            .contentTransition(.numericText())
                        Text("capacity").font(.caption2).foregroundStyle(.secondary)
                    }
                }.frame(width: 86, height: 86)
                VStack(alignment: .leading, spacing: 5) {
                    Label(available ? grade.title : "No health data", systemImage: available ? grade.symbol : "questionmark.circle")
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(available ? grade.color : .secondary)
                    Text(cyclesReported ? "\(cycles) charge cycles" : "Charge cycles not reported").font(.caption).foregroundStyle(.secondary)
                    if conditionReported { Text("macOS condition: \(model.battery.condition)").font(.caption).foregroundStyle(.secondary) }
                    if let last = model.milestones.lastFullCharge {
                        Text("Full charge \(last.formatted(.dateTime.month(.abbreviated).day().hour().minute()))")
                            .font(.caption2).foregroundStyle(.secondary)
                    }
                }
                Spacer(minLength: 0)
            }
        }
        .onAppear { appeared = true }
        .accessibilityElement(children: .combine)
        .accessibilityLabel(available
            ? "Battery health \(health) percent, \(grade.title)" + (cyclesReported ? ", \(cycles) charge cycles" : ", charge cycles not reported")
            : "Battery health data unavailable")
    }
}
