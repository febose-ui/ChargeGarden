import SwiftUI
import Charts
import AppKit

enum BatteryRuntimeEstimateCopy {
    static let prefix = "Battery-only estimate: "
    static func averagePrefix(minutes: Int) -> String {
        "Battery-only average (" + (minutes == 60 ? "1 h" : DisplayFormat.decimal(Double(minutes), digits: 0) + " m") + "): "
    }
    static func duration(_ hours: Double) -> String {
        // A corrupt battery reading can produce a finite but enormous estimate; converting it
        // to Int would trap. Such a value is not a usable duration, so show the honest dash.
        guard hours.isFinite, hours >= 0, hours * 60 < Double(Int.max) else { return "—" }
        let totalMinutes = Int((hours * 60).rounded())
        return DisplayFormat.compactDuration(minutes: totalMinutes)
    }
    static func lead(_ freshness: BatteryRuntimeEstimateReadout.Freshness) -> String {
        switch freshness {
        case .fresh, .lastKnown: return prefix
        case .historicalAverage(let minutes): return averagePrefix(minutes: minutes)
        }
    }
    static func text(_ estimate: BatteryRuntimeEstimate, freshness: BatteryRuntimeEstimateReadout.Freshness) -> String {
        switch estimate {
        case .hours(let hours, _):
            let value = duration(hours)
            if case .lastKnown(let sampledAt) = freshness {
                return lead(freshness) + value + " · Last known: " + DisplayFormat.time(sampledAt)
            }
            return lead(freshness) + value
        case .unavailable(let reason, _):
            return lead(freshness) + "— (" + reason.rawValue + ")"
        }
    }
}
