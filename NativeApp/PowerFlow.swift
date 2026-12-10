import SwiftUI

/// Where the power goes right now (spec: Power Flow). Pure so the measured cases are unit-checked.
///
/// A measured flow is not, by itself, evidence of a charge limit or of adapter capacity. The
/// strong cases (`atLimit`, `chargerTooWeak`) therefore require distinct evidence supplied by the
/// caller: an explicit level-at-limit fact, or the adapter's reported capacity exceeded by a
/// measured system load. Without that evidence the same readings are presented neutrally as
/// `pluggedIdle` or `batterySupplement`. `sourceKnown` is explicit too: a reading that did not
/// report `ExternalConnected` never becomes "On battery".
struct PowerFlowModel: Equatable {
    enum Case: String, Equatable {
        case notRead, sourceUnknown, adapterUnmeasured, pluggedIdle, atLimit, charging, onBattery, batterySupplement, chargerTooWeak
    }
    /// Freshness of the sample behind the flow, taken from the shared `BatteryReadout`. It never
    /// changes the measured values; it only labels them as current, retained, waiting for a
    /// post-event read, or absent.
    enum Freshness: Equatable {
        case current
        case lastKnown(attemptFailed: Bool)
        case waiting(BatteryReadoutEvent.Kind, attemptFailed: Bool)
        case unavailable

        static func from(readout: BatteryReadout, status: BatteryReadoutStatus) -> Self {
            guard readout.hasSuccessfulSample else { return .unavailable }
            if let event = readout.eventAwaitingRefresh {
                return .waiting(event.kind, attemptFailed: readout.lastAttemptFailed)
            }
            if readout.lastAttemptFailed || status != .current {
                return .lastKnown(attemptFailed: readout.lastAttemptFailed)
            }
            return .current
        }
    }
    struct Stream: Equatable, Identifiable { var id: String; var title: String; var watts: Double }
    var adapterToMac = 0.0
    var adapterToBattery = 0.0
    var batteryToMac = 0.0
    /// The measured system load. `macWattsAvailable` is false when neither SystemLoad nor a
    /// battery reading existed, so the UI can show "—" instead of a fabricated zero.
    var macWatts = 0.0
    var macWattsAvailable = false
    /// The signed battery reading, or nil when the sample did not carry a finite one.
    var batteryWatts: Double?
    /// The measured chip total, sanitized the same way as the breakdown.
    var socWatts: Double?
    var flowCase = Case.notRead
    var freshness = Freshness.unavailable
    /// What the Mac uses, split into SoC / Display / USB / Other. Display and USB only appear when the
    /// Mac reports them; Other is the rest of the measured system load.
    var breakdown: [Stream] = []
    /// Streams below 1 W are hidden to keep the diagram readable.
    static let threshold = 1.0
    var visibleBreakdown: [Stream] { breakdown.filter { $0.watts >= Self.threshold } }
    var mainStreams: [Stream] {
        [Stream(id: "adapterMac", title: "Adapter → Mac", watts: adapterToMac), Stream(id: "adapterBattery", title: "Adapter → Battery", watts: adapterToBattery), Stream(id: "batteryMac", title: "Battery → Mac", watts: batteryToMac)].filter { $0.watts >= Self.threshold }
    }
    /// A retained or pre-event sample, as opposed to a current one.
    var lastKnown: Bool {
        switch freshness {
        case .lastKnown, .waiting: return true
        case .current, .unavailable: return false
        }
    }
    /// Cases without a trustworthy flow to draw. Plugged idle and supplemental battery power do
    /// have real measured paths, so they keep the diagram; only their wording is neutral.
    var isNeutral: Bool {
        switch flowCase {
        case .notRead, .sourceUnknown, .adapterUnmeasured: return true
        default: return false
        }
    }
    var neutralSymbol: String {
        switch flowCase {
        case .notRead, .sourceUnknown: return "questionmark.circle"
        default: return "powerplug"
        }
    }
    var neutralTitle: String {
        switch flowCase {
        case .notRead: return "Power source not yet read"
        case .sourceUnknown: return "Power source not reported"
        case .adapterUnmeasured: return "Plugged in · adapter power not reported"
        default: return ""
        }
    }
    var adapterWattsText: String { String(format: "%.1f W", adapterToMac + adapterToBattery) }
    var batteryWattsText: String { batteryWatts.map { String(format: "%+.1f W", $0) } ?? "—" }
    var macWattsText: String { macWattsAvailable ? String(format: "%.1f W", macWatts) : "—" }
    /// Compact wording for the bar; the card and accessibility caption carry the full sentence.
    var freshnessChip: String? {
        switch freshness {
        case .current, .unavailable: return nil
        case .lastKnown(let failed): return failed ? "last known · failed" : "last known"
        case .waiting(let kind, let failed):
            let waiting = kind == .wake ? "waiting after wake" : "waiting after power change"
            return failed ? waiting + " · failed" : waiting
        }
    }
    var caption: String {
        switch flowCase {
        case .notRead: return "Power source not yet read."
        case .sourceUnknown: return "Power source not reported: this reading didn't say whether the charger is connected."
        case .adapterUnmeasured: return "Plugged in: the charger is connected, but adapter power isn't reported yet."
        case .pluggedIdle:
            return batteryWatts == nil ? "Plugged in: battery power isn't reported for this reading."
                                       : "Plugged in: the battery is idle; no charge or discharge is measured."
        case .atLimit: return "At your limit: the charger powers the Mac directly and the battery rests."
        case .charging: return "Charging: the charger runs the Mac and the rest goes into the battery."
        case .onBattery:
            return batteryWatts == nil ? "On battery: the battery is the only source, but its power isn't reported."
                                       : "On battery: the battery is the only source."
        case .batterySupplement: return "Plugged in: the battery is supplying some of the power right now."
        case .chargerTooWeak: return "Charger too weak: the battery covers what the charger can't."
        }
    }
    /// The freshness clause shared by the visible card and the accessibility label.
    private var freshnessNote: String? {
        switch freshness {
        case .current, .unavailable: return nil
        case .lastKnown(let failed):
            return failed ? "Last known power flow; the latest refresh failed" : "Last known power flow"
        case .waiting(let kind, let failed):
            let waiting = "Last known power flow " + kind.afterText + ", waiting for a fresh reading"
            return failed ? waiting + "; the latest refresh failed" : waiting
        }
    }
    var displayCaption: String { freshnessNote.map { $0 + ". " + caption } ?? caption }
    var accessibilityCaption: String { freshnessNote == nil ? "Power flow. " + caption : displayCaption }

    /// - Parameters:
    ///   - adapter: SystemPowerIn (W). Nil, negative or non-finite means unmeasured.
    ///   - battery: signed battery power (+ charging). Non-finite means unmeasured.
    ///   - system: SystemLoad (W). Nil, negative or non-finite means unmeasured.
    ///   - externalPower: the explicit `ExternalConnected` value; only meaningful when `sourceKnown`.
    ///   - sourceKnown: whether the reading actually reported `ExternalConnected`.
    ///   - limitReached: distinct evidence that the measured level is exactly at the configured
    ///     limit with charging explicitly stopped. Measured flow alone is not enough.
    ///   - adapterCapacity: the adapter's reported rated watts. A measured system load above it is
    ///     distinct evidence for `chargerTooWeak`; measured flow alone is not enough.
    ///   - freshness: the shared readout's freshness for the sample behind these values.
    static func make(adapter: Double?, battery: Double, system: Double?, externalPower: Bool, sourceKnown: Bool, soc: Double?, display: Double? = nil, usb: Double? = nil, available: Bool = true, limitReached: Bool = false, adapterCapacity: Double? = nil, freshness: Freshness = .current) -> PowerFlowModel {
        var m = PowerFlowModel()
        guard available, freshness != .unavailable else {
            m.flowCase = .notRead
            m.freshness = .unavailable
            return m
        }
        m.freshness = freshness
        guard sourceKnown else {
            m.flowCase = .sourceUnknown
            return m
        }
        let adapterValue = measured(adapter)
        let systemValue = measured(system)
        let batteryValue = battery.isFinite ? battery : nil
        let input = externalPower ? (adapterValue ?? 0) : 0
        let charge = batteryValue.map { max(0, $0) } ?? 0
        let drain = batteryValue.map { max(0, -$0) } ?? 0
        let load = systemValue ?? max(0, input - charge + drain)
        m.macWatts = load
        m.macWattsAvailable = systemValue != nil || batteryValue != nil
        m.batteryWatts = batteryValue
        m.adapterToBattery = input > 0 ? min(charge, input) : 0
        m.adapterToMac = max(0, input - m.adapterToBattery)
        m.batteryToMac = drain
        let capacity = positive(adapterCapacity)
        let capacityExceeded = capacity.flatMap { cap in systemValue.map { $0 > cap } } ?? false
        if !externalPower { m.flowCase = .onBattery }
        else if input < threshold { m.flowCase = .adapterUnmeasured }
        else if drain >= threshold { m.flowCase = capacityExceeded ? .chargerTooWeak : .batterySupplement }
        else if charge >= threshold { m.flowCase = .charging }
        else if limitReached { m.flowCase = .atLimit }
        else { m.flowCase = .pluggedIdle }
        guard !m.isNeutral else { return m }
        var parts: [Stream] = []
        var measuredParts = 0.0
        let socValue = measured(soc)
        m.socWatts = socValue
        if let socValue { parts.append(.init(id: "soc", title: "SoC", watts: socValue)); measuredParts += socValue }
        if let display = measured(display) { parts.append(.init(id: "display", title: "Display", watts: display)); measuredParts += display }
        if let usb = measured(usb) { parts.append(.init(id: "usb", title: "USB", watts: usb)); measuredParts += usb }
        if !parts.isEmpty { parts.append(.init(id: "other", title: "Other", watts: max(0, load - measuredParts))) }
        m.breakdown = parts
        return m
    }

    /// A measured value is finite and non-negative; anything else is not a reading.
    private static func measured(_ value: Double?) -> Double? {
        guard let value, value.isFinite, value >= 0 else { return nil }
        return value
    }
    /// Adapter capacity is a positive, finite, reported wattage.
    private static func positive(_ value: Double?) -> Double? {
        guard let value = measured(value), value > 0 else { return nil }
        return value
    }
}

enum PowerFlowCopy {
    static func expandLabel(expanded: Bool) -> String { expanded ? "Hide Power Flow" : "Show Power Flow" }
    static func breakdownLabel(details: Bool) -> String { details ? "Hide what is using the power" : "Show what is using the power" }
}

extension BatteryModel {
    /// Distinct evidence for "At your limit": an explicit source and charging status, plugged in,
    /// charging stopped, and the measured level exactly at the configured limit.
    var powerFlowAtLimit: Bool {
        battery.available && battery.sourceKnown && battery.plugged && battery.chargingKnown && !battery.charging
            && battery.percent == currentLimit
    }
    /// The adapter's own reported rated watts, not a capacity inferred from the measured flow.
    var powerFlowAdapterCapacity: Double? { battery.adapterMaxWatts > 0 ? battery.adapterMaxWatts : nil }
    var powerFlow: PowerFlowModel {
        // The chip total from IOReport, without the display engine (counted inside SoC anyway).
        PowerFlowModel.make(adapter: battery.adapterWatts, battery: battery.watts, system: battery.systemWatts,
                            externalPower: battery.plugged, sourceKnown: battery.sourceKnown, soc: socPower?.total,
                            available: battery.available, limitReached: powerFlowAtLimit,
                            adapterCapacity: powerFlowAdapterCapacity,
                            freshness: .from(readout: readout, status: readoutStatus()))
    }
}

/// Live diagram: Adapter → Battery → Mac, stream width proportional to watts. Click the Mac to show
/// what it uses; while hidden, a badge on the Mac counts the hidden streams.
struct PowerFlowView: View {
    @ObservedObject var model: BatteryModel
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.cardDensity) private var density
    @Environment(\.colorScheme) private var colorScheme
    var compact = false
    var tracksVisibility = true
    @State private var details = false
    init(model: BatteryModel, compact: Bool = false, tracksVisibility: Bool = true) {
        self.model = model
        self.compact = compact
        self.tracksVisibility = tracksVisibility
    }
    /// The popover asks for the compact card through `cardDensity`; an explicit `compact` still
    /// works, so the same card can sit in a narrow host anywhere.
    private var compactLayout: Bool { compact || density == .compact }
    var body: some View {
        let flow = model.powerFlow
        let symbol = flow.isNeutral ? flow.neutralSymbol : "point.3.connected.trianglepath.dotted"
        CareCard(title: "Power Flow", symbol: symbol, hue: Hue.power) {
            PowerFlowDiagram(flow: flow, details: details, accent: model.accentColor, adapterName: model.battery.available ? (model.battery.sourceKnown ? (model.battery.plugged ? "Adapter" : "Unplugged") : "Unknown") : "Not read", animate: model.uiVisible && !reduceMotion && !flow.lastKnown, compact: compactLayout) {
                Motion.run(reduceMotion) { details.toggle() }
            }
            .frame(height: compactLayout ? (flow.isNeutral ? 48 : 60) : 140)
            .frame(maxWidth: 560)
            .frame(maxWidth: .infinity)
            Text(flow.displayCaption)
                .font(.caption)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
            if details && !flow.isNeutral { breakdown(flow) }
        }.onAppear { if tracksVisibility { model.widgetAppeared("flow") } }.onDisappear { if tracksVisibility { model.widgetDisappeared("flow") } }
    }

    /// The measured breakdown, in a recessed well so the diagram stays the figure and this reads as
    /// its table. The wording, values and empty states are the same as before; only the surface is new.
    @ViewBuilder private func breakdown(_ flow: PowerFlowModel) -> some View {
        let rows = flow.visibleBreakdown
        let dark = colorScheme == .dark
        let loss = model.battery.adapterLossWatts
        let showsLoss = model.battery.sourceKnown && model.battery.plugged && (loss ?? 0) >= PowerFlowModel.threshold
        if flow.breakdown.isEmpty || !rows.isEmpty || showsLoss {
            VStack(spacing: 0) {
                if flow.breakdown.isEmpty {
                    Text(flow.lastKnown ? "The last known reading didn't include a power breakdown." : model.socSampler.knownUnavailable ? "This Mac doesn't report a power breakdown." : "Measuring…")
                        .font(.caption).foregroundStyle(.secondary)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .padding(.vertical, 4)
                    if showsLoss, let loss {
                        breakdownDivider(dark: dark)
                        breakdownRow("Charger conversion loss", value: String(format: "%.1f W", loss))
                    }
                } else {
                    ForEach(Array(rows.enumerated()), id: \.element.id) { index, part in
                        if index > 0 { breakdownDivider(dark: dark) }
                        breakdownRow(part.title, value: String(format: "%.1f W", part.watts))
                    }
                    if showsLoss, let loss {
                        if !rows.isEmpty { breakdownDivider(dark: dark) }
                        breakdownRow("Charger conversion loss", value: String(format: "%.1f W", loss))
                    }
                }
            }
            .padding(.horizontal, 10)
            .padding(.vertical, 3)
            .background(DS.insetFill(dark: dark), in: RoundedRectangle(cornerRadius: DS.Radius.tile, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: DS.Radius.tile, style: .continuous).strokeBorder(DS.hairline(dark: dark), lineWidth: 1))
        }
        Text("SoC is the chip (CPU, GPU, Neural Engine, memory). Display and USB appear when the Mac reports them; Other is everything not measured separately. Streams under 1 W are hidden.")
            .font(.caption2).foregroundStyle(.secondary)
            .fixedSize(horizontal: false, vertical: true)
    }
    private func breakdownRow(_ title: String, value: String) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: DS.Space.s) {
            Text(title).foregroundStyle(.secondary)
            Spacer(minLength: DS.Space.s)
            Text(value).monospacedDigit()
        }
        .font(.caption)
        .padding(.vertical, 4)
    }
    private func breakdownDivider(dark: Bool) -> some View {
        Rectangle().fill(DS.hairline(dark: dark)).frame(height: 1).accessibilityHidden(true)
    }
}

struct PowerFlowDiagram: View {
    var flow: PowerFlowModel
    var details: Bool
    var accent: Color
    var adapterName: String
    var animate: Bool = false
    var compact = false
    var toggle: () -> Void
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.staticRendering) private var staticRendering
    @Environment(\.colorScheme) private var colorScheme

    private var adapterFlows: Bool { flow.adapterToMac + flow.adapterToBattery >= PowerFlowModel.threshold }
    private var batteryCharges: Bool { flow.adapterToBattery >= PowerFlowModel.threshold }
    private var batterySupplies: Bool { flow.batteryToMac >= PowerFlowModel.threshold }
    private var batteryActive: Bool { batteryCharges || batterySupplies }
    private var macActive: Bool { flow.macWattsAvailable && flow.macWatts >= PowerFlowModel.threshold }
    /// Green while the pack fills, orange while it covers the Mac; both are existing palette hues.
    private var batteryColor: Color { batterySupplies ? Hue.heat : Hue.charge }
    private var batteryTitle: String { "Battery" }

    var body: some View {
        Group {
            if flow.isNeutral {
                neutral
            } else if compact {
                compactRow
            } else {
                regularDiagram
            }
        }
        .accessibilityElement(children: .combine)
        .accessibilityLabel(flow.accessibilityCaption)
    }

    // MARK: Neutral (nothing trustworthy to draw)

    @ViewBuilder private var neutral: some View {
        if compact {
            HStack(spacing: DS.Space.s) {
                Image(systemName: flow.neutralSymbol)
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundStyle(.secondary)
                    .frame(width: 26, height: 26)
                    .background(DS.insetFill(dark: colorScheme == .dark), in: Circle())
                    .accessibilityHidden(true)
                Text(flow.neutralTitle)
                    .font(.system(size: 11.5, weight: .medium))
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
                Spacer(minLength: 0)
            }
        } else {
            VStack(spacing: 6) {
                Image(systemName: flow.neutralSymbol)
                    .font(.title2).foregroundStyle(.secondary)
                Text(flow.neutralTitle)
                    .font(.caption).foregroundStyle(.secondary).multilineTextAlignment(.center)
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
    }

    // MARK: Compact row (the popover card)

    /// Three tinted tiles in one line, joined by short connectors. It keeps the same reading order
    /// and the same tap target on the Mac as the full diagram, in a third of the height.
    private var compactRow: some View {
        GeometryReader { geo in
            let tileWidth = max(56, min(84, (geo.size.width - 48) / 3))
            HStack(spacing: 0) {
                nodeTile(symbol: adapterName == "Unplugged" ? "powerplug" : "powerplug.fill", title: adapterName,
                         value: flow.adapterWattsText, color: Hue.adapter, active: adapterFlows,
                         width: tileWidth, compact: true)
                FlowConnector(color: Hue.adapter, active: adapterFlows, compact: true, flexible: true)
                nodeTile(symbol: "battery.75percent", title: batteryTitle, value: flow.batteryWattsText,
                         color: batteryColor, active: batteryActive, width: tileWidth, compact: true)
                FlowConnector(color: batterySupplies ? Hue.heat : Hue.adapter, active: batterySupplies || adapterFlows, compact: true, flexible: true)
                macNode(width: tileWidth, compact: true)
            }
            .padding(.trailing, 12)
            .frame(maxHeight: .infinity)
        }
    }

    // MARK: Full diagram (the dashboard card)

    private var regularDiagram: some View {
        GeometryReader { geo in
            let w = geo.size.width, h = geo.size.height
            let nodeWidth = min(104, max(64, w * 0.22))
            let nodeHeight: CGFloat = 64
            let topY = nodeHeight / 2 + 4
            let bottomY = h - nodeHeight / 2 - 4
            let adapter = CGPoint(x: nodeWidth / 2 + 10, y: topY)
            let battery = CGPoint(x: w * 0.44, y: bottomY)
            let mac = CGPoint(x: w - nodeWidth / 2 - 10, y: topY + 6)
            let total = max(1, flow.adapterToMac + flow.adapterToBattery + flow.batteryToMac)
            // The two streams into the Mac enter a little apart, so a supplemental battery flow
            // stays visible beside the adapter stream instead of hiding under it.
            let macOffset: CGFloat = 7
            ZStack {
                // Adaptive energy pulses + comet trails glide along active cubic Bezier streams;
                // pauses completely when hidden, idle (no active stream), or under Reduce Motion.
                let anyFlow = adapterFlows || batterySupplies
                let flowInterval = BatteryAnimationPacing.flowInterval(lowPower: ProcessInfo.processInfo.isLowPowerModeEnabled, active: animate && !reduceMotion && !staticRendering, anyFlow: anyFlow)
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
                        func curve(_ a: CGPoint, _ b: CGPoint) -> (path: Path, c1: CGPoint, c2: CGPoint) {
                            let c1 = CGPoint(x: (a.x + b.x) / 2, y: a.y)
                            let c2 = CGPoint(x: (a.x + b.x) / 2, y: b.y)
                            var path = Path(); path.move(to: a)
                            path.addCurve(to: b, control1: c1, control2: c2)
                            return (path, c1, c2)
                        }
                        // A quiet dashed guide for a path that is not carrying measurable power, so
                        // the topology still reads without pretending a flow exists.
                        func idleStream(_ a: CGPoint, _ b: CGPoint) {
                            let path = curve(a, b).path
                            context.stroke(path, with: .color(.secondary.opacity(colorScheme == .dark ? 0.42 : 0.32)),
                                           style: StrokeStyle(lineWidth: 1.1, lineCap: .round, dash: [3, 4]))
                        }
                        func stream(_ a: CGPoint, _ b: CGPoint, _ watts: Double, _ color: Color) {
                            guard watts >= PowerFlowModel.threshold else { return }
                            let width = max(3, 24 * watts / total)
                            let (path, c1, c2) = curve(a, b)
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
                        // An arrowhead just outside the destination tile states the direction.
                        // Sample back from the endpoint until the curve leaves the tile, so a
                        // stream entering from the side and one entering from the top both get a
                        // head on the tile's edge, angled along the path.
                        func arrowhead(from a: CGPoint, to tileCenter: CGPoint, endY: CGFloat, width: Double, color: Color) {
                            let size = max(7, min(14, width * 1.05))
                            let b = CGPoint(x: tileCenter.x, y: endY)
                            let (_, c1, c2) = curve(a, b)
                            let tile = CGRect(x: tileCenter.x - nodeWidth / 2, y: tileCenter.y - nodeHeight / 2,
                                              width: nodeWidth, height: nodeHeight)
                            var boundary = b
                            var direction = CGPoint(x: 1, y: 0)
                            var u: CGFloat = 1
                            while u > 0.25 {
                                let point = bezierPoint(u, a, c1, c2, b)
                                if !tile.contains(point) {
                                    let before = bezierPoint(max(0, u - 0.02), a, c1, c2, b)
                                    boundary = point
                                    direction = CGPoint(x: point.x - before.x, y: point.y - before.y)
                                    break
                                }
                                u -= 0.01
                            }
                            let length = max(0.001, (direction.x * direction.x + direction.y * direction.y).squareRoot())
                            let forward = CGPoint(x: direction.x / length, y: direction.y / length)
                            let tip = CGPoint(x: boundary.x - forward.x * 2, y: boundary.y - forward.y * 2)
                            let base = CGPoint(x: tip.x - forward.x * size, y: tip.y - forward.y * size)
                            let across = CGPoint(x: -forward.y * size * 0.62, y: forward.x * size * 0.62)
                            var head = Path()
                            head.move(to: CGPoint(x: base.x + across.x, y: base.y + across.y))
                            head.addLine(to: tip)
                            head.addLine(to: CGPoint(x: base.x - across.x, y: base.y - across.y))
                            head.closeSubpath()
                            context.fill(head, with: .color(color))
                            // A thin card-coloured outline separates the head from the thick stream
                            // it sits on, so the arrow reads as a direction rather than a bulge.
                            context.stroke(head, with: .color(DS.cardFill(dark: colorScheme == .dark)),
                                           style: StrokeStyle(lineWidth: 1.4, lineJoin: .round))
                        }

                        let adapterToMacEnd = CGPoint(x: mac.x, y: mac.y + macOffset)
                        let batteryToMacEnd = CGPoint(x: mac.x, y: mac.y - macOffset)
                        if flow.adapterToMac >= PowerFlowModel.threshold { stream(adapter, adapterToMacEnd, flow.adapterToMac, Hue.adapter) } else { idleStream(adapter, adapterToMacEnd) }
                        if flow.adapterToBattery >= PowerFlowModel.threshold { stream(adapter, battery, flow.adapterToBattery, Hue.charge) } else { idleStream(adapter, battery) }
                        if flow.batteryToMac >= PowerFlowModel.threshold { stream(battery, batteryToMacEnd, flow.batteryToMac, Hue.heat) } else { idleStream(battery, batteryToMacEnd) }
                        if flow.adapterToMac >= PowerFlowModel.threshold {
                            arrowhead(from: adapter, to: mac, endY: adapterToMacEnd.y, width: max(3, 24 * flow.adapterToMac / total), color: Hue.adapter)
                        }
                        if flow.adapterToBattery >= PowerFlowModel.threshold {
                            arrowhead(from: adapter, to: battery, endY: battery.y, width: max(3, 24 * flow.adapterToBattery / total), color: Hue.charge)
                        }
                        if flow.batteryToMac >= PowerFlowModel.threshold {
                            arrowhead(from: battery, to: mac, endY: batteryToMacEnd.y, width: max(3, 24 * flow.batteryToMac / total), color: Hue.heat)
                        }
                    }
                }
                nodeTile(symbol: adapterName == "Unplugged" ? "powerplug" : "powerplug.fill", title: adapterName,
                         value: flow.adapterWattsText, color: Hue.adapter, active: adapterFlows,
                         width: nodeWidth, compact: false).position(adapter)
                nodeTile(symbol: "battery.75percent", title: batteryTitle, value: flow.batteryWattsText,
                         color: batteryColor, active: batteryActive, width: nodeWidth, compact: false).position(battery)
                macNode(width: nodeWidth, compact: false).position(mac)
            }
        }
    }

    // MARK: Pieces

    private func nodeTile(symbol: String, title: String, value: String, color: Color, active: Bool,
                          width: CGFloat, compact: Bool, disclosure: Bool = false) -> some View {
        PowerFlowNodeTile(symbol: symbol, title: title, value: value, color: color, active: active,
                          compact: compact, disclosure: disclosure, disclosed: details, width: width)
    }

    /// The Mac is the disclosure control for the breakdown, so it is a real button with the same
    /// label and help text; the count badge only counts streams hidden below.
    private func macNode(width: CGFloat, compact: Bool) -> some View {
        Button(action: toggle) {
            ZStack(alignment: .topTrailing) {
                nodeTile(symbol: "laptopcomputer", title: "Mac", value: flow.macWattsText, color: Hue.time,
                         active: macActive, width: width, compact: compact, disclosure: true)
                if !flow.visibleBreakdown.isEmpty { countBadge(compact: compact) }
            }
        }
        .buttonStyle(.plain)
        .help(PowerFlowCopy.breakdownLabel(details: details))
        .accessibilityLabel(PowerFlowCopy.breakdownLabel(details: details))
    }

    private func countBadge(compact: Bool) -> some View {
        let badge = Contrast.solid(Contrast.RGB(accent), minimum: Contrast.text)
        let size: CGFloat = compact ? 15 : 16
        return Text("\(flow.visibleBreakdown.count)")
            .font(.system(size: compact ? 8.5 : 9, weight: .bold, design: .rounded).monospacedDigit())
            .foregroundStyle(badge.ink.color)
            .frame(width: size, height: size)
            .background(Circle().fill(badge.fill.color))
            .overlay(Circle().strokeBorder(DS.cardFill(dark: colorScheme == .dark), lineWidth: 1.5))
            .offset(x: 5, y: -5)
            .accessibilityHidden(true)
    }
}

/// One tile in the diagram: a coloured symbol disc over a small title and the measured value.
/// Active tiles are tinted with their own hue and their labels use `Contrast.ink` on that tint,
/// so the colour is reinforcement rather than the only signal.
private struct PowerFlowNodeTile: View {
    var symbol: String
    var title: String
    var value: String
    var color: Color
    var active: Bool
    var compact: Bool
    var disclosure: Bool
    var disclosed: Bool
    var width: CGFloat
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.cardHue) private var cardHue

    var body: some View {
        let dark = colorScheme == .dark
        let context = cardHue ?? Hue.power
        let tile = Contrast.tinted(color, alpha: Contrast.tileAlpha, context: context, dark: dark)
        let titleInk = active ? Contrast.ink(color, on: tile, dark: dark).color : Color.secondary
        let disc = compact ? CGFloat(20) : CGFloat(24)
        VStack(spacing: 1) {
            icon(diameter: disc, dark: dark)
            HStack(spacing: 2) {
                Text(title)
                    .font(.system(size: compact ? 9.5 : 10, weight: .semibold))
                    .lineLimit(1)
                    .minimumScaleFactor(0.8)
                if disclosure {
                    Image(systemName: disclosed ? "chevron.up" : "chevron.down")
                        .font(.system(size: 7.5, weight: .bold))
                        .accessibilityHidden(true)
                }
            }
            .foregroundStyle(titleInk)
            Text(value)
                .font(.system(size: compact ? 12 : 13, weight: .semibold, design: .rounded).monospacedDigit())
                .lineLimit(1)
                .minimumScaleFactor(0.75)
                .foregroundStyle(active ? Color.primary : Color.secondary)
                .contentTransition(.numericText())
        }
        .padding(.horizontal, 5)
        .frame(width: width, height: compact ? 56 : 64)
        .background(active ? tile.color : DS.insetFill(dark: dark),
                    in: RoundedRectangle(cornerRadius: DS.Radius.tile, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: DS.Radius.tile, style: .continuous)
            .strokeBorder(active ? color.opacity(dark ? 0.34 : 0.24) : DS.hairline(dark: dark), lineWidth: 1))
        .accessibilityHidden(true)
    }

    @ViewBuilder private func icon(diameter: CGFloat, dark: Bool) -> some View {
        let solid = Contrast.solid(Contrast.RGB(color), minimum: Contrast.graphic)
        Group {
            if active {
                Image(systemName: symbol)
                    .font(.system(size: compact ? 10 : 11, weight: .bold))
                    .foregroundStyle(solid.ink.color)
                    .frame(width: diameter, height: diameter)
                    .background(LinearGradient(colors: [solid.fill.color, Hue.deep(solid.fill.color)], startPoint: .top, endPoint: .bottom), in: Circle())
            } else {
                Image(systemName: symbol)
                    .font(.system(size: compact ? 10 : 11, weight: .bold))
                    .foregroundStyle(.secondary)
                    .frame(width: diameter, height: diameter)
                    .background(DS.insetFill(dark: dark), in: Circle())
                    .overlay(Circle().strokeBorder(DS.hairline(dark: dark), lineWidth: 1))
            }
        }
    }
}

/// The dashboard's one-line summary; clicking the bar opens the full diagram.
struct PowerFlowBar: View {
    @ObservedObject var model: BatteryModel
    @Environment(\.accessibilityReduceMotion) private var reduce
    @Environment(\.colorScheme) private var colorScheme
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
        let batColor: Color = watts > 0.5 ? model.accentColor : watts < -0.5 ? .orange : .secondary
        VStack(alignment: .leading, spacing: DS.Space.s) {
            Button { Motion.run(reduce) { expanded.toggle() } } label: {
                Group {
                    if flow.isNeutral {
                        Label(flow.neutralTitle, systemImage: flow.neutralSymbol).foregroundStyle(.secondary)
                    } else {
                        // Wide: three coloured nodes joined by connectors. Narrow: the same nodes at
                        // a smaller scale, then the SoC reading, then the plain one-line fallback.
                        ViewThatFits(in: .horizontal) {
                            stripRow(flow: flow, compact: false, showSoC: true)
                            stripRow(flow: flow, compact: true, showSoC: true)
                            stripRow(flow: flow, compact: true, showSoC: false)
                            compactSummary(flow: flow, batColor: batColor, spacing: 6)
                        }
                    }
                }
                .padding(.trailing, 28)
                .frame(maxWidth: .infinity, alignment: .leading)
                .overlay(alignment: .trailing) {
                    Image(systemName: "chevron.down")
                        .font(.system(size: 10, weight: .semibold))
                        .rotationEffect(.degrees(expanded ? 180 : 0))
                        .foregroundStyle(.secondary)
                        .frame(width: 20, height: 20)
                        .accessibilityHidden(true)
                }
                .font(.callout.monospacedDigit())
                .contentTransition(.numericText())
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .help(PowerFlowCopy.expandLabel(expanded: expanded))
            .accessibilityLabel(PowerFlowCopy.expandLabel(expanded: expanded))
            .accessibilityValue(flow.accessibilityCaption)
            if let chip = flow.freshnessChip {
                Text(chip).font(.caption2).foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            if expanded {
                PowerFlowView(model: model, tracksVisibility: tracksVisibility)
                    .transition(reduce ? .opacity : .opacity.combined(with: .scale(scale: 0.985, anchor: .top)))
            }
        }
        .clipped()
        .padding(DS.Space.m)
        .background(LinearGradient(colors: [Hue.power.opacity(hovered && !reduce ? 0.20 : 0.13), Hue.adapter.opacity(0.08)], startPoint: .leading, endPoint: .trailing),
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

    private func stripRow(flow: PowerFlowModel, compact: Bool, showSoC: Bool) -> some View {
        let watts = flow.batteryWatts ?? 0
        return HStack(spacing: compact ? 4 : 10) {
            FlowNode(symbol: model.battery.plugged ? "powerplug.fill" : "powerplug", title: "Adapter", value: flow.adapterWattsText,
                     color: Hue.adapter, active: model.battery.plugged, compact: compact)
            FlowConnector(color: Hue.adapter, active: adapterFlows, compact: compact)
            FlowNode(symbol: batterySymbol(watts), title: watts > 0.5 ? "Charging" : watts < -0.5 ? "Discharging" : "Battery",
                     value: flow.batteryWattsText, color: nodeBatteryColor(watts), active: abs(watts) > 0.5 || model.battery.available, compact: compact)
            FlowConnector(color: nodeBatteryColor(watts), active: abs(watts) > 0.5 || adapterFlows, compact: compact)
            FlowNode(symbol: "laptopcomputer", title: "Mac", value: flow.macWattsText, color: Hue.time, active: true, compact: compact)
            if showSoC, let soc = flow.socWatts {
                Text(String(format: "SoC %.1f W", soc))
                    .font(.system(size: compact ? 10.5 : 11, weight: .medium, design: .rounded).monospacedDigit())
                    .foregroundStyle(.secondary)
                    .fixedSize()
            }
        }
    }

    /// The one-line summary. Every reading keeps its full width (no "25…"): `ViewThatFits`
    /// tries the tinted nodes first, then this plain row as the last resort.
    private func compactSummary(flow: PowerFlowModel, batColor: Color, spacing: CGFloat) -> some View {
        let dark = colorScheme == .dark
        let strip = Contrast.flowStrip(dark: dark)
        let batteryInk = batColor == .secondary ? Color.secondary : Contrast.ink(batColor, on: strip, dark: dark).color
        return HStack(spacing: spacing) {
            Label(flow.adapterWattsText, systemImage: model.battery.plugged ? "powerplug.fill" : "powerplug")
                .foregroundStyle(model.battery.plugged ? .primary : .secondary)
                .fixedSize()
            Image(systemName: "arrow.right")
                .foregroundStyle(adapterFlows ? Contrast.ink(Hue.adapter, on: strip, dark: dark).color : .secondary)
            Label(flow.batteryWattsText, systemImage: "battery.75percent")
                .foregroundStyle(batteryInk)
                .fixedSize()
            Image(systemName: "arrow.right")
                .foregroundStyle(batteryInk.opacity(0.85))
            Label(flow.macWattsText, systemImage: "laptopcomputer")
                .fixedSize()
        }
    }
}

/// One end of the power-flow strip: a coloured symbol disc, a small title and the reading.
/// The title names the state ("Charging", "Discharging"), so colour is never the only cue.
struct FlowNode: View {
    var symbol: String
    var title: String
    var value: String
    var color: Color
    var active: Bool
    var compact = false
    @Environment(\.colorScheme) private var colorScheme
    var body: some View {
        let dark = colorScheme == .dark
        let disc = Contrast.solid(Contrast.RGB(color), minimum: Contrast.graphic)
        let strip = Contrast.flowStrip(dark: dark)
        let muted = Contrast.muted(on: strip, dark: dark).color
        HStack(spacing: compact ? 4 : 7) {
            Image(systemName: symbol)
                .font(.system(size: compact ? 10 : 11, weight: .bold))
                .foregroundStyle(disc.ink.color)
                .frame(width: compact ? 20 : 26, height: compact ? 20 : 26)
                .background(LinearGradient(colors: [disc.fill.color, Hue.deep(disc.fill.color)], startPoint: .top, endPoint: .bottom), in: Circle())
                .saturation(active ? 1 : 0.2)
                .opacity(active ? 1 : 0.6)
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 1) {
                Text(title).font(.system(size: compact ? 9 : 10, weight: .medium))
                    .lineLimit(1)
                    .foregroundStyle(active ? Contrast.ink(color, on: strip, dark: dark).color : muted)
                Text(value).font(.system(size: compact ? 11.5 : 13, weight: .semibold, design: .rounded).monospacedDigit())
                    .lineLimit(1)
                    .foregroundStyle(active ? Color.primary : muted)
                    .contentTransition(.numericText())
            }
            .fixedSize()
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(title)
        .accessibilityValue(Self.spokenValue(value: value, active: active))
    }
    static func spokenValue(value: String, active: Bool) -> String {
        let spoken = value == "—" || value.isEmpty ? "not measured" : value.replacingOccurrences(of: " W", with: " watts")
        return active ? spoken : spoken + ", idle"
    }
}

/// The line between two nodes. While power flows it is solid and coloured; when idle it is a
/// grey dashed line, so the difference does not depend on colour. It never animates.
struct FlowConnector: View {
    var color: Color
    var active: Bool
    var compact = false
    /// A stretching connector fills the space between fixed-width tiles (the compact diagram).
    var flexible = false
    var body: some View {
        HStack(spacing: compact ? 1.5 : 2) {
            ConnectorLine()
                .stroke(active ? AnyShapeStyle(LinearGradient(colors: [color.opacity(0.35), color], startPoint: .leading, endPoint: .trailing))
                               : AnyShapeStyle(Color.secondary.opacity(0.45)),
                        style: StrokeStyle(lineWidth: compact ? 1.5 : 2, lineCap: .round, dash: active ? [] : [3, 3]))
                .frame(height: compact ? 1.5 : 2)
            Image(systemName: "chevron.right")
                .font(.system(size: compact ? 7.5 : 9, weight: .heavy))
                .foregroundStyle(active ? color : Color.secondary.opacity(0.5))
        }
        .frame(minWidth: compact ? 10 : 22, idealWidth: compact ? 14 : 44, maxWidth: flexible ? .infinity : (compact ? 20 : 64))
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
