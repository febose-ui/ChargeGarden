import SwiftUI
import AppKit

// MARK: - Charge ring

/// A compact circular reading of where the battery is against its limit — the charge card's
/// equivalent of the health gauge. The dashed arc is the sailing band, the tick is the target,
/// and an orbiting energy pulse animates along the arc when visible.
struct ChargeRing: View {
    @ObservedObject var model: BatteryModel
    @Environment(\.accessibilityReduceMotionEffective) private var reduce
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.cardHue) private var cardHue
    var size: CGFloat = 82
    /// The hero passes the state colour; elsewhere the ring keeps the app accent.
    var tint: Color? = nil
    var readout: ChargeLevelReadout { model.chargeLevelReadout }
    /// Stroke caps, the target tick and the tip halo all draw outside the nominal circle.
    /// The canvas includes that overhang instead of clipping the ring at its frame edge.
    static let canvasPadding: CGFloat = 7
    private struct Key: Equatable { let percent: Int; let limit: Int; let lower: Int; let available: Bool; let mode: BatteryVisualMode }
    var body: some View {
        let readout = self.readout
        let percent = min(100, max(0, readout.percent))
        let limit = readout.target
        let lower = readout.sailingLower ?? limit
        let mode = BatteryVisualMode.resolve(state: model.liveState, topUp: model.care?.topUp == true, calibrating: model.calibrationActive)
        let key = Key(percent: percent, limit: limit, lower: lower, available: readout.available, mode: mode)
        // The arc is the value's visual encoding, so it reads against the card at 3:1. Raw accent
        // hues fall to 1.6–2.2:1 on light cards; the shared readable path deepens the hue only as
        // far as needed and leaves a state colour that already passes unchanged.
        let rawColor: Color = mode == .discharging ? Hue.power : (tint ?? model.accentColor)
        let dark = colorScheme == .dark
        let card = Contrast.cardBackground(hue: cardHue, dark: dark)
        let color = Contrast.readable(Contrast.RGB(rawColor), on: card, minimum: Contrast.graphic, dark: dark).color
        let liveAnimate = model.uiVisible && !reduce && !model.powerSourceReadout.isNeutral
        let frac = CGFloat(percent) / 100
        let radius = (size - 7) / 2

        ZStack {
            Circle().stroke(Color.primary.opacity(DS.strokeOpacity(0.10, increaseContrast: DS.increaseContrast)), lineWidth: 7)
            if let sailingLower = readout.sailingLower {
                Circle()
                    .trim(from: CGFloat(sailingLower) / 100, to: CGFloat(limit) / 100)
                    .stroke(color, style: StrokeStyle(lineWidth: 5, lineCap: .butt, dash: [3, 3]))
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
                            .stroke(color, style: StrokeStyle(lineWidth: 7, lineCap: .round))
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

            VStack(spacing: DS.Space.none) {
                Group {
                    if size > 100 {
                        Text(readout.percentageText)
                            .dsFont(size: size * 0.24, weight: .bold, design: .rounded)
                            .monospacedDigit()
                    } else {
                        Text(readout.percentageText)
                            .dsFont(style: .title3, weight: .semibold)
                            .monospacedDigit()
                    }
                }
                .contentTransition(.numericTextUnlessReduced(reduce))
                Group {
                    if size > 100 {
                        Text(readout.ringTargetText).dsFont(style: .caption)
                    } else {
                        Text(readout.ringTargetText).dsFont(style: .caption2)
                    }
                }
                .foregroundStyle(.secondary)
            }
        }
        .frame(width: size, height: size)
        .padding(Self.canvasPadding)
        .accessibilityElement(children: .combine)
        .accessibilityLabel(readout.ringAccessibility)
    }
}
