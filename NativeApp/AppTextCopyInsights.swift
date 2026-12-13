import Foundation
// Central copy for view surfaces. These values deliberately preserve the exact wording that
// used to live at each call site; dynamic sentences are typed functions beside these constants.
// Keeping copy in AppText makes terminology consistent and gives future translation extraction
// one complete inventory instead of hundreds of anonymous literals.

extension AppText {
    enum Insights {
        static var export: String { CopyText.tr("Export") }
        static var yourRecordedDataAsPlainCsv: String { CopyText.tr("Your recorded data, as plain CSV.") }
        static var telemetry: String { CopyText.tr("Telemetry") }
        static var exportTelemetry: String { CopyText.tr("Export Telemetry…") }
        static var dailyHistory: String { CopyText.tr("Daily history") }
        static var oneRowPerDayIndependentOfThe: String { CopyText.tr("One row per day, independent of the telemetry range.") }
        static var exportDailyHistory: String { CopyText.tr("Daily history…") }
        static var chargingToday: String { CopyText.tr("Charging Today") }
        static var pluggedIn: String { CopyText.tr("Plugged in") }
        static var onBattery: String { CopyText.tr("On battery") }
        static var averageLevel: String { CopyText.tr("Average level") }
        static var noReadingsRecordedInTheLastDay: String { CopyText.tr("No readings recorded in the last day yet.") }
        static var recordedHistoryCouldNotBeRead: String { CopyText.tr("Some recorded battery history could not be read.") }
        static var recordedHistoryReadFailureDetail: String { CopyText.tr("ChargeGarden is preserving the existing file and will keep recording new data. Restore a backup or contact support if this continues.") }
        static var theInsightFillsInAsChargegardenRuns: String { CopyText.tr("The insight fills in as ChargeGarden runs.") }
        static var sessionsLastDayNewestFirst: String { CopyText.tr("Sessions (last day, newest first)") }
        static var noChargingSessionRecordedYet: String { CopyText.tr("No charging session recorded yet.") }
        static var batteryHealthTrend: String { CopyText.tr("Battery Health Trend") }
        static var capacityChange: String { CopyText.tr("Capacity change") }
        static var notEnoughData: String { CopyText.tr("Not enough data") }
        static var lowConfidence: String { CopyText.tr("Low confidence") }
        static var mediumConfidence: String { CopyText.tr("Medium confidence") }
        static var highConfidence: String { CopyText.tr("High confidence") }
        static var maxCapacityMah: String { CopyText.tr("Max capacity (mAh)") }
        static var recordingOneRowPerDay: String { CopyText.tr("Recording one row per day.") }
        static var theTrendStartsAfterAFewDays: String { CopyText.tr("The trend starts after a few days of measurements.") }
        static var waitingForASecondMeasuredCapacityDay: String { CopyText.tr("Waiting for a second measured capacity day.") }
        static var partialReadingsStayBlankAndAreNever: String { CopyText.tr("Partial readings stay blank and are never charted as zero.") }
        static var capacityTrend: String { CopyText.tr("Capacity trend") }
        static var notRecordedYet: String { CopyText.tr("not recorded yet") }
        static var cycleTrend: String { CopyText.tr("Cycle trend") }
        // Templates, not prefixes: the Portuguese prefixes lost their edge spaces ("Ciclos:676."),
        // and a template lets the translation own spacing and punctuation (relay5 R5-7).
        static func cyclesLine(_ cycles: String) -> String { CopyText.format("Cycles: {cycles}.", values: ["cycles": cycles]) }
        static func cyclesAfterReason(_ reason: String, cycles: String) -> String {
            CopyText.format("{reason} Cycles: {cycles}.", values: ["reason": reason, "cycles": cycles])
        }
        static var collecting: String { CopyText.tr("Collecting") }
        static var noMeasuredCapacityYet: String { CopyText.tr("No measured capacity yet.") }
        static var chargeBefore: String { CopyText.tr("Charge Before…") }
        static var beFullyChargedBy: String { CopyText.tr("Be fully charged by") }
        static var theBatteryIsAlreadyFullyCharged: String { CopyText.tr("The battery is already fully charged.") }
        static var noMeasuredChargingRateYet: String { CopyText.tr("No measured charging rate yet.") }
        static var plugInAndChargeForAWhile: String { CopyText.tr("Plug in and charge for a while, then come back to plan a timed full charge.") }
        static var startingNowStillMissesThatTimeThe: String { CopyText.tr("Starting now still misses that time — the plan begins immediately.") }
        static var scheduleOneShotTopUp: String { CopyText.tr("Schedule One-Shot Top Up") }
        static var topUpBefore: String { CopyText.tr("Top Up before ") }
        static var scheduledTopUpAt: String { CopyText.tr("Scheduled: Top Up at ") }
        static var itChargesTo100AndHoldsUntil: String { CopyText.tr(". It charges to 100% and holds until you unplug.") }
        static var thatTimeHasAlreadyPassedPickA: String { CopyText.tr("That time has already passed — pick a time within the next 48 hours to plan a full charge.") }
        static var atOrAboveLimit: String { CopyText.tr("At or above limit") }
        static var timeToday: String { CopyText.tr("Time today") }
        static var notRecorded: String { CopyText.tr("not recorded") }
        /// Trend explanations keyed in the copy system; the enum carries any numbers so the
        /// view never parses them back out of a sentence.
        static func trendReason(_ reason: InsightsMath.TrendReason) -> String {
            switch reason {
            case .collecting(let done, let total):
                return CopyText.format("Collecting — {done} of {total} measured days.", values: ["done": DisplayFormat.decimal(Double(done), digits: 0), "total": DisplayFormat.decimal(Double(total), digits: 0)])
            case .notEnoughDistinctDays: return CopyText.tr("Not enough distinct days yet.")
            case .capacityNotDeclined: return CopyText.tr("Capacity has not declined in the recorded window.")
            case .designUnavailable: return CopyText.tr("Design capacity is unavailable.")
            case .alreadyBelow80: return CopyText.tr("Capacity is already below 80% of design.")
            case .noNewCycles: return CopyText.tr("No new cycles in the recorded window.")
            }
        }
    }
}
