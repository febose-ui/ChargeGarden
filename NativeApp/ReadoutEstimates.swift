import SwiftUI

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
