import Foundation
import SwiftUI
import AppKit

// Headless verification harness: links the app sources but never creates an
// NSApplication, window, status item or view host, and only writes to temp files.
// Run through scripts/check-headless.sh.
@MainActor func insightsRegression() {
    let now = Date(timeIntervalSinceReferenceDate: 760_000_000)
    func point(_ minutesAgo: Double, percent: Double, watts: Double, plugged: Bool?) -> TelemetryPoint {
        TelemetryPoint(time: now.addingTimeInterval(-minutesAgo * 60), percent: percent, temperature: 30, batteryWatts: watts, systemWatts: nil, health: 90, cycles: 669, plugged: plugged)
    }

    let exposure = InsightsMath.exposure([point(40, percent: 85, watts: 20, plugged: true), point(30, percent: 85, watts: 0, plugged: true), point(20, percent: 60, watts: -8, plugged: false), point(10, percent: 60, watts: -8, plugged: false), point(0, percent: 60, watts: -8, plugged: false)], limit: 80, now: now)
    expect(exposure.map { abs($0.hoursPlugged - 1.0 / 3) < 0.01 && abs($0.hoursOnBattery - 1.0 / 3) < 0.01 && abs($0.hoursAtOrAboveLimit - 1.0 / 3) < 0.01 } == true, "exposure splits plugged/battery/high-charge time")
    expect(InsightsMath.exposure([point(120, percent: 80, watts: 20, plugged: true), point(16, percent: 80, watts: 20, plugged: true), point(1, percent: 80, watts: 20, plugged: true), point(0, percent: 80, watts: 20, plugged: true)], limit: 80, now: now).map { abs($0.hoursPlugged - 16.0 / 60) < 0.01 } == true, "exposure excludes a recording gap")
    expect(InsightsMath.exposure([point(10, percent: 80, watts: 20, plugged: true)], limit: 80, now: now) == nil, "exposure needs two samples")
    let straddled = InsightsMath.exposure([point(20, percent: 80, watts: 20, plugged: true), point(10, percent: 80, watts: 20, plugged: true), point(0, percent: 80, watts: 20, plugged: true), point(-10, percent: 80, watts: 20, plugged: true)], limit: 80, now: now)
    expect(straddled.map { abs($0.hoursPlugged - 20.0 / 60) < 0.01 && abs($0.recordedHours - 20.0 / 60) < 0.01 } == true, "exposure counts only the elapsed part past now")
    expect(InsightsMath.exposure([point(-5, percent: 80, watts: 20, plugged: true), point(-10, percent: 80, watts: 20, plugged: true)], limit: 80, now: now) == nil, "future rows earn no exposure")

    let found = InsightsMath.sessions([point(100, percent: 40, watts: -5, plugged: false), point(90, percent: 40, watts: 30, plugged: true), point(80, percent: 55, watts: 28, plugged: true), point(70, percent: 60, watts: 0, plugged: true), point(60, percent: 55, watts: -6, plugged: false), point(10, percent: 50, watts: 25, plugged: true), point(0.5, percent: 62, watts: 26, plugged: true)])
    expect(found.count == 2 && found[0].end == nil && found[0].startPercent == 50 && (found[0].gainedPercent ?? 0) == 12 && abs((found[0].averageChargeWatts ?? 0) - 25.5) < 0.01, "sessions newest first, in-progress open, gain and average")
    expect(found[1].end != nil && (found[1].gainedPercent ?? 0) == 20 && abs((found[1].averageChargeWatts ?? 0) - 29) < 0.01, "sessions closed keeps end, gain, average")
    let gapSplit = InsightsMath.sessions([point(120, percent: 40, watts: 30, plugged: true), point(50, percent: 80, watts: 30, plugged: true), point(40, percent: 80, watts: 0, plugged: false)])
    expect(gapSplit.count == 2 && gapSplit[1].end != nil && gapSplit[1].startPercent == 40 && gapSplit[0].startPercent == 80, "a long gap splits a plug event")
    let futureSession = InsightsMath.sessions([point(10, percent: 50, watts: 25, plugged: true), point(5, percent: 55, watts: 25, plugged: true), point(-5, percent: 90, watts: 25, plugged: true)], now: now)
    expect(futureSession.count == 1 && futureSession[0].end == nil && futureSession[0].endPercent == 55, "sessions stop at now")

    var ratePoints: [TelemetryPoint] = []
    for index in 0..<8 { ratePoints.append(TelemetryPoint(time: now.addingTimeInterval(-Double(50 - index * 5) * 60), percent: 50, temperature: 30, batteryWatts: 44.4, systemWatts: nil, health: 90, cycles: 669, plugged: true)) }
    let rate = InsightsMath.measuredChargeRate(ratePoints, capacity: 3700, voltage: 12, window: 3600, now: now)
    expect(rate != nil && abs(rate! - 100) < 0.5, "measured charge rate converts watts to %/hour")
    var futureRatePoints = ratePoints
    futureRatePoints.append(TelemetryPoint(time: now.addingTimeInterval(600), percent: 50, temperature: 30, batteryWatts: 400, systemWatts: nil, health: 90, cycles: 669, plugged: true))
    let futureRate = InsightsMath.measuredChargeRate(futureRatePoints, capacity: 3700, voltage: 12, window: 3600, now: now)
    expect(futureRate != nil && rate != nil && abs(futureRate! - rate!) < 0.01, "a future sample cannot raise the measured rate")

    let plan = InsightsMath.chargePlan(currentPercent: 40, target: 100, by: now.addingTimeInterval(3 * 3600), ratePercentPerHour: 100, safety: 1200, now: now)
    expect(plan != nil && plan!.meetsDeadline && abs(plan!.start.timeIntervalSince(now) - (3 * 3600 - 1200 - 2160)) < 1, "feasible plan start")
    let late = InsightsMath.chargePlan(currentPercent: 40, target: 100, by: now.addingTimeInterval(1800), ratePercentPerHour: 100, safety: 1200, now: now)
    expect(late != nil && !late!.meetsDeadline && abs(late!.start.timeIntervalSince(now)) < 1, "late plan starts immediately")
    expect(InsightsMath.chargePlan(currentPercent: 40, target: 100, by: now.addingTimeInterval(7200), ratePercentPerHour: nil, safety: 1200, now: now) == nil, "no rate means no plan")

    func timeSnapshot(percent: Int, watts: Double, systemWatts: Double?, charging: Bool, plugged: Bool) -> BatterySnapshot {
        var snapshot = BatterySnapshot()
        snapshot.available = true
        snapshot.percent = percent
        snapshot.capacity = 5000
        snapshot.voltage = 12
        snapshot.watts = watts
        snapshot.systemWatts = systemWatts
        snapshot.charging = charging
        snapshot.chargingKnown = true
        snapshot.plugged = plugged
        snapshot.sourceKnown = true
        return snapshot
    }
    let chargeTime = BatteryTimeCalculation.estimate(snapshot: timeSnapshot(percent: 70, watts: 30, systemWatts: 12, charging: true, plugged: true), targetLimit: 80)
    expect(chargeTime == BatteryTimeCalculation.Estimate(kind: .chargingToLimit, minutes: 12),
           "time tile calculates time to the configured limit from real charge power")
    let heldTime = BatteryTimeCalculation.estimate(snapshot: timeSnapshot(percent: 80, watts: 0, systemWatts: 15, charging: false, plugged: true), targetLimit: 80)
    expect(heldTime == BatteryTimeCalculation.Estimate(kind: .runtimeIfUnplugged, minutes: 192),
           "time tile calculates an honestly labelled battery-only runtime while holding on power")
    let batteryTime = BatteryTimeCalculation.estimate(snapshot: timeSnapshot(percent: 60, watts: -10, systemWatts: nil, charging: false, plugged: false), targetLimit: 80)
    expect(batteryTime == BatteryTimeCalculation.Estimate(kind: .runtimeOnBattery, minutes: 216),
           "time tile calculates time remaining while actually on battery")
    expect(BatteryTimeCalculation.estimate(snapshot: timeSnapshot(percent: 80, watts: 0, systemWatts: nil, charging: false, plugged: true), targetLimit: 80) == nil,
           "time tile does not invent an estimate without measured consumption")
    expect(chargeTime.map { BatteryTimeCalculationCopy.liveText($0, targetLimit: 80) } == "Time to 80% limit: 0h\u{00A0}12m",
           "level chart charging copy names the configured target rather than a full charge")
    expect(heldTime.map { BatteryTimeCalculationCopy.liveText($0, targetLimit: 80) } == "Battery runtime if unplugged: 3h\u{00A0}12m",
           "level chart plugged-idle copy labels the runtime as hypothetical")
    expect(batteryTime.map { BatteryTimeCalculationCopy.liveText($0, targetLimit: 80) } == "Time Remaining: 3h\u{00A0}36m",
           "level chart on-battery copy uses the time-remaining direction")
    expect(BatteryTimeCalculationCopy.text(measured: heldTime, targetLimit: 80, freshness: .unavailable) == "Time estimate unavailable — no successful battery reading yet",
           "level chart does not substitute a different estimate while its readout is unavailable")
    expect(BatteryTimeCalculationCopy.text(measured: nil, targetLimit: 80, freshness: .live) == "No measured time estimate",
           "level chart says when measured power is missing instead of borrowing the OS estimate")


    let smoothingPoints = [
        TelemetryPoint(time: now.addingTimeInterval(-600), percent: 62, temperature: 30, batteryWatts: -8, systemWatts: nil, plugged: false),
        TelemetryPoint(time: now.addingTimeInterval(-300), percent: 61, temperature: 30, batteryWatts: -12, systemWatts: nil, plugged: false),
        TelemetryPoint(time: now.addingTimeInterval(-60), percent: 60, temperature: 30, batteryWatts: -10, systemWatts: nil, plugged: false)
    ]
    let smoothedRates = BatteryTimeCalculation.rates(points: smoothingPoints, windowMinutes: 15, now: now)
    expect(smoothedRates.powerSamples == 3 && smoothedRates.consumptionWatts == 10 && smoothedRates.chargeWatts == nil,
           "time estimate smoothing averages each power-bearing sample once inside the window")
    let boundaryRates = BatteryTimeCalculation.rates(points: [
        TelemetryPoint(time: now.addingTimeInterval(-901), percent: 60, temperature: nil, batteryWatts: -100, systemWatts: nil, plugged: false),
        TelemetryPoint(time: now.addingTimeInterval(-900), percent: 60, temperature: nil, batteryWatts: -8, systemWatts: nil, plugged: false),
        TelemetryPoint(time: now, percent: 60, temperature: nil, batteryWatts: -12, systemWatts: nil, plugged: false),
        TelemetryPoint(time: now.addingTimeInterval(1), percent: 60, temperature: nil, batteryWatts: -100, systemWatts: nil, plugged: false)
    ], windowMinutes: 15, now: now)
    expect(boundaryRates.powerSamples == 2 && boundaryRates.consumptionWatts == 10,
           "time estimate window binary search includes both boundaries and excludes future samples")
    let spikySnapshot = timeSnapshot(percent: 60, watts: -20, systemWatts: nil, charging: false, plugged: false)
    let smoothedRuntime = BatteryTimeCalculation.estimate(snapshot: spikySnapshot, targetLimit: 80,
                                                          consumptionWatts: smoothedRates.consumptionWatts, lowConfidence: false)
    expect(smoothedRuntime == BatteryTimeCalculation.Estimate(kind: .runtimeOnBattery, minutes: 216),
           "time estimate smoothing uses the window average rather than the latest power spike")
    expect(BatteryTimeCalculationCopy.menuText(BatteryTimeCalculation.Estimate(kind: .runtimeOnBattery, minutes: 140, lowConfidence: true)) == "~↓2h20"
           && BatteryTimeCalculationCopy.menuText(BatteryTimeCalculation.Estimate(kind: .chargingToLimit, minutes: 24)) == "↑24m",
           "menu estimate compactly preserves direction and the low-confidence marker")

    let rateCacheHistory = TelemetryHistory(file: FileManager.default.temporaryDirectory.appendingPathComponent("rate-cache-\(UUID().uuidString).json"))
    rateCacheHistory.points = smoothingPoints
    rateCacheHistory.estimateRateComputations = 0
    _ = rateCacheHistory.timeEstimateRates(windowMinutes: 15, now: now.addingTimeInterval(1))
    _ = rateCacheHistory.timeEstimateRates(windowMinutes: 15, now: now.addingTimeInterval(4))
    expect(rateCacheHistory.estimateRateComputations == 1, "time-estimate rate cache shares one scan across surfaces in the same refresh bucket")
    _ = rateCacheHistory.timeEstimateRates(windowMinutes: 15, now: now.addingTimeInterval(6))
    expect(rateCacheHistory.estimateRateComputations == 2, "time-estimate rate cache advances with the time bucket")
    rateCacheHistory.points = rateCacheHistory.points + [smoothingPoints[0]]
    _ = rateCacheHistory.timeEstimateRates(windowMinutes: 15, now: now.addingTimeInterval(6))
    expect(rateCacheHistory.estimateRateComputations == 3, "time-estimate rate cache invalidates when telemetry content changes")

    var rows: [DailyStat] = []
    for day in 1...21 { rows.append(DailyStat(day: String(format: "2026-10-%02d", day), health: 90, capacity: 3700 - (day - 1) * 4, cycles: 600, designCapacity: 4000)) }
    let trend = InsightsMath.capacityTrend(rows, now: now)
    expect(trend.reason == nil && abs(trend.mAhPerDay - 4) < 0.01 && trend.dateAt80Percent != nil, "capacity trend projects from 3 weeks of decline")
    if case .collecting = InsightsMath.capacityTrend(Array(rows.dropLast(5)), now: now).reason {} else { expect(false, "capacity trend refuses a short record") }
    var cycleRows: [DailyStat] = []
    for day in 1...14 { cycleRows.append(DailyStat(day: String(format: "2026-10-%02d", day), health: 90, capacity: 3700, cycles: 600 + day, designCapacity: 4000)) }
    let cycles = InsightsMath.cycleTrend(cycleRows, now: now)
    expect(cycles.reason == nil && abs(cycles.cyclesPerDay - 1) < 0.001 && cycles.dateNextHundred != nil, "cycle trend projects the next milestone")

    func healthRow(_ daysAgo: Int, capacity: Int) -> DailyStat {
        DailyStat(day: DailyStatsStore.dayKey(now.addingTimeInterval(-Double(daysAgo) * 86400)), health: 90, capacity: capacity, cycles: 600, designCapacity: 4000, measured: [.capacity, .designCapacity])
    }
    expect(InsightsMath.healthWindowTrend([], windowDays: 30, now: now).confidence == .insufficient, "health window: empty history is insufficient")
    let shortHealth = [healthRow(2, capacity: 3800), healthRow(0, capacity: 3790)]
    let shortTrend = InsightsMath.healthWindowTrend(shortHealth, windowDays: 30, now: now)
    expect(shortTrend.confidence == .insufficient && shortTrend.deltaMilliampHours == nil, "health window: short history stays honest")
    let noisyHealth = (0...39).reversed().map { healthRow($0, capacity: 3800 + ($0 % 2 == 0 ? 12 : -12)) }
    let noisyTrend = InsightsMath.healthWindowTrend(noisyHealth, windowDays: 30, now: now)
    expect(noisyTrend.deltaMilliampHours != nil && abs(noisyTrend.deltaMilliampHours!) < 30 && noisyTrend.confidence != .insufficient, "health window: noise does not become a dramatic trend")
    let stepHealth = (0...59).reversed().map { healthRow($0, capacity: $0 >= 30 ? 4000 : 3600) }
    let stepTrend = InsightsMath.healthWindowTrend(stepHealth, windowDays: 90, now: now)
    expect(stepTrend.deltaMilliampHours != nil && stepTrend.deltaMilliampHours! < -100 && (stepTrend.deltaPercentOfDesign ?? 0) < -2, "health window: a step change is detected")
    let longHealth = (0...364).reversed().map { healthRow($0, capacity: 4000 - Int(Double(364 - $0) * 0.4)) }
    let longTrend = InsightsMath.healthWindowTrend(longHealth, windowDays: 365, now: now)
    expect(longTrend.confidence == .high && longTrend.deltaMilliampHours != nil && longTrend.deltaMilliampHours! < -120 && longTrend.measuredDays == 365, "health window: a full year has high confidence")

    let csv = InsightsMath.telemetryCSV([TelemetryPoint(time: now, percent: 50, temperature: 30.5, batteryWatts: 44.4, systemWatts: 10, health: 90, cycles: 669, plugged: true)])
    expect(csv.hasPrefix("time,percent,") && csv.contains(",1,90,669\n") && csv.contains("50.0,30.5"), "telemetry CSV rows")
    let dailyCSV = InsightsMath.dailyCSV([DailyStat(day: "2026-11-19", health: 90, capacity: 3700, cycles: 669, designCapacity: 4629)])
    expect(dailyCSV.hasPrefix("day,health_percent,") && dailyCSV.contains("2026-11-19,90,3700,669,4629"), "daily CSV rows")

    let temp = FileManager.default.temporaryDirectory.appendingPathComponent("cg-harness-\(UUID().uuidString)")
    try? FileManager.default.createDirectory(at: temp, withIntermediateDirectories: true)
    defer { try? FileManager.default.removeItem(at: temp) }
    let dailyFile = temp.appendingPathComponent("daily-stats.json")
    let store = DailyStatsStore(url: dailyFile)
    var recorded = BatterySnapshot(); recorded.available = true; recorded.design = 4629; recorded.rawMaximumCapacity = 3700; recorded.capacity = 3700; recorded.cycles = 669; recorded.cycleCountAvailable = true
    store.record(recorded, now: now)
    store.record(recorded, now: now)
    expect(store.entries.count == 1 && store.entries.first?.capacity == 3700 && store.entries.first?.health == 80, "daily store keeps one row per day")
    store.record(recorded, now: now.addingTimeInterval(86400))
    expect(store.entries.count == 2 && store.entries.last!.day != store.entries.first!.day, "a new day appends")
    expect(DailyStatsStore(url: dailyFile).entries.count == 2, "daily rows persist")

    let clockFile = temp.appendingPathComponent("clock.json")
    let clock = DailyStatsStore(url: clockFile)
    clock.record(recorded, now: now)
    clock.record(recorded, now: now.addingTimeInterval(86400))
    var dayAgain = recorded; dayAgain.cycles = 700
    clock.record(dayAgain, now: now)
    expect(clock.entries.count == 2 && clock.entries.first!.cycles == 700 && clock.entries.last!.day == DailyStatsStore.dayKey(now.addingTimeInterval(86400)), "an older day updates in place without duplicating")
    clock.record(dayAgain, now: now.addingTimeInterval(-86400))
    expect(clock.entries.count == 3 && clock.entries.first!.day == DailyStatsStore.dayKey(now.addingTimeInterval(-86400)) && clock.entries.last!.day == DailyStatsStore.dayKey(now.addingTimeInterval(86400)), "a backwards clock stays calendar-ordered")

    let retentionFile = temp.appendingPathComponent("retention.json")
    let retentionDate = Calendar.current.startOfDay(for: now).addingTimeInterval(43200)
    let newestRows = (0..<730).reversed().map { days in
        DailyStat(day: DailyStatsStore.dayKey(retentionDate.addingTimeInterval(-Double(days) * 86400)), health: 80, capacity: 3700, cycles: 669, designCapacity: 4629)
    }
    try? JSONEncoder().encode(newestRows).write(to: retentionFile)
    let retention = DailyStatsStore(url: retentionFile)
    retention.record(recorded, now: retentionDate.addingTimeInterval(-731 * 86400))
    expect(retention.entries == newestRows, "a day outside retention cannot evict an in-window row")

    // Battery-only runtime estimate over a temp history (never the user's file).
    let historyFile = temp.appendingPathComponent("telemetry.json")
    let history = TelemetryHistory(file: historyFile)
    expect(history.runtimeEstimate(snapshot: BatterySnapshot(), averagingMinutes: 0).unavailable == .noBatteryReading, "runtime estimate needs a reading")

    // Large histories are bounded to the same compact shape on load, and a truncated tail keeps
    // complete rows rather than discarding the file. These are pure disposable-file checks.
    // Fixed fractional time: the probe must not depend on the host clock's sub-second bits.
    let loadNow = Date(timeIntervalSinceReferenceDate: 760_000_000.25)
    let largeRows = (0..<5000).map { index in
        TelemetryPoint(time: loadNow.addingTimeInterval(Double(index - 4999) * 60), percent: 50, temperature: nil, batteryWatts: -5, systemWatts: nil, health: nil, cycles: nil, plugged: false)
    }
    let largeData = try! JSONEncoder().encode(largeRows)
    let started = ProcessInfo.processInfo.systemUptime
    let bounded = TelemetryHistory.savedPoints(from: largeData, now: loadNow)
    let loadElapsed = ProcessInfo.processInfo.systemUptime - started
    expect(bounded.count <= 2200 && bounded.count > 1300 && loadElapsed < 0.2, "large telemetry history load stays bounded and fast")
    var truncated = String(data: largeData, encoding: .utf8)!
    truncated.removeLast(37)
    let salvaged = TelemetryHistory.savedPoints(from: Data(truncated.utf8), now: loadNow)
    expect(!salvaged.isEmpty && salvaged.count >= bounded.count - 1, "truncated telemetry tail salvages complete rows")
    let corruptMiddle = Data((String(data: largeData, encoding: .utf8)!.replacingOccurrences(of: "\"percent\":50", with: "\"percent\":bad", options: [], range: nil)).utf8)
    expect(TelemetryHistory.savedPoints(from: corruptMiddle, now: loadNow).isEmpty, "corruption inside telemetry rows is not guessed")

    // The daily record is the multi-year health history: a truncated tail or one corrupt row
    // must not discard years of valid rows. Disposable files only.
    let validRows = (1...10).map { DailyStat(day: String(format: "2026-11-%02d", $0), health: 90, capacity: 3700, cycles: 669, designCapacity: 4629) }
    let validData = try! JSONEncoder().encode(validRows)
    var truncatedDaily = String(data: validData, encoding: .utf8)!
    truncatedDaily.removeLast(40)
    // Permanent stress probe, in memory and through disposable files: hundreds of independent
    // repairs must all recover the complete rows. The fixed input removes only the final row, so
    // exactly nine of ten rows survive; never write non-atomically and then read back in the probe.
    var salvageCounts: [Int] = []
    for _ in 0..<300 {
        salvageCounts.append(DailyStatsStore.loadRows(from: Data(truncatedDaily.utf8)).count)
    }
    expect(salvageCounts.allSatisfy { $0 == 9 }, "truncated daily record salvages exactly the complete rows (counts: \(Array(salvageCounts.prefix(12))))")
    var boundaryCounts: [Int] = []
    for _ in 0..<4 {
        for removed in 1...80 {
            var candidate = String(data: validData, encoding: .utf8)!
            candidate.removeLast(removed)
            boundaryCounts.append(DailyStatsStore.loadRows(from: Data(candidate.utf8)).count)
        }
    }
    expect(boundaryCounts.allSatisfy { $0 == 9 || $0 == 10 }, "daily salvage survives every truncation byte in the final row (counts: \(boundaryCounts.prefix(20)))")
    for iteration in 0..<60 {
        let url = temp.appendingPathComponent("daily-trunc-\(iteration).json")
        try! Data(truncatedDaily.utf8).write(to: url, options: .atomic)
        salvageCounts.append(DailyStatsStore(url: url).entries.count)
    }
    expect(salvageCounts.allSatisfy { $0 == 9 }, "disposable-file daily salvage is stable across hundreds of iterations")
    let braceInString = #"[{"day":"2026-11-01}brace","health":90},{"day":"2026-"#
    let repairedBrace = TelemetryHistory.repairedTail(Data(braceInString.utf8)).flatMap { String(data: $0, encoding: .utf8) }
    expect(repairedBrace == #"[{"day":"2026-11-01}brace","health":90}]"#, "tail repair ignores braces inside JSON strings")
    var oneBadRow = String(data: validData, encoding: .utf8)!
    oneBadRow = oneBadRow.replacingOccurrences(of: "\"health\":90", with: "\"health\":\"oops\"", options: [], range: oneBadRow.range(of: "\"health\":90"))
    let partialStore = DailyStatsStore(url: { let u = temp.appendingPathComponent("daily-onebad.json"); try! Data(oneBadRow.utf8).write(to: u); return u }())
    expect(partialStore.entries.count == validRows.count - 1, "one corrupt daily row loses only that row")
    let dupRows = validRows + [DailyStat(day: "2026-11-05", health: 91, capacity: 3701, cycles: 670, designCapacity: 4629)]
    let dupStore = DailyStatsStore(url: { let u = temp.appendingPathComponent("daily-dup.json"); try! JSONEncoder().encode(dupRows).write(to: u); return u }())
    expect(zip(dupStore.entries, dupStore.entries.dropFirst()).allSatisfy { $0.day < $1.day }, "duplicate day keys in the file are merged on load")

    // Export selection at scale: a full day of one-minute samples inside the window all export.
    let exportStart = now.addingTimeInterval(-Double(TelemetryExportRange.day.minutes) * 60)
    let minuteRows = (0...1439).map { TelemetryPoint(time: exportStart.addingTimeInterval(Double($0) * 60 + 30), percent: 50, temperature: nil, batteryWatts: -5, systemWatts: nil, health: nil, cycles: nil, plugged: false) }
    let selection = InsightsMath.telemetryExportSelection(minuteRows, range: .day, now: now)
    expect(selection.points.count == 1440, "day export keeps every in-window sample at scale")
    let edgeRows = [TelemetryPoint(time: exportStart, percent: 50, temperature: nil, batteryWatts: -5, systemWatts: nil, health: nil, cycles: nil, plugged: false)]
    expect(InsightsMath.telemetryExportSelection(edgeRows, range: .day, now: now).points.count == 1, "a sample exactly at the window start is included")
    let csvLarge = InsightsMath.telemetryCSV(selection.points)
    expect(csvLarge.components(separatedBy: "\n").count - 1 == 1441, "large export renders one CSV row per sample plus the header")

    // Day-key offsets are pure calendar math: adjacent keys are one day apart, and a span
    // crossing any DST transition still counts real calendar days.
    expect(DailyStat.dayOffset("2026-03-08", from: "2026-03-07") == 1, "adjacent day keys are one apart")
    expect(DailyStat.dayOffset("2026-03-10", from: "2026-03-07") == 3, "day offsets count calendar days across spring-forward")
    expect(DailyStat.dayOffset("2026-11-02", from: "2026-10-30") == 3, "day offsets count calendar days across fall-back")
}

/// Export and error-path evidence (item 18): the export failure classifier maps Cocoa errors to
/// friendly kinds, every kind produces copy with a recovery step, and unexpected errors keep
/// their detail. One headless check per user-visible failure path.
func exportFailureChecks() {
    // Classification: Cocoa file errors map to their friendly kind.
    let permission = NSError(domain: NSCocoaErrorDomain, code: NSFileWriteNoPermissionError, userInfo: nil)
    expect(ExportFailure.classify(permission) == .permission, "export failure: write-permission error classifies as permission")
    let space = NSError(domain: NSCocoaErrorDomain, code: NSFileWriteOutOfSpaceError, userInfo: nil)
    expect(ExportFailure.classify(space) == .noSpace, "export failure: out-of-space error classifies as noSpace")
    let missing = NSError(domain: NSCocoaErrorDomain, code: NSFileNoSuchFileError, userInfo: nil)
    expect(ExportFailure.classify(missing) == .missingDestination, "export failure: missing file error classifies as missingDestination")
    let readMissing = NSError(domain: NSCocoaErrorDomain, code: NSFileReadNoSuchFileError, userInfo: nil)
    expect(ExportFailure.classify(readMissing) == .missingDestination, "export failure: read-missing error classifies as missingDestination")
    let unknown = NSError(domain: NSCocoaErrorDomain, code: NSFileWriteUnknownError, userInfo: nil)
    if case .other = ExportFailure.classify(unknown) {} else { expect(false, "export failure: unknown Cocoa error falls back to other") }
    let posix = NSError(domain: NSPOSIXErrorDomain, code: 28, userInfo: [NSLocalizedDescriptionKey: "No space left on device"])
    if case .other(let detail) = ExportFailure.classify(posix) {
        expect(detail == "No space left on device", "export failure: non-Cocoa errors keep their detail")
    } else { expect(false, "export failure: POSIX errors classify as other") }

    // Copy: every kind is friendly (no raw codes) and carries a recovery step.
    let recovery = "export again"
    for failure in [ExportFailure.permission, .noSpace, .missingDestination, .other("boom")] {
        let message = TelemetryExportCopy.failureMessage(failure)
        expect(!message.isEmpty, "export failure: message is never empty")
        expect(message.lowercased().contains(recovery) || message.contains("exporte novamente"), "export failure: \(failure) copy includes the recovery step")
        expect(!message.contains("Error Domain"), "export failure: no raw NSError domain leaks into user copy")
        expect(!message.contains("NSCocoaErrorDomain"), "export failure: no Cocoa domain leaks into user copy")
    }
    expect(TelemetryExportCopy.failureMessage(.other("disk full")).contains("(disk full)"), "export failure: unexpected errors keep their detail for support")
    expect(TelemetryExportCopy.failureMessage(.permission).contains("Documents"), "export failure: permission copy names a folder the user owns")
    expect(TelemetryExportCopy.failureMessage(.noSpace).contains("disk is full"), "export failure: no-space copy says what happened")
    expect(TelemetryExportCopy.failureMessage(.missingDestination).contains("ejected"), "export failure: missing-destination copy explains the likely cause")

    // The message composition path used by the Insights card.
    expect(InsightsMath.telemetryExportMessage(.failed(.permission)) == TelemetryExportCopy.failureMessage(.permission), "export failure: telemetry export message routes through the shared copy")
    expect(InsightsMath.telemetryExportMessage(.cancelled).isEmpty, "export failure: a cancelled save panel clears the message")
    expect(InsightsMath.telemetryExportMessage(.saved("x.csv")).contains("x.csv"), "export failure: success names the written file")
}
