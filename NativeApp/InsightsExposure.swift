import SwiftUI

// Exposure presentation split from Insights.swift (relay7 R7-28): the plugged-in/on-battery
// split bar, its pure segment maths, legend and hatch pattern, separate from the page itself.

/// Plugged-in against on-battery time as one split bar, with the time at or above the limit
/// marked inside the plugged-in share. Hours that were not recorded are not drawn. The
/// above-limit share is striped as well as coloured, and the legend names every part.
struct ExposureSplitBar: View {
    var plugged: Double
    var battery: Double
    var high: Double
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.cardHue) private var cardHue
    static let gap: CGFloat = 2

    struct Segments: Equatable {
        var plugged: CGFloat
        var high: CGFloat
        var gap: CGFloat
        var battery: CGFloat
    }
    /// Widths of the parts for a bar `width` wide. Negative or non-finite hours count as zero,
    /// time above the limit never exceeds plugged-in time, and the parts (plus the gap drawn
    /// between two non-empty sides) never add up to more than the bar.
    static func segments(plugged: Double, battery: Double, high: Double, width: CGFloat, gap: CGFloat = gap) -> Segments {
        func clean(_ x: Double) -> Double { x.isFinite && x > 0 ? x : 0 }
        let plugged = clean(plugged), battery = clean(battery), high = min(clean(high), plugged)
        let width = width.isFinite ? max(0, width) : 0
        let total = plugged + battery
        guard total > 0, total.isFinite, width > 0 else { return Segments(plugged: 0, high: 0, gap: 0, battery: 0) }
        func split(gap: CGFloat) -> Segments {
            let available = width - gap
            let pluggedWidth = min(available, max(0, available * CGFloat(plugged / total)))
            let batteryWidth = max(0, available - pluggedWidth)
            let highWidth = plugged > 0 ? min(pluggedWidth, max(0, pluggedWidth * CGFloat(high / plugged))) : 0
            return Segments(plugged: pluggedWidth, high: highWidth, gap: gap, battery: batteryWidth)
        }
        let gap = plugged > 0 && battery > 0 ? min(max(0, gap.isFinite ? gap : 0), width) : 0
        let parts = split(gap: gap)
        // A side too small to have any width gets no gap either, so the bar has no stray notch.
        return gap > 0 && (parts.plugged <= 0 || parts.battery <= 0) ? split(gap: 0) : parts
    }

    static func hours(_ value: Double, locale: Locale = CopyText.locale) -> String { value.isFinite && value >= 0 ? DisplayFormat.hours(value, locale: locale) : "—" }
    static func percent(_ value: Double) -> String { value.isFinite ? DisplayFormat.percent(min(100, max(0, value))) : "—" }

    var body: some View {
        let dark = colorScheme == .dark
        let background = Contrast.cardBackground(hue: cardHue, dark: dark)
        let pluggedColor = Contrast.readable(Contrast.RGB(Hue.adapter), on: background, minimum: Contrast.graphic, dark: dark).color
        let batteryColor = Contrast.readable(Contrast.RGB(Hue.time), on: background, minimum: Contrast.graphic, dark: dark).color
        let highColor = Contrast.readable(Contrast.RGB(Hue.heat), on: background, minimum: Contrast.graphic, dark: dark).color
        let muted = Contrast.muted(on: background, dark: dark).color
        VStack(alignment: .leading, spacing: 6) {
            GeometryReader { proxy in
                let parts = Self.segments(plugged: plugged, battery: battery, high: high, width: proxy.size.width)
                HStack(spacing: parts.gap) {
                    if parts.plugged > 0 {
                        ZStack(alignment: .trailing) {
                            Rectangle().fill(pluggedColor)
                            if parts.high > 0 {
                                Rectangle().fill(highColor).overlay(Stripes().stroke(Color.white.opacity(0.55), lineWidth: 1.5)).clipped()
                                    .frame(width: parts.high)
                            }
                        }
                        .frame(width: parts.plugged)
                    }
                    if parts.battery > 0 { Rectangle().fill(batteryColor).frame(width: parts.battery) }
                }
                .frame(width: proxy.size.width, alignment: .leading)
                .clipShape(Capsule())
                .background(Capsule().fill(DS.insetFill(dark: dark)))
            }
            .frame(height: 8)
            .accessibilityHidden(true)
            HStack(spacing: DS.Space.m) {
                legend(AppText.Insights.pluggedIn, pluggedColor, striped: false, text: muted)
                legend(AppText.Insights.atOrAboveLimit, highColor, striped: true, text: muted)
                legend(AppText.Insights.onBattery, batteryColor, striped: false, text: muted)
            }
            .accessibilityHidden(true)
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(AppText.Insights.timeToday)
        .accessibilityValue(AppText.Insights.exposureAccessibility(plugged: Self.spoken(plugged), high: Self.spoken(min(high, plugged)), battery: Self.spoken(battery)))
    }
    static func spoken(_ value: Double, locale: Locale = CopyText.locale) -> String {
        // Whole-word spoken duration in the copy language ("6 hours 30 minutes" / "6 horas e 30
        // minutos"), never a raw " hours" suffix or the system locale.
        value.isFinite && value >= 0 ? DisplayFormat.spokenDuration(minutes: Int((value * 60).rounded()), locale: locale) : AppText.Insights.notRecorded
    }
    private func legend(_ title: String, _ color: Color, striped: Bool, text: Color) -> some View {
        HStack(spacing: DS.Space.xs) {
            RoundedRectangle(cornerRadius: DS.Radius.micro).fill(color)
                .overlay { if striped { Stripes().stroke(Color.white.opacity(0.6), lineWidth: 1).clipShape(RoundedRectangle(cornerRadius: DS.Radius.micro)) } }
                .frame(width: 10, height: 8)
            Text(title).dsFont(style: .caption2).foregroundStyle(text)
        }
    }
}

/// Diagonal hatching, so a striped part reads differently from a solid one without colour.
struct Stripes: Shape {
    var spacing: CGFloat = 4
    func path(in rect: CGRect) -> Path {
        var path = Path()
        var x = rect.minX - rect.height
        while x < rect.maxX {
            path.move(to: CGPoint(x: x, y: rect.maxY))
            path.addLine(to: CGPoint(x: x + rect.height, y: rect.minY))
            x += spacing
        }
        return path
    }
}
