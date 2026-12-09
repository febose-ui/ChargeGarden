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
        [Stream(id: "adapterMac", title: AppText.PowerFlow.adapterMac, watts: adapterToMac), Stream(id: "adapterBattery", title: AppText.PowerFlow.adapterBattery, watts: adapterToBattery), Stream(id: "batteryMac", title: AppText.PowerFlow.batteryMac, watts: batteryToMac)].filter { $0.watts >= Self.threshold }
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
        case .notRead: return AppText.PowerFlow.powerSourceNotYetRead
        case .sourceUnknown: return AppText.PowerFlow.powerSourceNotReported
        case .adapterUnmeasured: return AppText.PowerFlow.pluggedInAdapterPowerNotReported
        default: return ""
        }
    }
    var adapterWattsText: String { DisplayFormat.watts(adapterToMac + adapterToBattery) }
    var batteryWattsText: String { batteryWatts.map { DisplayFormat.watts($0, signed: true) } ?? "—" }
    var macWattsText: String { macWattsAvailable ? DisplayFormat.watts(macWatts) : "—" }
    /// Compact wording for the bar; the card and accessibility caption carry the full sentence.
    var freshnessChip: String? {
        switch freshness {
        case .current, .unavailable: return nil
        case .lastKnown(let failed): return failed ? AppText.PowerFlow.lastKnownFailed : AppText.PowerFlow.lastKnown
        case .waiting(let kind, let failed):
            let waiting = kind == .wake ? AppText.PowerFlow.waitingAfterWake : AppText.PowerFlow.waitingAfterPowerChange
            return failed ? waiting + " · failed" : waiting
        }
    }
    var caption: String {
        switch flowCase {
        case .notRead: return AppText.PowerFlow.powerSourceNotYetReadSentence
        case .sourceUnknown: return AppText.PowerFlow.powerSourceNotReportedThisReadingDidn
        case .adapterUnmeasured: return AppText.PowerFlow.pluggedInTheChargerIsConnectedBut
        case .pluggedIdle:
            return batteryWatts == nil ? AppText.PowerFlow.pluggedInBatteryPowerIsnTReported
                                       : AppText.PowerFlow.pluggedInTheBatteryIsIdleNo
        case .atLimit: return AppText.PowerFlow.atYourLimitTheChargerPowersThe
        case .charging: return AppText.PowerFlow.chargingTheChargerRunsTheMacAnd
        case .onBattery:
            return batteryWatts == nil ? AppText.PowerFlow.onBatteryTheBatteryIsTheOnly
                                       : AppText.PowerFlow.onBatteryTheBatteryIsTheOnlySource
        case .batterySupplement: return AppText.PowerFlow.pluggedInTheBatteryIsSupplyingSome
        case .chargerTooWeak: return AppText.PowerFlow.chargerTooWeakTheBatteryCoversWhat
        }
    }
    /// The freshness clause shared by the visible card and the accessibility label.
    private var freshnessNote: String? {
        switch freshness {
        case .current, .unavailable: return nil
        case .lastKnown(let failed):
            return failed ? AppText.PowerFlow.lastKnownPowerFlowTheLatestRefresh : AppText.PowerFlow.lastKnownPowerFlow
        case .waiting(let kind, let failed):
            let waiting = AppText.PowerFlow.lastKnownPowerFlowPrefix + kind.afterText + AppText.PowerFlow.waitingForAFreshReading
            return failed ? waiting + AppText.PowerFlow.theLatestRefreshFailed : waiting
        }
    }
    var displayCaption: String { freshnessNote.map { $0 + ". " + caption } ?? caption }
    var accessibilityCaption: String { freshnessNote == nil ? AppText.PowerFlow.powerFlow + caption : displayCaption }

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
        if let socValue { parts.append(.init(id: "soc", title: AppText.PowerFlow.soc, watts: socValue)); measuredParts += socValue }
        if let display = measured(display) { parts.append(.init(id: "display", title: AppText.PowerFlow.display, watts: display)); measuredParts += display }
        if let usb = measured(usb) { parts.append(.init(id: "usb", title: AppText.PowerFlow.usb, watts: usb)); measuredParts += usb }
        if !parts.isEmpty { parts.append(.init(id: "other", title: AppText.PowerFlow.other, watts: max(0, load - measuredParts))) }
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
    static func expandLabel(expanded: Bool) -> String { expanded ? AppText.PowerFlow.hidePowerFlow : AppText.PowerFlow.showPowerFlow }
    static func breakdownLabel(details: Bool) -> String { details ? AppText.PowerFlow.hideWhatIsUsingThePower : AppText.PowerFlow.showWhatIsUsingThePower }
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
            Text(flow.displayCaption).font(.caption).foregroundStyle(.secondary)
            if details && !flow.isNeutral {
                ForEach(flow.visibleBreakdown) { part in
                    HStack { Text(part.title).foregroundStyle(.secondary); Spacer(); Text(DisplayFormat.watts(part.watts)).monospacedDigit() }.font(.caption)
                }
                if flow.breakdown.isEmpty { Text(flow.lastKnown ? AppText.PowerFlow.theLastKnownReadingDidnTInclude : model.socSampler.knownUnavailable ? AppText.PowerFlow.thisMacDoesnTReportAPower : AppText.PowerFlow.measuring).font(.caption).foregroundStyle(.secondary) }
                if let loss = model.battery.adapterLossWatts, model.battery.sourceKnown, model.battery.plugged, loss >= PowerFlowModel.threshold {
                    HStack { Text(AppText.PowerFlow.chargerConversionLoss).foregroundStyle(.secondary); Spacer(); Text(DisplayFormat.watts(loss)).monospacedDigit() }.font(.caption)
                }
                Text(AppText.PowerFlow.socIsTheChipCpuGpuNeural).font(.caption2).foregroundStyle(.secondary)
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
                    .font(.title2).foregroundStyle(.secondary)
                Text(flow.neutralTitle)
                    .font(.caption).foregroundStyle(.secondary).multilineTextAlignment(.center)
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
                            node("laptopcomputer", AppText.PowerFlow.mac, macNodeWatts, highlight: flow.macWatts >= PowerFlowModel.threshold ? Color.primary.opacity(0.25) : nil)
                            if !details && !flow.visibleBreakdown.isEmpty {
                                Text("\(flow.visibleBreakdown.count)").font(.caption2.bold()).foregroundStyle(.white).padding(DS.Inset.badge).background(Circle().fill(accent)).offset(x: 8, y: -6)
                            }
                        }
                    }.buttonStyle(.plain)
                     .help(PowerFlowCopy.breakdownLabel(details: details))
                     .accessibilityLabel(PowerFlowCopy.breakdownLabel(details: details))
                     .position(mac)
                    if details {
                        ForEach(Array(flow.visibleBreakdown.enumerated()), id: \.element.id) { i, part in
                            Text(part.title + " " + DisplayFormat.watts(part.watts)).font(.caption2.monospacedDigit()).position(x: w - 34, y: h * (CGFloat(i) + 0.5) / CGFloat(max(1, flow.visibleBreakdown.count)))
                        }
                    }
                }
            }.accessibilityElement(children: .combine).accessibilityLabel(flow.accessibilityCaption)
        }
    }
    func node(_ symbol: String, _ title: String, _ watts: Double?, signed: Bool = false, highlight: Color? = nil) -> some View {
        VStack(spacing: 1) {
            Image(systemName: symbol).font(.title3).foregroundStyle(highlight ?? .primary)
            Text(title).font(.caption2)
            Text(watts.map { DisplayFormat.watts($0, signed: signed) } ?? "—").font(.caption2.monospacedDigit()).foregroundStyle(.secondary)
        }
        .padding(.horizontal, DS.Space.s).padding(.vertical, DS.Space.xs)
        .background(RoundedRectangle(cornerRadius: DS.Radius.inset).fill(.background.opacity(0.88)))
        .overlay(RoundedRectangle(cornerRadius: DS.Radius.inset).stroke((highlight ?? Color.primary).opacity(highlight == nil ? 0.10 : 0.35), lineWidth: 1))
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
        let batColor: Color = watts > 0.5 ? model.accentColor : watts < -0.5 ? .orange : .secondary
        VStack(alignment: .leading, spacing: 8) {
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
                                    Text(AppText.PowerFlow.socPrefix + DisplayFormat.watts(soc)).font(.caption.monospacedDigit()).foregroundStyle(.secondary).fixedSize()
                                }
                            }
                            compactSummary(flow: flow, batColor: batColor, spacing: 14, showSoC: true)
                            compactSummary(flow: flow, batColor: batColor, spacing: 8, showSoC: false)
                            compactSummary(flow: flow, batColor: batColor, spacing: 5, showSoC: false).font(.caption.monospacedDigit())
                        }
                    }
                    Spacer(minLength: 0)
                    Image(systemName: "chevron.down")
                        .rotationEffect(.degrees(expanded ? 180 : 0))
                        .foregroundStyle(.secondary)
                }
                .font(.callout.monospacedDigit())
                .contentTransition(.numericText())
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .help(PowerFlowCopy.expandLabel(expanded: expanded))
            .accessibilityLabel(PowerFlowCopy.expandLabel(expanded: expanded))
            .accessibilityValue(flow.accessibilityCaption)
            if let chip = flow.freshnessChip { Text(chip).font(.caption2).foregroundStyle(.secondary) }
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

    /// The one-line summary. Every reading keeps its full width (no "25…"): `ViewThatFits`
    /// tries this with less spacing, without the SoC reading, then in a smaller size.
    @ViewBuilder private func compactSummary(flow: PowerFlowModel, batColor: Color, spacing: CGFloat, showSoC: Bool) -> some View {
        HStack(spacing: spacing) {
            Label(flow.adapterWattsText, systemImage: model.battery.plugged ? "powerplug.fill" : "powerplug")
                .foregroundStyle(model.battery.plugged ? .primary : .secondary)
                .fixedSize()
            Image(systemName: "arrow.right")
                .foregroundStyle(adapterFlows ? model.accentColor : .secondary)
            Label(flow.batteryWattsText, systemImage: "battery.75percent")
                .foregroundStyle(batColor)
                .fixedSize()
            Image(systemName: "arrow.right")
                .foregroundStyle(batColor.opacity(0.85))
            Label(flow.macWattsText, systemImage: "laptopcomputer")
                .fixedSize()
            if showSoC, let soc = flow.socWatts { Text(AppText.PowerFlow.socPrefix + DisplayFormat.watts(soc)).foregroundStyle(.secondary).fixedSize() }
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
    @Environment(\.colorScheme) private var colorScheme
    var body: some View {
        let dark = colorScheme == .dark
        let disc = Contrast.solid(Contrast.RGB(color), minimum: Contrast.graphic)
        let strip = Contrast.flowStrip(dark: dark)
        HStack(spacing: 7) {
            Image(systemName: symbol)
                .font(DS.Font.flowTile)
                .foregroundStyle(disc.ink.color)
                .frame(width: 26, height: 26)
                .background(LinearGradient(colors: [disc.fill.color, Hue.deep(disc.fill.color)], startPoint: .top, endPoint: .bottom), in: Circle())
                .saturation(active ? 1 : 0.2)
                .opacity(active ? 1 : 0.6)
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 0) {
                Text(title).font(DS.Font.flowLabel)
                    .foregroundStyle(active ? Contrast.ink(color, on: strip, dark: dark).color : Contrast.muted(on: strip, dark: dark).color)
                Text(value).font(DS.Font.flowValue)
                    .foregroundStyle(active ? Color.primary : Contrast.muted(on: strip, dark: dark).color)
                    .contentTransition(.numericText())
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
        HStack(spacing: 2) {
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
