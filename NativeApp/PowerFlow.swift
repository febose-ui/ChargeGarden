import SwiftUI

/// Live diagram: Adapter → Battery → Mac, stream width proportional to watts. Click the Mac to show
/// what it uses; while hidden, a badge on the Mac counts the hidden streams.
struct PowerFlowView: View {
    @ObservedObject var model: BatteryModel
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    var compact = false
    var tracksVisibility = true
    @State private var details = false
    init(model: BatteryModel, compact: Bool = false, tracksVisibility: Bool = true) {
        self.model = model
        self.compact = compact
        self.tracksVisibility = tracksVisibility
    }
    var body: some View {
        let flow = model.powerFlow
        let symbol = flow.isNeutral ? flow.neutralSymbol : "point.3.connected.trianglepath.dotted"
        CareCard(title: AppText.PowerFlow.powerFlowTitle, symbol: symbol, hue: Hue.power) {
            PowerFlowDiagram(flow: flow, details: details, accent: model.accentColor, adapterName: model.battery.available ? (model.battery.sourceKnown ? (model.battery.plugged ? AppText.PowerFlow.adapter : AppText.PowerFlow.unplugged) : AppText.PowerFlow.unknown) : AppText.PowerFlow.notRead, animate: model.uiVisible && !reduceMotion && !flow.lastKnown) { details.toggle() }
                .frame(height: details && !flow.isNeutral ? 190 : 130)
            Text(flow.displayCaption).dsFont(style: .caption).foregroundStyle(.secondary)
            if details && !flow.isNeutral {
                ForEach(flow.visibleBreakdown) { part in
                    HStack { Text(part.title).foregroundStyle(.secondary); Spacer(); Text(DisplayFormat.watts(part.watts)).monospacedDigit() }.dsFont(style: .caption)
                }
                if flow.breakdown.isEmpty { Text(flow.lastKnown ? AppText.PowerFlow.theLastKnownReadingDidnTInclude : model.socSampler.knownUnavailable ? AppText.PowerFlow.thisMacDoesnTReportAPower : AppText.PowerFlow.measuring).dsFont(style: .caption).foregroundStyle(.secondary) }
                if let loss = model.battery.adapterLossWatts, model.battery.sourceKnown, model.battery.plugged, loss >= PowerFlowModel.threshold {
                    HStack { Text(AppText.PowerFlow.chargerConversionLoss).foregroundStyle(.secondary); Spacer(); Text(DisplayFormat.watts(loss)).monospacedDigit() }.dsFont(style: .caption)
                }
                Text(AppText.PowerFlow.socIsTheChipCpuGpuNeural).dsFont(style: .caption2).foregroundStyle(.secondary)
            }
        }.onAppear { if tracksVisibility { model.widgetAppeared("flow") } }.onDisappear { if tracksVisibility { model.widgetDisappeared("flow") } }
    }
}

struct PowerFlowDiagram: View {
    var flow: PowerFlowModel
    var details: Bool
    var accent: Color
    var adapterName: String
    var animate: Bool = false
    var toggle: () -> Void
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    var body: some View {
        if flow.isNeutral {
            VStack(spacing: 6) {
                Image(systemName: flow.neutralSymbol)
                    .dsFont(style: .title2).foregroundStyle(.secondary)
                Text(flow.neutralTitle)
                    .dsFont(style: .caption).foregroundStyle(.secondary).multilineTextAlignment(.center)
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(flow.accessibilityCaption)
        } else {
            GeometryReader { geo in
                let w = geo.size.width, h = geo.size.height
                let adapter = CGPoint(x: 34, y: h * 0.28), battery = CGPoint(x: w * 0.42, y: h * 0.78), mac = CGPoint(x: details ? w * 0.62 : w - 40, y: h * 0.32)
                let batteryNodeWatts = flow.batteryWatts
                let macNodeWatts = flow.macWattsAvailable ? flow.macWatts : nil
                let total = max(1, flow.adapterToMac + flow.adapterToBattery + flow.batteryToMac)
                ZStack {
                    // Adaptive energy pulses + comet trails glide along active cubic Bezier streams;
                    // pauses completely when hidden, idle (no active stream), or under Reduce Motion.
                    let anyFlow = flow.adapterToMac >= PowerFlowModel.threshold || flow.adapterToBattery >= PowerFlowModel.threshold || flow.batteryToMac >= PowerFlowModel.threshold
                    let flowInterval = BatteryAnimationPacing.flowInterval(lowPower: ProcessInfo.processInfo.isLowPowerModeEnabled, active: animate && !reduceMotion, anyFlow: anyFlow)
                    let running = flowInterval != nil
                    TimelineView(.animation(minimumInterval: flowInterval ?? 1.0, paused: !running)) { timeline in
                        let t = running ? timeline.date.timeIntervalSinceReferenceDate : 0
                        let nodePulse = 0.5 + 0.5 * sin(t * 2.6)
                        Canvas { context, _ in
                            func bezierPoint(_ u: CGFloat, _ p0: CGPoint, _ c1: CGPoint, _ c2: CGPoint, _ p3: CGPoint) -> CGPoint {
                                let inv = 1 - u
                                let a = inv * inv * inv
                                let b = 3 * inv * inv * u
                                let c = 3 * inv * u * u
                                let d = u * u * u
                                return CGPoint(
                                    x: a * p0.x + b * c1.x + c * c2.x + d * p3.x,
                                    y: a * p0.y + b * c1.y + c * c2.y + d * p3.y
                                )
                            }
                            func stream(_ a: CGPoint, _ b: CGPoint, _ watts: Double, _ color: Color) {
                                guard watts >= PowerFlowModel.threshold else { return }
                                let width = max(3, 24 * watts / total)
                                let c1 = CGPoint(x: (a.x + b.x) / 2, y: a.y)
                                let c2 = CGPoint(x: (a.x + b.x) / 2, y: b.y)
                                var path = Path(); path.move(to: a)
                                path.addCurve(to: b, control1: c1, control2: c2)
                                context.stroke(path, with: .color(color.opacity(0.28 + 0.08 * nodePulse)), style: StrokeStyle(lineWidth: width, lineCap: .round))
                                context.stroke(path, with: .color(color.opacity(0.56)), style: StrokeStyle(lineWidth: max(2, width * 0.42), lineCap: .round))
                                if running {
                                    let speed = 0.62 + min(0.85, watts / 40.0)
                                    let orbCount = 3
                                    for i in 0..<orbCount {
                                        let head = (t * speed + Double(i) / Double(orbCount)).truncatingRemainder(dividingBy: 1)
                                        let r = max(2.3, min(5.5, width * 0.29))
                                        // Trailing comet wake particles behind the luminous orb
                                        for step in (1...4).reversed() {
                                            let tu = CGFloat(head - Double(step) * 0.032)
                                            guard tu > 0 && tu < 1 else { continue }
                                            let tailPt = bezierPoint(tu, a, c1, c2, b)
                                            let decay = CGFloat(5 - step) / 5.0
                                            let tr = r * (0.45 + 0.45 * decay)
                                            let wakeFade = sin(tu * .pi) * decay * 0.45
                                            let rect = CGRect(x: tailPt.x - tr, y: tailPt.y - tr, width: tr * 2, height: tr * 2)
                                            context.fill(Path(ellipseIn: rect), with: .color(color.opacity(wakeFade)))
                                        }
                                        let u = CGFloat(head)
                                        let fade = sin(u * .pi)
                                        let pt = bezierPoint(u, a, c1, c2, b)
                                        let glowRect = CGRect(x: pt.x - r * 2.1, y: pt.y - r * 2.1, width: r * 4.2, height: r * 4.2)
                                        context.fill(Path(ellipseIn: glowRect), with: .color(color.opacity(0.42 * fade)))
                                        let coreRect = CGRect(x: pt.x - r, y: pt.y - r, width: r * 2, height: r * 2)
                                        context.fill(Path(ellipseIn: coreRect), with: .color(.white.opacity(0.92 * fade)))
                                    }
                                }
                            }
                            stream(adapter, mac, flow.adapterToMac, accent)
                            stream(adapter, battery, flow.adapterToBattery, accent)
                            stream(battery, mac, flow.batteryToMac, .orange)
                            if details {
                                let parts = flow.visibleBreakdown
                                for (i, part) in parts.enumerated() {
                                    let y = h * (CGFloat(i) + 0.5) / CGFloat(max(1, parts.count))
                                    stream(mac, CGPoint(x: w - 70, y: y), part.watts, .cyan)
                                }
                            }
                        }
                    }
                    node(adapterName == AppText.PowerFlow.unplugged ? "powerplug" : "powerplug.fill", adapterName, flow.adapterToMac + flow.adapterToBattery, highlight: flow.adapterToMac + flow.adapterToBattery >= PowerFlowModel.threshold ? accent : nil).position(adapter)
                    node("battery.75percent", AppText.PowerFlow.battery, batteryNodeWatts, signed: true, highlight: flow.adapterToBattery >= PowerFlowModel.threshold ? accent : flow.batteryToMac >= PowerFlowModel.threshold ? .orange : nil).position(battery)
                    Button(action: toggle) {
                        ZStack(alignment: .topTrailing) {
                            node("laptopcomputer", AppText.PowerFlow.mac, macNodeWatts, highlight: flow.macWatts >= PowerFlowModel.threshold ? Color.primary.opacity(0.25) : nil, hideFromAccessibility: true)
                            if !details && !flow.visibleBreakdown.isEmpty {
                                Text("\(flow.visibleBreakdown.count)").dsFont(style: .caption2, weight: .bold).foregroundStyle(.white).padding(DS.Inset.badge).background(Circle().fill(accent)).offset(x: 8, y: -6)
                            }
                        }
                    }.buttonStyle(.plain)
                     .help(PowerFlowCopy.breakdownLabel(details: details))
                     .accessibilityLabel(PowerFlowCopy.breakdownLabel(details: details))
                     .accessibilityValue(flow.macWattsText)
                     .position(mac)
                    if details {
                        ForEach(Array(flow.visibleBreakdown.enumerated()), id: \.element.id) { i, part in
                            Text(part.title + " " + DisplayFormat.watts(part.watts)).dsFont(style: .caption2).monospacedDigit().position(x: w - 34, y: h * (CGFloat(i) + 0.5) / CGFloat(max(1, flow.visibleBreakdown.count)))
                                .accessibilityHidden(true)
                        }
                    }
                }
            }
            // Do not combine this branch into one accessibility element: doing so swallowed the
            // Mac breakdown button. The positioned diagram labels remain readable, the button keeps
            // its action/value, and the visible caption below carries the full sentence.
        }
    }
    func node(_ symbol: String, _ title: String, _ watts: Double?, signed: Bool = false, highlight: Color? = nil, hideFromAccessibility: Bool = false) -> some View {
        VStack(spacing: 1) {
            Image(systemName: symbol).dsFont(style: .title3).readableForeground(highlight, fallback: .primary)
            Text(title).dsFont(style: .caption2)
            Text(watts.map { DisplayFormat.watts($0, signed: signed) } ?? "—").dsFont(style: .caption2).monospacedDigit().foregroundStyle(.secondary)
        }
        .padding(.horizontal, DS.Space.s).padding(.vertical, DS.Space.xs)
        .background(RoundedRectangle(cornerRadius: DS.Radius.inset).fill(.background.opacity(0.88)))
        .overlay(RoundedRectangle(cornerRadius: DS.Radius.inset).stroke((highlight ?? Color.primary).opacity(highlight == nil ? 0.10 : 0.35), lineWidth: 1))
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(title)
        .accessibilityValue(watts.map { DisplayFormat.watts($0, signed: signed) } ?? "—")
        .accessibilityHidden(hideFromAccessibility)
    }
}

/// The dashboard's one-line summary; clicking the bar opens the full diagram.
struct PowerFlowBar: View {
    @ObservedObject var model: BatteryModel
    @Environment(\.accessibilityReduceMotion) private var reduce
    @State private var expanded = false
    @State private var hovered = false
    var tracksVisibility = true
    init(model: BatteryModel, tracksVisibility: Bool = true) {
        self.model = model
        self.tracksVisibility = tracksVisibility
    }
    var body: some View {
        let flow = model.powerFlow
        let watts = flow.batteryWatts ?? 0
        let batColor: Color? = watts > 0.5 ? model.accentColor : watts < -0.5 ? .orange : nil
        VStack(alignment: .leading, spacing: DS.Space.s) {
            Button { Motion.run(reduce) { expanded.toggle() } } label: {
                HStack(spacing: 14) {
                    if flow.isNeutral {
                        Label(flow.neutralTitle, systemImage: flow.neutralSymbol).foregroundStyle(.secondary)
                    } else {
                        // Wide: three coloured nodes joined by connectors. Narrow: the plain one-line summary.
                        ViewThatFits(in: .horizontal) {
                            HStack(spacing: 10) {
                                FlowNode(symbol: model.battery.plugged ? "powerplug.fill" : "powerplug", title: AppText.PowerFlow.adapter, value: flow.adapterWattsText,
                                         color: Hue.adapter, active: model.battery.plugged)
                                FlowConnector(color: Hue.adapter, active: adapterFlows)
                                FlowNode(symbol: batterySymbol(watts), title: watts > 0.5 ? AppText.PowerFlow.charging : watts < -0.5 ? AppText.PowerFlow.discharging : AppText.PowerFlow.battery,
                                         value: flow.batteryWattsText, color: nodeBatteryColor(watts), active: abs(watts) > 0.5 || model.battery.available)
                                FlowConnector(color: nodeBatteryColor(watts), active: abs(watts) > 0.5 || adapterFlows)
                                FlowNode(symbol: "laptopcomputer", title: AppText.PowerFlow.mac, value: flow.macWattsText, color: Hue.time, active: true)
                                if let soc = flow.socWatts {
                                    Text(AppText.PowerFlow.socWatts(soc)).dsFont(style: .caption).monospacedDigit().foregroundStyle(.secondary).fixedSize()
                                }
                            }
                            compactSummary(flow: flow, batColor: batColor, spacing: 14, showSoC: true)
                            compactSummary(flow: flow, batColor: batColor, spacing: 8, showSoC: false)
                            compactSummary(flow: flow, batColor: batColor, spacing: 5, showSoC: false).dsFont(style: .caption).monospacedDigit()
                        }
                    }
                    Spacer(minLength: 0)
                    Image(systemName: "chevron.down")
                        .rotationEffect(.degrees(expanded ? 180 : 0))
                        .foregroundStyle(.secondary)
                }
                .dsFont(style: .callout).monospacedDigit()
                .contentTransition(.numericTextUnlessReduced(reduce))
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .help(PowerFlowCopy.expandLabel(expanded: expanded))
            .accessibilityLabel(PowerFlowCopy.expandLabel(expanded: expanded))
            .accessibilityValue(flow.accessibilityCaption)
            if let chip = flow.freshnessChip { Text(chip).dsFont(style: .caption2).foregroundStyle(.secondary) }
            if expanded {
                PowerFlowView(model: model, tracksVisibility: tracksVisibility)
                    .transition(reduce ? .opacity : .opacity.combined(with: .scale(scale: 0.985, anchor: .top)))
            }
        }
        .clipped()
        .padding(DS.Space.m)
        .background(LinearGradient(colors: [Hue.power.opacity(hovered && !reduce ? SurfaceTint.flowStripHover : SurfaceTint.flowStrip), Hue.adapter.opacity(SurfaceTint.flowAdapter)], startPoint: .leading, endPoint: .trailing),
                    in: RoundedRectangle(cornerRadius: DS.Radius.card, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: DS.Radius.card, style: .continuous).strokeBorder(Hue.power.opacity(hovered && !reduce ? 0.45 : 0.22), lineWidth: 1))
        .onHover { hovered = $0 }
        .animation(reduce ? nil : Motion.gentle, value: hovered)
        .onAppear { if tracksVisibility { model.widgetAppeared("flow") } }.onDisappear { if tracksVisibility { model.widgetDisappeared("flow") } }
    }

    private var adapterFlows: Bool {
        let flow = model.powerFlow
        return flow.adapterToMac + flow.adapterToBattery >= PowerFlowModel.threshold
    }
    private func nodeBatteryColor(_ watts: Double) -> Color { watts < -0.5 ? Hue.heat : Hue.charge }
    private func batterySymbol(_ watts: Double) -> String {
        watts > 0.5 ? "battery.100percent.bolt" : model.battery.percent >= 63 ? "battery.75percent" : model.battery.percent >= 38 ? "battery.50percent" : "battery.25percent"
    }

    /// The one-line summary. Every reading keeps its full width (no "25…"): `ViewThatFits`
    /// tries this with less spacing, without the SoC reading, then in a smaller size.
    @ViewBuilder private func compactSummary(flow: PowerFlowModel, batColor: Color?, spacing: CGFloat, showSoC: Bool) -> some View {
        HStack(spacing: spacing) {
            Label(flow.adapterWattsText, systemImage: model.battery.plugged ? "powerplug.fill" : "powerplug")
                .foregroundStyle(model.battery.plugged ? .primary : .secondary)
                .fixedSize()
            Image(systemName: "arrow.right")
                .readableForeground(adapterFlows ? model.accentColor : nil)
            Label(flow.batteryWattsText, systemImage: "battery.75percent")
                .readableForeground(batColor)
                .fixedSize()
            Image(systemName: "arrow.right")
                .readableForeground(batColor)
            Label(flow.macWattsText, systemImage: "laptopcomputer")
                .fixedSize()
            if showSoC, let soc = flow.socWatts { Text(AppText.PowerFlow.socWatts(soc)).foregroundStyle(.secondary).fixedSize() }
        }
    }
}

/// One end of the power-flow strip: a coloured symbol disc, a small title and the reading.
/// The title names the state ("Charging", "Discharging"), so colour is never the only cue.
struct FlowNode: View {
    @Environment(\.accessibilityReduceMotion) private var reduce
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
        let spoken = value == "—" || value.isEmpty ? AppText.PowerFlow.notMeasured : value.replacingOccurrences(of: " W", with: " watts")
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
