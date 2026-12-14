import SwiftUI
import Charts
import AppKit

enum BatteryRuntimeEstimateCopy {
    static var prefix: String { CopyText.tr("Battery-only estimate: ") }
    static func averagePrefix(minutes: Int) -> String {
        CopyText.format("Battery-only average ({duration}): ", values: ["duration": DisplayFormat.compactDuration(minutes: minutes)])
    }
    static func duration(_ hours: Double) -> String {
        // A corrupt battery reading can produce a finite but enormous estimate; converting it
        // to Int would trap. Such a value is not a usable duration, so show the honest dash.
        guard hours.isFinite, hours >= 0, hours * 60 < Double(Int.max) else { return "—" }
        if hours * 60 > Double(BatteryTimeCalculation.presentationCapMinutes) { return CopyText.tr("more than 24 hours") }
        let totalMinutes = Int((hours * 60).rounded())
        return DisplayFormat.compactDuration(minutes: totalMinutes)
    }
    static func lead(_ freshness: BatteryRuntimeEstimateReadout.Freshness) -> String {
        switch freshness {
        case .fresh, .lastKnown: return prefix
        case .historicalAverage(let minutes): return averagePrefix(minutes: minutes)
        }
    }
    /// The enum's raw values are English source constants, not copy — every user-visible
    /// reason goes through the copy system like the calibration phases do.
    static func unavailableReason(_ reason: BatteryRuntimeEstimate.Unavailable) -> String {
        switch reason {
        case .noBatteryReading: return CopyText.tr("no current battery reading")
        case .incompleteBatteryReading: return CopyText.tr("current battery reading is incomplete")
        case .noCurrentStateOfCharge: return CopyText.tr("no current state of charge")
        case .noMeasuredConsumption: return CopyText.tr("no measured consumption")
        case .noSamplesInWindow: return CopyText.tr("no samples in the averaging window")
        case .noMeasuredConsumptionInWindow: return CopyText.tr("no measured consumption in the averaging window")
        case .noStateOfChargeInWindow: return CopyText.tr("no state of charge in the averaging window")
        }
    }
    static func text(_ estimate: BatteryRuntimeEstimate, freshness: BatteryRuntimeEstimateReadout.Freshness) -> String {
        switch estimate {
        case .hours(let hours, _):
            let value = duration(hours)
            if case .lastKnown(let sampledAt) = freshness {
                return lead(freshness) + value + " · " + CopyText.format("Last known: {time}", values: ["time": DisplayFormat.time(sampledAt)])
            }
            return lead(freshness) + value
        case .unavailable(let reason, _):
            return lead(freshness) + "— (" + unavailableReason(reason) + ")"
        }
    }
}
