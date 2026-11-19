import SwiftUI
import AppKit

// MARK: - Motion

/// One place for the app's animation vocabulary. Every preset is short and only runs in response
/// to a user action or a value changing, so an idle app still costs nothing. The presets are
/// computed so the system Reduce Motion setting is honoured even at call sites that do not inject
/// the SwiftUI environment value (for example static transition definitions).
enum Motion {
    /// True when the user asked macOS to reduce motion. Read lazily so the current setting is used.
    static var reduced: Bool { NSWorkspace.shared.accessibilityDisplayShouldReduceMotion }

    static var tab: Animation { reduced ? .linear(duration: 0) : .snappy(duration: 0.28) }
    static var gentle: Animation { reduced ? .linear(duration: 0) : .easeInOut(duration: 0.22) }
    static var gauge: Animation { reduced ? .linear(duration: 0) : .spring(response: 0.45, dampingFraction: 0.8) }
    static var banner: Animation { reduced ? .linear(duration: 0) : .snappy(duration: 0.3) }

    enum Transition {
        static var banner: AnyTransition {
            reduced ? AnyTransition.opacity : AnyTransition.move(edge: .top).combined(with: .opacity)
        }
        static var page: AnyTransition {
            reduced
                ? AnyTransition.opacity
                : AnyTransition.asymmetric(
                    insertion: .move(edge: .top).combined(with: .opacity),
                    removal: .opacity
                )
        }
    }

    /// Respect the system Reduce Motion setting without spreading conditionals through the views.
    static func run(_ reduce: Bool, _ body: () -> Void) {
        if reduce || reduced { body() } else { withAnimation(tab, body) }
    }
}

/// Gives buttons a small springy press response. Plain style keeps the surrounding layout intact.
struct SpringButtonStyle: ButtonStyle {
    @Environment(\.accessibilityReduceMotion) private var reduce
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .opacity(configuration.isPressed ? 0.72 : 1)
            .scaleEffect(configuration.isPressed && !reduce ? 0.97 : 1)
            .animation(reduce ? nil : .snappy(duration: 0.14), value: configuration.isPressed)
    }
}

// MARK: - Reusable animated level bar

/// One polished progress bar shared by the charge-limit indicator and the energy-impact rows.
/// The fill and optional target marker animate together from a single equatable value (stacking two
/// `animation(value:)` modifiers on one view is fragile), and Reduce Motion removes the animation.
struct LevelBar: View {
    var fraction: Double
    var marker: Double? = nil
    var color: Color
    var height: CGFloat = 5
    var label: String = ""
    @Environment(\.accessibilityReduceMotion) private var reduce
    private struct Key: Equatable { let fraction: Double; let marker: Double? }
    var body: some View {
        let fill = min(1, max(0, fraction))
        GeometryReader { g in
            ZStack(alignment: .leading) {
                Capsule().fill(Color.primary.opacity(0.08)).frame(height: height)
                Capsule().fill(color.opacity(0.75))
                    .frame(width: g.size.width * CGFloat(fill), height: height)
                if let m = marker {
                    Rectangle().fill(color).frame(width: 2, height: height + 6)
                        .offset(x: g.size.width * CGFloat(min(1, max(0, m))) - 1)
                }
            }
        }
        .frame(height: height + (marker == nil ? 0 : 6))
        .animation(reduce ? nil : Motion.gentle, value: Key(fraction: fill, marker: marker))
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(label)
        .accessibilityHidden(label.isEmpty)
    }
}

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
        let grade = BatteryHealth.grade(maximumCapacity: health, cycles: cycles)
        let target = appeared && available ? Double(health) / 100 : 0
        CareCard(title: "Health at a Glance", symbol: "heart.circle.fill") {
            HStack(spacing: 18) {
                ZStack {
                    Circle().stroke(Color.primary.opacity(0.10), lineWidth: 9)
                    if available {
                        Circle()
                            .trim(from: 0, to: target)
                            .stroke(LinearGradient(gradient: Gradient(colors: [grade.color.opacity(0.55), grade.color]), startPoint: .bottomLeading, endPoint: .topTrailing),
                                    style: StrokeStyle(lineWidth: 9, lineCap: .round))
                            .rotationEffect(.degrees(-90))
                            .animation(reduce ? nil : Motion.gauge, value: target)
                    } else {
                        Circle().stroke(Color.secondary.opacity(0.25), style: StrokeStyle(lineWidth: 9, lineCap: .round))
                    }
                    VStack(spacing: 0) {
                        Text(available ? "\(health)%" : "—").font(.title2.weight(.semibold)).monospacedDigit()
                        Text("capacity").font(.caption2).foregroundStyle(.secondary)
                    }
                }.frame(width: 86, height: 86)
                VStack(alignment: .leading, spacing: 5) {
                    Label(available ? grade.title : "No health data", systemImage: available ? grade.symbol : "questionmark.circle")
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(available ? grade.color : .secondary)
                    Text("\(cycles) charge cycles").font(.caption).foregroundStyle(.secondary)
                    if !model.battery.condition.isEmpty { Text("macOS condition: \(model.battery.condition)").font(.caption).foregroundStyle(.secondary) }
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
            ? "Battery health \(health) percent, \(grade.title), \(cycles) charge cycles"
            : "Battery health data unavailable")
    }
}

// MARK: - Charge ring

/// A compact circular reading of where the battery is against its limit — the charge card's
/// equivalent of the health gauge. The dashed arc is the sailing band and the tick is the target.
/// Pure geometry keeps it cheap; Reduce Motion removes the sweep and tick movement.
struct ChargeRing: View {
    @ObservedObject var model: BatteryModel
    @Environment(\.accessibilityReduceMotion) private var reduce
    var size: CGFloat = 82
    private struct Key: Equatable { let percent: Int; let limit: Int; let lower: Int }
    var body: some View {
        let percent = min(100, max(0, model.battery.percent))
        let limit = Int(model.limit.rounded())
        let delta = model.config["lowerLimitDelta"] as? Int ?? 0
        let lower = max(20, limit - delta)
        let key = Key(percent: percent, limit: limit, lower: lower)
        let color = model.accentColor
        ZStack {
            Circle().stroke(Color.primary.opacity(0.10), lineWidth: 7)
            if let band = SailingBand.range(upper: Double(limit), delta: delta) {
                Circle()
                    .trim(from: CGFloat(band.lowerBound) / 100, to: CGFloat(band.upperBound) / 100)
                    .stroke(color.opacity(0.45), style: StrokeStyle(lineWidth: 7, lineCap: .butt, dash: [3, 3]))
                    .rotationEffect(.degrees(-90))
                    .animation(reduce ? nil : Motion.gentle, value: key)
            }
            Circle()
                .trim(from: 0, to: CGFloat(percent) / 100)
                .stroke(color, style: StrokeStyle(lineWidth: 7, lineCap: .round))
                .rotationEffect(.degrees(-90))
                .animation(reduce ? nil : Motion.gauge, value: key)
            ZStack {
                Rectangle().fill(Color.primary).frame(width: 2, height: 10)
                    .offset(y: -(size / 2 - 3))
            }
            .frame(width: size, height: size)
            .rotationEffect(.degrees(Double(limit) * 3.6))
            .animation(reduce ? nil : Motion.gentle, value: key)
            VStack(spacing: 0) {
                Text("\(percent)%").font(.title3.weight(.semibold)).monospacedDigit()
                Text("of \(limit)%").font(.caption2).foregroundStyle(.secondary)
            }
        }
        .frame(width: size, height: size)
        .accessibilityElement(children: .combine)
        .accessibilityLabel("Battery \(percent) percent, charge limit \(limit) percent" + (SailingBand.range(upper: Double(limit), delta: delta) != nil ? ", sailing from \(lower) percent" : ""))
    }
}

// MARK: - Active modes

/// The features currently owning charging are shown as small status chips. The ordering is pure and
/// checked, so the strip shows the most important mode first.
enum ActiveModes {
    static func keys(calibrating: Bool, heatHeld: Bool, topUp: Bool, discharging: Bool, sailing: Bool, paused: Bool, lowPower: Bool) -> [String] {
        var keys: [String] = []
        if calibrating { keys.append("calibration") }
        if heatHeld { keys.append("heat") }
        if topUp { keys.append("topUp") }
        if discharging { keys.append("discharge") }
        if sailing { keys.append("sailing") }
        if paused { keys.append("paused") }
        if lowPower { keys.append("lowPower") }
        return keys
    }
    static func title(_ key: String) -> String {
        switch key {
        case "calibration": return "Calibrating"; case "heat": return "Heat Protection"; case "topUp": return "Top Up"
        case "discharge": return "Discharging"; case "sailing": return "Sailing"; case "paused": return "Paused"; case "lowPower": return "Low Power"
        default: return key.capitalized
        }
    }
    static func symbol(_ key: String) -> String {
        switch key {
        case "calibration": return "slider.vertical.3"; case "heat": return "thermometer.sun"; case "topUp": return "plus.circle"
        case "discharge": return "battery.0percent"; case "sailing": return "paperplane"; case "paused": return "pause.circle"; case "lowPower": return "leaf"
        default: return "circle"
        }
    }
    static func color(_ key: String, accent: Color) -> Color {
        switch key {
        case "heat": return .orange; case "topUp": return .blue; case "discharge": return .orange
        case "calibration": return .purple; case "paused": return .secondary; default: return accent
        }
    }
}

struct ActiveModesStrip: View {
    @ObservedObject var model: BatteryModel
    @Environment(\.accessibilityReduceMotion) private var reduce
    var body: some View {
        let keys = ActiveModes.keys(
            calibrating: model.calibrationActive,
            heatHeld: model.care?.heatHeld == true,
            topUp: model.care?.topUp == true,
            discharging: model.care?.ownsAdapter == true,
            sailing: ChargePolicy.sailingActive(model.policyInputs),
            paused: model.care?.paused == true,
            lowPower: model.lowPowerBattery || model.lowPowerAdapter
        )
        if !keys.isEmpty {
            HStack(spacing: 8) {
                ForEach(keys, id: \.self) { key in
                    Label(ActiveModes.title(key), systemImage: ActiveModes.symbol(key))
                        .font(.caption.weight(.semibold))
                        .padding(.horizontal, 10).padding(.vertical, 5)
                        .background(ActiveModes.color(key, accent: model.accentColor).opacity(0.14), in: Capsule())
                        .foregroundStyle(ActiveModes.color(key, accent: model.accentColor))
                        .transition(reduce ? AnyTransition.opacity : .scale.combined(with: .opacity))
                }
            }
            .animation(reduce ? nil : Motion.gentle, value: keys)
            .accessibilityElement(children: .combine)
            .accessibilityLabel("Active modes: " + keys.map(ActiveModes.title).joined(separator: ", "))
        }
    }
}

// MARK: - Quick charge presets

enum ChargePreset: CaseIterable, Identifiable {
    case longevity, daily, full
    var id: Self { self }
    var target: Int { switch self { case .longevity: return 50; case .daily: return 80; case .full: return 100 } }
    var title: String { "\(target)%" }
    var caption: String { switch self { case .longevity: return "Storage"; case .daily: return "Everyday"; case .full: return "Travel" } }
}

/// One-tap charge limits for the three ways people actually use a Mac, with an animated selection.
struct ChargePresetBar: View {
    @ObservedObject var model: BatteryModel
    @Environment(\.accessibilityReduceMotion) private var reduce
    var body: some View {
        HStack(spacing: 8) {
            ForEach(ChargePreset.allCases) { preset in
                let selected = Int(model.limit) == preset.target
                let gated = preset.target < 80 && !model.state.preferences.allowBelow80
                Button {
                    Task { await model.run(.init(action: .setLimit, target: preset.target)) }
                } label: {
                    VStack(spacing: 1) {
                        Text(preset.title).font(.caption.weight(.semibold))
                        Text(preset.caption).font(.caption2).foregroundStyle(.secondary)
                    }.frame(maxWidth: .infinity).padding(.vertical, 6)
                    .background(selected ? model.accentColor.opacity(0.20) : Color.primary.opacity(0.05),
                                in: RoundedRectangle(cornerRadius: 9))
                    .overlay(RoundedRectangle(cornerRadius: 9).stroke(selected ? model.accentColor.opacity(0.6) : Color.clear, lineWidth: 1))
                    .animation(reduce ? nil : Motion.gentle, value: selected)
                }
                .buttonStyle(SpringButtonStyle())
                .disabled(gated)
                .accessibilityAddTraits(selected ? .isSelected : [])
                .help(gated ? "Enable charge limits below 80% in Charge Control first." : "Set the charge limit to \(preset.target)%")
            }
        }
    }
}
