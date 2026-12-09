import SwiftUI
import AppKit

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

        HStack(spacing: DS.Space.xxs) {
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
                    HStack(spacing: DS.Space.xs) {
                        HStack(spacing: 3.5) {
                            Image(systemName: available && powerSourceKnown ? (mode == .charging ? "bolt.fill" : mode == .holding ? "pause.fill" : "arrow.down.right") : "battery.50percent")
                                .dsFont(size: compact ? DS.Font.batteryIconCompactSize : DS.Font.batteryIconSize, weight: .bold)
                                .symbolEffect(.pulse, options: .repeating, isActive: liveAnimate && mode == .charging)
                            Text(BatteryReadoutCopy.percentageText(percent: clamped, available: available))
                                .dsFont(size: compact ? DS.Font.batteryValueCompactSize : DS.Font.batteryValueSize, weight: .semibold, design: .rounded)
                                .monospacedDigit()
                                .contentTransition(.numericTextUnlessReduced(reduce))
                        }
                        .foregroundStyle(fillFraction > BatteryBarLayout.inlinePillFillThreshold ? .white : .primary)
                        .padding(.horizontal, fillFraction > BatteryBarLayout.inlinePillFillThreshold ? BatteryBarLayout.inlineFilledHorizontalInset : BatteryBarLayout.inlineEmptyHorizontalInset)
                        .padding(.vertical, BatteryBarLayout.inlineVerticalInset)
                        .background(fillFraction > BatteryBarLayout.inlinePillFillThreshold ? Color.black.opacity(Contrast.scrimAlpha(on: Contrast.RGB(activeColor))) : Color.clear, in: Capsule())
                        .overlay(Capsule().stroke(fillFraction > BatteryBarLayout.inlinePillFillThreshold ? Color.white.opacity(0.20) : Color.clear, lineWidth: 0.5))

                        Spacer()
                        if !compact {
                            Text(AppText.EnhancementsBatteryBar.limit(limit))
                                .dsFont(size: DS.Font.batteryBadgeSize, weight: .medium)
                                .monospacedDigit()
                                .foregroundStyle(.secondary)
                                .padding(.horizontal, BatteryBarLayout.badgeHorizontalInset)
                                .padding(.vertical, BatteryBarLayout.badgeVerticalInset)
                                .background(Color.primary.opacity(0.06), in: Capsule())
                        } else {
                            Text(sailingLower.map { AppText.EnhancementsBatteryBar.sailingRange(lower: $0, limit: limit) } ?? AppText.EnhancementsBatteryBar.limit(limit))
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
    @Environment(\.colorScheme) private var colorScheme
    private struct Key: Equatable { let fraction: Double; let marker: Double?; let unknown: Bool }
    var body: some View {
        let fill = min(1, max(0, fraction))
        // The fill is the value's visual encoding, so it must read against the card at 3:1.
        // Raw accent hues fall to 1.5–2.6:1 on light cards (weakened further by the old 0.75
        // alpha); the shared readable path deepens them only as far as needed, at full opacity.
        let dark = colorScheme == .dark
        let fillColor = Contrast.readable(Contrast.RGB(color), on: Contrast.card(dark: dark), minimum: Contrast.graphic, dark: dark).color
        GeometryReader { g in
            ZStack(alignment: .leading) {
                Capsule().fill(Color.primary.opacity(0.08)).frame(height: height)
                if unknown {
                    UnknownBarFill(height: height)
                } else {
                    Capsule().fill(fillColor)
                        .frame(width: g.size.width * CGFloat(fill), height: height)
                }
                if let m = marker {
                    Rectangle().fill(fillColor).frame(width: 2, height: height + 6)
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
