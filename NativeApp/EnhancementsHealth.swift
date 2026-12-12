import SwiftUI
import AppKit

// MARK: - Battery health

/// Pure grading rules so the health card can be checked without rendering SwiftUI.
enum BatteryHealth {
    enum Grade: String { case excellent, good, fair, poor
        var title: String { switch self { case .excellent: return AppText.EnhancementsHealth.excellent; case .good: return AppText.EnhancementsHealth.good; case .fair: return AppText.EnhancementsHealth.fair; case .poor: return AppText.EnhancementsHealth.poor } }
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
struct BatteryHealthGauge: View, Equatable {
    /// Immutable scalar inputs for a slow-moving hardware card. Capturing them avoids rebuilding
    /// the gauge for percent/watts-only battery ticks while preserving exact invalidation for a
    /// real health, cycle, condition, milestone, language or visibility change.
    private let maximumHealthRaw: Int
    private let batteryAvailable: Bool
    private let cycleCount: Int
    private let cyclesReported: Bool
    private let conditionReported: Bool
    private let condition: String
    private let lastFullCharge: Date?
    private let copyLanguage: String
    private let uiVisible: Bool
    @Environment(\.accessibilityReduceMotionEffective) private var reduce
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.cardHue) private var cardHue
    @State private var appeared = false

    init(model: BatteryModel) {
        maximumHealthRaw = model.battery.maximumHealth
        batteryAvailable = model.battery.available
        cycleCount = model.battery.cycles
        cyclesReported = model.battery.cycleCountReported
        conditionReported = model.battery.conditionReported
        condition = model.battery.condition
        lastFullCharge = model.milestones.lastFullCharge
        copyLanguage = model.state.preferences.copyLanguage
        uiVisible = model.uiVisible
    }

    static func == (lhs: Self, rhs: Self) -> Bool {
        lhs.maximumHealthRaw == rhs.maximumHealthRaw && lhs.batteryAvailable == rhs.batteryAvailable &&
        lhs.cycleCount == rhs.cycleCount && lhs.cyclesReported == rhs.cyclesReported &&
        lhs.conditionReported == rhs.conditionReported && lhs.condition == rhs.condition &&
        lhs.lastFullCharge == rhs.lastFullCharge && lhs.copyLanguage == rhs.copyLanguage && lhs.uiVisible == rhs.uiVisible
    }

    var body: some View {
        let raw = maximumHealthRaw
        let available = BatteryHealth.hasReading(maximumCapacity: raw, available: batteryAvailable)
        let health = min(100, max(0, raw))
        let cycles = cycleCount
        let grade = BatteryHealth.grade(maximumCapacity: health, cycles: cycles)
        let target = appeared && available ? Double(health) / 100 : 0
        let liveAnimate = uiVisible && !reduce
        let dark = colorScheme == .dark
        // The arc is the value, so it must read against the card at 3:1. The raw grade colours
        // measure 1.6–2.4:1 on light cards; the readable path deepens them only as far as needed.
        let ringCard = Contrast.cardBackground(hue: cardHue, dark: dark)
        let ring = Contrast.readable(Contrast.RGB(grade.color), on: ringCard, minimum: Contrast.graphic, dark: dark).color
        CareCard(title: AppText.EnhancementsHealth.healthAtAGlance, symbol: "heart.circle.fill") {
            HStack(spacing: 18) {
                ZStack {
                    Circle().stroke(Color.primary.opacity(0.10), lineWidth: 9)
                    if available {
                        Circle()
                            .trim(from: 0, to: target)
                            .stroke(ring, style: StrokeStyle(lineWidth: 9, lineCap: .round))
                            .rotationEffect(.degrees(-90))
                            .shadow(color: ring.opacity(liveAnimate ? 0.32 : 0), radius: 5)
                            .animation(reduce ? nil : Motion.gauge, value: target)
                        if target > 0.02 {
                            Circle()
                                .fill(.white.opacity(0.9))
                                .frame(width: 5, height: 5)
                                .shadow(color: ring, radius: 3)
                                .offset(y: -38.5)
                                .rotationEffect(.degrees(target * 360))
                                .animation(reduce ? nil : Motion.gauge, value: target)
                        }
                    } else {
                        // No reading yet: the same dashed neutral ring as the charge ring, never a
                        // solid grey donut that could be mistaken for a complete 100% arc.
                        Circle()
                            .stroke(Color.secondary.opacity(0.45), style: StrokeStyle(lineWidth: 9, lineCap: .butt, dash: [2, 6]))
                            .rotationEffect(.degrees(-90))
                    }
                    VStack(spacing: DS.Space.none) {
                        Text(available ? DisplayFormat.percent(Double(health)) : "—")
                            .dsFont(style: .title2, weight: .semibold).monospacedDigit()
                            .contentTransition(.numericTextUnlessReduced(reduce))
                        Text(AppText.EnhancementsHealth.capacityLabel).dsFont(style: .caption2).foregroundStyle(.secondary)
                    }
                }.frame(width: 86, height: 86)
                VStack(alignment: .leading, spacing: 5) {
                    Label(available ? grade.title : AppText.EnhancementsHealth.noHealthData, systemImage: available ? grade.symbol : "questionmark.circle")
                        .dsFont(style: .subheadline, weight: .semibold)
                        // Coloured small text on the card goes through the contrast-checked ink
                        // path: the raw "good" green is a light fill colour, illegible on light cards.
                        .foregroundStyle(available ? Contrast.ink(grade.color, on: Contrast.card(dark: colorScheme == .dark), dark: colorScheme == .dark).color : .secondary)
                    Text(cyclesReported ? AppText.EnhancementsHealth.chargeCycles(cycles) : AppText.EnhancementsHealth.chargeCyclesNotReported).dsFont(style: .caption).foregroundStyle(.secondary)
                    if conditionReported { Text(AppText.EnhancementsHealth.macOSCondition(condition)).dsFont(style: .caption).foregroundStyle(.secondary) }
                    if let last = lastFullCharge {
                        Text(AppText.EnhancementsHealth.fullCharge(last))
                            .dsFont(style: .caption2).foregroundStyle(.secondary)
                    }
                }
                Spacer(minLength: 0)
            }
        }
        .onAppear { appeared = true }
        .accessibilityElement(children: .combine)
        .accessibilityLabel(available
            ? AppText.EnhancementsHealth.accessibility(health: health, grade: grade.title, cycles: cycles, cyclesReported: cyclesReported)
            : AppText.EnhancementsHealth.batteryHealthDataUnavailable)
    }
}
