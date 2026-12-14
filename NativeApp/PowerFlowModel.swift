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
            return failed ? CopyText.format("{waiting} · failed", values: ["waiting": waiting]) : waiting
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
    ///   - battery: signed battery power (+ charging). Nil or non-finite means unmeasured.
    ///   - system: SystemLoad (W). Nil, negative or non-finite means unmeasured.
    ///   - externalPower: the explicit `ExternalConnected` value; only meaningful when `sourceKnown`.
    ///   - sourceKnown: whether the reading actually reported `ExternalConnected`.
    ///   - limitReached: distinct evidence that the measured level is exactly at the configured
    ///     limit with charging explicitly stopped. Measured flow alone is not enough.
    ///   - adapterCapacity: the adapter's reported rated watts. A measured system load above it is
    ///     distinct evidence for `chargerTooWeak`; measured flow alone is not enough.
    ///   - freshness: the shared readout's freshness for the sample behind these values.
    static func make(adapter: Double?, battery: Double?, system: Double?, externalPower: Bool, sourceKnown: Bool, soc: Double?, display: Double? = nil, usb: Double? = nil, available: Bool = true, limitReached: Bool = false, adapterCapacity: Double? = nil, freshness: Freshness = .current) -> PowerFlowModel {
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
        let batteryValue = battery.flatMap { $0.isFinite ? $0 : nil }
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
        PowerFlowModel.make(adapter: battery.adapterWatts, battery: battery.batteryPowerReported ? battery.watts : nil, system: battery.systemWatts,
                            externalPower: battery.plugged, sourceKnown: battery.sourceKnown, soc: socPower?.total,
                            available: battery.available, limitReached: powerFlowAtLimit,
                            adapterCapacity: powerFlowAdapterCapacity,
                            freshness: .from(readout: readout, status: readoutStatus()))
    }
}
