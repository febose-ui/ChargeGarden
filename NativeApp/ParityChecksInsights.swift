#if SELF_TEST
import Foundation
import AppKit
import SwiftUI

extension ParityChecks {
    static func runInsightsChecks(temp: URL, context: ParityCheckContext) async throws {
        func check(_ predicate: @autoclosure () -> Bool, _ message: String) { context.check(predicate(), message) }
// Battery Insights: exposure, sessions, trends, planner, CSV, and the daily record.
let insightsNow = Date()
func point(_ minutesAgo: Double, percent: Double, watts: Double, plugged: Bool?) -> TelemetryPoint {
    TelemetryPoint(time: insightsNow.addingTimeInterval(-minutesAgo * 60), percent: percent, temperature: 30, batteryWatts: watts, systemWatts: nil, health: 90, cycles: 669, plugged: plugged)
}
let exposure = InsightsMath.exposure([point(40, percent: 85, watts: 20, plugged: true), point(30, percent: 85, watts: 0, plugged: true), point(20, percent: 60, watts: -8, plugged: false), point(10, percent: 60, watts: -8, plugged: false), point(0, percent: 60, watts: -8, plugged: false)], limit: 80, now: insightsNow)
check(exposure != nil && abs(exposure!.hoursPlugged - 1.0 / 3) < 0.01 && abs(exposure!.hoursOnBattery - 1.0 / 3) < 0.01 && abs(exposure!.hoursAtOrAboveLimit - 1.0 / 3) < 0.01, "Exposure splits plugged/battery time and high-charge time (step-sampled)")
check(InsightsMath.exposure([point(120, percent: 80, watts: 20, plugged: true), point(16, percent: 80, watts: 20, plugged: true), point(1, percent: 80, watts: 20, plugged: true), point(0, percent: 80, watts: 20, plugged: true)], limit: 80, now: insightsNow).map { abs($0.hoursPlugged - 16.0 / 60) < 0.01 } == true, "A recording gap is not counted as plugged time")
check(InsightsMath.exposure([point(10, percent: 80, watts: 20, plugged: true)], limit: 80, now: insightsNow) == nil, "Exposure needs more than one sample")
let straddled = InsightsMath.exposure([point(20, percent: 80, watts: 20, plugged: true), point(10, percent: 80, watts: 20, plugged: true), point(0, percent: 80, watts: 20, plugged: true), point(-10, percent: 80, watts: 20, plugged: true)], limit: 80, now: insightsNow)
check(straddled.map { abs($0.hoursPlugged - 20.0 / 60) < 0.01 && abs($0.recordedHours - 20.0 / 60) < 0.01 } == true, "Exposure counts only the elapsed part of an interval that reaches past now")
check(InsightsMath.exposure([point(-5, percent: 80, watts: 20, plugged: true), point(-10, percent: 80, watts: 20, plugged: true)], limit: 80, now: insightsNow) == nil, "Future rows earn no exposure")
let found = InsightsMath.sessions([point(100, percent: 40, watts: -5, plugged: false), point(90, percent: 40, watts: 30, plugged: true), point(80, percent: 55, watts: 28, plugged: true), point(70, percent: 60, watts: 0, plugged: true), point(60, percent: 55, watts: -6, plugged: false), point(10, percent: 50, watts: 25, plugged: true), point(0.5, percent: 62, watts: 26, plugged: true)])
check(found.count == 2 && found[0].end == nil && found[0].startPercent == 50 && (found[0].gainedPercent ?? 0) == 12 && abs((found[0].averageChargeWatts ?? 0) - 25.5) < 0.01, "Sessions: newest first, in-progress stays open, gain and average watts are real")
check(found[1].end != nil && (found[1].gainedPercent ?? 0) == 20 && abs((found[1].averageChargeWatts ?? 0) - 29) < 0.01, "Sessions: a closed session keeps its end time, gain and charging average")
let gapSplit = InsightsMath.sessions([point(120, percent: 40, watts: 30, plugged: true), point(50, percent: 80, watts: 30, plugged: true), point(40, percent: 80, watts: 0, plugged: false)])
check(gapSplit.count == 2 && gapSplit[1].end != nil && gapSplit[1].startPercent == 40 && gapSplit[0].startPercent == 80, "A long gap splits one plug event into two honest sessions")
let futureSession = InsightsMath.sessions([point(10, percent: 50, watts: 25, plugged: true), point(5, percent: 55, watts: 25, plugged: true), point(-5, percent: 90, watts: 25, plugged: true)], now: insightsNow)
check(futureSession.count == 1 && futureSession[0].end == nil && futureSession[0].endPercent == 55, "Sessions ignore samples after now and stay open at the clock")
check(InsightsMath.plugState(point(5, percent: 50, watts: 0, plugged: nil)) == nil && InsightsMath.plugState(point(5, percent: 50, watts: -8, plugged: nil)) == false && InsightsMath.plugState(point(5, percent: 50, watts: 12, plugged: nil)) == true, "Legacy samples infer plug state from power, never from silence")

var rows: [DailyStat] = []
for day in 1...21 { rows.append(DailyStat(day: String(format: "2026-10-%02d", day), health: 90, capacity: 3700 - (day - 1) * 4, cycles: 600, designCapacity: 4000)) }
let trend = InsightsMath.capacityTrend(rows, now: insightsNow)
check(trend.reason == nil && abs(trend.mAhPerDay - 4) < 0.01 && trend.dateAt80Percent != nil, "Capacity trend projects from three weeks of decline")
check(InsightsMath.capacityTrend(Array(rows.dropLast(5)), now: insightsNow).reason?.hasPrefix("Collecting") == true, "Capacity trend refuses to project on a short record")
var flat = rows
for index in flat.indices { flat[index].capacity = 3700 }
check(InsightsMath.capacityTrend(flat, now: insightsNow).mAhPerDay == 0 && InsightsMath.capacityTrend(flat, now: insightsNow).reason != nil, "A flat record is not extrapolated to an invented date")
var cycleRows: [DailyStat] = []
for day in 1...14 { cycleRows.append(DailyStat(day: String(format: "2026-10-%02d", day), health: 90, capacity: 3700, cycles: 600 + day, designCapacity: 4000)) }
let cycles = InsightsMath.cycleTrend(cycleRows, now: insightsNow)
check(cycles.reason == nil && abs(cycles.cyclesPerDay - 1) < 0.001 && cycles.dateNextHundred != nil, "Cycle trend projects the next milestone from two weeks of use")
check(InsightsMath.cycleTrend(Array(cycleRows.dropLast(4)), now: insightsNow).reason != nil, "Cycle trend needs at least 14 days")

var ratePoints: [TelemetryPoint] = []
for index in 0..<8 { ratePoints.append(TelemetryPoint(time: insightsNow.addingTimeInterval(-Double(50 - index * 5) * 60), percent: 50, temperature: 30, batteryWatts: 44.4, systemWatts: nil, health: 90, cycles: 669, plugged: true)) }
let rate = InsightsMath.measuredChargeRate(ratePoints, capacity: 3700, voltage: 12, window: 3600, now: insightsNow)
check(rate != nil && abs(rate! - 100) < 0.5, "Measured charge rate converts watts into %/hour")
var futureRatePoints = ratePoints
futureRatePoints.append(TelemetryPoint(time: insightsNow.addingTimeInterval(600), percent: 50, temperature: 30, batteryWatts: 400, systemWatts: nil, health: 90, cycles: 669, plugged: true))
let futureRate = InsightsMath.measuredChargeRate(futureRatePoints, capacity: 3700, voltage: 12, window: 3600, now: insightsNow)
check(futureRate != nil && rate != nil && abs(futureRate! - rate!) < 0.01, "A future sample cannot raise the measured charge rate")
let plan = InsightsMath.chargePlan(currentPercent: 40, target: 100, by: insightsNow.addingTimeInterval(3 * 3600), ratePercentPerHour: 100, safety: 1200, now: insightsNow)
check(plan != nil && plan!.meetsDeadline && abs(plan!.start.timeIntervalSince(insightsNow) - (3 * 3600 - 1200 - 2160)) < 1, "A feasible plan starts at deadline minus charge time minus safety")
let late = InsightsMath.chargePlan(currentPercent: 40, target: 100, by: insightsNow.addingTimeInterval(1800), ratePercentPerHour: 100, safety: 1200, now: insightsNow)
check(late != nil && !late!.meetsDeadline && abs(late!.start.timeIntervalSince(insightsNow)) < 1, "A deadline too soon starts immediately and says so")
check(InsightsMath.chargePlan(currentPercent: 40, target: 100, by: insightsNow.addingTimeInterval(7200), ratePercentPerHour: nil, safety: 1200, now: insightsNow) == nil, "No measured rate means no plan")
check(InsightsMath.chargePlan(currentPercent: 100, target: 100, by: insightsNow.addingTimeInterval(7200), ratePercentPerHour: 100, safety: 1200, now: insightsNow) == nil, "An already-full battery needs no plan")

let csv = InsightsMath.telemetryCSV([TelemetryPoint(time: insightsNow, percent: 50, temperature: 30.5, batteryWatts: 44.4, systemWatts: 10, health: 90, cycles: 669, plugged: true)])
check(csv.hasPrefix("time,percent,") && csv.contains(",1,90,669\n") && csv.contains("50.0,30.5"), "Telemetry CSV rows are plain and complete")
let daily = InsightsMath.dailyCSV([DailyStat(day: "2026-11-19", health: 90, capacity: 3700, cycles: 669, designCapacity: 4629)])
check(daily.hasPrefix("day,health_percent,") && daily.contains("2026-11-19,90,3700,669,4629"), "Daily CSV rows are plain and complete")

let dailyFile = temp.appendingPathComponent("daily-stats-check.json")
let dailyStore = DailyStatsStore(url: dailyFile)
var recorded = BatterySnapshot(); recorded.available = true; recorded.design = 4629; recorded.rawMaximumCapacity = 3700; recorded.capacity = 3700; recorded.cycles = 669; recorded.cycleCountAvailable = true
dailyStore.record(recorded)
dailyStore.record(recorded)
check(dailyStore.entries.count == 1 && dailyStore.entries.first?.capacity == 3700 && dailyStore.entries.first?.health == 80, "The daily record keeps one row per day with the latest reading")
dailyStore.record(recorded, now: insightsNow.addingTimeInterval(86400))
check(dailyStore.entries.count == 2 && dailyStore.entries.last!.day != dailyStore.entries.first!.day, "A new day appends a new row")
check(DailyStatsStore(url: dailyFile).entries.count == 2, "Daily rows persist across restarts")
let obstruction = temp.appendingPathComponent("daily-stats-obstruction")
try Data().write(to: obstruction)
let retryFile = obstruction.appendingPathComponent("daily-stats.json")
let retryStore = DailyStatsStore(url: retryFile)
let recordTime = Calendar.current.startOfDay(for: insightsNow).addingTimeInterval(3600)
retryStore.record(recorded, now: recordTime)
try FileManager.default.removeItem(at: obstruction)
retryStore.record(recorded, now: recordTime.addingTimeInterval(61))
check(DailyStatsStore(url: retryFile).entries == retryStore.entries && retryStore.entries.count == 1,
      "An unchanged daily row is retried after the disk becomes writable")
// A day that already has a row is updated in place even when it is not the newest
// (clock moved backwards), and a genuinely new older day inserts in calendar order.
let clockFile = temp.appendingPathComponent("daily-stats-clock.json")
let clockStore = DailyStatsStore(url: clockFile)
clockStore.record(recorded, now: insightsNow)
clockStore.record(recorded, now: insightsNow.addingTimeInterval(86400))
var dayAgain = recorded; dayAgain.cycles = 700
clockStore.record(dayAgain, now: insightsNow) // today again, after a newer row exists
check(clockStore.entries.count == 2 && clockStore.entries.first!.cycles == 700 && clockStore.entries.last!.day == DailyStatsStore.dayKey(insightsNow.addingTimeInterval(86400)), "The daily record updates an older day in place without duplicating it")
clockStore.record(dayAgain, now: insightsNow.addingTimeInterval(-86400)) // a new, older day
check(clockStore.entries.count == 3 && clockStore.entries.first!.day == DailyStatsStore.dayKey(insightsNow.addingTimeInterval(-86400)) && clockStore.entries.last!.day == DailyStatsStore.dayKey(insightsNow.addingTimeInterval(86400)), "The daily record stays calendar-ordered when the clock moves backwards")
let retentionFile = temp.appendingPathComponent("daily-stats-retention.json")
let retentionDate = Calendar.current.startOfDay(for: insightsNow).addingTimeInterval(43200)
let newestRows = (0..<730).reversed().map { days in
    DailyStat(day: DailyStatsStore.dayKey(retentionDate.addingTimeInterval(-Double(days) * 86400)),
              health: 80, capacity: 3700, cycles: 669, designCapacity: 4629)
}
try JSONEncoder().encode(newestRows).write(to: retentionFile)
let retentionStore = DailyStatsStore(url: retentionFile)
retentionStore.record(recorded, now: retentionDate.addingTimeInterval(-731 * 86400))
check(retentionStore.entries == newestRows, "A day outside the retention window cannot evict an in-window row")

// Daily history availability: a level-only read must not create fake zeros or replace a
// measured value. A fake-clock day runs partial -> measured -> partial, the next day is
// partial-only, and the disposable file is restarted. The actual Insights page and CSV
// must show only the measured values, with no helper or battery-provider calls.
let fakeCalendar = Calendar(identifier: .gregorian)
var fakeComponents = DateComponents()
fakeComponents.year = 2026; fakeComponents.month = 12; fakeComponents.day = 1; fakeComponents.hour = 12
let fakeDayOne = fakeCalendar.date(from: fakeComponents)!
let fakeDayTwo = fakeCalendar.date(byAdding: .day, value: 1, to: fakeDayOne)!
let fakeDayThree = fakeCalendar.date(byAdding: .day, value: 2, to: fakeDayOne)!
let dayOneKey = DailyStatsStore.dayKey(fakeDayOne)
let dayTwoKey = DailyStatsStore.dayKey(fakeDayTwo)

let levelOnly = BatterySnapshot.parse(["CurrentCapacity": 64, "ExternalConnected": true, "IsCharging": false, "Amperage": 0, "Voltage": 12000])
let measuredZero = BatterySnapshot.parse(["CurrentCapacity": 64, "ExternalConnected": true, "IsCharging": false, "CycleCount": 0,
                                          "NominalChargeCapacity": 4600, "DesignCapacity": 5000, "AppleRawMaxCapacity": 4700, "BatteryHealth": "Good",
                                          "Amperage": 0, "Voltage": 12000])
let measuredLater = BatterySnapshot.parse(["CurrentCapacity": 63, "ExternalConnected": true, "IsCharging": false, "CycleCount": 1,
                                           "NominalChargeCapacity": 4550, "DesignCapacity": 5000, "AppleRawMaxCapacity": 4650, "BatteryHealth": "Good",
                                           "Amperage": 0, "Voltage": 12000])
let partialNoCycles = BatterySnapshot.parse(["CurrentCapacity": 63, "ExternalConnected": true, "IsCharging": false,
                                             "NominalChargeCapacity": 4600, "DesignCapacity": 5000, "AppleRawMaxCapacity": 4700, "BatteryHealth": "Good",
                                             "Amperage": 0, "Voltage": 12000])
let cyclesOnly = BatterySnapshot.parse(["CurrentCapacity": 63, "ExternalConnected": true, "IsCharging": false, "CycleCount": 5,
                                        "Amperage": 0, "Voltage": 12000])
check(levelOnly.available && !levelOnly.healthAvailable && !levelOnly.cycleCountReported && !levelOnly.maximumCapacityAvailable && !levelOnly.nominalCapacityAvailable && !levelOnly.designCapacityAvailable,
      "The level-only fixture is available but reports no daily-history field")
check(measuredZero.healthAvailable && measuredZero.cycleCountReported && measuredZero.maximumCapacityAvailable && measuredZero.designCapacityAvailable && measuredZero.cycles == 0,
      "The measured fixture reports health, capacity, design and a real zero CycleCount")

let freshnessFile = temp.appendingPathComponent("daily-stats-freshness.json")
let freshness = DailyStatsStore(url: freshnessFile)
freshness.record(levelOnly, now: fakeDayOne)
check(freshness.entries.isEmpty, "A level-only first read writes no daily row")
freshness.record(measuredZero, now: fakeDayOne)
check(freshness.entries.count == 1 && freshness.entries[0].measured == DailyStat.Measurement.allCases
      && freshness.entries[0].measuredHealth == 94 && freshness.entries[0].measuredCapacity == 4700
      && freshness.entries[0].measuredCycles == 0 && freshness.entries[0].measuredDesignCapacity == 5000,
      "A measured read records every reported field, including a real zero cycles")
freshness.record(levelOnly, now: fakeDayOne)
check(freshness.entries.count == 1 && freshness.entries[0].measuredCapacity == 4700 && freshness.entries[0].measuredHealth == 94 && freshness.entries[0].measuredCycles == 0,
      "A later level-only read cannot overwrite the day's measured values")
freshness.record(levelOnly, now: fakeDayTwo)
check(freshness.entries.count == 2 && freshness.entries.last?.day == dayTwoKey
      && freshness.entries.last?.measured.isEmpty == true
      && freshness.entries.last?.capacity == 4700 && freshness.entries.last?.health == 94
      && freshness.entries.last?.cycles == 0 && freshness.entries.last?.designCapacity == 5000,
      "A next-day level-only read is recorded as a partial day with carried values, not fake zeros")

let restartedDaily = DailyStatsStore(url: freshnessFile)
check(restartedDaily.entries == freshness.entries, "The partial day and measured zero survive a restart unchanged")
check(restartedDaily.entries.count == 2 && restartedDaily.entries[0].measuredCycles == 0 && restartedDaily.entries[1].measured.isEmpty,
      "Restart preserves both the measured zero and the partial day's empty measured list")
let persisted = try JSONSerialization.jsonObject(with: Data(contentsOf: freshnessFile)) as? [[String: Any]]
let persistedPartial = persisted?.first { $0["day"] as? String == dayTwoKey }
check((persistedPartial?["health"] as? NSNumber)?.doubleValue == 94
      && (persistedPartial?["capacity"] as? NSNumber)?.intValue == 4700
      && (persistedPartial?["cycles"] as? NSNumber)?.intValue == 0
      && (persistedPartial?["designCapacity"] as? NSNumber)?.intValue == 5000
      && (persistedPartial?["measured"] as? [Any])?.isEmpty == true,
      "The persisted partial day carries real values and an explicit empty measured list, never zeros")

let dailyCSV = InsightsMath.dailyCSV(restartedDaily.entries)
check(dailyCSV.hasPrefix("day,health_percent,max_capacity_mah,cycles,design_capacity_mah,measured_fields"),
      "The daily CSV names the measured-fields column")
check(dailyCSV.contains("\(dayOneKey),94,4700,0,5000,health+capacity+cycles+design_capacity"),
      "The measured day exports its real values and names every measured field")
check(dailyCSV.contains("\(dayTwoKey),,,,,none"),
      "The partial-only day exports blanks and `none`, never zeros")
check(!dailyCSV.contains("\(dayTwoKey),0,0,0,0"),
      "The daily CSV has no fake zero row for the partial day")
let segments = InsightsMath.dailyCapacitySegments(restartedDaily.entries)
check(segments.count == 1 && segments[0].map(\.value) == [4700],
      "The daily capacity chart plots only the measured day and does not dip to zero")
let capacityTrend = InsightsMath.capacityTrend(restartedDaily.entries, now: fakeDayTwo)
check(capacityTrend.reason?.hasPrefix("Collecting") == true && capacityTrend.reason?.contains("1 of 21 measured days") == true,
      "The capacity trend counts measured days, not partial rows")

let betweenFile = temp.appendingPathComponent("daily-stats-between.json")
let between = DailyStatsStore(url: betweenFile)
between.record(measuredZero, now: fakeDayOne)
between.record(levelOnly, now: fakeDayTwo)
between.record(measuredLater, now: fakeDayThree)
let betweenSegments = InsightsMath.dailyCapacitySegments(between.entries)
check(betweenSegments.count == 2 && betweenSegments[0].map(\.value) == [4700] && betweenSegments[1].map(\.value) == [4650],
      "A partial day between measured days splits the daily chart instead of drawing across it")

let partialFieldsFile = temp.appendingPathComponent("daily-stats-partial-fields.json")
let partialFields = DailyStatsStore(url: partialFieldsFile)
partialFields.record(measuredZero, now: fakeDayOne)
partialFields.record(partialNoCycles, now: fakeDayTwo)
let partialRow = partialFields.entries.last!
check(partialRow.isPartial && partialRow.measured == [.health, .capacity, .designCapacity]
      && partialRow.measuredCycles == nil && partialRow.cycles == 0,
      "A read missing CycleCount records health/capacity/design and carries the last cycle count without claiming it")
check(InsightsMath.dailyCSV(partialFields.entries).contains("\(dayTwoKey),94,4700,,5000,health+capacity+design_capacity"),
      "A partial day's CSV leaves the missing field blank and names the measured fields")

let cyclesOnlyFile = temp.appendingPathComponent("daily-stats-cycles-only.json")
let cyclesOnlyStore = DailyStatsStore(url: cyclesOnlyFile)
cyclesOnlyStore.record(measuredZero, now: fakeDayOne)
cyclesOnlyStore.record(cyclesOnly, now: fakeDayTwo)
let cyclesOnlyRow = cyclesOnlyStore.entries.last!
check(cyclesOnlyRow.measured == [.cycles] && cyclesOnlyRow.measuredCycles == 5
      && cyclesOnlyRow.measuredCapacity == nil && cyclesOnlyRow.health == 94 && cyclesOnlyRow.capacity == 4700,
      "A cycles-only read records only cycles and carries the other fields for legacy decoding")
check(InsightsMath.dailyCapacitySegments(cyclesOnlyStore.entries).count == 1
      && InsightsMath.dailyCapacitySegments(cyclesOnlyStore.entries)[0].map(\.value) == [4700],
      "A cycles-only day is not plotted on the capacity chart")

let cycleFile = temp.appendingPathComponent("daily-stats-cycle-trend.json")
let cycleStore = DailyStatsStore(url: cycleFile)
for offset in 0..<14 {
    var sample = measuredZero
    sample.cycles = offset
    cycleStore.record(sample, now: fakeCalendar.date(byAdding: .day, value: offset, to: fakeDayOne)!)
}
let cycleTrend = InsightsMath.cycleTrend(cycleStore.entries, now: fakeDayTwo)
check(cycleTrend.reason == nil && abs(cycleTrend.cyclesPerDay - 1) < 0.001 && cycleTrend.dateNextHundred != nil && cycleTrend.dateAtThousand != nil,
      "A cycle trend starts from a real zero-cycle day and counts every measured day")
cycleStore.record(levelOnly, now: fakeCalendar.date(byAdding: .day, value: 14, to: fakeDayOne)!)
let cycleTrendAfterPartial = InsightsMath.cycleTrend(cycleStore.entries, now: fakeDayTwo)
check(cycleTrendAfterPartial.cyclesPerDay == cycleTrend.cyclesPerDay,
      "A partial day with no CycleCount does not change the cycle rate")

let legacyFile = temp.appendingPathComponent("daily-stats-legacy.json")
let legacyJSON = """
[{"day":"2026-11-28","health":90,"capacity":3700,"cycles":669,"designCapacity":4629},
 {"day":"2026-11-29","health":0,"capacity":0,"cycles":0,"designCapacity":0}]
"""
try Data(legacyJSON.utf8).write(to: legacyFile)
let legacy = DailyStatsStore(url: legacyFile)
check(legacy.entries.count == 2, "Every legacy daily row is kept")
check(legacy.entries[0].measured == DailyStat.Measurement.allCases && legacy.entries[0].health == 90 && legacy.entries[0].capacity == 3700
      && legacy.entries[0].cycles == 669 && legacy.entries[0].designCapacity == 4629,
      "A plausible legacy row stays fully measured with every value unchanged")
check(legacy.entries[1].measured == [.cycles] && legacy.entries[1].cycles == 0 && legacy.entries[1].health == 0
      && legacy.entries[1].capacity == 0 && legacy.entries[1].designCapacity == 0,
      "Legacy fake-zero health/capacity/design are absence; a legacy zero cycles stays a measured zero")
legacy.record(measuredZero, now: fakeDayOne)
struct LegacyDailyStat: Codable { var day: String; var health: Double; var capacity: Int; var cycles: Int; var designCapacity: Int }
let downgraded = try JSONDecoder().decode([LegacyDailyStat].self, from: Data(contentsOf: legacyFile))
check(downgraded.count == 3 && downgraded[0].health == 90 && downgraded[1].cycles == 0 && downgraded[2].capacity == 4700,
      "An older build still decodes every row after the availability metadata is added")
check(legacy.entries[0].health == 90 && legacy.entries[0].capacity == 3700 && legacy.entries[0].cycles == 669,
      "Saving a new day does not migrate or alter the legacy measured values")

let insightsFake = FakeBackend()
let insightsReader = FixtureBatteryReader([measuredZero])
let insightsModel = BatteryModel(backend: insightsFake,
                                 store: StateStore(url: temp.appendingPathComponent("daily-insights-model.json")),
                                 startPolling: false,
                                 batteryReader: { await insightsReader.next() },
                                 now: { fakeDayTwo },
                                 dailyStats: restartedDaily)
insightsModel.battery = measuredZero
let insightsView = InsightsPage(model: insightsModel).frame(width: 440, height: 1000)
let (insightsWindow, insightsHosting) = hostedWindow(insightsView, size: NSSize(width: 440, height: 1000))
insightsHosting.layoutSubtreeIfNeeded()
let insightsRenderer = ImageRenderer(content: insightsView)
insightsRenderer.scale = 1
let insightsImage = insightsRenderer.nsImage
let insightsHosted: NSImage? = {
    guard let rep = insightsHosting.bitmapImageRepForCachingDisplay(in: insightsHosting.bounds) else { return nil }
    insightsHosting.cacheDisplay(in: insightsHosting.bounds, to: rep)
    let image = NSImage(size: insightsHosting.bounds.size)
    image.addRepresentation(rep)
    return image
}()
insightsWindow.orderOut(nil)
check(insightsImage != nil && insightsHosted != nil,
      "The real Insights page hosts and renders with a measured day plus a partial-only day")
let insightsCalls = await insightsReader.callCount()
check(insightsCalls == 0 && insightsFake.calls.isEmpty,
      "Rendering the Insights page performs no battery-provider or helper calls")
print("Daily history: measured=\(measuredZero.maximumHealth)%/\(measuredZero.rawMaximumCapacity)mAh/\(measuredZero.cycles)cycles partialSegments=\(segments.map(\.count)) csvRows=\(dailyCSV.split(separator: "\n").count)")

// Timed telemetry export: one captured clock per selection, both edges included, future
// and outside samples excluded, raw rows rather than chart samples. The write path uses a
// disposable temp file; the card is hosted at normal and narrow widths.
let exportNow = ISO8601DateFormatter().date(from: "2026-12-02T12:00:00Z")!
func exportPoint(_ time: Date, percent: Double = 60, temperature: Double? = 30, batteryWatts: Double = 0,
                 systemWatts: Double? = 5, health: Double? = 90, cycles: Int? = 669, plugged: Bool? = true) -> TelemetryPoint {
    TelemetryPoint(time: time, percent: percent, temperature: temperature, batteryWatts: batteryWatts, systemWatts: systemWatts,
                   health: health, cycles: cycles, healthAvailable: health != nil, cyclesAvailable: cycles != nil, plugged: plugged)
}
let dayBefore = exportPoint(exportNow.addingTimeInterval(-86401), percent: 10)
let dayStart = exportPoint(exportNow.addingTimeInterval(-86400), percent: 20)
let hourBefore = exportPoint(exportNow.addingTimeInterval(-3601), percent: 30)
let hourStart = exportPoint(exportNow.addingTimeInterval(-3600), percent: 40)
let halfHour = exportPoint(exportNow.addingTimeInterval(-1800), percent: 50)
let quarter = exportPoint(exportNow.addingTimeInterval(-900), percent: 55)
let endEdge = exportPoint(exportNow, percent: 60)
let future = exportPoint(exportNow.addingTimeInterval(1), percent: 70)
let exportPoints = [dayBefore, dayStart, hourBefore, hourStart, halfHour, quarter, endEdge, future]

let hourSelection = InsightsMath.telemetryExportSelection(exportPoints, range: .oneHour, now: exportNow)
check(hourSelection.start == exportNow.addingTimeInterval(-3600) && hourSelection.end == exportNow
      && hourSelection.points.map(\.time) == [hourStart.time, halfHour.time, quarter.time, endEdge.time],
      "A 1-hour export includes both edges and excludes the sample before the start and the future sample")
let quarterSelection = InsightsMath.telemetryExportSelection(exportPoints, range: .fifteenMinutes, now: exportNow)
check(quarterSelection.points.map(\.time) == [quarter.time, endEdge.time], "A 15-minute export uses the same captured end")
let daySelection = InsightsMath.telemetryExportSelection(exportPoints, range: .day, now: exportNow)
check(daySelection.points.map(\.time) == [dayStart.time, hourBefore.time, hourStart.time, halfHour.time, quarter.time, endEdge.time],
      "A 24-hour export includes its start edge but excludes the second before it and the future sample")

let staleSelection = InsightsMath.telemetryExportSelection([dayBefore, exportPoint(exportNow.addingTimeInterval(-90000))], range: .day, now: exportNow)
let futureSelection = InsightsMath.telemetryExportSelection([future, exportPoint(exportNow.addingTimeInterval(3600))], range: .oneHour, now: exportNow)
check(staleSelection.isEmpty && futureSelection.isEmpty, "Stale-only and future-only history produce an empty export instead of a guessed row")
check(InsightsMath.telemetryExportMessage(.empty(.oneHour)) == "No recorded samples in the last 1 hour. Nothing was exported.",
      "An empty export click explains that nothing was exported")
var exportMessage = InsightsMath.telemetryExportMessage(.saved("old.csv"))
exportMessage = InsightsMath.telemetryExportMessage(.cancelled)
check(exportMessage.isEmpty, "A cancelled Save panel clears the previous success instead of leaving a stale file name")
check(InsightsMath.telemetryExportMessage(.failed(.other("disk full"))) == "The file could not be saved (disk full). Try a different folder, or export again.", "A failed write keeps its reason and adds a recovery step")
check(TelemetryExportCopy.preview(count: 1, range: .oneHour) == "1 raw sample in the last 1 hour — no chart thinning."
      && TelemetryExportCopy.preview(count: 1440, range: .day) == "1,440 raw samples in the last 24 hours — no chart thinning."
      && TelemetryExportCopy.empty(range: .fifteenMinutes) == "No recorded samples in the last 15 minutes. Nothing will be exported."
      && TelemetryExportCopy.pickerLabel == "Telemetry export range" && TelemetryExportCopy.exportHint.contains("raw sample") && TelemetryExportCopy.exportHint.contains("Save panel"),
      "The card preview, empty state and accessibility labels describe the raw export honestly")

let missingPoint = exportPoint(exportNow.addingTimeInterval(-60), percent: 0, temperature: nil, batteryWatts: 0, systemWatts: nil, health: nil, cycles: nil, plugged: nil)
let zeroPoint = exportPoint(exportNow, percent: 0, temperature: 0, batteryWatts: 0, systemWatts: 0, health: 0, cycles: 0, plugged: false)
let missingRows = InsightsMath.telemetryCSV([missingPoint, zeroPoint]).split(separator: "\n").map(String.init)
check(missingRows.count == 3
      && missingRows[0] == "time,percent,temperature_c,charge_watts,system_watts,plugged,health_percent,cycles"
      && missingRows[1] == "2026-12-02T11:59:00Z,0.0,,0.00,,,,",
      "Telemetry CSV leaves every unreported field blank while keeping a true zero percent and charge power")
check(missingRows[2] == "2026-12-02T12:00:00Z,0.0,0.0,0.00,0.00,0,0,0",
      "Telemetry CSV keeps true zeros for temperature, system watts, plugged, health and cycles")

let dense = (0..<1440).map { index in
    exportPoint(exportNow.addingTimeInterval(Double(index - 1439) * 60), percent: Double(index % 100),
                temperature: nil, batteryWatts: 0, systemWatts: nil, health: nil, cycles: nil, plugged: true)
}
let denseHistory = TelemetryHistory(file: temp.appendingPathComponent("export-dense-history.json"))
denseHistory.points = dense
let denseSelection = InsightsMath.telemetryExportSelection(denseHistory.points, range: .day, now: exportNow)
let denseCSV = InsightsMath.telemetryCSV(denseSelection.points)
insightsModel.state.preferences.graphMinutes = 1440
let denseGraph = TelemetryGraph(model: insightsModel, history: denseHistory, kind: "levelGraph", endTime: exportNow)
check(denseSelection.points.count == 1440 && denseCSV.split(separator: "\n").count == 1441,
      "A dense 24-hour history exports every raw row, not the chart's point budget")
check(denseGraph.points.count <= TelemetryGraph.chartPointBudget + 1 && denseGraph.points.count < denseSelection.points.count,
      "The chart sampler still thins the same dense window, proving the export did not use it")
check(denseHistory.points.count == 1440 && denseHistory.points.map(\.time) == dense.map(\.time),
      "Export selection and CSV rendering leave the in-memory history unchanged")

let exportFakeCalls = insightsFake.calls.count
let exportProviderCalls = await insightsReader.callCount()
let exportURL = temp.appendingPathComponent("chargegarden-telemetry-1h.csv")
try Data(InsightsMath.telemetryCSV(hourSelection.points).utf8).write(to: exportURL)
let exported = try String(contentsOf: exportURL, encoding: .utf8)
let afterExportCalls = await insightsReader.callCount()
let exportedRows = exported.split(separator: "\n").map(String.init)
check(exported == InsightsMath.telemetryCSV(hourSelection.points)
      && exportedRows == ["time,percent,temperature_c,charge_watts,system_watts,plugged,health_percent,cycles",
                          "2026-12-02T11:00:00Z,40.0,30.0,0.00,5.00,1,90,669",
                          "2026-12-02T11:30:00Z,50.0,30.0,0.00,5.00,1,90,669",
                          "2026-12-02T11:45:00Z,55.0,30.0,0.00,5.00,1,90,669",
                          "2026-12-02T12:00:00Z,60.0,30.0,0.00,5.00,1,90,669"],
      "The export writes exactly the four raw rows in the 1-hour mixed-window fixture to a disposable destination")
check(insightsFake.calls.count == exportFakeCalls && afterExportCalls == exportProviderCalls,
      "The export path performs no helper or battery-provider calls")
let dailyRow = DailyStat(day: "2026-12-02", health: 90, capacity: 3700, cycles: 669, designCapacity: 4629)
check(InsightsMath.dailyCSV([dailyRow]) == "day,health_percent,max_capacity_mah,cycles,design_capacity_mah,measured_fields\n2026-12-02,90,3700,669,4629,health+capacity+cycles+design_capacity\n"
      && TelemetryExportCopy.dailyCount([dailyRow]) == "1 daily row recorded.",
      "Daily history stays a separate one-row-per-day export, independent of the telemetry range")

@MainActor func exportCardLayout(width: CGFloat, range: TelemetryExportRange, message: String) -> (size: NSSize, image: NSImage?, hosted: NSImage?) {
    let view = TelemetryExportCard(points: exportPoints, dailyEntries: [dailyRow], range: .constant(range),
                                   previewNow: exportNow, message: message,
                                   onExportTelemetry: { _ in }, onExportDaily: {})
        .frame(width: width)
    let (window, hosting) = hostedWindow(view, size: NSSize(width: width, height: 700))
    hosting.layoutSubtreeIfNeeded()
    let size = hosting.fittingSize
    let renderer = ImageRenderer(content: view)
    renderer.scale = 1
    let image = renderer.nsImage
    let hosted: NSImage? = {
        guard let rep = hosting.bitmapImageRepForCachingDisplay(in: hosting.bounds) else { return nil }
        hosting.cacheDisplay(in: hosting.bounds, to: rep)
        let image = NSImage(size: hosting.bounds.size)
        image.addRepresentation(rep)
        return image
    }()
    window.orderOut(nil)
    return (size, image, hosted)
}
let exportCardNormal = exportCardLayout(width: 440, range: .day, message: "")
let exportCardNarrow = exportCardLayout(width: 328, range: .oneHour, message: "")
let exportCardEmpty = exportCardLayout(width: 328, range: .fifteenMinutes, message: InsightsMath.telemetryExportMessage(.empty(.fifteenMinutes)))
check(exportCardNormal.image != nil && exportCardNormal.hosted != nil && exportCardNormal.size.width <= 440 && exportCardNormal.size.height > 120,
      "The real Export card hosts and renders at normal width with a range selector and raw-sample preview")
check(exportCardNarrow.image != nil && exportCardNarrow.hosted != nil && exportCardNarrow.size.width <= 328 && exportCardNarrow.size.height > 120,
      "The real Export card hosts and renders at narrow width without overflowing")
check(exportCardEmpty.image != nil && exportCardEmpty.hosted != nil && exportCardEmpty.size.width <= 328,
      "The real Export card renders its empty state and result message at narrow width")
print("Timed telemetry export: 1hRows=\(hourSelection.points.count) 15mRows=\(quarterSelection.points.count) 24hRows=\(daySelection.points.count) denseRows=\(denseSelection.points.count) chartSamples=\(denseGraph.points.count) csvRows=\(denseCSV.split(separator: "\n").count) staleEmpty=\(staleSelection.isEmpty) futureEmpty=\(futureSelection.isEmpty) card=\(exportCardNormal.size.width)x\(exportCardNormal.size.height)/\(exportCardNarrow.size.width)x\(exportCardNarrow.size.height)/\(exportCardEmpty.size.width)x\(exportCardEmpty.size.height)")

    }
}
#endif
