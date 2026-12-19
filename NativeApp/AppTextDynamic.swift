import Foundation
import SwiftUI

/// Typed dynamic copy for view surfaces. Static wording lives in AppTextCopy.swift; these
/// functions keep interpolated sentences in the same inventory and route numbers, percentages,
/// dates and durations through DisplayFormat instead of embedding one locale's conventions.
extension AppText.AppSurface {
    static func blockedLink(action: String) -> String {
        CopyText.format("Blocked a link asking to {action}. No battery settings were changed.", values: ["action": action])
    }
    static func linkConfirmation(description: String) -> String {
        CopyText.format("An app or web page asked ChargeGarden to {description}. Only allow this if you trust the source.", values: ["description": description])
    }
}

extension AppText {
    enum EnhancementsBatteryBar {
        static func limit(_ limit: Double) -> String {
            CopyText.format("Limit {limit}", values: ["limit": DisplayFormat.percent(limit.rounded())])
        }
        static func sailingRange(lower: Double, limit: Double) -> String {
            "\(DisplayFormat.decimal(lower.rounded(), digits: 0))–\(DisplayFormat.percent(limit.rounded()))"
        }
    }
}

extension AppText.EnhancementsHealth {
    static var capacityLabel: String { CopyText.tr("capacity") }
    static var chargeCyclesNotReported: String { CopyText.tr("Charge cycles not reported") }
    static func chargeCycles(_ cycles: Int) -> String {
        let value = DisplayFormat.decimal(Double(cycles), digits: 0, grouped: true)
        let template = cycles == 1 ? CopyText.tr("{cycles} charge cycle") : CopyText.tr("{cycles} charge cycles")
        return CopyText.format(template, values: ["cycles": value])
    }
    static func macOSCondition(_ condition: String) -> String {
        CopyText.format("macOS condition: {condition}", values: ["condition": MetricFormatting.conditionText(condition, reported: true)])
    }
    static func fullCharge(_ date: Date) -> String {
        CopyText.format("Full charge {date}", values: ["date": date.formatted(.dateTime.month(.abbreviated).day().hour().minute().locale(CopyText.locale))])
    }
    static func accessibility(health: Int, grade: String, cycles: Int, cyclesReported: Bool) -> String {
        if cyclesReported {
            let value = DisplayFormat.decimal(Double(cycles), digits: 0, grouped: true)
            let template = cycles == 1 ? CopyText.tr("Battery health {health} percent, {grade}, {cycles} charge cycle") : CopyText.tr("Battery health {health} percent, {grade}, {cycles} charge cycles")
            return CopyText.format(template, values: ["health": DisplayFormat.decimal(Double(health), digits: 0), "grade": grade, "cycles": value])
        }
        return CopyText.format("Battery health {health} percent, {grade}, charge cycles not reported", values: ["health": DisplayFormat.decimal(Double(health), digits: 0), "grade": grade])
    }
}

extension AppText.EnhancementsPresets {
    static var enableBelow80First: String { CopyText.tr("Enable charge limits below 80% in Charge Control first.") }
    static func setChargeLimit(target: Int) -> String {
        CopyText.format("Set the charge limit to {target}", values: ["target": DisplayFormat.percent(Double(target))])
    }
}

extension AppText.Guidance {
    static func macOSLimitingTitle(limit: Int) -> String {
        CopyText.format("macOS is limiting charging to {limit}", values: ["limit": DisplayFormat.percent(Double(limit))])
    }
    static func macOSLimitingDetail(source: String, limit: Int) -> String {
        CopyText.format("{source} can stop charging at {limit}, but ChargeGarden's helper controls charging directly and may override it — live testing showed Top Up charging past the cap. For predictable Top Up and Calibration, set macOS's Charge Limit to 100% and turn off Optimized Battery Charging in System Settings → Battery.", values: ["source": source, "limit": DisplayFormat.percent(Double(limit))])
    }
    static func automaticDischargeFollow(limit: Int) -> String {
        CopyText.format("Automatic Discharge will bring the battery back down to {limit}.", values: ["limit": DisplayFormat.percent(Double(limit))])
    }
    static func pausedFollow(limit: Int) -> String {
        CopyText.format("Charging stays paused until the battery falls below {limit}. Use Discharge to get there sooner.", values: ["limit": DisplayFormat.percent(Double(limit))])
    }
    static var chargedAboveTitle: String { CopyText.tr("Your Mac charged above the limit") }
    static func chargedAboveDetail(percent: Int, limit: Int, follow: String) -> String {
        CopyText.format("When ChargeGarden opened, the battery was at {percent}, above your {limit} limit. This can happen while the Mac is shut down, before the helper was set up or during macOS calibration, and isn't necessarily a problem. ChargeGarden can't pause charging while your Mac is powered off. {follow}", values: ["percent": DisplayFormat.percent(Double(percent)), "limit": DisplayFormat.percent(Double(limit)), "follow": follow])
    }
    static func settingsReset(target: Int) -> String {
        CopyText.format("Settings reset to defaults. Your {target} limit, schedules and the helper's battery-care settings were kept.", values: ["target": DisplayFormat.percent(Double(target))])
    }
    static func setupChargeLimit(target: Int) -> String {
        CopyText.format("Charge limit: {target}", values: ["target": DisplayFormat.percent(Double(target))])
    }
    static func setupSailingRange(lower: Int, upper: Int) -> String {
        CopyText.format("Sailing range: {lower}–{upper}", values: ["lower": DisplayFormat.decimal(Double(lower), digits: 0), "upper": DisplayFormat.percent(Double(upper))])
    }
    static func setupSavedLimit(target: Int) -> String {
        CopyText.format("Saved {target} as your limit. It's applied when the helper is installed; set sailing and heat protection in Charge Control afterwards.", values: ["target": DisplayFormat.percent(Double(target))])
    }
    static func chargeLimitSet(target: Int) -> String {
        CopyText.format("Charge limit set to {target}", values: ["target": DisplayFormat.percent(Double(target))])
    }
    static func sailingRangeSet(lower: Int, upper: Int) -> String {
        CopyText.format("Sailing range set to {lower}–{upper}", values: ["lower": DisplayFormat.decimal(Double(lower), digits: 0), "upper": DisplayFormat.percent(Double(upper))])
    }
    static var sailingOff: String { CopyText.tr("Sailing off") }
    static func limitNotAppliedTitle(limit: Int) -> String {
        CopyText.format("Your {limit} charge limit is paused", values: ["limit": DisplayFormat.percent(Double(limit))])
    }
    static func missingHelperToolTip(limit: Int, action: String) -> String {
        CopyText.format("{title}: the charging helper isn't connected. Open ChargeGarden and choose {action}", values: ["title": limitNotAppliedTitle(limit: limit), "action": action])
    }
    static func dischargeTo(limit: Int) -> String {
        CopyText.format("Discharge to {limit}", values: ["limit": DisplayFormat.percent(Double(limit))])
    }
    static func macOSLimitingInline(limit: Int, source: String) -> String {
        CopyText.format("macOS is limiting charging to {limit} ({source}).", values: ["limit": DisplayFormat.percent(Double(limit)), "source": source])
    }
    static func macOSOverrideExplanation(currentLimit: Int, policyLimit: Int) -> String {
        CopyText.format("That doesn't affect your current {current} limit. ChargeGarden's helper can override this cap, so Top Up or Calibration may charge past {policy} — set macOS's Charge Limit to 100% for predictable behaviour.", values: ["current": DisplayFormat.percent(Double(currentLimit)), "policy": DisplayFormat.percent(Double(policyLimit))])
    }
}

extension AppText.Insights {
    static func daysWindow(_ days: Int) -> String {
        CopyText.format("{days} days", values: ["days": DisplayFormat.decimal(Double(days), digits: 0)])
    }
    static func capacityWindowDelta(mAh: Double, percent: Double) -> String {
        CopyText.format("{mAh} · {percent}", values: [
            "mAh": DisplayFormat.milliampHoursDelta(mAh),
            "percent": DisplayFormat.percent(percent, digits: 1, signed: true)
        ])
    }
    static func measuredDaysConfidence(_ measured: Int, confidence: String) -> String {
        let value = DisplayFormat.decimal(Double(measured), digits: 0)
        let template = measured == 1 ? CopyText.tr("{measured} measured day · {confidence}") : CopyText.tr("{measured} measured days · {confidence}")
        return CopyText.format(template, values: ["measured": value, "confidence": confidence])
    }
    static func measuredDays(_ measured: Int) -> String {
        let value = DisplayFormat.decimal(Double(measured), digits: 0)
        let template = measured == 1 ? CopyText.tr("{measured} measured day") : CopyText.tr("{measured} measured days")
        return CopyText.format(template, values: ["measured": value])
    }
    static func atOrAboveLimit(_ limit: Double) -> String {
        CopyText.format("At or above {limit}", values: ["limit": DisplayFormat.percent(limit.rounded())])
    }
    static func recordedExposure(hours: Double) -> String {
        CopyText.format("Measured from {hours} of readings in the last day. Time at high charge — not cycle count — is what ages a battery; the sailing band and a lower limit keep this number down.", values: ["hours": DisplayFormat.hours(hours)])
    }
    static func dayCount(_ count: Int) -> String {
        let value = DisplayFormat.decimal(Double(count), digits: 0)
        let template = count == 1 ? CopyText.tr("{count} day") : CopyText.tr("{count} days")
        return CopyText.format(template, values: ["count": value])
    }
    static func capacityDecline(mAhPerDay: Double, date: Date, measuredDays: Int, spanDays: Int) -> String {
        CopyText.format("Measured decline: {rate} mAh/day, based on {measured} spanning {span}. At that rate the battery reaches 80% of design around {date}. This is a projection, not a guarantee — wear is not linear.", values: [
            "rate": DisplayFormat.decimal(mAhPerDay, digits: 0),
            "measured": measuredDays == 1 ? CopyText.format(CopyText.tr("{measured} measured day"), values: ["measured": DisplayFormat.decimal(1, digits: 0)]) : CopyText.format(CopyText.tr("{measured} measured days"), values: ["measured": DisplayFormat.decimal(Double(measuredDays), digits: 0)]),
            "span": dayCount(spanDays),
            "date": DisplayFormat.abbreviatedDate(date)
        ])
    }
    static func cyclesMilestone(latestCycles: Int, ratePerDay: Double, date: Date, measuredDays: Int, spanDays: Int) -> String {
        CopyText.format("Cycles: {cycles} (measured rate {rate}/day, based on {measured} spanning {span}) — the next 100-cycle milestone lands around {date}.", values: [
            "cycles": DisplayFormat.decimal(Double(latestCycles), digits: 0, grouped: true),
            "rate": DisplayFormat.decimal(ratePerDay, digits: 2),
            "measured": measuredDays == 1 ? CopyText.format(CopyText.tr("{measured} measured day"), values: ["measured": DisplayFormat.decimal(1, digits: 0)]) : CopyText.format(CopyText.tr("{measured} measured days"), values: ["measured": DisplayFormat.decimal(Double(measuredDays), digits: 0)]),
            "span": dayCount(spanDays),
            "date": DisplayFormat.abbreviatedDate(date)
        ])
    }
    static func partialReadingDays(count: Int, latestDay: String) -> String {
        let template = count == 1
            ? CopyText.tr("{count} day has partial readings; missing fields stay blank and are never charted as zero. Latest partial day: {latest}.")
            : CopyText.tr("{count} days have partial readings; missing fields stay blank and are never charted as zero. Latest partial day: {latest}.")
        return CopyText.format(template, values: ["count": DisplayFormat.decimal(Double(count), digits: 0, grouped: true), "latest": latestDay])
    }
    static var capacityUnavailable: String { CopyText.tr("capacity unavailable") }
    static func capacityDetail(capacity: Int?, health: Double?, day: String) -> String {
        let value = capacity.map { DisplayFormat.milliampHours($0) } ?? capacityUnavailable
        let healthText = health.map { " (" + DisplayFormat.percent($0) + ")" } ?? ""
        return CopyText.format("Latest measured: {value}{health} on {day}.", values: ["value": value, "health": healthText, "day": day])
    }
    static func chargePlanSummary(rate: Double, neededPercent: Double, hoursNeeded: Double, start: Date, windowMinutes: Int) -> String {
        CopyText.format("Your measured charging rate over the last {window} is {rate}/hour. Charging {needed} takes about {hours} — start a one-shot Top Up at {start}.", values: [
            "window": DisplayFormat.spokenDuration(minutes: windowMinutes),
            "rate": DisplayFormat.percent(rate),
            "needed": DisplayFormat.percent(neededPercent),
            "hours": DisplayFormat.hours(hoursNeeded),
            "start": DisplayFormat.abbreviatedDateTime(start)
        ])
    }
    static func topUpReturnsLimit(_ limit: Double) -> String {
        CopyText.format("The Top Up holds 100% until you unplug, then your {limit} limit returns. The estimate needs the Mac to stay plugged in from the start time.", values: ["limit": DisplayFormat.percent(limit.rounded())])
    }
    static var now: String { CopyText.tr("now") }
    static func exposureAccessibility(plugged: String, high: String, battery: String) -> String {
        CopyText.format("Plugged in {plugged}, of which {high} at or above the limit; on battery {battery}", values: ["plugged": plugged, "high": high, "battery": battery])
    }
}

extension AppText.LayoutPrimitives {
    static var hourUnit: String { CopyText.tr("hour") }
    static var hoursUnit: String { CopyText.tr("hours") }
    static func daysShown(shown: Int, total: Int) -> String {
        CopyText.format("{shown} of {total} days", values: ["shown": DisplayFormat.decimal(Double(shown), digits: 0, grouped: true), "total": DisplayFormat.decimal(Double(total), digits: 0, grouped: true)])
    }
    static func daysCollected(shown: Int, total: Int) -> String {
        CopyText.format("{days} collected", values: ["days": daysShown(shown: shown, total: total)])
    }
}

extension AppText.Popover {
    static func statusAccessibility(title: String, explanation: String) -> String {
        CopyText.format("Status. {title}. {explanation}", values: ["title": title, "explanation": explanation])
    }
}

extension AppText.ReferenceLayout {
    static func sailingLevel(_ percent: Int) -> String {
        CopyText.format("Sailing Level: {percent}", values: ["percent": DisplayFormat.percent(Double(percent))])
    }
    static func maximumTemperature(_ celsius: Double, fahrenheit: Bool) -> String {
        CopyText.format("Maximum Temperature: {temperature}", values: ["temperature": DisplayFormat.temperature(celsius.rounded(), fahrenheit: fahrenheit, digits: 0)])
    }
    static func reEnableSleep(at percent: Int) -> String {
        CopyText.format("Re-enable Sleep at {percent}", values: ["percent": DisplayFormat.percent(Double(percent))])
    }
    static func removeMetric(_ title: String) -> String {
        CopyText.format("Remove {title}", values: ["title": title])
    }
    static var macOSSpacesSeparateItems: String { CopyText.tr("macOS spaces separate items itself.") }
    static func menuSpacingGap(points: Int) -> String {
        CopyText.format("Gap between items: {points} pt (needs at least two items)", values: ["points": DisplayFormat.decimal(Double(points), digits: 0)])
    }
    static func menuUpdateInterval(seconds: Int) -> String {
        CopyText.format("Values refresh every {seconds} s (5–10 s recommended). State changes update the menu bar immediately.", values: ["seconds": DisplayFormat.decimal(Double(seconds), digits: 0)])
    }
}

extension AppText.SettingsViews {
    static func deleteTask(_ name: String) -> String {
        CopyText.format("Delete {name}", values: ["name": name])
    }
    static func targetPercent(_ target: Int) -> String {
        CopyText.format("Target: {target}", values: ["target": DisplayFormat.percent(Double(target))])
    }
}

extension AppText.StatusBarController {
    static var topUp: String { CopyText.tr("Top Up") }
    static var dashboard: String { CopyText.tr("Dashboard") }
    static var quit: String { CopyText.tr("Quit") }
    static func turnLowPowerMode(active: Bool) -> String {
        CopyText.tr(active ? "Turn Low Power Mode Off" : "Turn Low Power Mode On")
    }
}

extension AppText.PowerFlow {
    static func spokenValue(_ spoken: String, active: Bool) -> String {
        active ? spoken : CopyText.format("{value}, idle", values: ["value": spoken])
    }
}

extension AppText.WidgetCharge {
    static func sailingRange(lower: Int, upper: Int) -> String {
        CopyText.format("Sailing {lower}–{upper}", values: ["lower": DisplayFormat.decimal(Double(lower), digits: 0), "upper": DisplayFormat.percent(Double(upper))])
    }
    static func percentAccessibility(_ value: Int) -> String {
        CopyText.format("{percent} percent", values: ["percent": DisplayFormat.decimal(Double(value), digits: 0)])
    }
    static func dischargeConfirmation(target: Int) -> String {
        CopyText.format("Discharge to {target}?", values: ["target": DisplayFormat.percent(Double(target))])
    }
    static func wholeNumberRange(lower: Int, upper: Int) -> String {
        CopyText.format("Enter a whole number from {lower} to {upper}.", values: ["lower": DisplayFormat.decimal(Double(lower), digits: 0), "upper": DisplayFormat.decimal(Double(upper), digits: 0)])
    }
    static func limitReturnsAfterUnplug(target: Int) -> String {
        CopyText.format("Your {target} limit returns when you unplug.", values: ["target": DisplayFormat.percent(Double(target))])
    }
    static func heatLimit(_ temperature: String) -> String {
        CopyText.format("Heat limit {temperature}", values: ["temperature": temperature])
    }
    static var limit: String { CopyText.tr("Limit") }
    static var notEnforced: String { CopyText.tr("Not enforced") }
    static func sailsFrom(_ lower: Int) -> String {
        CopyText.format("Sails from {lower}", values: ["lower": DisplayFormat.percent(Double(lower))])
    }
    static var chargingStopsHere: String { CopyText.tr("Charging stops here") }
    static var health: String { CopyText.tr("Health") }
    static func cyclesDetail(_ cycles: Int) -> String {
        let value = DisplayFormat.decimal(Double(cycles), digits: 0, grouped: true)
        let template = cycles == 1 ? CopyText.tr("{cycles} cycle") : CopyText.tr("{cycles} cycles")
        return CopyText.format(template, values: ["cycles": value])
    }
    static var macPower: String { CopyText.tr("Mac power") }
    static func adapterDetail(_ power: String) -> String {
        CopyText.format("Adapter {power}", values: ["power": power])
    }
}

extension AppText.WidgetEnergy {
    static func rowAccessibility(name: String, impactLabel: String) -> String {
        CopyText.format("{name}, {impact} energy impact", values: ["name": name, "impact": impactLabel])
    }
    static func processName(pid: Int32) -> String {
        CopyText.format("Process {pid}", values: ["pid": DisplayFormat.decimal(Double(pid), digits: 0)])
    }
}

extension AppText.WidgetManualSleep {
    static func sleepReturns(at percent: Int, unplug: Bool) -> String {
        CopyText.format(unplug ? "Sleep comes back at {percent} or when you unplug." : "Sleep comes back at {percent}.", values: ["percent": DisplayFormat.percent(Double(percent))])
    }
    static func customDuration(minutes: Int) -> String {
        DisplayFormat.abbreviatedDuration(minutes: minutes)
    }
    static func timeLeft(until: Date) -> Text {
        Text("\(Text(until, style: .timer)) \(CopyText.tr("left"))")
    }
}

extension AppText.WidgetsChartsTelemetryChart {
    static var oneContinuousRun: String { CopyText.tr("one continuous run") }
    static func separatedRuns(_ count: Int) -> String {
        let template = count == 1 ? CopyText.tr("{count} separated run") : CopyText.tr("{count} separated runs")
        return CopyText.format(template, values: ["count": DisplayFormat.decimal(Double(count), digits: 0, grouped: true)])
    }
    static func timeRange(first: Date, last: Date) -> String {
        CopyText.format("{first} to {last}", values: ["first": DisplayFormat.shortenedTime(first), "last": DisplayFormat.shortenedTime(last)])
    }
    static func trendRising(first: String, last: String) -> String {
        CopyText.format("Trend: rising from {first} to {last}.", values: ["first": first, "last": last])
    }
    static func trendFalling(first: String, last: String) -> String {
        CopyText.format("Trend: falling from {first} to {last}.", values: ["first": first, "last": last])
    }
    static func trendSteady(value: String) -> String {
        CopyText.format("Trend: roughly steady around {value}.", values: ["value": value])
    }
    static func accessibilitySentence(title: String, sampleCount: Int, range: String, minimum: String, maximum: String, runs: String) -> String {
        let template = sampleCount == 1
            ? CopyText.tr("{title}: {count} measured sample from {range}. Values range from {minimum} to {maximum}, in {runs}.")
            : CopyText.tr("{title}: {count} measured samples from {range}. Values range from {minimum} to {maximum}, in {runs}.")
        return CopyText.format(template, values: ["title": title, "count": DisplayFormat.decimal(Double(sampleCount), digits: 0, grouped: true), "range": range, "minimum": minimum, "maximum": maximum, "runs": runs])
    }
}

extension AppText.WidgetsCore {
    static func moveUp(_ title: String) -> String {
        CopyText.format("Move {title} up", values: ["title": title])
    }
    static func moveDown(_ title: String) -> String {
        CopyText.format("Move {title} down", values: ["title": title])
    }
    static func remove(_ title: String) -> String {
        CopyText.format("Remove {title}", values: ["title": title])
    }
}
