import SwiftUI

/// Where the power goes right now (spec: Power Flow). Pure so the four cases are unit-checked.
struct PowerFlowModel: Equatable {
    enum Case: String, Equatable { case atLimit, charging, onBattery, chargerTooWeak }
    struct Stream: Equatable, Identifiable { var id: String; var title: String; var watts: Double }
    var adapterToMac = 0.0
    var adapterToBattery = 0.0
    var batteryToMac = 0.0
    var macWatts = 0.0
    var flowCase = Case.atLimit
    /// What the Mac uses, split into SoC / Display / USB / Other. Display and USB only appear when the
    /// Mac reports them; Other is the rest of the measured system load.
    var breakdown: [Stream] = []
    /// Streams below 1 W are hidden to keep the diagram readable.
    static let threshold = 1.0
    var visibleBreakdown: [Stream] { breakdown.filter { $0.watts >= Self.threshold } }
    var mainStreams: [Stream] {
        [Stream(id: "adapterMac", title: "Adapter → Mac", watts: adapterToMac), Stream(id: "adapterBattery", title: "Adapter → Battery", watts: adapterToBattery), Stream(id: "batteryMac", title: "Battery → Mac", watts: batteryToMac)].filter { $0.watts >= Self.threshold }
    }

    /// - Parameters: adapter = SystemPowerIn (W, 0 when unplugged or switched off), battery = signed
    ///   battery power (+ charging), system = SystemLoad (W), soc/display/usb = measured parts.
    static func make(adapter: Double?, battery: Double, system: Double?, externalPower: Bool, soc: Double?, display: Double? = nil, usb: Double? = nil) -> PowerFlowModel {
        var m = PowerFlowModel()
        let input = externalPower ? max(0, adapter ?? 0) : 0
        let charge = max(0, battery), drain = max(0, -battery)
        let load = system ?? max(0, input - charge + drain)
        m.macWatts = load
        m.adapterToBattery = input > 0 ? min(charge, input) : 0
        m.adapterToMac = max(0, input - m.adapterToBattery)
        m.batteryToMac = drain
        if input < threshold { m.flowCase = .onBattery }
        else if drain >= threshold { m.flowCase = .chargerTooWeak }
        else if charge >= threshold { m.flowCase = .charging }
        else { m.flowCase = .atLimit }
        var parts: [Stream] = []
        var measured = 0.0
        if let soc { parts.append(.init(id: "soc", title: "SoC", watts: soc)); measured += soc }
        if let display { parts.append(.init(id: "display", title: "Display", watts: display)); measured += display }
        if let usb { parts.append(.init(id: "usb", title: "USB", watts: usb)); measured += usb }
        if !parts.isEmpty { parts.append(.init(id: "other", title: "Other", watts: max(0, load - measured))) }
        m.breakdown = parts
        return m
    }
    var caption: String {
        switch flowCase {
        case .atLimit: return "At your limit: the charger powers the Mac directly and the battery rests."
        case .charging: return "Charging: the charger runs the Mac and the rest goes into the battery."
        case .onBattery: return "On battery: the battery is the only source."
        case .chargerTooWeak: return "Charger too weak: the battery covers what the charger can't."
        }
    }
}

extension BatteryModel {
    var powerFlow: PowerFlowModel {
        // The chip total from IOReport, without the display engine (counted inside SoC anyway).
        PowerFlowModel.make(adapter: battery.adapterWatts, battery: battery.watts, system: battery.systemWatts, externalPower: battery.plugged, soc: socPower?.total)
    }
}

/// Live diagram: Adapter → Battery → Mac, stream width proportional to watts. Click the Mac to show
/// what it uses; while hidden, a badge on the Mac counts the hidden streams.
struct PowerFlowView: View {
    @ObservedObject var model: BatteryModel
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    var compact = false
    @State private var details = false
    var body: some View {
        let flow = model.powerFlow
        CareCard(title: "Power Flow", symbol: "point.3.connected.trianglepath.dotted") {
            PowerFlowDiagram(flow: flow, details: details, accent: model.accentColor, adapterName: model.battery.plugged ? "Adapter" : "Unplugged", animate: model.uiVisible && !reduceMotion) { details.toggle() }
                .frame(height: details ? 190 : 130)
            Text(flow.caption).font(.caption).foregroundStyle(.secondary)
            if details {
                ForEach(flow.visibleBreakdown) { part in
                    HStack { Text(part.title).foregroundStyle(.secondary); Spacer(); Text(String(format: "%.1f W", part.watts)).monospacedDigit() }.font(.caption)
                }
                if flow.breakdown.isEmpty { Text(model.socSampler.knownUnavailable ? "This Mac doesn't report a power breakdown." : "Measuring…").font(.caption).foregroundStyle(.secondary) }
                if let loss = model.battery.adapterLossWatts, model.battery.plugged, loss >= PowerFlowModel.threshold {
                    HStack { Text("Charger conversion loss").foregroundStyle(.secondary); Spacer(); Text(String(format: "%.1f W", loss)).monospacedDigit() }.font(.caption)
                }
                Text("SoC is the chip (CPU, GPU, Neural Engine, memory). Display and USB appear when the Mac reports them; Other is everything not measured separately. Streams under 1 W are hidden.").font(.caption2).foregroundStyle(.secondary)
            }
        }.onAppear { model.widgetAppeared("flow") }.onDisappear { model.widgetDisappeared("flow") }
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
        GeometryReader { geo in
            let w = geo.size.width, h = geo.size.height
            let adapter = CGPoint(x: 34, y: h * 0.28), battery = CGPoint(x: w * 0.42, y: h * 0.78), mac = CGPoint(x: details ? w * 0.62 : w - 40, y: h * 0.32)
            let total = max(1, flow.adapterToMac + flow.adapterToBattery + flow.batteryToMac)
            ZStack {
                // A slow dash phase makes the energy look like it is flowing. The timeline is
                // paused whenever no ChargeGarden UI is visible (and under Reduce Motion), so it
                // never adds background work.
                TimelineView(.animation(minimumInterval: 1 / 12, paused: !animate || reduceMotion)) { timeline in
                    let phase = animate && !reduceMotion
                        ? CGFloat(timeline.date.timeIntervalSinceReferenceDate.truncatingRemainder(dividingBy: 2) / 2) * -44
                        : 0
                    Canvas { context, _ in
                        func stream(_ a: CGPoint, _ b: CGPoint, _ watts: Double, _ color: Color) {
                            guard watts >= PowerFlowModel.threshold else { return }
                            let width = max(3, 26 * watts / total)
                            var path = Path(); path.move(to: a)
                            path.addCurve(to: b, control1: CGPoint(x: (a.x + b.x) / 2, y: a.y), control2: CGPoint(x: (a.x + b.x) / 2, y: b.y))
                            context.stroke(path, with: .color(color.opacity(0.55)), style: StrokeStyle(lineWidth: width, lineCap: .round))
                            if animate && !reduceMotion {
                                context.stroke(path, with: .color(color.opacity(0.85)), style: StrokeStyle(lineWidth: max(2, width * 0.3), lineCap: .round, dash: [10, 34], dashPhase: phase))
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
                node("powerplug.fill", adapterName, flow.adapterToMac + flow.adapterToBattery).position(adapter)
                node("battery.75percent", "Battery", flow.adapterToBattery > 0 ? flow.adapterToBattery : -flow.batteryToMac, signed: true).position(battery)
                Button(action: toggle) {
                    ZStack(alignment: .topTrailing) {
                        node("laptopcomputer", "Mac", flow.macWatts)
                        if !details && !flow.visibleBreakdown.isEmpty {
                            Text("\(flow.visibleBreakdown.count)").font(.caption2.bold()).foregroundStyle(.white).padding(4).background(Circle().fill(accent)).offset(x: 8, y: -6)
                        }
                    }
                }.buttonStyle(.plain).help(details ? "Hide what is using the power" : "Show what is using the power").position(mac)
                if details {
                    ForEach(Array(flow.visibleBreakdown.enumerated()), id: \.element.id) { i, part in
                        Text(part.title + String(format: " %.1f W", part.watts)).font(.caption2.monospacedDigit()).position(x: w - 34, y: h * (CGFloat(i) + 0.5) / CGFloat(max(1, flow.visibleBreakdown.count)))
                    }
                }
            }
        }.accessibilityElement(children: .combine).accessibilityLabel("Power flow. " + flow.caption)
    }
    func node(_ symbol: String, _ title: String, _ watts: Double, signed: Bool = false) -> some View {
        VStack(spacing: 1) {
            Image(systemName: symbol).font(.title3)
            Text(title).font(.caption2)
            Text(String(format: signed ? "%+.1f W" : "%.1f W", watts)).font(.caption2.monospacedDigit()).foregroundStyle(.secondary)
        }.padding(5).background(RoundedRectangle(cornerRadius: 8).fill(.background.opacity(0.85)))
    }
}

/// The dashboard's one-line summary; the arrow opens the full diagram.
struct PowerFlowBar: View {
    @ObservedObject var model: BatteryModel
    @Environment(\.accessibilityReduceMotion) private var reduce
    @State private var expanded = false
    var body: some View {
        let flow = model.powerFlow
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 14) {
                Label(String(format: "%.1f W", flow.adapterToMac + flow.adapterToBattery), systemImage: "powerplug.fill")
                Image(systemName: "arrow.right").foregroundStyle(.secondary)
                Label(String(format: "%+.1f W", model.battery.watts), systemImage: "battery.75percent")
                Image(systemName: "arrow.right").foregroundStyle(.secondary)
                Label(String(format: "%.1f W", flow.macWatts), systemImage: "laptopcomputer")
                if let soc = model.socPower { Text(String(format: "SoC %.1f W", soc.total)).foregroundStyle(.secondary) }
                Spacer()
                Button { Motion.run(reduce) { expanded.toggle() } } label: { Image(systemName: expanded ? "chevron.up" : "chevron.down") }.buttonStyle(.borderless).help(expanded ? "Hide Power Flow" : "Show Power Flow")
            }.font(.callout.monospacedDigit())
            if expanded { PowerFlowView(model: model) }
        }.padding(12).background(Color.primary.opacity(0.045), in: RoundedRectangle(cornerRadius: 14))
        .onAppear { model.widgetAppeared("flow") }.onDisappear { model.widgetDisappeared("flow") }
    }
}
