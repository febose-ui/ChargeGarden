import Foundation

/// Freshness of the battery readout, kept separate from the power/charging state itself.
/// A delayed or unavailable readout never becomes a new charging state: the existing
/// ChargePolicy state is still the last measured state, and this value says how much
/// trust to put in its age.
enum BatteryReadoutStatus: String, Equatable {
    case current, delayed, unavailable
    var title: String {
        switch self {
        case .current: return "current"
        case .delayed: return "delayed"
        case .unavailable: return "unavailable"
        }
    }
    var symbol: String {
        switch self {
        case .current: return "checkmark.circle"
        case .delayed: return "clock"
        case .unavailable: return "exclamationmark.triangle"
        }
    }
}

struct BatteryReadoutEvent: Equatable {
    enum Kind: String, Equatable {
        case powerSource, wake
        var afterText: String {
            switch self {
            case .powerSource: return "after a power-source change"
            case .wake: return "after wake"
            }
        }
    }
    var kind: Kind
    var time: Date
}

/// Outcome of the latest accepted refresh attempt, kept separate from how old the retained
/// sample is. A failed attempt is not a new power state: the last successful values stay on
/// screen and only the attempt outcome and freshness wording change.
enum BatteryReadoutAttempt: Equatable {
    case none, succeeded, failed
}

/// Shared battery-readout state for the menu bar and popover. `snapshot` is the last
/// successful battery reading, not a zeroed placeholder: a failed later attempt does
/// not erase the last honest values, but the timestamp and freshness make their age clear.
struct BatteryReadout: Equatable {
    private(set) var snapshot = BatterySnapshot()
    private(set) var lastSuccessfulAt: Date?
    private(set) var lastAttemptAt: Date?
    private(set) var lastAttemptAvailable = false
    private(set) var lastEvent: BatteryReadoutEvent?
    /// Monotonic count of accepted wake/power transitions. A read captures this when it begins;
    /// only a read begun at or after the latest transition can satisfy that transition. Completion
    /// order is irrelevant, so a slow pre-transition read cannot clear a newer event.
    private(set) var generation = 0
    private(set) var lastSuccessfulGeneration = 0
    private(set) var lastAttemptGeneration = 0

    mutating func note(_ kind: BatteryReadoutEvent.Kind, at time: Date) {
        if let lastEvent, lastEvent.time > time { return }
        lastEvent = BatteryReadoutEvent(kind: kind, time: time)
        generation += 1
    }

    /// Outcome of the latest accepted attempt. Failure is cleared only by a newer accepted
    /// success, never by elapsed time, a status change or a stale pre-transition read.
    var lastAttempt: BatteryReadoutAttempt {
        guard lastAttemptAt != nil else { return .none }
        return lastAttemptAvailable ? .succeeded : .failed
    }
    var lastAttemptFailed: Bool { lastAttempt == .failed }

    /// `generation` is the transition generation captured when the read *began*. Omitting it means
    /// the read is current as of this call. Attempts are ordered by that generation and then by
    /// their start time, so a read that completes late cannot overwrite a newer attempt, clear a
    /// newer event, or regress the displayed sample.
    mutating func record(_ reading: BatterySnapshot, at time: Date, generation: Int? = nil) {
        let readGeneration = generation ?? self.generation
        guard acceptsAttempt(generation: readGeneration, at: time) else { return }
        lastAttemptAt = time
        lastAttemptAvailable = reading.available
        lastAttemptGeneration = readGeneration
        guard reading.available, readGeneration >= lastSuccessfulGeneration else { return }
        snapshot = reading
        lastSuccessfulAt = time
        lastSuccessfulGeneration = readGeneration
    }

    /// A read begun after a transition is newer than every read from before it, even if it
    /// completes later. Within one transition generation, the read that began later is newer.
    private func acceptsAttempt(generation: Int, at time: Date) -> Bool {
        guard let lastAttemptAt else { return true }
        if generation != lastAttemptGeneration { return generation > lastAttemptGeneration }
        return time >= lastAttemptAt
    }

    /// True once a successful reading exists. The zeroed default snapshot is not a reading:
    /// a real 0% is available and must still render as "0%".
    var hasSuccessfulSample: Bool { lastSuccessfulAt != nil }

    /// A wake or power-source notification that no reading begun after it has caught up with yet.
    var eventAwaitingRefresh: BatteryReadoutEvent? {
        guard let lastEvent, lastSuccessfulGeneration < generation else { return nil }
        return lastEvent
    }

    /// `expectedInterval` is the interval at which the app is currently supposed to verify
    /// readings. The windows scale with it so a hidden app polling once a minute does not
    /// call a normal 31-second-old reading stale, while a visible 5-second UI still reacts
    /// quickly. An unresolved wake/power transition has a shorter grace period because the
    /// event itself is already evidence that the pre-event values may not apply anymore.
    func status(now: Date, expectedInterval: TimeInterval) -> BatteryReadoutStatus {
        Self.status(lastSuccessfulAt: lastSuccessfulAt, event: eventAwaitingRefresh, now: now, expectedInterval: expectedInterval)
    }

    /// Retry is offered for a stale sample or for a failed latest attempt. The second case is
    /// deliberately independent of sample age: a recent retained sample does not make a failed
    /// refresh look successful, and the user can still ask for a new read.
    func needsRetry(now: Date, expectedInterval: TimeInterval) -> Bool {
        lastAttemptFailed || status(now: now, expectedInterval: expectedInterval) != .current
    }

    /// `event` is an unresolved transition, already filtered by generation, so it is never
    /// satisfied by a read that merely completed after it.
    static func status(lastSuccessfulAt: Date?, event: BatteryReadoutEvent?, now: Date, expectedInterval: TimeInterval) -> BatteryReadoutStatus {
        guard let lastSuccessfulAt else { return .unavailable }
        let interval = max(1, expectedInterval)
        if let event {
            let eventGrace = max(20, interval)
            return now.timeIntervalSince(event.time) <= eventGrace ? .delayed : .unavailable
        }
        let age = now.timeIntervalSince(lastSuccessfulAt)
        let currentWindow = max(8, interval * 1.5)
        if age <= currentWindow { return .current }
        let unavailableWindow = max(120, interval * 4)
        return age <= unavailableWindow ? .delayed : .unavailable
    }

    /// The exact freshness sentence shared by the menu-bar tooltip and the popover, so the
    /// two surfaces cannot drift into different wording or different interpretations. Sample age
    /// and attempt outcome are separate clauses: a failed refresh says so even while the retained
    /// sample is still current, and a pending read adds the same visible phrase to both surfaces.
    /// The last successful value and time remain in the sentence, so a slow or failed refresh
    /// never erases honest data or invents a charge reason.
    static func line(status: BatteryReadoutStatus, lastSuccessfulAt: Date?, event: BatteryReadoutEvent?, refreshing: Bool = false, attemptFailed: Bool = false) -> String {
        let eventText = status == .current ? "" : event.map { " " + $0.kind.afterText } ?? ""
        let failureText = attemptFailed ? " · latest refresh failed" : ""
        let refreshText = refreshing ? " · refreshing now" : ""
        if let lastSuccessfulAt {
            let time = lastSuccessfulAt.formatted(date: .omitted, time: .standard)
            return "Battery reading \(status.title)\(eventText)\(failureText)\(refreshText) · last successful refresh \(time)"
        }
        return "Battery reading \(status.title)\(eventText)\(failureText)\(refreshText) · no successful refresh yet"
    }
}

/// Presentation of the OS-provided system time estimate. This is deliberately separate from
/// `BatteryRuntimeEstimate`: that value is computed by ChargeGarden from measured power, while
/// this one is the OS's own directional estimate and is never used as a fallback for it.
/// A value is live only while the shared readout is current and the latest attempt succeeded.
/// A retained value after a failed or aged read is labelled last known with its accepted sample
/// time; a pending wake/power transition withholds the old direction entirely until a read begun
/// after the event lands, because a pre-event time-to-full can become a post-event time-to-empty.
struct BatterySystemTimeEstimateReadout: Equatable {
    enum Freshness: Equatable {
        case live
        /// The sample is retained but no longer live. `attemptFailed` distinguishes a failed
        /// latest refresh from a sample that is merely older than the current window.
        case lastKnown(Date, attemptFailed: Bool)
        case waiting(BatteryReadoutEvent.Kind)
        case unavailable
    }
    var estimate: BatterySystemTimeEstimate?
    var charging = false
    var chargingKnown = false
    var plugged = false
    var sourceKnown = false
    var signedDischarge = false
    var freshness: Freshness

    init(readout: BatteryReadout, status: BatteryReadoutStatus) {
        let snapshot = readout.snapshot
        estimate = snapshot.systemTimeEstimate
        charging = snapshot.charging
        chargingKnown = snapshot.chargingKnown
        plugged = snapshot.plugged
        sourceKnown = snapshot.sourceKnown
        signedDischarge = snapshot.available && snapshot.watts < -0.5
        guard let lastSuccessfulAt = readout.lastSuccessfulAt else { freshness = .unavailable; return }
        if let event = readout.eventAwaitingRefresh {
            freshness = .waiting(event.kind)
        } else if readout.lastAttemptFailed || status != .current {
            freshness = .lastKnown(lastSuccessfulAt, attemptFailed: readout.lastAttemptFailed)
        } else {
            freshness = .live
        }
    }

    /// One line for the Level graph and the Specifications row. The live form names the direction
    /// and, for a confirmed discharge while plugged in, says so instead of implying battery power.
    var text: String {
        switch freshness {
        case .unavailable:
            return "Time estimate unavailable — no successful battery reading yet"
        case .waiting(let kind):
            return "Time estimate paused " + kind.afterText + " — waiting for a fresh battery reading"
        case .lastKnown(let date, let attemptFailed):
            guard let estimate else {
                return attemptFailed ? "Time estimate unavailable — latest refresh failed"
                                     : "Time estimate unavailable — battery reading is out of date"
            }
            return "Last known " + BatterySystemTimeEstimateCopy.directionName(estimate) + ": "
                + BatterySystemTimeEstimateCopy.duration(estimate.minutes)
                + " · " + date.formatted(date: .omitted, time: .standard)
        case .live:
            if let estimate { return BatterySystemTimeEstimateCopy.liveText(estimate, pluggedIn: sourceKnown && plugged) }
            return unavailableConditionText
        }
    }

    /// Compact menu-bar form. A retained value is withheld rather than shown as live; the menu
    /// tooltip already explains the readout's age and the graph names the last-known value.
    var menuText: String {
        guard case .live = freshness, let estimate else { return "—" }
        return BatterySystemTimeEstimateCopy.menuText(estimate)
    }

    /// Why a live reading has no usable OS estimate. It names the observed condition instead of
    /// presenting a zero, a sentinel, or the other direction's value as if it applied here.
    private var unavailableConditionText: String {
        if chargingKnown && charging {
            if sourceKnown && !plugged { return "Time estimate unavailable — charging and power-source readings disagree" }
            return "Time to full unavailable — macOS did not report one"
        }
        if sourceKnown && !plugged { return "Time estimate unavailable — macOS did not report one" }
        if sourceKnown && plugged {
            if !chargingKnown { return "Plugged in, charging status not reported — no time estimate" }
            return signedDischarge ? "Time to empty unavailable — macOS did not report one" : "Plugged in, not charging — no time estimate"
        }
        if signedDischarge { return "Time to empty unavailable — macOS did not report one" }
        if chargingKnown { return "Power source not reported — no time estimate" }
        return "Power source and charging status not reported — no time estimate"
    }
}

enum BatterySystemTimeEstimateCopy {
    static func duration(_ minutes: Int) -> String { DisplayFormat.compactDuration(minutes: minutes) }
    static func directionName(_ estimate: BatterySystemTimeEstimate) -> String {
        switch estimate.direction {
        case .toFull: return "time to full"
        case .toEmpty: return estimate.basis == .signedDischarge ? "time to empty" : "time remaining"
        }
    }
    static func liveText(_ estimate: BatterySystemTimeEstimate, pluggedIn: Bool = false) -> String {
        let value = duration(estimate.minutes)
        switch estimate.direction {
        case .toFull: return "Time to Full: " + value
        case .toEmpty:
            if estimate.basis == .signedDischarge {
                return "Time to Empty: " + value + (pluggedIn ? " (discharging while plugged in)" : "")
            }
            return "Time Remaining: " + value
        }
    }
    static func menuText(_ estimate: BatterySystemTimeEstimate) -> String {
        let value = duration(estimate.minutes)
        switch estimate.direction {
        case .toFull: return value + " to full"
        case .toEmpty: return value + (estimate.basis == .signedDischarge ? " to empty" : " remaining")
        }
    }
}

/// Presentation of the battery-only runtime estimate. The estimate math is unchanged; this adds
/// only the freshness of the accepted sample behind it, using the shared readout rather than a
/// second timeout. A current-mode value from a retained sample says "Last known" with its exact
/// accepted sample time; an averaged value is labelled as a historical average so neither can be
/// mistaken for fresh telemetry. An unavailable estimate keeps its explicit reason, and no
/// accepted successful read means no estimate at all.
struct BatteryRuntimeEstimateReadout: Equatable {
    enum Freshness: Equatable {
        case fresh
        case lastKnown(Date)
        case historicalAverage(minutes: Int)
    }
    var estimate: BatteryRuntimeEstimate
    var lastSuccessfulAt: Date?
    var freshness: Freshness

    init(estimate: BatteryRuntimeEstimate, status: BatteryReadoutStatus, lastSuccessfulAt: Date?, lastAttemptAt: Date?, attemptFailed: Bool) {
        self.estimate = estimate
        self.lastSuccessfulAt = lastSuccessfulAt
        switch estimate.basis {
        case .average(let minutes):
            freshness = .historicalAverage(minutes: minutes)
        case .currentSnapshot:
            guard let lastSuccessfulAt, estimate.hours != nil else {
                freshness = .fresh
                return
            }
            // The latest accepted attempt must be the successful sample being shown, not merely a
            // recent retained value: a failed attempt, a pre-event sample or an accepted attempt
            // that did not replace the sample all stay last known until a newer accepted success
            // lands and post-dates the latest transition.
            let attemptIsSample = lastAttemptAt == lastSuccessfulAt
            freshness = status == .current && !attemptFailed && attemptIsSample ? .fresh : .lastKnown(lastSuccessfulAt)
        }
    }

    /// A snapshot supplied without an accepted successful read is not a reading this UI can date
    /// or trust, so a current-mode number is withheld rather than shown as fresh. Unavailable
    /// estimates keep their existing explicit reason.
    var effectiveEstimate: BatteryRuntimeEstimate {
        if lastSuccessfulAt == nil, estimate.hours != nil {
            return .unavailable(.noBatteryReading, basis: estimate.basis)
        }
        return estimate
    }

    var text: String { BatteryRuntimeEstimateCopy.text(effectiveEstimate, freshness: freshness) }
}

/// Presentation of the measured power source, derived only from the explicit availability/source
/// flags and the latest attempt outcome. The zeroed default snapshot is not a reading, so it can
/// never become "On battery"; an unreported `ExternalConnected` stays source-unknown, an
/// unreported `IsCharging` stays charging-unknown, and a retained sample after a failed refresh is
/// marked as last known. Measured battery drain while plugged in is shown as battery supplement,
/// not as a confirmed "holding" state.
struct PowerSourceReadout: Equatable {
    enum State: String, Equatable {
        case notRead, sourceUnknown, chargingUnknown, inconsistent, charging, holding, supplementing, onBattery
    }
    var state: State
    var lastKnown: Bool

    init(available: Bool, sourceKnown: Bool = true, charging: Bool, chargingKnown: Bool = true,
         plugged: Bool, batteryWatts: Double = 0, lastKnown: Bool) {
        guard available else { self.state = .notRead; self.lastKnown = false; return }
        if !sourceKnown { self.state = .sourceUnknown }
        else if !plugged { self.state = chargingKnown && charging ? .inconsistent : .onBattery }
        else if chargingKnown && charging { self.state = .charging }
        else if batteryWatts < -0.5 { self.state = .supplementing }
        else if !chargingKnown { self.state = .chargingUnknown }
        else { self.state = .holding }
        self.lastKnown = lastKnown
    }

    /// States that do not confirm a power state. The menu bar uses a neutral badge for these
    /// instead of borrowing an on-battery or holding glyph.
    var isNeutral: Bool {
        switch state {
        case .notRead, .sourceUnknown, .chargingUnknown, .inconsistent: return true
        case .charging, .holding, .supplementing, .onBattery: return false
        }
    }
    var title: String {
        switch state {
        case .notRead: return "Power source not yet read"
        case .sourceUnknown: return "Power source not reported"
        case .chargingUnknown: return "Plugged in · charging status not reported"
        case .inconsistent: return "Power source and charging readings disagree"
        case .charging: return "Charging"
        case .holding: return "Holding charge"
        case .supplementing: return "Plugged in · battery supplying power"
        case .onBattery: return "On battery"
        }
    }
    var statusTitle: String { lastKnown ? "Last known: " + title : title }
    var accessibilityTitle: String {
        switch state {
        case .notRead: return "Power source not yet read"
        case .sourceUnknown: return lastKnown ? "Last known power source: not reported" : "Power source not reported"
        case .chargingUnknown: return lastKnown ? "Last known power source: plugged in, charging status not reported" : "Plugged in · charging status not reported"
        case .inconsistent: return lastKnown ? "Last known power source and charging readings disagree" : "Power source and charging readings disagree"
        case .charging: return lastKnown ? "Last known power source: plugged in, charging" : "Plugged in · charging"
        case .holding: return lastKnown ? "Last known power source: plugged in, holding charge" : "Plugged in · holding charge"
        case .supplementing: return lastKnown ? "Last known power source: plugged in, battery supplying power" : "Plugged in · battery supplying power"
        case .onBattery: return lastKnown ? "Last known power source: on battery" : "On battery"
        }
    }
}

/// Presentation-only Status card and menu-bar tooltip content. `ChargePolicy.explanation` decides
/// the observed/policy sentence from explicit facts; this wrapper adds the shared readout's
/// freshness/transition prefix and the observed power-source title. A retained sample is always
/// labelled last known, and a pending wake/power-source transition says it is waiting for a fresh
/// reading. It never feeds `ChargePolicy`, an action, a helper call or a charge decision.
struct StatusReadout: Equatable {
    enum Freshness: Equatable {
        case current
        case lastKnown(event: BatteryReadoutEvent?, attemptFailed: Bool)
        case unavailable

        init(readout: BatteryReadout, status: BatteryReadoutStatus) {
            guard readout.hasSuccessfulSample else { self = .unavailable; return }
            if let event = readout.eventAwaitingRefresh {
                self = .lastKnown(event: event, attemptFailed: readout.lastAttemptFailed)
            } else if readout.lastAttemptFailed || status != .current {
                self = .lastKnown(event: nil, attemptFailed: readout.lastAttemptFailed)
            } else {
                self = .current
            }
        }

        /// Empty for a current reading; a retained reading always starts with "Last known reading."
        /// and names the pending transition and/or failed latest refresh before the policy sentence.
        var prefix: String {
            switch self {
            case .current, .unavailable:
                return ""
            case .lastKnown(let event, let attemptFailed):
                var clauses = ["Last known reading."]
                if let event { clauses.append("Delayed \(event.kind.afterText); waiting for a fresh reading.") }
                if attemptFailed { clauses.append("The latest refresh failed.") }
                return clauses.joined(separator: " ") + " "
            }
        }
    }

    var title: String
    var explanation: String
    var accessibilityTitle: String
    var freshness: Freshness
    var isPowerSource: Bool

    init(inputs: ChargePolicy.Inputs, powerSource: PowerSourceReadout, modeTitle: String?,
         readout: BatteryReadout, status: BatteryReadoutStatus) {
        let freshness = Freshness(readout: readout, status: status)
        self.freshness = freshness
        // The heading uses the same classification as the sentence. `powerSource.lastKnown` alone
        // only covers a failed attempt, so an aged sample or a pending wake/power change used to
        // read "Holding charge" above "Last known reading." on the Status card and menu bar.
        var source = powerSource
        if case .lastKnown = freshness, source.state != .notRead { source.lastKnown = true }
        self.title = modeTitle ?? source.statusTitle
        self.isPowerSource = modeTitle == nil
        self.explanation = freshness.prefix + ChargePolicy.explanation(inputs)
        self.accessibilityTitle = modeTitle ?? source.accessibilityTitle
    }
}

/// Wording shared by the popover control and the AppKit menu item. Both surfaces describe the
/// same pending read, and the accessible label never claims a click was accepted when it was not.
enum BatteryReadoutCopy {
    /// Shown wherever a percentage would be until a successful sample exists. A real 0% is
    /// an available reading and still renders as "0%"; this placeholder only replaces the
    /// zeroed default snapshot, which is not a reading at all.
    static let noReadingPercentage = "—%"
    static func percentageText(percent: Int, available: Bool) -> String {
        available ? DisplayFormat.percent(Double(percent)) : noReadingPercentage
    }
    static func percentageAccessibility(percent: Int, available: Bool) -> String {
        available ? "\(DisplayFormat.decimal(Double(percent), digits: 0)) percent" : "Battery percentage not read yet"
    }
    /// The charge card's level line. The placeholder replaces only the zeroed default
    /// snapshot; a real 0% is an available reading and still renders as "0%".
    static func chargeLevelText(percent: Int, target: Int, available: Bool) -> String {
        "\(percentageText(percent: percent, available: available)) / \(DisplayFormat.percent(Double(target)))"
    }
    static func chargeLevelAccessibility(percent: Int, target: Int, available: Bool) -> String {
        available ? "Battery \(percent)% of \(target)% target" : "Battery percentage not read yet; target \(target)%"
    }
    /// The ring's centre keeps the configured target visible even when the level is unknown.
    static func chargeTargetText(target: Int) -> String { "of \(target)%" }
    static func chargeRingAccessibility(percent: Int, limit: Int, available: Bool, sailingLower: Int?) -> String {
        let base = available ? "Battery \(percent) percent, charge limit \(limit) percent" : "Battery percentage not read yet, charge limit \(limit) percent"
        return base + (sailingLower.map { ", sailing from \($0) percent" } ?? "")
    }
    static func buttonTitle(refreshing: Bool) -> String { refreshing ? "Refreshing…" : "Retry" }
    static func accessibilityLabel(refreshing: Bool) -> String { refreshing ? "Refreshing battery reading" : "Retry battery reading" }
    static func accessibilityHint(refreshing: Bool) -> String {
        refreshing ? "A battery read is in progress. Retry will be available again if it fails."
                   : "Reads the battery again only; charging settings are not changed."
    }
    static func menuTitle(refreshing: Bool) -> String { refreshing ? "Refreshing Battery Reading…" : "Retry Battery Reading" }
    static func menuToolTip(refreshing: Bool) -> String {
        refreshing ? "A battery read is in progress. Retry will be available again if it fails."
                   : "Read the battery again only; charging settings are not changed."
    }
}

/// Presentation of the battery-health rows. Every value is keyed on the last successful snapshot
/// and on whether that snapshot actually carried the field: IOKit omits keys instead of reporting
/// a measured zero, so the model's 0/"Unknown" defaults must render as unavailable. A later failed
/// refresh keeps the last successful values and changes only the note to "Last known".
struct BatteryHealthReadout: Equatable {
    var designCapacity: String
    var maximumCapacity: String
    var macOSCapacity: String
    var condition: String
    var cycleCount: String
    var lastFullCharge: String
    /// The existing maximum-capacity health percentage, kept for the health surfaces that show it.
    /// It is only present when the snapshot carried operands for a real calculation.
    var healthPercent: String
    var note: String?

    var fields: [(String, String)] {
        [("Design Capacity", designCapacity), ("Maximum Capacity", maximumCapacity), ("macOS Capacity", macOSCapacity),
         ("macOS Condition", condition), ("Cycle Count", cycleCount), ("Last Full Charge (observed)", lastFullCharge)]
    }

    init(snapshot: BatterySnapshot, lastFullCharge: String, lastKnown: Bool) {
        designCapacity = snapshot.designCapacityAvailable ? "\(snapshot.design) mAh" : "—"
        maximumCapacity = snapshot.maximumCapacityAvailable ? "\(snapshot.rawMaximumCapacity) mAh" : "—"
        macOSCapacity = snapshot.nominalCapacityAvailable ? "\(snapshot.capacity) mAh" : "—"
        condition = snapshot.conditionReported ? snapshot.condition : "—"
        cycleCount = snapshot.cycleCountReported ? String(snapshot.cycles) : "—"
        healthPercent = snapshot.healthAvailable ? "\(snapshot.maximumHealth)%" : "—"
        self.lastFullCharge = lastFullCharge
        if !snapshot.available {
            note = "Battery health not yet read — values will appear after the first successful battery reading."
        } else if lastKnown {
            note = "Last known battery health — the latest refresh failed."
        } else if designCapacity == "—" || maximumCapacity == "—" || macOSCapacity == "—" || condition == "—" || cycleCount == "—" || healthPercent == "—" {
            note = "Some battery-health fields were not reported by this Mac."
        } else {
            note = nil
        }
    }
}

/// Presentation of the charge card's battery level. `available` is the same availability flag
/// the header and menu bar use: false means no successful sample exists yet, while a real 0% is
/// available and renders as "0%". The configured target is independent of the reading, so it
/// stays visible (and the marker/tick stays in place) even while the level is unknown.
struct ChargeLevelReadout: Equatable {
    var percent: Int
    var target: Int
    var available: Bool
    var sailingLower: Int?
    var percentageText: String { BatteryReadoutCopy.percentageText(percent: percent, available: available) }
    var fraction: Double { available ? Double(min(100, max(0, percent))) / 100 : 0 }
    var levelText: String { BatteryReadoutCopy.chargeLevelText(percent: percent, target: target, available: available) }
    var levelAccessibility: String { BatteryReadoutCopy.chargeLevelAccessibility(percent: percent, target: target, available: available) }
    var ringTargetText: String { BatteryReadoutCopy.chargeTargetText(target: target) }
    var ringAccessibility: String { BatteryReadoutCopy.chargeRingAccessibility(percent: percent, limit: target, available: available, sailingLower: sailingLower) }
}
