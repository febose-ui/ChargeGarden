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
    static var handle: Animation { reduced ? .linear(duration: 0) : .snappy(duration: 0.25) }
    static var press: Animation { reduced ? .linear(duration: 0) : .snappy(duration: 0.14) }

    enum Transition {
        static var banner: AnyTransition {
            reduced ? AnyTransition.opacity : AnyTransition.move(edge: .top).combined(with: .opacity)
        }
        static var page: AnyTransition {
            reduced
                ? AnyTransition.opacity
                : AnyTransition.asymmetric(
                    insertion: .opacity.combined(with: .offset(y: 8)).combined(with: .scale(scale: 0.992, anchor: .top)),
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
            .animation(reduce ? nil : Motion.press, value: configuration.isPressed)
    }
}

// MARK: - Reusable animated level bar & battery

/// Pure visual mode mapping for battery animations, separated for unit checks.
enum BatteryVisualMode: Equatable {
    case charging, holding, discharging

    static func resolve(state: ChargePolicy.LiveState, topUp: Bool, calibrating: Bool) -> BatteryVisualMode {
        if topUp || state == .charging || calibrating { return .charging }
        if state == .holding { return .holding }
        return .discharging
    }

    var cycleSeconds: Double {
        switch self {
        case .charging: return 2.2
        case .holding: return 3.8
        case .discharging: return 3.0
        }
    }
}

/// Adaptive animation pacing that keeps active motion fluid while cutting unnecessary GPU/CPU
/// wakeups when holding/discharging or when macOS Low Power Mode is active.
enum BatteryAnimationPacing {
    static func interval(mode: BatteryVisualMode, lowPower: Bool, active: Bool) -> Double? {
        guard active else { return nil }
        if lowPower {
            return mode == .charging ? (1.0 / 12.0) : nil
        }
        switch mode {
        case .charging: return 1.0 / 24.0
        case .discharging: return 1.0 / 12.0
        case .holding: return 1.0 / 8.0
        }
    }

    static func flowInterval(lowPower: Bool, active: Bool, anyFlow: Bool) -> Double? {
        guard active && anyFlow else { return nil }
        return lowPower ? (1.0 / 12.0) : (1.0 / 24.0)
    }
}

/// Animatable Canvas wrapper so live level and target pin glide with spring inertia instead
/// of jumping between discrete ticks inside `Canvas`.
private struct AnimatedBatteryCanvas: View, Animatable {
    var fillFraction: Double
    var limitFraction: Double
    var sailingLower: Double?
    var mode: BatteryVisualMode
    var activeColor: Color
    var liveAnimate: Bool

    var animatableData: AnimatablePair<Double, Double> {
        get { AnimatablePair(fillFraction, limitFraction) }
        set {
            fillFraction = newValue.first
            limitFraction = newValue.second
        }
    }

    var body: some View {
        let stepInterval = BatteryAnimationPacing.interval(mode: mode, lowPower: ProcessInfo.processInfo.isLowPowerModeEnabled, active: liveAnimate)
        let running = stepInterval != nil
        TimelineView(.animation(minimumInterval: stepInterval ?? 1.0, paused: !running)) { timeline in
            let t = running ? timeline.date.timeIntervalSinceReferenceDate : 0
            Canvas { context, size in
                let w = size.width
                let h = size.height
                let corner = min(h * 0.36, 7)
                let shellRect = CGRect(x: 0, y: 0, width: w, height: h)
                let shellPath = RoundedRectangle(cornerRadius: corner).path(in: shellRect)
                let insetRect = shellRect.insetBy(dx: 1.5, dy: 1.5)

                // Subtle recessed shell background and quartile scale hairlines
                context.fill(shellPath, with: .color(Color.primary.opacity(0.08)))
                for q in [0.25, 0.5, 0.75] {
                    let qx = insetRect.minX + insetRect.width * CGFloat(q)
                    var tick = Path()
                    tick.move(to: CGPoint(x: qx, y: 2.5))
                    tick.addLine(to: CGPoint(x: qx, y: h - 2.5))
                    context.stroke(tick, with: .color(Color.primary.opacity(0.08)), lineWidth: 0.75)
                }

                // Sailing range band and lower threshold tick inside the battery
                if let lower = sailingLower {
                    let lowX = max(insetRect.minX + 1, min(insetRect.maxX - 1, w * CGFloat(min(1, max(0, lower / 100)))))
                    let highX = w * CGFloat(limitFraction)
                    if highX > lowX {
                        let bandRect = CGRect(x: lowX, y: 1.5, width: highX - lowX, height: h - 3)
                        context.fill(Path(bandRect), with: .color(activeColor.opacity(0.16)))
                        var lowerTick = Path()
                        lowerTick.move(to: CGPoint(x: lowX, y: 2))
                        lowerTick.addLine(to: CGPoint(x: lowX, y: h - 2))
                        context.stroke(lowerTick, with: .color(activeColor.opacity(0.7)),
                                       style: StrokeStyle(lineWidth: 1, lineCap: .round, dash: [2, 2]))
                    }
                }

                // Clip liquid contents inside the battery interior
                let innerPath = RoundedRectangle(cornerRadius: max(2, corner - 1.5)).path(in: insetRect)
                context.drawLayer { layer in
                    layer.clip(to: innerPath)
                    let fillW = insetRect.width * CGFloat(fillFraction)
                    if fillW > 0.5 {
                        let taper: CGFloat = (fillFraction > 0.03 && fillFraction < 0.99) ? 1.0 : 0.25
                        let edgeX = insetRect.minX + fillW
                        let steps = 24

                        func wavePath(amp: CGFloat, phase: Double, freqOffset: CGFloat = 0) -> (path: Path, crest: Path) {
                            var body = Path()
                            var crest = Path()
                            body.move(to: CGPoint(x: insetRect.minX, y: insetRect.minY))
                            for i in 0...steps {
                                let frac = CGFloat(i) / CGFloat(steps)
                                let y = insetRect.minY + frac * insetRect.height
                                let ripple = sin(frac * (.pi * 2.2 + freqOffset) + phase) * amp * 0.65
                                    + cos(frac * .pi * 3.6 - phase * 0.85) * amp * 0.35
                                let x = max(insetRect.minX, min(insetRect.maxX, edgeX + ripple * taper))
                                let pt = CGPoint(x: x, y: y)
                                body.addLine(to: pt)
                                if i == 0 { crest.move(to: pt) } else { crest.addLine(to: pt) }
                            }
                            body.addLine(to: CGPoint(x: insetRect.minX, y: insetRect.maxY))
                            body.closeSubpath()
                            return (body, crest)
                        }

                        // Secondary depth wave behind primary meniscus while actively animating
                        if liveAnimate && taper > 0.4 {
                            let backAmp: CGFloat = mode == .charging ? 3.2 : mode == .discharging ? 2.2 : 1.1
                            let backPhase = t * (mode == .charging ? -3.4 : mode == .discharging ? -2.0 : -1.2) + 1.4
                            let back = wavePath(amp: backAmp, phase: backPhase, freqOffset: 0.7).path
                            layer.fill(back, with: .color(activeColor.opacity(0.35)))
                        }

                        let waveAmp: CGFloat = liveAnimate ? (mode == .charging ? 2.8 : mode == .discharging ? 1.9 : 0.9) : 0
                        let phase = t * (mode == .charging ? 4.8 : mode == .discharging ? 2.6 : 1.5)
                        let primary = wavePath(amp: waveAmp, phase: phase)
                        let liquid = primary.path

                        let baseGradient = Gradient(colors: [
                            activeColor.opacity(0.66),
                            activeColor.opacity(0.88),
                            activeColor
                        ])
                        layer.fill(liquid, with: .linearGradient(baseGradient,
                                                                 startPoint: CGPoint(x: insetRect.minX, y: insetRect.midY),
                                                                 endPoint: CGPoint(x: insetRect.minX + fillW, y: insetRect.midY)))

                        // Subtle horizontal internal fluid caustic waves across the whole filled body
                        if liveAnimate && fillW > 12 {
                            let drift = CGFloat(sin(t * (mode == .charging ? 2.8 : 1.4))) * (fillW * 0.08)
                            let caustic = Gradient(colors: [.clear, .white.opacity(mode == .charging ? 0.16 : 0.09), .clear])
                            layer.fill(liquid, with: .linearGradient(caustic,
                                                                     startPoint: CGPoint(x: insetRect.minX + fillW * 0.25 + drift, y: insetRect.minY),
                                                                     endPoint: CGPoint(x: insetRect.minX + fillW * 0.75 + drift, y: insetRect.maxY)))
                        }

                        // Subtle top specular highlight for glass depth
                        let topGloss = Gradient(colors: [.white.opacity(0.26), .clear])
                        layer.fill(liquid, with: .linearGradient(topGloss,
                                                                 startPoint: CGPoint(x: insetRect.midX, y: insetRect.minY),
                                                                 endPoint: CGPoint(x: insetRect.midX, y: insetRect.minY + insetRect.height * 0.48)))

                        // Crisp luminous meniscus line along the liquid edge
                        if fillFraction > 0.02 && fillFraction < 0.99 {
                            layer.stroke(primary.crest, with: .color(.white.opacity(mode == .charging ? 0.65 : 0.42)), lineWidth: 1.3)
                        }

                        // Travelling energy shimmer & micro-bubbles when charging, reverse drain when discharging
                        if liveAnimate && mode == .charging {
                            let cycle = (t / mode.cycleSeconds).truncatingRemainder(dividingBy: 1)
                            let sweepX = insetRect.minX - 28 + (fillW + 56) * CGFloat(cycle)
                            let shimmer = Gradient(colors: [.clear, .white.opacity(0.42), .clear])
                            layer.fill(liquid, with: .linearGradient(shimmer,
                                                                     startPoint: CGPoint(x: sweepX - 26, y: insetRect.minY),
                                                                     endPoint: CGPoint(x: sweepX + 26, y: insetRect.maxY)))

                            if fillW > 18 {
                                for idx in 0..<6 {
                                    let seed = Double(idx) * 0.19
                                    let speed = 0.55 + Double(idx % 3) * 0.18
                                    let progress = (t * speed + seed).truncatingRemainder(dividingBy: 1)
                                    let xFrac = CGFloat(0.10 + 0.80 * ((Double(idx) * 0.31 + sin(progress * .pi) * 0.09).truncatingRemainder(dividingBy: 1)))
                                    let px = insetRect.minX + fillW * xFrac
                                    let py = insetRect.maxY - CGFloat(progress) * insetRect.height
                                    let alpha = sin(progress * .pi) * 0.68
                                    let r: CGFloat = idx.isMultiple(of: 2) ? 1.7 : 1.15
                                    layer.fill(Path(ellipseIn: CGRect(x: px - r, y: py - r, width: r * 2, height: r * 2)),
                                               with: .color(.white.opacity(alpha)))
                                }
                            }
                        } else if liveAnimate && mode == .discharging {
                            let cycle = 1 - (t / mode.cycleSeconds).truncatingRemainder(dividingBy: 1)
                            let sweepX = insetRect.minX - 24 + (fillW + 48) * CGFloat(cycle)
                            let drain = Gradient(colors: [.clear, .white.opacity(0.24), .clear])
                            layer.fill(liquid, with: .linearGradient(drain,
                                                                     startPoint: CGPoint(x: sweepX - 22, y: insetRect.minY),
                                                                     endPoint: CGPoint(x: sweepX + 22, y: insetRect.maxY)))
                        } else if liveAnimate && mode == .holding {
                            let pulse = 0.07 + 0.12 * (0.5 + 0.5 * sin(t * 2.1))
                            layer.fill(liquid, with: .color(.white.opacity(pulse)))
                        }
                    }
                }

                // Target limit marker pin
                let targetX = max(insetRect.minX + 1, min(insetRect.maxX - 1, w * CGFloat(limitFraction)))
                let pinGlow = liveAnimate && mode == .holding ? 0.62 + 0.34 * (0.5 + 0.5 * sin(t * 2.5)) : 0.90
                let pinRect = CGRect(x: targetX - 1, y: 1, width: 2, height: h - 2)
                context.fill(RoundedRectangle(cornerRadius: DS.Radius.hairline).path(in: pinRect), with: .color(.primary.opacity(pinGlow)))

                // Crisp outer border (soft accent pulse while actively charging)
                let borderPulse = (liveAnimate && mode == .charging) ? (0.35 + 0.25 * (0.5 + 0.5 * sin(t * 3.2))) : 0.24
                let borderColor = (liveAnimate && mode == .charging) ? activeColor.opacity(borderPulse) : Color.primary.opacity(0.24)
                context.stroke(shellPath, with: .color(borderColor), lineWidth: 1)
            }
        }
    }
}

enum BatteryBarLayout {
    // The battery silhouette has its own sub-grid: these tiny insets position text inside a
    // fixed-height pictogram, so they are component geometry rather than shared page spacing.
    static let inlineHorizontalInset: CGFloat = 5
    static let inlinePillFillThreshold = 0.12
    static let inlineFilledHorizontalInset: CGFloat = 6
    static let inlineEmptyHorizontalInset: CGFloat = 2
    static let inlineVerticalInset: CGFloat = 1.5
    static let badgeHorizontalInset: CGFloat = 5
    static let badgeCompactHorizontalInset: CGFloat = 4
    static let badgeVerticalInset: CGFloat = 1
    /// Inline battery text is redundant with the surrounding readouts. Once accessibility text
    /// would no longer fit inside the fixed-height bar, the bar stays graphical instead of clipping it.
    static func inlineTextFits(typeScale: CGFloat, compact: Bool) -> Bool {
        let base: CGFloat = compact ? 10 : 11
        let height: CGFloat = compact ? 24 : 18
        let fits = base * typeScale + 3 <= height
        // In the compact popover the labels are redundant with the header and target field, so
        // they leave at accessibility sizes even before their vertical fit becomes marginal.
        return fits && (!compact || typeScale <= 1.2)
    }
}

/// Sleek animated battery pill with a liquid meniscus wave, energy shimmer, sailing band, and target pin.
/// Animation runs only while `animate` is true and Reduce Motion is off, costing zero CPU when hidden.
struct AnimatedBatteryBar: View {
    var percent: Int
    var limit: Double
    var sailingLower: Double? = nil
    var mode: BatteryVisualMode
    var color: Color
    var animate: Bool
    var height: CGFloat = 18
    var compact: Bool = false
    var available = true
    var powerSourceKnown = true
    @Environment(\.accessibilityReduceMotion) private var reduce
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize

    private struct Key: Equatable { let percent: Int; let limit: Double; let lower: Double?; let mode: BatteryVisualMode }

    var body: some View {
        let clamped = min(100, max(0, percent))
        let fillFraction = available ? Double(clamped) / 100 : 0
        let limitFraction = min(1, max(0, limit / 100))
        let activeColor: Color = mode == .discharging ? .orange : color
        let key = Key(percent: clamped, limit: limit, lower: sailingLower, mode: mode)
        let liveAnimate = animate && !reduce && available && powerSourceKnown

        HStack(spacing: 2) {
            ZStack(alignment: .leading) {
                AnimatedBatteryCanvas(
                    fillFraction: fillFraction,
                    limitFraction: limitFraction,
                    sailingLower: sailingLower,
                    mode: mode,
                    activeColor: activeColor,
                    liveAnimate: liveAnimate
                )

                // Compact live percentage + icon badge inside the battery bar. At very large
                // accessibility text sizes these redundant labels step out rather than clipping.
                if BatteryBarLayout.inlineTextFits(typeScale: DS.Font.typeScale(dynamicTypeSize), compact: compact) {
                    HStack(spacing: 4) {
                        HStack(spacing: 3.5) {
                            Image(systemName: available && powerSourceKnown ? (mode == .charging ? "bolt.fill" : mode == .holding ? "pause.fill" : "arrow.down.right") : "battery.50percent")
                                .dsFont(size: compact ? DS.Font.batteryIconCompactSize : DS.Font.batteryIconSize, weight: .bold)
                                .symbolEffect(.pulse, options: .repeating, isActive: liveAnimate && mode == .charging)
                            Text(BatteryReadoutCopy.percentageText(percent: clamped, available: available))
                                .dsFont(size: compact ? DS.Font.batteryValueCompactSize : DS.Font.batteryValueSize, weight: .semibold, design: .rounded)
                                .monospacedDigit()
                                .contentTransition(.numericText())
                        }
                        .foregroundStyle(fillFraction > BatteryBarLayout.inlinePillFillThreshold ? .white : .primary)
                        .padding(.horizontal, fillFraction > BatteryBarLayout.inlinePillFillThreshold ? BatteryBarLayout.inlineFilledHorizontalInset : BatteryBarLayout.inlineEmptyHorizontalInset)
                        .padding(.vertical, BatteryBarLayout.inlineVerticalInset)
                        .background(fillFraction > BatteryBarLayout.inlinePillFillThreshold ? Color.black.opacity(0.36) : Color.clear, in: Capsule())
                        .overlay(Capsule().stroke(fillFraction > BatteryBarLayout.inlinePillFillThreshold ? Color.white.opacity(0.20) : Color.clear, lineWidth: 0.5))

                        Spacer()
                        if !compact {
                            Text("Limit \(Int(limit.rounded()))%")
                                .dsFont(size: DS.Font.batteryBadgeSize, weight: .medium)
                                .monospacedDigit()
                                .foregroundStyle(.secondary)
                                .padding(.horizontal, BatteryBarLayout.badgeHorizontalInset)
                                .padding(.vertical, BatteryBarLayout.badgeVerticalInset)
                                .background(Color.primary.opacity(0.06), in: Capsule())
                        } else {
                            Text(sailingLower.map { "\(Int($0.rounded()))–\(Int(limit.rounded()))%" } ?? "Limit \(Int(limit.rounded()))%")
                                .dsFont(size: DS.Font.batteryBadgeCompactSize, weight: .medium)
                                .monospacedDigit()
                                .foregroundStyle(.secondary)
                                .padding(.horizontal, BatteryBarLayout.badgeCompactHorizontalInset)
                                .padding(.vertical, BatteryBarLayout.badgeVerticalInset)
                                .background(Color.primary.opacity(0.06), in: Capsule())
                        }
                    }
                    .padding(.horizontal, BatteryBarLayout.inlineHorizontalInset)
                }
            }
            .frame(height: height)
            .animation(reduce ? nil : Motion.gauge, value: key)

            // Battery positive terminal nub
            RoundedRectangle(cornerRadius: DS.Radius.terminal)
                .fill(Color.primary.opacity(0.28))
                .frame(width: 3, height: max(6, height * 0.44))
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(BatteryReadoutCopy.chargeLevelAccessibility(percent: clamped, target: Int(limit.rounded()), available: available))
    }
}

/// One polished progress bar shared by the charge-limit indicator and the energy-impact rows.
/// The fill and optional target marker animate together from a single equatable value (stacking two
/// `animation(value:)` modifiers on one view is fragile), and Reduce Motion removes the animation.
struct LevelBar: View {
    var fraction: Double
    var marker: Double? = nil
    var color: Color
    var height: CGFloat = 5
    var label: String = ""
    /// No successful reading exists yet. Draw a hatched placeholder instead of an empty fill,
    /// which would look like a real 0%; the target marker still shows the configured value.
    var unknown: Bool = false
    @Environment(\.accessibilityReduceMotion) private var reduce
    private struct Key: Equatable { let fraction: Double; let marker: Double?; let unknown: Bool }
    var body: some View {
        let fill = min(1, max(0, fraction))
        GeometryReader { g in
            ZStack(alignment: .leading) {
                Capsule().fill(Color.primary.opacity(0.08)).frame(height: height)
                if unknown {
                    UnknownBarFill(height: height)
                } else {
                    Capsule().fill(color.opacity(0.75))
                        .frame(width: g.size.width * CGFloat(fill), height: height)
                }
                if let m = marker {
                    Rectangle().fill(color).frame(width: 2, height: height + 6)
                        .offset(x: g.size.width * CGFloat(min(1, max(0, m))) - 1)
                }
            }
        }
        .frame(height: height + (marker == nil ? 0 : 6))
        .animation(reduce ? nil : Motion.gentle, value: Key(fraction: fill, marker: marker, unknown: unknown))
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(label)
        .accessibilityHidden(label.isEmpty)
    }
}

/// A faint neutral fill with diagonal hatching: visibly "not measured", never an empty bar.
private struct UnknownBarFill: View {
    var height: CGFloat
    var body: some View {
        Canvas { context, size in
            var path = Path()
            let spacing: CGFloat = 5
            var x = -size.height
            while x < size.width + size.height {
                path.move(to: CGPoint(x: x, y: size.height))
                path.addLine(to: CGPoint(x: x + size.height, y: 0))
                x += spacing
            }
            context.stroke(path, with: .color(.secondary.opacity(0.35)), lineWidth: 1)
        }
        .background(Capsule().fill(Color.secondary.opacity(0.10)))
        .clipShape(Capsule())
        .frame(height: height)
        .accessibilityHidden(true)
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

// MARK: - Charge ring

/// A compact circular reading of where the battery is against its limit — the charge card's
/// equivalent of the health gauge. The dashed arc is the sailing band, the tick is the target,
/// and an orbiting energy pulse animates along the arc when visible.
struct ChargeRing: View {
    @ObservedObject var model: BatteryModel
    @Environment(\.accessibilityReduceMotion) private var reduce
    var size: CGFloat = 82
    /// The hero passes the state colour; elsewhere the ring keeps the app accent.
    var tint: Color? = nil
    var readout: ChargeLevelReadout { model.chargeLevelReadout }
    private struct Key: Equatable { let percent: Int; let limit: Int; let lower: Int; let available: Bool; let mode: BatteryVisualMode }
    var body: some View {
        let readout = self.readout
        let percent = min(100, max(0, readout.percent))
        let limit = readout.target
        let lower = readout.sailingLower ?? limit
        let mode = BatteryVisualMode.resolve(state: model.liveState, topUp: model.care?.topUp == true, calibrating: model.calibrationActive)
        let key = Key(percent: percent, limit: limit, lower: lower, available: readout.available, mode: mode)
        let color: Color = mode == .discharging ? Hue.power : (tint ?? model.accentColor)
        let liveAnimate = model.uiVisible && !reduce && !model.powerSourceReadout.isNeutral
        let frac = CGFloat(percent) / 100
        let radius = (size - 7) / 2

        ZStack {
            Circle().stroke(Color.primary.opacity(0.10), lineWidth: 7)
            if let sailingLower = readout.sailingLower {
                Circle()
                    .trim(from: CGFloat(sailingLower) / 100, to: CGFloat(limit) / 100)
                    .stroke(color.opacity(0.42), style: StrokeStyle(lineWidth: 7, lineCap: .butt, dash: [3, 3]))
                    .rotationEffect(.degrees(-90))
                    .animation(reduce ? nil : Motion.gentle, value: key)
            }
            if readout.available {
                let stepInterval = BatteryAnimationPacing.interval(mode: mode, lowPower: ProcessInfo.processInfo.isLowPowerModeEnabled, active: liveAnimate)
                let running = stepInterval != nil
                TimelineView(.animation(minimumInterval: stepInterval ?? 1.0, paused: !running)) { timeline in
                    let t = running ? timeline.date.timeIntervalSinceReferenceDate : 0
                    let pulse = 0.5 + 0.5 * sin(t * (mode == .charging ? 4.4 : 2.3))
                    ZStack {
                        Circle()
                            .trim(from: 0, to: frac)
                            .stroke(
                                AngularGradient(
                                    gradient: Gradient(colors: [color.opacity(0.55), color, color.opacity(0.95)]),
                                    center: .center,
                                    startAngle: .degrees(-90),
                                    endAngle: .degrees(-90 + Double(percent) * 3.6)
                                ),
                                style: StrokeStyle(lineWidth: 7, lineCap: .round)
                            )
                            .rotationEffect(.degrees(-90))
                            .shadow(color: color.opacity(liveAnimate ? (0.24 + 0.28 * pulse) : 0), radius: mode == .charging ? 6 : 3.5)
                            .animation(reduce ? nil : Motion.gauge, value: key)

                        // Orbiting shimmer arc along the active segment (forward charging or slow reverse drain)
                        if liveAnimate && frac > 0.08 {
                            if mode == .charging {
                                let sweep = (t / mode.cycleSeconds).truncatingRemainder(dividingBy: 1)
                                let span = min(frac * 0.34, 0.15)
                                let head = CGFloat(sweep) * frac
                                let tail = max(0, head - span)
                                Circle()
                                    .trim(from: tail, to: head)
                                    .stroke(Color.white.opacity(0.75), style: StrokeStyle(lineWidth: 4, lineCap: .round))
                                    .rotationEffect(.degrees(-90))
                            } else if mode == .discharging {
                                let sweep = 1 - (t / mode.cycleSeconds).truncatingRemainder(dividingBy: 1)
                                let span = min(frac * 0.25, 0.11)
                                let head = CGFloat(sweep) * frac
                                let tail = max(0, head - span)
                                Circle()
                                    .trim(from: tail, to: head)
                                    .stroke(Color.white.opacity(0.45), style: StrokeStyle(lineWidth: 3.5, lineCap: .round))
                                    .rotationEffect(.degrees(-90))
                            }
                        }

                        // Glowing tip orb on the charge arc
                        if frac > 0.02 {
                            let haloSize: CGFloat = liveAnimate ? (8 + 3.5 * pulse) : 5
                            Circle()
                                .fill(color.opacity(liveAnimate ? 0.25 + 0.22 * pulse : 0))
                                .frame(width: haloSize, height: haloSize)
                                .offset(y: -radius)
                                .rotationEffect(.degrees(Double(percent) * 3.6))
                                .animation(reduce ? nil : Motion.gauge, value: key)
                            Circle()
                                .fill(Color.white.opacity(liveAnimate ? 0.78 + 0.22 * pulse : 0.85))
                                .frame(width: mode == .charging && liveAnimate ? 5 + 1.5 * pulse : 4.5,
                                       height: mode == .charging && liveAnimate ? 5 + 1.5 * pulse : 4.5)
                                .shadow(color: color, radius: liveAnimate ? 4 : 1)
                                .offset(y: -radius)
                                .rotationEffect(.degrees(Double(percent) * 3.6))
                                .animation(reduce ? nil : Motion.gauge, value: key)
                        }
                    }
                }
            } else {
                // No reading yet: a dashed neutral ring, never a real empty 0% arc.
                Circle()
                    .trim(from: 0, to: 1)
                    .stroke(Color.secondary.opacity(0.45), style: StrokeStyle(lineWidth: 7, lineCap: .butt, dash: [2, 6]))
                    .rotationEffect(.degrees(-90))
                    .animation(reduce ? nil : Motion.gentle, value: key)
            }

            // Target limit tick
            ZStack {
                Capsule().fill(Color.primary).frame(width: 2.5, height: 11)
                    .offset(y: -(size / 2 - 3))
            }
            .frame(width: size, height: size)
            .rotationEffect(.degrees(Double(limit) * 3.6))
            .animation(reduce ? nil : Motion.gauge, value: key)

            VStack(spacing: 0) {
                Text(readout.percentageText)
                    .font(size > 100 ? .system(size: size * 0.24, weight: .bold, design: .rounded).monospacedDigit() : .title3.weight(.semibold).monospacedDigit())
                    .contentTransition(.numericText())
                Text(readout.ringTargetText).font(size > 100 ? .caption : .caption2).foregroundStyle(.secondary)
            }
        }
        .frame(width: size, height: size)
        .accessibilityElement(children: .combine)
        .accessibilityLabel(readout.ringAccessibility)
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
        case "heat": return Hue.heat; case "topUp": return Hue.charge; case "discharge": return Hue.power
        case "calibration": return Hue.cycles; case "paused": return Hue.settings
        case "sailing": return Hue.time; case "lowPower": return Hue.power
        default: return accent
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
            ViewThatFits(in: .horizontal) {
                HStack(spacing: DS.Space.s) {
                    ForEach(keys, id: \.self) { chip($0) }
                }
                VStack(alignment: .leading, spacing: DS.Space.s) {
                    ForEach(keys, id: \.self) { chip($0) }
                }
            }
            .animation(reduce ? nil : Motion.gentle, value: keys)
            .accessibilityElement(children: .combine)
            .accessibilityLabel("Active modes: " + keys.map(ActiveModes.title).joined(separator: ", "))
        }
    }

    @ViewBuilder private func chip(_ key: String) -> some View {
        let chip = Contrast.solid(Contrast.RGB(ActiveModes.color(key, accent: model.accentColor)), minimum: Contrast.text)
        Label(ActiveModes.title(key), systemImage: ActiveModes.symbol(key))
            .dsFont(size: DS.Font.captionSize, weight: .bold)
            .fixedSize(horizontal: false, vertical: true)
            .padding(.horizontal, DS.Inset.chipHorizontal).padding(.vertical, DS.Inset.chipVertical)
            .foregroundStyle(chip.ink.color)
            .background(LinearGradient(colors: [chip.fill.color, Hue.deep(chip.fill.color)], startPoint: .top, endPoint: .bottom), in: Capsule())
            .shadow(color: chip.fill.color.opacity(0.3), radius: 3, y: 1)
            .transition(reduce ? AnyTransition.opacity : .scale.combined(with: .opacity))
    }
}

// MARK: - Quick charge presets

enum ChargePreset: CaseIterable, Identifiable {
    case longevity, daily, full
    var id: Self { self }
    var target: Int { switch self { case .longevity: return 50; case .daily: return 80; case .full: return 100 } }
    var title: String { "\(target)%" }
    var caption: String { switch self { case .longevity: return "Storage"; case .daily: return "Everyday"; case .full: return "Travel" } }
    var symbol: String { switch self { case .longevity: return "leaf.fill"; case .daily: return "sun.max.fill"; case .full: return "airplane" } }
    var color: Color { switch self { case .longevity: return Hue.adapter; case .daily: return Hue.charge; case .full: return Hue.time } }
}

/// One-tap charge limits for the three ways people actually use a Mac, with an animated selection.
struct ChargePresetBar: View {
    @ObservedObject var model: BatteryModel
    let apply: (Int) -> Void
    @Environment(\.accessibilityReduceMotion) private var reduce
    @Namespace private var presetSelection
    var body: some View {
        let current = model.chargeLimitTarget
        HStack(spacing: 8) {
            ForEach(ChargePreset.allCases) { preset in
                let selected = current == preset.target
                let gated = !model.chargeLimitRange.contains(preset.target)
                Button { apply(preset.target) } label: {
                    HStack(spacing: 6) {
                        Image(systemName: preset.symbol)
                            .font(DS.Font.presetBadge)
                            .foregroundStyle(selected ? Color.white : preset.color)
                            .frame(width: 20, height: 20)
                            .background(selected ? AnyShapeStyle(LinearGradient(colors: [preset.color, Hue.deep(preset.color)], startPoint: .top, endPoint: .bottom))
                                                 : AnyShapeStyle(preset.color.opacity(0.16)), in: Circle())
                            .accessibilityHidden(true)
                        VStack(alignment: .leading, spacing: 0) {
                            Text(preset.title).font(.caption.weight(.bold))
                            Text(preset.caption).font(.caption2).foregroundStyle(.secondary)
                        }
                    }
                    .frame(maxWidth: .infinity).padding(.vertical, DS.Inset.rowVertical)
                    .background(preset.color.opacity(0.07), in: RoundedRectangle(cornerRadius: DS.Radius.inset, style: .continuous))
                    .background {
                        if selected {
                            RoundedRectangle(cornerRadius: DS.Radius.inset, style: .continuous)
                                .fill(preset.color.opacity(0.20))
                                .overlay(RoundedRectangle(cornerRadius: DS.Radius.inset, style: .continuous).strokeBorder(preset.color.opacity(0.7), lineWidth: 1.2))
                                .matchedGeometryEffect(id: "presetSelection", in: presetSelection)
                        }
                    }
                }
                .buttonStyle(SpringButtonStyle())
                .disabled(gated || !model.canSetChargeLimit)
                .accessibilityAddTraits(selected ? .isSelected : [])
                .help(gated ? "Enable charge limits below 80% in Charge Control first." : "Set the charge limit to \(preset.target)%")
            }
        }
        .animation(reduce ? nil : Motion.tab, value: current)
    }
}
