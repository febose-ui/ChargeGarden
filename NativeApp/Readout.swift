import Foundation

/// Freshness of the battery readout, kept separate from the power/charging state itself.
/// A delayed or unavailable readout never becomes a new charging state: the existing
/// ChargePolicy state is still the last measured state, and this value says how much
/// trust to put in its age.
enum BatteryReadoutStatus: String, Equatable {
    case current, delayed, unavailable
    var title: String {
        switch self {
        case .current: return CopyText.tr("current")
        case .delayed: return CopyText.tr("delayed")
        case .unavailable: return CopyText.tr("unavailable")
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
            case .powerSource: return CopyText.tr("after a power-source change")
            case .wake: return CopyText.tr("after wake")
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
    /// Ordering/freshness clocks in a monotonic domain when the model supplies one. Direct pure
    /// tests may omit it; the wall timestamp's reference seconds are then the fallback domain.
    /// Keeping the domains aligned inside the struct prevents a backwards wall-clock correction
    /// from reordering real reads or freezing freshness at a negative age.
    private var lastSuccessfulMonotonic: TimeInterval?
    private var lastAttemptMonotonic: TimeInterval?
    private var lastEventMonotonic: TimeInterval?
    private(set) var lastAttemptAvailable = false
    private(set) var lastAttemptHardwareMissing = false
    private(set) var lastEvent: BatteryReadoutEvent?
    /// Monotonic count of accepted wake/power transitions. A read captures this when it begins;
    /// only a read begun at or after the latest transition can satisfy that transition. Completion
    /// order is irrelevant, so a slow pre-transition read cannot clear a newer event.
    private(set) var generation = 0
    private(set) var lastSuccessfulGeneration = 0
    private(set) var lastAttemptGeneration = 0

    mutating func note(_ kind: BatteryReadoutEvent.Kind, at time: Date, monotonic: TimeInterval? = nil) {
        // Notifications arrive in real-time order. A backwards wall-clock correction can make
        // the newer event's display timestamp earlier than the previous one, but it is still the
        // newer transition and must invalidate the pre-transition sample.
        lastEvent = BatteryReadoutEvent(kind: kind, time: time)
        lastEventMonotonic = monotonic ?? time.timeIntervalSinceReferenceDate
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
    mutating func record(_ reading: BatterySnapshot, at time: Date, generation: Int? = nil, monotonic: TimeInterval? = nil) {
        let readGeneration = generation ?? self.generation
        let orderingTime = monotonic ?? time.timeIntervalSinceReferenceDate
        guard acceptsAttempt(generation: readGeneration, monotonic: orderingTime) else { return }
        lastAttemptAt = time
        lastAttemptMonotonic = orderingTime
        lastAttemptAvailable = reading.available
        lastAttemptHardwareMissing = reading.hardwareMissing
        lastAttemptGeneration = readGeneration
        guard reading.available, readGeneration >= lastSuccessfulGeneration else { return }
        snapshot = reading
        lastSuccessfulAt = time
        lastSuccessfulMonotonic = orderingTime
        lastSuccessfulGeneration = readGeneration
    }

    /// A read begun after a transition is newer than every read from before it, even if it
    /// completes later. Within one transition generation, the read that began later in monotonic
    /// time is newer; wall-clock corrections are presentation data, not evidence about ordering.
    private func acceptsAttempt(generation: Int, monotonic: TimeInterval) -> Bool {
        guard let lastAttemptMonotonic else { return true }
        if generation != lastAttemptGeneration { return generation > lastAttemptGeneration }
        return monotonic >= lastAttemptMonotonic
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
    func status(now: Date, expectedInterval: TimeInterval, monotonicNow: TimeInterval? = nil) -> BatteryReadoutStatus {
        Self.status(lastSuccessfulAt: lastSuccessfulAt, event: eventAwaitingRefresh, now: now, expectedInterval: expectedInterval,
                    lastSuccessfulMonotonic: lastSuccessfulMonotonic, eventMonotonic: lastEventMonotonic, monotonicNow: monotonicNow)
    }

    /// Retry is offered for a stale sample or for a failed latest attempt. The second case is
    /// deliberately independent of sample age: a recent retained sample does not make a failed
    /// refresh look successful, and the user can still ask for a new read.
    func needsRetry(now: Date, expectedInterval: TimeInterval, monotonicNow: TimeInterval? = nil) -> Bool {
        lastAttemptFailed || status(now: now, expectedInterval: expectedInterval, monotonicNow: monotonicNow) != .current
    }

    /// `event` is an unresolved transition, already filtered by generation, so it is never
    /// satisfied by a read that merely completed after it.
    static func status(lastSuccessfulAt: Date?, event: BatteryReadoutEvent?, now: Date, expectedInterval: TimeInterval,
                       lastSuccessfulMonotonic: TimeInterval? = nil, eventMonotonic: TimeInterval? = nil,
                       monotonicNow: TimeInterval? = nil) -> BatteryReadoutStatus {
        guard let lastSuccessfulAt else { return .unavailable }
        let interval = max(1, expectedInterval)
        let clockNow = monotonicNow ?? now.timeIntervalSinceReferenceDate
        if let event {
            let eventGrace = max(20, interval)
            let eventThen = eventMonotonic ?? event.time.timeIntervalSinceReferenceDate
            return clockNow - eventThen <= eventGrace ? .delayed : .unavailable
        }
        let sampleThen = lastSuccessfulMonotonic ?? lastSuccessfulAt.timeIntervalSinceReferenceDate
        let age = clockNow - sampleThen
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
        let failureText = attemptFailed ? CopyText.tr(" · latest refresh failed") : ""
        let refreshText = refreshing ? CopyText.tr(" · refreshing now") : ""
        if let lastSuccessfulAt {
            let time = DisplayFormat.time(lastSuccessfulAt)
            return CopyText.format("Battery reading {status}{event}{failure}{refresh} · last successful refresh {time}", values: ["status": status.title, "event": eventText, "failure": failureText, "refresh": refreshText, "time": time])
        }
        return CopyText.format("Battery reading {status}{event}{failure}{refresh} · no successful refresh yet", values: ["status": status.title, "event": eventText, "failure": failureText, "refresh": refreshText])
    }
}
