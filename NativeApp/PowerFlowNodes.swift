import SwiftUI
import AppKit

/// One end of the power-flow strip: a coloured symbol disc, a small title and the reading.
/// The title names the state ("Charging", "Discharging"), so colour is never the only cue.
struct FlowNode: View {
    @Environment(\.accessibilityReduceMotionEffective) private var reduce
    var symbol: String
    var title: String
    var value: String
    var color: Color
    var active: Bool
    @Environment(\.colorScheme) private var colorScheme
    var body: some View {
        let dark = colorScheme == .dark
        let disc = Contrast.solid(Contrast.RGB(color), minimum: Contrast.graphic)
        let strip = Contrast.flowNodeTextBackdrop(dark: dark)
        HStack(spacing: 7) {
            Image(systemName: symbol)
                .font(DS.Font.flowTile)
                .foregroundStyle(disc.ink.color)
                .frame(width: 26, height: 26)
                .background(LinearGradient(colors: [disc.fill.color, Hue.deep(disc.fill.color)], startPoint: .top, endPoint: .bottom), in: Circle())
                .saturation(active ? 1 : 0.2)
                .opacity(active ? 1 : 0.6)
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: DS.Space.none) {
                Text(title).dsFont(size: DS.Font.flowLabelSize, weight: .medium)
                    .foregroundStyle(active ? Contrast.ink(color, on: strip, dark: dark).color : Contrast.muted(on: strip, dark: dark).color)
                Text(value).dsFont(size: DS.Font.flowValueSize, weight: .semibold, design: .rounded)
                    .foregroundStyle(active ? Color.primary : Contrast.muted(on: strip, dark: dark).color)
                    .contentTransition(.numericTextUnlessReduced(reduce))
            }
            .fixedSize()
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(title)
        .accessibilityValue(Self.spokenValue(value: value, active: active))
    }
    static func spokenValue(value: String, active: Bool) -> String {
        let spoken = value == "—" || value.isEmpty ? AppText.PowerFlow.notMeasured : value.replacingOccurrences(of: DisplayFormat.unitSpace, with: " ").replacingOccurrences(of: " W", with: " watts")
        return AppText.PowerFlow.spokenValue(spoken, active: active)
    }
}

/// The line between two nodes. While power flows it is solid and coloured; when idle it is a
/// grey dashed line, so the difference does not depend on colour. It never animates.
struct FlowConnector: View {
    var color: Color
    var active: Bool
    var body: some View {
        HStack(spacing: DS.Space.xxs) {
            ConnectorLine()
                .stroke(active ? AnyShapeStyle(LinearGradient(colors: [color.opacity(0.35), color], startPoint: .leading, endPoint: .trailing))
                               : AnyShapeStyle(Color.secondary.opacity(0.45)),
                        style: StrokeStyle(lineWidth: 2, lineCap: .round, dash: active ? [] : [3, 3]))
                .frame(height: 2)
            Image(systemName: "chevron.right")
                .font(DS.Font.flowBadge)
                .foregroundStyle(active ? color : Color.secondary.opacity(0.5))
        }
        .frame(minWidth: 22, idealWidth: 44, maxWidth: 64)
        .accessibilityHidden(true)
    }
}

private struct ConnectorLine: Shape {
    func path(in rect: CGRect) -> Path {
        var path = Path()
        path.move(to: CGPoint(x: rect.minX, y: rect.midY))
        path.addLine(to: CGPoint(x: rect.maxX, y: rect.midY))
        return path
    }
}
