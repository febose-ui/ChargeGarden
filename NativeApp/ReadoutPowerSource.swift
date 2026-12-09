import SwiftUI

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
