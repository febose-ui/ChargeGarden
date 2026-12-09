import Foundation
import SwiftUI

/// Typed dynamic copy for view surfaces. Static wording lives in AppTextCopy.swift; these
/// functions keep interpolated sentences in the same inventory and route numbers, percentages,
/// dates and durations through DisplayFormat instead of embedding one locale's conventions.
extension AppText.AppSurface {
    static func blockedLink(action: String) -> String {
        "Blocked a link asking to \(action). No battery settings were changed."
    }
    static func linkConfirmation(description: String) -> String {
        "An app or web page asked ChargeGarden to \(description). Only allow this if you trust the source."
    }
}

extension AppText {
    enum EnhancementsBatteryBar {
        static func limit(_ limit: Double) -> String {
            "Limit \(DisplayFormat.percent(limit.rounded()))"
        }
        static func sailingRange(lower: Double, limit: Double) -> String {
            "\(DisplayFormat.decimal(lower.rounded(), digits: 0))–\(DisplayFormat.percent(limit.rounded()))"
        }
    }
}

extension AppText.EnhancementsHealth {
    static let capacityLabel = "capacity"
    static let chargeCyclesNotReported = "Charge cycles not reported"
    static func chargeCycles(_ cycles: Int) -> String {
        "\(DisplayFormat.decimal(Double(cycles), digits: 0, grouped: true)) charge cycles"
    }
    static func macOSCondition(_ condition: String) -> String {
        "macOS condition: \(condition)"
    }
    static func fullCharge(_ date: Date) -> String {
        "Full charge \(date.formatted(.dateTime.month(.abbreviated).day().hour().minute()))"
    }
    static func accessibility(health: Int, grade: String, cycles: Int, cyclesReported: Bool) -> String {
        let cycleText = cyclesReported ? ", \(chargeCycles(cycles))" : ", charge cycles not reported"
        return "Battery health \(DisplayFormat.decimal(Double(health), digits: 0)) percent, \(grade)" + cycleText
    }
}

extension AppText.EnhancementsPresets {
    static let enableBelow80First = "Enable charge limits below 80% in Charge Control first."
    static func setChargeLimit(target: Int) -> String {
        "Set the charge limit to \(DisplayFormat.percent(Double(target)))"
    }
}

extension AppText.Guidance {
    static func macOSLimitingTitle(limit: Int) -> String {
        "macOS is limiting charging to \(DisplayFormat.percent(Double(limit)))"
    }
    static func macOSLimitingDetail(source: String, limit: Int) -> String {
        "\(source) can stop charging at \(DisplayFormat.percent(Double(limit))), but ChargeGarden's helper controls charging directly and may override it — live testing showed Top Up charging past the cap. For predictable Top Up and Calibration, set macOS's Charge Limit to 100% and turn off Optimized Battery Charging in System Settings → Battery."
    }
    static func automaticDischargeFollow(limit: Int) -> String {
        "Automatic Discharge will bring the battery back down to \(DisplayFormat.percent(Double(limit)))."
    }
    static func pausedFollow(limit: Int) -> String {
        "Charging stays paused until the battery falls below \(DisplayFormat.percent(Double(limit))). Use Discharge to get there sooner."
    }
    static let chargedAboveTitle = "Your Mac charged above the limit"
    static func chargedAboveDetail(percent: Int, limit: Int, follow: String) -> String {
        "When ChargeGarden opened, the battery was at \(DisplayFormat.percent(Double(percent))), above your \(DisplayFormat.percent(Double(limit))) limit. This can happen while the Mac is shut down, before the helper was set up or during macOS calibration, and isn't necessarily a problem. ChargeGarden can't pause charging while your Mac is powered off. " + follow
    }
    static func settingsReset(target: Int) -> String {
        "Settings reset to defaults. Your \(DisplayFormat.percent(Double(target))) limit, schedules and the helper's battery-care settings were kept."
    }
    static func setupChargeLimit(target: Int) -> String {
        "Charge limit: \(DisplayFormat.percent(Double(target)))"
    }
    static func setupSailingRange(lower: Int, upper: Int) -> String {
        "Sailing range: \(DisplayFormat.decimal(Double(lower), digits: 0))–\(DisplayFormat.percent(Double(upper)))"
    }
    static func setupSavedLimit(target: Int) -> String {
        "Saved \(DisplayFormat.percent(Double(target))) as your limit. It's applied when the helper is installed; set sailing and heat protection in Charge Control afterwards."
    }
    static func chargeLimitSet(target: Int) -> String {
        "Charge limit set to \(DisplayFormat.percent(Double(target)))"
    }
    static func sailingRangeSet(lower: Int, upper: Int) -> String {
        "Sailing range set to \(DisplayFormat.decimal(Double(lower), digits: 0))–\(DisplayFormat.percent(Double(upper)))"
    }
    static let sailingOff = "Sailing off"
    static func limitNotAppliedTitle(limit: Int) -> String {
        "Your \(DisplayFormat.percent(Double(limit))) limit isn't being applied"
    }
    static func missingHelperToolTip(limit: Int, action: String) -> String {
        "\(limitNotAppliedTitle(limit: limit)): the charging helper isn't connected. Open ChargeGarden and choose \(action)"
    }
    static func dischargeTo(limit: Int) -> String {
        "Discharge to \(DisplayFormat.percent(Double(limit)))"
    }
    static func macOSLimitingInline(limit: Int, source: String) -> String {
        "macOS is limiting charging to \(DisplayFormat.percent(Double(limit))) (\(source))."
    }
    static func macOSOverrideExplanation(currentLimit: Int, policyLimit: Int) -> String {
        "That doesn't affect your current \(DisplayFormat.percent(Double(currentLimit))) limit. ChargeGarden's helper can override this cap, so Top Up or Calibration may charge past \(DisplayFormat.percent(Double(policyLimit))) — set macOS's Charge Limit to 100% for predictable behaviour."
    }
}

extension AppText.Insights {
    static func atOrAboveLimit(_ limit: Double) -> String {
        "At or above \(DisplayFormat.percent(limit.rounded()))"
    }
    static func recordedExposure(hours: Double) -> String {
        "From \(DisplayFormat.hours(hours)) of recorded readings. Time at high charge — not cycle count — is what ages a battery; the sailing band and a lower limit keep this number down."
    }
    static func capacityDecline(mAhPerDay: Double, date: Date) -> String {
        "Recent decline: \(DisplayFormat.decimal(mAhPerDay, digits: 0)) mAh/day. At that rate the battery reaches 80% of design around \(DisplayFormat.abbreviatedDate(date)). A trend from your recent rates, not a guarantee — wear is not linear."
    }
    static func cyclesMilestone(latestCycles: Int, ratePerDay: Double, date: Date) -> String {
        "Cycles: \(DisplayFormat.decimal(Double(latestCycles), digits: 0, grouped: true)) (rate \(DisplayFormat.decimal(ratePerDay, digits: 2))/day) — the next 100-cycle milestone lands around \(DisplayFormat.abbreviatedDate(date))."
    }
    static func partialReadingDays(count: Int, latestDay: String) -> String {
        let unit = count == 1 ? "day" : "days"
        return "\(DisplayFormat.decimal(Double(count), digits: 0, grouped: true)) \(unit) have partial readings; missing fields stay blank and are never charted as zero. Latest partial day: \(latestDay)."
    }
    static let capacityUnavailable = "capacity unavailable"
    static func capacityDetail(capacity: Int?, health: Double?, day: String) -> String {
        let value = capacity.map { DisplayFormat.milliampHours($0) } ?? capacityUnavailable
        let healthText = health.map { " (\(DisplayFormat.percent($0)))" } ?? ""
        return "Latest measured: \(value)\(healthText) on \(day)."
    }
    static func chargePlanSummary(rate: Double, neededPercent: Double, hoursNeeded: Double, start: Date) -> String {
        "Your recent charging rate is \(DisplayFormat.decimal(rate, digits: 0))%/hour. Charging \(DisplayFormat.decimal(neededPercent, digits: 0))% takes about \(DisplayFormat.hours(hoursNeeded)) — start a one-shot Top Up at \(DisplayFormat.abbreviatedDateTime(start))."
    }
    static func topUpReturnsLimit(_ limit: Double) -> String {
        "The Top Up holds 100% until you unplug, then your \(DisplayFormat.percent(limit.rounded())) limit returns. The estimate needs the Mac to stay plugged in from the start time."
    }
    static let now = "now"
    static func exposureAccessibility(plugged: String, high: String, battery: String) -> String {
        "Plugged in \(plugged), of which \(high) at or above the limit; on battery \(battery)"
    }
}

extension AppText.LayoutPrimitives {
    static func daysShown(shown: Int, total: Int) -> String {
        "\(DisplayFormat.decimal(Double(shown), digits: 0, grouped: true)) of \(DisplayFormat.decimal(Double(total), digits: 0, grouped: true)) days"
    }
    static func daysCollected(shown: Int, total: Int) -> String {
        daysShown(shown: shown, total: total) + " collected"
    }
}

extension AppText.Popover {
    static func statusAccessibility(title: String, explanation: String) -> String {
        "Status. \(title). \(explanation)"
    }
}

extension AppText.ReferenceLayout {
    static func sailingLevel(_ percent: Int) -> String {
        "Sailing Level: \(DisplayFormat.percent(Double(percent)))"
    }
    static func maximumTemperature(_ celsius: Double) -> String {
        "Maximum Temperature: \(DisplayFormat.decimal(celsius.rounded(), digits: 0)) °C"
    }
    static func reEnableSleep(at percent: Int) -> String {
        "Re-enable Sleep at \(DisplayFormat.percent(Double(percent)))"
    }
    static func removeMetric(_ title: String) -> String {
        "Remove \(title)"
    }
    static let macOSSpacesSeparateItems = "macOS spaces separate items itself."
    static func menuSpacingGap(points: Int) -> String {
        "Gap between items: \(DisplayFormat.decimal(Double(points), digits: 0)) pt (needs at least two items)"
    }
    static func menuUpdateInterval(seconds: Int) -> String {
        "Values refresh every \(DisplayFormat.decimal(Double(seconds), digits: 0)) s (5–10 s recommended). State changes update the menu bar immediately."
    }
}

extension AppText.SettingsViews {
    static func deleteTask(_ name: String) -> String {
        "Delete \(name)"
    }
    static func targetPercent(_ target: Int) -> String {
        "Target: \(DisplayFormat.percent(Double(target)))"
    }
}

extension AppText.StatusBarController {
    static let topUp = "Top Up"
    static let dashboard = "Dashboard"
    static let quit = "Quit"
    static func turnLowPowerMode(active: Bool) -> String {
        "Turn Low Power Mode \(active ? "Off" : "On")"
    }
}

extension AppText.PowerFlow {
    static func spokenValue(_ spoken: String, active: Bool) -> String {
        active ? spoken : spoken + ", idle"
    }
}

extension AppText.WidgetCharge {
    static func sailingRange(lower: Int, upper: Int) -> String {
        "Sailing \(DisplayFormat.decimal(Double(lower), digits: 0))–\(DisplayFormat.percent(Double(upper)))"
    }
    static func percentAccessibility(_ value: Int) -> String {
        "\(DisplayFormat.decimal(Double(value), digits: 0)) percent"
    }
    static func dischargeConfirmation(target: Int) -> String {
        "Discharge to \(DisplayFormat.percent(Double(target)))?"
    }
    static func wholeNumberRange(lower: Int, upper: Int) -> String {
        "Enter a whole number from \(DisplayFormat.decimal(Double(lower), digits: 0)) to \(DisplayFormat.decimal(Double(upper), digits: 0))."
    }
    static func limitReturnsAfterUnplug(target: Int) -> String {
        "Your \(DisplayFormat.percent(Double(target))) limit returns when you unplug."
    }
    static func heatLimit(_ temperature: String) -> String {
        "Heat limit \(temperature)"
    }
    static let limit = "Limit"
    static let notEnforced = "Not enforced"
    static func sailsFrom(_ lower: Int) -> String {
        "Sails from \(DisplayFormat.percent(Double(lower)))"
    }
    static let chargingStopsHere = "Charging stops here"
    static let health = "Health"
    static func cyclesDetail(_ cycles: String) -> String {
        "\(cycles) cycles"
    }
    static let macPower = "Mac power"
    static func adapterDetail(_ power: String) -> String {
        "Adapter \(power)"
    }
}

extension AppText.WidgetEnergy {
    static func rowAccessibility(name: String, impactLabel: String) -> String {
        "\(name), \(impactLabel) energy impact"
    }
    static func processName(pid: Int32) -> String {
        "Process \(DisplayFormat.decimal(Double(pid), digits: 0))"
    }
}

extension AppText.WidgetManualSleep {
    static func sleepReturns(at percent: Int, unplug: Bool) -> String {
        "Sleep comes back at \(DisplayFormat.percent(Double(percent)))" + (unplug ? " or when you unplug." : ".")
    }
    static func customDuration(minutes: Int) -> String {
        "\(DisplayFormat.decimal(Double(minutes / 60), digits: 0)) h \(DisplayFormat.decimal(Double(minutes % 60), digits: 0)) min"
    }
    static func timeLeft(until: Date) -> Text {
        Text("\(Text(until, style: .timer)) left")
    }
}

extension AppText.WidgetsChartsTelemetryChart {
    static let oneContinuousRun = "one continuous run"
    static func separatedRuns(_ count: Int) -> String {
        "\(DisplayFormat.decimal(Double(count), digits: 0, grouped: true)) separated runs"
    }
    static func timeRange(first: Date, last: Date) -> String {
        DisplayFormat.shortenedTime(first) + " to " + DisplayFormat.shortenedTime(last)
    }
    static func accessibilitySentence(title: String, sampleCount: Int, range: String, minimum: String, maximum: String, runs: String) -> String {
        title + ": \(DisplayFormat.decimal(Double(sampleCount), digits: 0, grouped: true)) measured samples from \(range). Values range from \(minimum) to \(maximum), in \(runs)."
    }
}

extension AppText.WidgetsCore {
    static func moveUp(_ title: String) -> String {
        "Move \(title) up"
    }
    static func moveDown(_ title: String) -> String {
        "Move \(title) down"
    }
    static func remove(_ title: String) -> String {
        "Remove \(title)"
    }
}
