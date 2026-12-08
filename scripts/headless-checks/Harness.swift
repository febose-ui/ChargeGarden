import Foundation
import SwiftUI
import AppKit

// Headless verification harness: links the app sources but never creates an
// NSApplication, window, status item or view host, and only writes to temp files.
// Run through scripts/check-headless.sh.

struct SplitMix64: RandomNumberGenerator {
    var state: UInt64
    mutating func next() -> UInt64 {
        state &+= 0x9E37_79B9_7F4A_7C15
        var z = state
        z = (z ^ (z >> 30)) &* 0xBF58_476D_1CE4_E5B9
        z = (z ^ (z >> 27)) &* 0x94D0_49BB_1331_11EB
        return z ^ (z >> 31)
    }
    mutating func int(_ range: Range<Int>) -> Int { range.lowerBound + Int(next() % UInt64(range.count)) }
    mutating func double() -> Double { Double(next() >> 11) / Double(1 << 53) }
}

var failures = 0
var checks = 0
func expect(_ condition: Bool, _ what: @autoclosure () -> String) {
    checks += 1
    if !condition { failures += 1; print("FAIL: " + what()) }
}

@MainActor func samplerFuzz() {
    var rng = SplitMix64(state: 0x5EED)
    let kinds = ["healthGraph", "cyclesGraph", "levelGraph", "powerGraph", "temperatureGraph"]
    let base = Date(timeIntervalSinceReferenceDate: 700_000_000)
    for trial in 0..<1500 {
        let count = rng.int(0..<3000)
        var time = base
        var points: [TelemetryPoint] = []
        points.reserveCapacity(count)
        for _ in 0..<count {
            time = time.addingTimeInterval(Double(rng.int(1..<400)))
            points.append(TelemetryPoint(
                time: time,
                percent: Double(rng.int(0..<101)),
                temperature: rng.int(0..<10) == 0 ? nil : 20 + rng.double() * 20,
                batteryWatts: -20 + rng.double() * 60,
                systemWatts: nil,
                health: rng.int(0..<3) == 0 ? nil : rng.double() * 100,
                cycles: rng.int(0..<3) == 0 ? nil : rng.int(0..<1500),
                plugged: rng.int(0..<2) == 0))
        }
        let window = points[...]
        let gapStarts = TelemetryGraph.gapStartIndices(in: window)
        let inputTimes = Set(window.map(\.time))
        expect(gapStarts.allSatisfy { window.indices.contains($0) }, "gap indices inside window (trial \(trial))")
        expect(zip(gapStarts, gapStarts.dropFirst()).allSatisfy { $0 < $1 }, "gap indices increasing (trial \(trial))")
        for kind in kinds {
            let value: (TelemetryPoint) -> Double? = { point in
                switch kind {
                case "healthGraph": return point.health
                case "cyclesGraph": return point.cycles.map(Double.init)
                case "temperatureGraph": return point.temperature
                case "powerGraph": return point.consumptionWatts
                default: return point.percent
                }
            }
            let out = TelemetryGraph.boundedBreakPoints(window: window, value: value)
            expect(out.count <= TelemetryGraph.chartPointBudget, "\(kind) bounded count \(out.count) (trial \(trial))")
            expect(zip(out, out.dropFirst()).allSatisfy { $0.time < $1.time }, "\(kind) output strictly ordered (trial \(trial))")
            expect(out.allSatisfy { inputTimes.contains($0.time) }, "\(kind) output only real samples (trial \(trial))")
            if let newest = window.last { expect(out.last?.time == newest.time, "\(kind) keeps the newest sample (trial \(trial))") }
            if let newestMeasured = window.last(where: { value($0) != nil }) {
                expect(out.contains { $0.time == newestMeasured.time }, "\(kind) keeps the newest measured sample (trial \(trial))")
            }
            for segment in TelemetryGraph.plotSegments(kind: kind, points: out, value: value) {
                expect(!segment.isEmpty && segment.allSatisfy { $0.value.isFinite }, "\(kind) segments are finite and non-empty (trial \(trial))")
                expect(zip(segment, segment.dropFirst()).allSatisfy { $0.time < $1.time }, "\(kind) segment ordered (trial \(trial))")
            }
            _ = TelemetryGraph.headlineState(kind: kind, points: out, value: value)
            _ = TelemetryGraph.chartNote(kind: kind, window: TelemetryGraphWindow(points: window, gapStarts: gapStarts), value: value)
        }
    }
}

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

    var rows: [DailyStat] = []
    for day in 1...21 { rows.append(DailyStat(day: String(format: "2026-10-%02d", day), health: 90, capacity: 3700 - (day - 1) * 4, cycles: 600, designCapacity: 4000)) }
    let trend = InsightsMath.capacityTrend(rows, now: now)
    expect(trend.reason == nil && abs(trend.mAhPerDay - 4) < 0.01 && trend.dateAt80Percent != nil, "capacity trend projects from 3 weeks of decline")
    expect(InsightsMath.capacityTrend(Array(rows.dropLast(5)), now: now).reason?.hasPrefix("Collecting") == true, "capacity trend refuses a short record")
    var cycleRows: [DailyStat] = []
    for day in 1...14 { cycleRows.append(DailyStat(day: String(format: "2026-10-%02d", day), health: 90, capacity: 3700, cycles: 600 + day, designCapacity: 4000)) }
    let cycles = InsightsMath.cycleTrend(cycleRows, now: now)
    expect(cycles.reason == nil && abs(cycles.cyclesPerDay - 1) < 0.001 && cycles.dateNextHundred != nil, "cycle trend projects the next milestone")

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
}

@MainActor func chartInspectionFuzz() {
    var rng = SplitMix64(state: 0xC0FFEE)
    let base = Date(timeIntervalSinceReferenceDate: 730_000_000)
    for trial in 0..<400 {
        let count = rng.int(0..<300)
        var time = base
        var points: [TelemetryPoint] = []
        for _ in 0..<count {
            time = time.addingTimeInterval(Double(rng.int(1..<400)))
            points.append(TelemetryPoint(time: time, percent: Double(rng.int(0..<101)), temperature: nil, batteryWatts: 0, systemWatts: nil, health: nil, cycles: nil, plugged: nil))
        }
        let window = points[...]
        // Probe a time at, between and outside the samples.
        let probeOffset = rng.int(0..<max(1, count))
        let probe: Date
        if count > 0 {
            let anchor = points[probeOffset]
            probe = anchor.time.addingTimeInterval(Double(rng.int(-200..<200)))
        } else {
            probe = base
        }
        // lowerBound must be the first index whose time is at or after the probe.
        let low = ChartInspection.lowerBound(in: window, at: probe)
        let expectedLow = points.firstIndex { $0.time >= probe } ?? points.count
        expect(low == expectedLow, "lowerBound matches a linear scan (trial \(trial))")
        // sampleIndex is exact: non-nil iff the probe equals a stored time.
        let sample = ChartInspection.sampleIndex(in: window, at: probe)
        expect((sample != nil) == points.contains { $0.time == probe }, "sampleIndex is exact (trial \(trial))")
        if let index = sample { expect(window[index].time == probe, "sampleIndex names the exact sample (trial \(trial))") }
        // Stepping visits every raw sample and stops at the boundaries.
        if let first = points.first?.time, let stepped = ChartInspection.step(in: window, from: first, by: -1) {
            expect(stepped == first, "stepping back at the oldest sample is disabled (trial \(trial))")
        } else {
            expect(ChartInspection.step(in: window, from: points.first?.time, by: -1) == nil, "stepping back at the oldest sample is disabled (trial \(trial))")
        }
        if let last = points.last?.time {
            expect(ChartInspection.step(in: window, from: last, by: 1) == nil, "stepping forward at the newest sample is disabled (trial \(trial))")
            expect(ChartInspection.step(in: window, from: nil, by: 1) == last, "stepping without a selection lands on the newest sample (trial \(trial))")
            if let previous = ChartInspection.step(in: window, from: last, by: -1), points.count > 1 {
                expect(previous == points[points.count - 2].time, "stepping back reaches the previous raw sample (trial \(trial))")
            }
        }
        // target: a probe inside a long raw interval is a gap; otherwise it snaps to a real sample.
        let target = ChartInspection.target(in: window, at: probe)
        switch target {
        case .none: expect(points.isEmpty, "only an empty window has no target (trial \(trial))")
        case .sample(let t):
            expect(points.contains { $0.time == t }, "a sample target is a real sample (trial \(trial))")
            expect(abs(t.timeIntervalSince(probe)) <= TelemetryGraph.samplingGapInterval / 2, "a sample target is near the probe (trial \(trial))")
        case .beyondSamples(let edge, let after):
            expect(edge == (after ? points.last?.time : points.first?.time), "a beyond-samples target names the edge sample (trial \(trial))")
            expect(abs(edge.timeIntervalSince(probe)) > TelemetryGraph.samplingGapInterval / 2 && (after ? probe > edge : probe < edge),
                   "a beyond-samples target is only used with no sample nearby (trial \(trial))")
        case .gap(let start, let end):
            expect(start < probe && probe < end, "a gap target surrounds the probe (trial \(trial))")
            expect(end.timeIntervalSince(start) > TelemetryGraph.samplingGapInterval, "a gap target spans a real recording gap (trial \(trial))")
            let after = ChartInspection.lowerBound(in: window, at: probe)
            expect(after > window.startIndex && after < window.endIndex && window[after - 1].time == start && window[after].time == end, "a gap target names the bounding samples (trial \(trial))")
        }
    }
}

@MainActor func dailyRecordFuzz() {
    var rng = SplitMix64(state: 0xD4117)
    let temp = FileManager.default.temporaryDirectory.appendingPathComponent("cg-harness-daily-\(UUID().uuidString)")
    defer { try? FileManager.default.removeItem(at: temp) }
    let store = DailyStatsStore(url: temp.appendingPathComponent("daily.json"))
    let base = Date(timeIntervalSinceReferenceDate: 750_000_000)
    for _ in 0..<600 {
        var reading = BatterySnapshot()
        reading.available = true
        reading.design = 4600
        reading.rawMaximumCapacity = rng.int(0..<2) == 0 ? 3700 : 0
        reading.capacity = rng.int(0..<2) == 0 ? 3600 : 0
        reading.cycles = rng.int(0..<1200)
        reading.cycleCountAvailable = rng.int(0..<2) == 0
        let clock = base.addingTimeInterval(Double(rng.int(0..<40) - 20) * 86400)
        store.record(reading, now: clock)
        expect(store.entries.count <= 730, "the daily record respects retention")
        expect(zip(store.entries, store.entries.dropFirst()).allSatisfy { $0.day < $1.day }, "the daily record stays sorted and unique")
    }
}

@MainActor func scheduleDateFuzz() {
    var rng = SplitMix64(state: 0x5CED)
    var calendar = Calendar(identifier: .gregorian)
    calendar.timeZone = TimeZone(identifier: "UTC")!
    let base = Date(timeIntervalSinceReferenceDate: 720_000_000)
    func matches(_ candidate: Date, _ task: ScheduledTask) -> Bool {
        let day = calendar.startOfDay(for: candidate)
        let weekday = calendar.component(.weekday, from: candidate)
        let time = calendar.dateComponents([.hour, .minute], from: task.start)
        let candidateTime = calendar.dateComponents([.hour, .minute], from: candidate)
        guard candidateTime.hour == time.hour && candidateTime.minute == time.minute else { return false }
        switch task.repeatRule {
        case .once: return false
        case .daily: return true
        case .weekdays: return (2...6).contains(weekday)
        case .weekly:
            let selected = task.weekdays.isEmpty ? [calendar.component(.weekday, from: task.start)] : Array(task.weekdays)
            return selected.contains(weekday)
        case .fortnightly:
            let days = calendar.dateComponents([.day], from: calendar.startOfDay(for: task.start), to: day).day ?? 0
            return days % 14 == 0
        case .monthly:
            let anchorDay = calendar.component(.day, from: task.start)
            let daysInMonth = calendar.range(of: .day, in: .month, for: candidate)?.count ?? 28
            return calendar.component(.day, from: candidate) == min(anchorDay, daysInMonth)
        case .yearly:
            let anchorDay = calendar.component(.day, from: task.start)
            let anchorMonth = calendar.component(.month, from: task.start)
            let daysInMonth = calendar.range(of: .day, in: .month, for: candidate)?.count ?? 28
            return calendar.component(.month, from: candidate) == anchorMonth && calendar.component(.day, from: candidate) == min(anchorDay, daysInMonth)
        }
    }
    func referenceNext(_ task: ScheduledTask, after date: Date) -> Date? {
        guard task.repeatRule != .once else { return nil }
        var day = calendar.startOfDay(for: date)
        for _ in 0..<(366 * 6) {
            let time = calendar.dateComponents([.hour, .minute], from: task.start)
            var components = calendar.dateComponents([.year, .month, .day], from: day)
            components.hour = time.hour; components.minute = time.minute; components.second = 0
            if let candidate = calendar.date(from: components), candidate > date, candidate >= task.start, matches(candidate, task) { return candidate }
            day = calendar.date(byAdding: .day, value: 1, to: day)!
        }
        return nil
    }
    let rules = RepeatRule.allCases
    for trial in 0..<1200 {
        var task = ScheduledTask()
        task.start = base.addingTimeInterval(Double(rng.int(0..<(3 * 365 * 86400))))
        task.repeatRule = rules[rng.int(0..<rules.count)]
        if rng.int(0..<2) == 0 { task.weekdays = Set((1...7).filter { _ in rng.int(0..<2) == 0 }) }
        let after = task.start.addingTimeInterval(Double(rng.int(0..<(2 * 365 * 86400))))
        let got = task.next(after: after, calendar: calendar)
        let want = referenceNext(task, after: after)
        func minuteKey(_ date: Date?) -> String? {
            date.map { value in
                let c = calendar.dateComponents([.year, .month, .day, .hour, .minute], from: value)
                return "\(c.year!)-\(c.month!)-\(c.day!) \(c.hour!):\(c.minute!)"
            }
        }
        expect(minuteKey(got) == minuteKey(want), "next(after:) matches a brute-force day scan: \(task.repeatRule.rawValue) start=\(task.start) after=\(after) got=\(String(describing: got)) want=\(String(describing: want)) (trial \(trial))")
        if let got { expect(got > after, "next(after:) is strictly after the date (trial \(trial))") }
        let first = task.firstRun(now: after, calendar: calendar)
        expect(first >= after || task.repeatRule == .once, "firstRun is never in the past (trial \(trial))")
        if task.start > after { expect(first == task.start, "firstRun keeps a future start (trial \(trial))") }
    }
}

func automationURLRoundTrip() {
    for action in CareAction.allCases {
        let target = action.needsTarget ? 37 : 80
        let request = AutomationRequest(action: action, target: target)
        guard let decoded = try? AutomationRequest(url: request.url) else {
            expect(false, "URL round-trip decodes \(action.rawValue)")
            continue
        }
        expect(decoded.action == action && decoded.target == target, "URL round-trip preserves \(action.rawValue)")
    }
    expect((try? AutomationRequest(url: URL(string: "chargegarden://action?name=nope")!)) == nil, "an unknown action is rejected")
    expect((try? AutomationRequest(url: URL(string: "chargegarden://action?name=setLimit&target=101")!)) == nil, "a target outside 20...100 is rejected")
    expect((try? AutomationRequest(url: URL(string: "chargegarden://action?name=setLimit")!)) == nil, "a target action without a target is rejected")
    expect((try? AutomationRequest(url: URL(string: "other://action?name=setLimit&target=80")!)) == nil, "another scheme is rejected")
}

func widgetOrderProperties() {
    var rng = SplitMix64(state: 0x0DDE5)
    let catalog = ["a", "b", "c", "d", "e", "f"]
    for _ in 0..<1000 {
        var order = catalog.shuffled(using: &rng)
        order += order.prefix(rng.int(0..<3)) // duplicates are possible in saved settings
        let allowed = Set(catalog.filter { _ in rng.int(0..<3) != 0 })
        let visible = WidgetOrder.visible(order, allowed: allowed)
        expect(Set(visible).count == visible.count, "visible widgets are unique")
        expect(visible.allSatisfy { allowed.contains($0) }, "visible widgets are allowed")
        expect(zip(visible, visible.dropFirst()).allSatisfy { (order.firstIndex(of: $0) ?? -1) < (order.firstIndex(of: $1) ?? -1) }, "visible keeps the saved order")
        guard let source = visible.first, let target = visible.last else { continue }
        for placement in [WidgetOrder.Placement.before, .atDestinationIndex] {
            guard let moved = WidgetOrder.moving(source, relativeTo: target, in: visible, placement: placement) else { continue }
            expect(Set(moved) == Set(visible) && moved.count == visible.count, "moving keeps every widget exactly once")
            if let sourceIndex = moved.firstIndex(of: source), let targetIndex = moved.firstIndex(of: target) {
                switch placement {
                case .before: expect(sourceIndex == targetIndex - 1, "drop before lands directly before the target")
                case .atDestinationIndex: expect(abs(sourceIndex - targetIndex) == 1, "drop on a card lands beside it")
                }
            }
        }
        expect(WidgetOrder.moving(source, relativeTo: source, in: visible, placement: .before) == nil, "moving onto itself changes nothing")
    }
}

func readoutStateMachine() {
    var rng = SplitMix64(state: 0x5EAD)
    let base = Date(timeIntervalSinceReferenceDate: 740_000_000)
    for _ in 0..<500 {
        var readout = BatteryReadout()
        var lastShownKey: (Int, Date)?
        for _ in 0..<40 {
            let generation = max(0, readout.generation - rng.int(0..<3))
            let time = base.addingTimeInterval(Double(rng.int(0..<600)))
            switch rng.int(0..<3) {
            case 0:
                readout.note(rng.int(0..<2) == 0 ? .wake : .powerSource, at: time)
            default:
                var reading = BatterySnapshot()
                reading.available = rng.int(0..<3) != 0
                reading.percent = rng.int(0..<101)
                let before = readout.snapshot
                readout.record(reading, at: time, generation: generation)
                if readout.snapshot != before {
                    if let lastShownKey {
                        expect((generation, time) >= lastShownKey, "the shown sample never regresses (generation, then time)")
                    }
                    lastShownKey = (generation, time)
                    expect(reading.available, "only an available reading is ever shown")
                }
                if !reading.available {
                    expect(readout.snapshot == before, "an unavailable read never erases the shown sample")
                }
            }
            expect(readout.lastSuccessfulGeneration <= readout.generation, "a success never runs ahead of the transition generation")
            if readout.eventAwaitingRefresh != nil { expect(readout.lastSuccessfulGeneration < readout.generation, "an event is pending only until a post-event read succeeds") }
            let interval: TimeInterval = 10
            expect(readout.needsRetry(now: time, expectedInterval: interval) == (readout.lastAttemptFailed || readout.status(now: time, expectedInterval: interval) != .current), "retry matches the documented condition")
            var previousRank = -1
            for step in 0..<8 {
                let probe = time.addingTimeInterval(Double(step) * 30)
                let status = readout.status(now: probe, expectedInterval: interval)
                let rank = status == .current ? 0 : status == .delayed ? 1 : 2
                expect(rank >= previousRank, "freshness never improves as time advances")
                previousRank = rank
            }
        }
    }
}

func settingsMigration() throws {
    let temp = FileManager.default.temporaryDirectory.appendingPathComponent("cg-harness-state-\(UUID().uuidString)")
    defer { try? FileManager.default.removeItem(at: temp) }
    try FileManager.default.createDirectory(at: temp, withIntermediateDirectories: true)
    let url = temp.appendingPathComponent("state.json")
    let legacy: [String: Any] = ["preferences": ["menuPercentage": true, "menuHardware": true, "showFlow": false,
                                                "iconStyle": "ios", "rightClickAction": "pause", "popoverPreset": "dashboard", "theme": "dark"],
                                 "schedules": [], "history": []]
    try JSONSerialization.data(withJSONObject: legacy).write(to: url)
    let store = StateStore(url: url)
    let migrated = try store.load()
    expect(migrated.preferences.iconStyle == "battery", "the old iOS icon style migrates to Battery")
    expect(migrated.preferences.rightClickAction == "toggleCharging", "the old right-click pause action migrates")
    expect(migrated.preferences.menuItems == ["percentage", "hardware"], "the old menu toggles migrate to the item list")
    expect(migrated.preferences.hiddenWidgets.contains("flow"), "a hidden old widget stays hidden")
    expect(migrated.preferences.onboardingCompleted, "an old settings file skips onboarding")
    try store.save(migrated)
    let firstSave = try Data(contentsOf: url)
    try store.save(try store.load())
    let secondSave = try Data(contentsOf: url)
    expect(secondSave == firstSave, "loading and saving again changes nothing (migration is idempotent)")
}

@MainActor func parserRobustness() {
    var rng = SplitMix64(state: 0xBADF00D)
    let batteryKeys = ["CurrentCapacity", "IsCharging", "ExternalConnected", "AppleRawExternalConnected", "FullyCharged", "NominalChargeCapacity", "DesignCapacity", "CycleCount", "AppleRawMaxCapacity", "AppleRawCurrentCapacity", "BatteryHealth", "Temperature", "Voltage", "Amperage", "PowerTelemetryData", "AdapterDetails"]
    func anyValue() -> Any {
        switch rng.int(0..<7) {
        case 0: return rng.int(-1000..<1000)
        case 1: return rng.double() * 100_000 - 50_000
        case 2: return rng.int(0..<2) == 0
        case 3: return "unexpected text"
        case 4: return NSNull()
        case 5: return [Double.nan, Double.infinity, -Double.infinity][rng.int(0..<3)]
        default: return ["Watts": rng.int(-100..<500), "Name": "Adapter", "FwVersion": rng.int(0..<2) == 0 ? "1.2.3" : 7]
        }
    }
    for trial in 0..<800 {
        var values: [String: Any] = [:]
        for key in batteryKeys where rng.int(0..<3) != 0 { values[key] = anyValue() }
        let snapshot = BatterySnapshot.parse(values)
        expect((0...100).contains(snapshot.percent), "parsed percent stays in 0...100 (trial \(trial))")
        expect(snapshot.watts.isFinite, "parsed watts stay finite (trial \(trial))")
        expect(snapshot.voltage.isFinite && snapshot.adapterVoltage.isFinite && snapshot.adapterCurrent.isFinite && snapshot.adapterMaxWatts.isFinite,
               "parsed voltage and adapter values stay finite (trial \(trial))")
        expect((snapshot.adapterWatts ?? 0).isFinite && (snapshot.systemWatts ?? 0).isFinite && (snapshot.adapterLossWatts ?? 0).isFinite,
               "parsed power telemetry stays finite (trial \(trial))")
        expect(snapshot.temperature == nil || (-20...100).contains(snapshot.temperature!), "parsed temperature is plausible or absent (trial \(trial))")
        expect(snapshot.health >= 0 && snapshot.health <= 100, "parsed health stays in 0...100 (trial \(trial))")
        if let hardware = snapshot.hardwarePercent { expect((0...100).contains(hardware), "hardware percent stays in 0...100 (trial \(trial))") }
    }

    // Telemetry rows: encode/decode round-trip and legacy policy.
    for _ in 0..<300 {
        let point = TelemetryPoint(time: Date(timeIntervalSinceReferenceDate: rng.double() * 800_000_000), percent: rng.double() * 100, temperature: rng.int(0..<2) == 0 ? nil : rng.double() * 50,
                                   batteryWatts: rng.double() * 100 - 50, systemWatts: rng.int(0..<2) == 0 ? nil : rng.double() * 50,
                                   health: rng.int(0..<2) == 0 ? nil : rng.double() * 100, cycles: rng.int(0..<2) == 0 ? nil : rng.int(0..<2000),
                                   plugged: rng.int(0..<2) == 0)
        guard let data = try? JSONEncoder().encode(point), let decoded = try? JSONDecoder().decode(TelemetryPoint.self, from: data) else {
            expect(false, "a telemetry row round-trips"); continue
        }
        expect(decoded.time == point.time && decoded.percent == point.percent && decoded.temperature == point.temperature
               && decoded.batteryWatts == point.batteryWatts && decoded.systemWatts == point.systemWatts
               && decoded.health == point.health && decoded.cycles == point.cycles && decoded.plugged == point.plugged,
               "a telemetry row round-trips every field")
    }
    let legacyHealth = #"{"time":760000000,"percent":50,"batteryWatts":1,"health":0,"cycles":0}"#
    if let decoded = try? JSONDecoder().decode(TelemetryPoint.self, from: Data(legacyHealth.utf8)) {
        expect(decoded.health == nil && decoded.cycles == 0, "legacy zero health is absence while a zero cycle count stays measured")
    } else { expect(false, "a legacy telemetry row decodes") }

    // Daily rows: garbage JSON must throw or decode, never crash; a decoded row re-encodes.
    let dailyFragments: [[String: Any]] = [
        ["day": "2026-12-07"], ["day": "2026-12-07", "health": "bad"], ["day": 42],
        ["day": "2026-12-07", "capacity": -5, "cycles": -2, "measured": ["health", "nope"]],
        ["health": 90], ["day": "2026-12-07", "measured": 7]
    ]
    for fragment in dailyFragments {
        if let data = try? JSONSerialization.data(withJSONObject: fragment) {
            if let row = try? JSONDecoder().decode(DailyStat.self, from: data) {
                expect((try? JSONEncoder().encode(row)) != nil, "a decoded daily row re-encodes")
                expect(row.measured.count <= DailyStat.Measurement.allCases.count, "measured fields are a known subset")
            }
        }
    }

    // Unix socket HTTP parsing: arbitrary bytes either throw or produce a real status.
    for _ in 0..<500 {
        let length = rng.int(0..<200)
        var bytes: [UInt8] = []
        for _ in 0..<length { bytes.append(UInt8(rng.int(0..<256))) }
        let data = Data(bytes)
        if let response = try? UnixSocketHTTP.parse(data) {
            expect((100..<600).contains(response.status), "a parsed helper response has a real status code")
        }
    }
    // Chunked bodies decode correctly (built by hand, valid).
    let chunked = Data("HTTP/1.1 200 OK\r\nTransfer-Encoding: chunked\r\n\r\n5\r\nhello\r\n6\r\n world\r\n0\r\n\r\n".utf8)
    expect((try? UnixSocketHTTP.parse(chunked))?.body == Data("hello world".utf8), "a chunked helper response decodes")

    // macOS charging policy: arbitrary plist bytes never crash the parser.
    for _ in 0..<300 {
        let length = rng.int(0..<200)
        var bytes: [UInt8] = []
        for _ in 0..<length { bytes.append(UInt8(rng.int(0..<256))) }
        _ = MacOSChargePolicy.parse(Data(bytes), bootSession: nil)
    }

    // Tolerant helper JSON: missing and wrongly typed fields keep their defaults.
    let gardenGarbage: [[String: Any]] = [["version": "three"], ["version": 4, "topUp": "yes"], [:], ["heatEnabled": NSNull(), "maxTemperature": "hot"]]
    for fragment in gardenGarbage {
        if let data = try? JSONSerialization.data(withJSONObject: fragment), let status = try? JSONDecoder().decode(GardenStatus.self, from: data) {
            expect(status.version >= 0 && status.maxTemperature.isFinite || status.maxTemperature == 35, "a tolerant helper decode keeps a usable version and temperature")
        } else { expect(false, "a tolerant helper decode accepts a partial object") }
    }

    // Menu bar layout: split preserves every item exactly once, percentage stays with the icon.
    for _ in 0..<300 {
        let count = rng.int(0..<8)
        let items = (0..<count).map { _ in ["percentage", "power", "temperature", "cycles", "health", "remaining"][rng.int(0..<6)] }
        let separate = rng.int(0..<2) == 0
        let layout = MenuBarLayout.split(items, separate: separate)
        if separate {
            expect(layout.main.filter { $0 != "percentage" }.isEmpty, "only the percentage stays beside the main icon")
            expect(layout.main + layout.own == items.filter { $0 == "percentage" } + items.filter { $0 != "percentage" }, "split keeps every item exactly once")
        } else {
            expect(layout.main == items && layout.own.isEmpty, "one shared item keeps the whole list in order")
        }
    }

    // Sailing band: a real range below 100, or nothing.
    for _ in 0..<300 {
        let upper = rng.double() * 120
        let delta = rng.int(-2..<40)
        if let band = SailingBand.range(upper: upper, delta: delta) {
            expect(delta > 0 && upper < 100 && band.lowerBound == max(20, upper - Double(delta)) && band.lowerBound < band.upperBound, "a sailing band is a real range")
        } else {
            expect(delta <= 0 || upper >= 100 || max(20, upper - Double(delta)) >= upper, "no sailing band without a real range")
        }
    }

    // Status copy stays consistent with the state it describes.
    for _ in 0..<800 {
        var inputs = ChargePolicy.Inputs(percent: rng.int(0..<101), charging: rng.int(0..<2) == 0,
                                         physicalAdapter: rng.int(0..<2) == 0, externalPower: rng.int(0..<2) == 0,
                                         batteryWatts: rng.double() * 100 - 50, limit: rng.int(20..<101), sailingDelta: rng.int(0..<10))
        inputs.topUp = rng.int(0..<2) == 0; inputs.heatHeld = rng.int(0..<2) == 0; inputs.paused = rng.int(0..<2) == 0
        inputs.discharging = rng.int(0..<2) == 0; inputs.calibrating = rng.int(0..<2) == 0; inputs.helperAvailable = rng.int(0..<2) == 0
        inputs.available = rng.int(0..<2) == 0; inputs.sourceKnown = rng.int(0..<2) == 0; inputs.chargingKnown = rng.int(0..<2) == 0
        let text = ChargePolicy.explanation(inputs)
        if text.contains("At your \(inputs.limit)% limit") { expect(inputs.percent == inputs.limit, "the 'at your limit' sentence needs a measured level at the limit") }
        if text.contains("Above your \(inputs.limit)% limit") { expect(inputs.percent > inputs.limit, "the 'above your limit' sentence needs a level above it") }
        if text.contains("Charging to your \(inputs.limit)% limit.") { expect(inputs.chargingKnown && inputs.charging && inputs.limit < 100, "the charging sentence needs explicit charging below 100") }
        if text.contains("Sailing:") { expect(ChargePolicy.sailingActive(inputs), "the sailing sentence needs an active sailing band") }
        expect(!text.isEmpty, "every state has a sentence")
    }
}

// Invariants the app's arithmetic relies on but no check pinned yet: exposure splits every
// recorded hour, sessions never overlap, a widget move is a permutation that lands where it was
// dropped, availability-flagged telemetry rows reach a stable encoding, and a hostile IOKit
// dictionary can only produce plausible values.
@MainActor func invariantFuzz() {
    var rng = SplitMix64(state: 0x1A7E)
    let base = Date(timeIntervalSinceReferenceDate: 740_000_000)

    // Widget reordering.
    for trial in 0..<600 {
        let count = rng.int(0..<6)
        guard count >= 2 else { continue }
        let order = Array(["a", "b", "c", "d", "e"].prefix(count))
        let source = order[rng.int(0..<count)]
        let target = order[rng.int(0..<count)]
        let placement: WidgetOrder.Placement = rng.int(0..<2) == 0 ? .before : .atDestinationIndex
        let from = order.firstIndex(of: source)!, to = order.firstIndex(of: target)!
        if let moved = WidgetOrder.moving(source, relativeTo: target, in: order, placement: placement) {
            expect(moved.sorted() == order.sorted(), "a widget move keeps every widget exactly once (trial \(trial))")
            expect(moved != order, "a widget move that returns a value changes the order (trial \(trial))")
            let movedSource = moved.firstIndex(of: source)!, movedTarget = moved.firstIndex(of: target)!
            if placement == .before || from > to {
                expect(movedSource + 1 == movedTarget, "a widget move lands where it was dropped (trial \(trial))")
            } else {
                expect(movedSource == movedTarget + 1, "a widget move lands where it was dropped (trial \(trial))")
            }
        }
    }

    // Charging exposure and sessions over a random day with recording gaps and unknown plug states.
    for trial in 0..<300 {
        let count = rng.int(2..<50)
        var time = base
        var points: [TelemetryPoint] = []
        for _ in 0..<count {
            time = time.addingTimeInterval(Double(rng.int(1..<1200)))
            points.append(TelemetryPoint(time: time, percent: rng.double() * 100, temperature: nil,
                                        batteryWatts: rng.double() * 100 - 50, systemWatts: nil, health: nil, cycles: nil,
                                        plugged: rng.int(0..<3) == 0 ? nil : rng.int(0..<2) == 0))
        }
        let now = base.addingTimeInterval(Double(rng.int(1..<count * 1200)))
        if let exposure = InsightsMath.exposure(points, limit: 80, now: now) {
            expect(abs(exposure.hoursPlugged + exposure.hoursOnBattery - exposure.recordedHours) < 1e-9,
                   "every recorded exposure hour is plugged or on battery (trial \(trial))")
            expect(exposure.averageLevel >= 0 && exposure.averageLevel <= 100,
                   "an average level stays a percentage (trial \(trial))")
            expect(exposure.hoursAtOrAboveLimit <= now.timeIntervalSince(points[0].time) / 3600 + 1e-9,
                   "time at the limit cannot exceed elapsed time (trial \(trial))")
        }
        let sessions = InsightsMath.sessions(points, now: now)
        expect(zip(sessions, sessions.dropFirst()).allSatisfy { $0.start >= $1.start },
               "sessions are newest first (trial \(trial))")
        for session in sessions {
            if let end = session.end { expect(end >= session.start, "a closed session ends at or after it starts (trial \(trial))") }
        }
        let chronological = Array(sessions.reversed())
        for (older, newer) in zip(chronological, chronological.dropFirst()) {
            if let end = older.end { expect(end <= newer.start, "sessions do not overlap (trial \(trial))") }
        }
    }

    // Availability-flagged telemetry rows: the encoder and the legacy decoder reach a fixed point.
    for trial in 0..<400 {
        let flag: Bool? = [nil, true, false][rng.int(0..<3)]
        let point = TelemetryPoint(time: base.addingTimeInterval(rng.double() * 1e8), percent: rng.double() * 100,
                                   temperature: nil, batteryWatts: 0, systemWatts: nil,
                                   health: rng.int(0..<2) == 0 ? nil : rng.double() * 100,
                                   cycles: rng.int(0..<2) == 0 ? nil : rng.int(0..<2000),
                                   healthAvailable: flag, cyclesAvailable: flag, plugged: nil)
        guard let data = try? JSONEncoder().encode(point), let once = try? JSONDecoder().decode(TelemetryPoint.self, from: data),
              let again = try? JSONEncoder().encode(once), let twice = try? JSONDecoder().decode(TelemetryPoint.self, from: again) else {
            expect(false, "an availability-flagged row round-trips (trial \(trial))"); continue
        }
        expect(once.time == twice.time && once.health == twice.health && once.cycles == twice.cycles
               && once.healthAvailable == twice.healthAvailable && once.cyclesAvailable == twice.cyclesAvailable,
               "the availability flags reach a fixed point after one round-trip (trial \(trial))")
        expect(!(once.health != nil && once.healthAvailable == false),
               "a decoded health value is never flagged unavailable (trial \(trial))")
        expect(!(once.cycles != nil && once.cyclesAvailable == false),
               "a decoded cycle count is never flagged unavailable (trial \(trial))")
    }

    // Hostile IOKit dictionaries: arbitrary types, NaN, infinities and sentinels never escape as
    // implausible values (parse itself must not trap).
    let numbers = [NSNumber(value: 0), NSNumber(value: -1), NSNumber(value: 1e9), NSNumber(value: Double.nan),
                   NSNumber(value: Double.infinity), NSNumber(value: -Double.infinity), NSNumber(value: 65535),
                   NSNumber(value: 3.7), NSNumber(value: -273.15)]
    let keys = ["CurrentCapacity", "IsCharging", "ExternalConnected", "AppleRawExternalConnected", "FullyCharged",
                "CycleCount", "DesignCapacity", "NominalChargeCapacity", "AppleRawMaxCapacity", "AppleRawCurrentCapacity",
                "Temperature", "Voltage", "Amperage", "AvgTimeToEmpty", "AvgTimeToFull", "BatteryHealth"]
    for trial in 0..<500 {
        var values: [String: Any] = [:]
        for key in keys where rng.int(0..<3) == 0 {
            switch rng.int(0..<4) {
            case 0: values[key] = numbers[rng.int(0..<numbers.count)]
            case 1: values[key] = rng.int(0..<2) == 0
            case 2: values[key] = ["yes", "no", "", "Unknown"][rng.int(0..<4)]
            default: values[key] = NSNull()
            }
        }
        if rng.int(0..<3) == 0 {
            values["PowerTelemetryData"] = ["SystemPowerIn": numbers[rng.int(0..<numbers.count)],
                                            "SystemLoad": numbers[rng.int(0..<numbers.count)],
                                            "AdapterEfficiencyLoss": numbers[rng.int(0..<numbers.count)]]
        }
        if rng.int(0..<3) == 0 {
            values["AdapterDetails"] = ["Name": "Adapter",
                                        "AdapterVoltage": numbers[rng.int(0..<numbers.count)],
                                        "Current": numbers[rng.int(0..<numbers.count)],
                                        "Watts": numbers[rng.int(0..<numbers.count)]]
        }
        let snapshot = BatterySnapshot.parse(values)
        expect(snapshot.available, "a parsed property dictionary is available (trial \(trial))")
        expect((0...100).contains(snapshot.percent), "a parsed percentage is clamped (trial \(trial))")
        expect((0...100).contains(snapshot.health), "parsed health is a percentage (trial \(trial))")
        expect((0...100).contains(snapshot.maximumHealth), "parsed maximum health is a percentage (trial \(trial))")
        expect(snapshot.temperature.map { (-20...100).contains($0) } ?? true,
               "a parsed temperature is plausible or absent (trial \(trial))")
        expect(snapshot.watts.isFinite && snapshot.voltage.isFinite,
               "parsed watts and voltage are finite (trial \(trial))")
        expect(snapshot.adapterVoltage.isFinite && snapshot.adapterCurrent.isFinite && snapshot.adapterMaxWatts.isFinite,
               "parsed adapter values are finite (trial \(trial))")
        expect(snapshot.systemTimeEstimate.map { $0.minutes > 0 && $0.minutes < 65535 } ?? true,
               "a parsed time estimate is a real duration (trial \(trial))")
    }
}

/// Fake helper for regressions: refuses every request and records it, so a test can prove it
/// never reached the charging helper (no charge, calibration or SMC action on this Mac).
final class RefusingHelper: ChargingBackend {
    private(set) var calls: [String] = []
    struct Refused: Error {}
    func request(_ endpoint: String, payload: [String: Any]?) async throws -> Data { calls.append(endpoint); throw Refused() }
    func cli(_ arguments: [String]) async throws -> String { calls.append(arguments.joined(separator: " ")); throw Refused() }
}

/// Lost-write regressions for 9a5eafc ("Retry unsaved daily battery history after disk errors").
/// ParityChecks' "An unchanged daily row is retried after the disk becomes writable" covers the
/// 60 s retry; these cover the two other ways the fix keeps a failed write alive. Fixture: the
/// history's parent path is a regular file, so the first write fails; the file is then removed.
/// Invariant: once the disk is writable again, the pending row reaches disk without waiting for
/// a row change or for the wall clock to pass a save attempt stamped in the future.
@MainActor func dailyHistoryLostWriteRegression() {
    let temp = FileManager.default.temporaryDirectory.appendingPathComponent("cg-harness-lostwrite-\(UUID().uuidString)")
    try? FileManager.default.createDirectory(at: temp, withIntermediateDirectories: true)
    defer { try? FileManager.default.removeItem(at: temp) }
    var reading = BatterySnapshot(); reading.available = true; reading.design = 4629; reading.rawMaximumCapacity = 3700; reading.capacity = 3700; reading.cycles = 669; reading.cycleCountAvailable = true
    // Fake clock: 01:00 on a fixed local day, far from any midnight or DST edge.
    let t0 = Calendar.current.startOfDay(for: Date(timeIntervalSinceReferenceDate: 786_000_000)).addingTimeInterval(3600)

    func failingStore(_ name: String) -> (DailyStatsStore, URL, URL) {
        let obstruction = temp.appendingPathComponent(name)
        FileManager.default.createFile(atPath: obstruction.path, contents: Data())
        let file = obstruction.appendingPathComponent("daily-stats.json")
        let store = DailyStatsStore(url: file)
        store.record(reading, now: t0)
        expect(store.entries.count == 1 && DailyStatsStore(url: file).entries.isEmpty,
               "\(name): the fixture's first write fails and leaves the row only in memory")
        try? FileManager.default.removeItem(at: obstruction)
        return (store, file, obstruction)
    }

    // 1. Quit inside the 60 s retry window: the app's quit path must flush the pending row.
    let (quitStore, quitFile, _) = failingStore("quit")
    quitStore.record(reading, now: t0.addingTimeInterval(10)) // unchanged row, throttled
    let helper = RefusingHelper()
    let model = BatteryModel(backend: helper, store: StateStore(url: temp.appendingPathComponent("state.json")),
                             startPolling: false, now: { t0.addingTimeInterval(10) }, dailyStats: quitStore)
    model.finishUI()
    expect(DailyStatsStore(url: quitFile).entries == quitStore.entries && quitStore.entries.count == 1,
           "quitting within the retry window writes the pending daily row")

    // 2. The clock moves back an hour after the failed write: the retry must not wait an hour.
    let (clockStore, clockFile, _) = failingStore("clock-back")
    clockStore.record(reading, now: t0.addingTimeInterval(-3600))
    expect(DailyStatsStore(url: clockFile).entries == clockStore.entries && clockStore.entries.count == 1,
           "a pending daily row is retried at once after the clock moves backwards")

    expect(helper.calls.isEmpty, "the daily-history regressions never reach the helper (calls: \(helper.calls))")
}

/// Synthetic charging history for chart inspection: two sessions separated by a 22-minute gap,
/// a real 0 % reading, two samples at exactly the same time, two samples 0.4 s apart, and one
/// sample that did not report temperature. `start` is the beginning of a 60-minute window.
func inspectionFixture(start: Date) -> [TelemetryPoint] {
    func p(_ seconds: Double, _ percent: Double, temperature: Double? = 30) -> TelemetryPoint {
        TelemetryPoint(time: start.addingTimeInterval(seconds), percent: percent, temperature: temperature,
                       batteryWatts: 20, systemWatts: 8, health: 90, cycles: 669, plugged: true)
    }
    var points = [p(120, 0), p(180, 2), p(240, 4), p(300, 6),
                  p(360, 8), p(360, 9),          // duplicate timestamp
                  p(420, 10), p(420.4, 11),      // 0.4 s apart: same displayed second
                  p(480, 12)]                    // end of session A
    for minute in 30...40 {                      // session B after a 22-minute gap
        points.append(p(Double(minute) * 60, 13 + Double(minute - 30) * 2, temperature: minute == 33 ? nil : 30))
    }
    return points
}

/// Chart inspection over `inspectionFixture`: which point is selected, what was measured, and
/// when there is no nearby reading. Pure logic and copy only; nothing is hosted or drawn.
@MainActor func chartInspectionHistoryRegression() {
    let temp = FileManager.default.temporaryDirectory.appendingPathComponent("cg-harness-inspect-\(UUID().uuidString)")
    try? FileManager.default.createDirectory(at: temp, withIntermediateDirectories: true)
    defer { try? FileManager.default.removeItem(at: temp) }
    let end = Date(timeIntervalSinceReferenceDate: 786_000_000)
    let start = end.addingTimeInterval(-3600)
    let points = inspectionFixture(start: start)
    let helper = RefusingHelper()
    let model = BatteryModel(backend: helper, store: StateStore(url: temp.appendingPathComponent("state.json")),
                             startPolling: false, now: { end }, dailyStats: DailyStatsStore(url: temp.appendingPathComponent("daily.json")))
    model.state.preferences.graphMinutes = 60
    model.state.preferences.temperatureFahrenheit = false
    let history = TelemetryHistory(file: temp.appendingPathComponent("telemetry.json"))
    history.points = points
    let level = TelemetryGraph(model: model, history: history, kind: "levelGraph", endTime: end)
    let temperature = TelemetryGraph(model: model, history: history, kind: "temperatureGraph", endTime: end)
    let window = level.selectedWindow.points
    expect(window.count == points.count, "the inspection fixture's whole history is in the window")
    let levelValue: (TelemetryPoint) -> Double? = { $0.percent }

    // Keyboard stepping visits every raw sample exactly once, duplicates included, and stops.
    var selection: ChartInspectionSelection? = nil
    var visited: [Int] = []
    for _ in 0..<(points.count + 3) {
        let result = ChartInspection.handle(.previous, selection: selection, metric: "levelGraph", window: window)
        expect(result.handled, "Left Arrow is consumed by the focused chart, even at the oldest sample")
        if let s = result.selection, s != selection, let index = ChartInspection.sampleIndex(in: window, at: s.time, occurrence: s.occurrence) { visited.append(index) }
        selection = result.selection
    }
    expect(visited == Array(window.indices.reversed()), "stepping back visits every sample once, including both duplicates (visited \(visited))")
    var forward: [Int] = []
    for _ in 0..<(points.count + 3) {
        let result = ChartInspection.handle(.next, selection: selection, metric: "levelGraph", window: window)
        if let s = result.selection, s != selection, let index = ChartInspection.sampleIndex(in: window, at: s.time, occurrence: s.occurrence) { forward.append(index) }
        selection = result.selection
    }
    expect(forward == Array(window.indices.dropFirst()), "stepping forward passes the duplicate timestamp instead of looping on it")

    // Duplicate and sub-second samples are told apart by position, each with its own value.
    let first = TelemetryGraph.inspectionReadout(kind: "levelGraph", target: .sample(time: points[4].time), window: window, occurrence: 0, value: levelValue)
    let second = TelemetryGraph.inspectionReadout(kind: "levelGraph", target: .sample(time: points[4].time), window: window, occurrence: 1, value: levelValue)
    expect(first?.content == .measured(8) && second?.content == .measured(9) && first?.ordinal == 5 && second?.ordinal == 6,
           "two samples at one timestamp keep their own values and positions")
    expect(first.map(level.inspectionDetailText)?.hasSuffix("sample 5 of 20 · 1 of 2 in this second") == true
           && second.map(level.inspectionDetailText)?.hasSuffix("sample 6 of 20 · 2 of 2 in this second") == true,
           "the detail says which of two same-time samples is selected (\(first.map(level.inspectionDetailText) ?? "nil"))")
    let nearby = TelemetryGraph.inspectionReadout(kind: "levelGraph", target: .sample(time: points[7].time), window: window, value: levelValue)
    expect(nearby?.content == .measured(11) && nearby?.sameSecondPosition == 2 && nearby?.sameSecondCount == 2,
           "a sample 0.4 s after another is identified as the second in that displayed second")
    let single = TelemetryGraph.inspectionReadout(kind: "levelGraph", target: .sample(time: points[2].time), window: window, value: levelValue)
    expect(single.map(level.inspectionDetailText)?.contains("in this second") == false, "an unambiguous sample adds no same-second note")
    expect(TelemetryGraph.activeSelection(ChartInspectionSelection(metric: "levelGraph", time: points[4].time, occurrence: 2), kind: "levelGraph", window: window) == nil,
           "a selection naming a duplicate that no longer exists is dropped, not retargeted")

    // A real 0 % is a measured reading with a point; a missing metric is not a value.
    let zero = TelemetryGraph.inspectionReadout(kind: "levelGraph", target: .sample(time: points[0].time), window: window, value: levelValue)
    let zeroMarker = TelemetryGraph.inspectionMarker(target: .sample(time: points[0].time), window: window, value: levelValue)
    expect(zero?.content == .measured(0) && zeroMarker?.value == 0 && zero.map(TelemetryGraph.inspectionBarState) == .measured
           && zero.map(level.inspectionValueText) == "0 %", "a real 0 % reading is shown as measured zero")
    let missingTemp = TelemetryGraph.inspectionReadout(kind: "temperatureGraph", target: .sample(time: points[12].time), window: window, value: { $0.temperature })
    let missingMarker = TelemetryGraph.inspectionMarker(target: .sample(time: points[12].time), window: window, value: { $0.temperature })
    expect(missingTemp?.content == .notReported(field: "Temperature") && missingMarker?.time == points[12].time && missingMarker?.value == nil
           && missingTemp.map(TelemetryGraph.inspectionBarState) == .notReported
           && missingTemp.map(temperature.inspectionValueText) == "Did not report Temperature",
           "a sample without temperature keeps its time, draws no value and says it did not report")

    // Pointing into the gap names the gap; it never snaps to a session edge or shows a value.
    let gapTarget = ChartInspection.target(in: window, at: start.addingTimeInterval(19 * 60))
    expect(gapTarget == .gap(start: points[8].time, end: points[9].time), "pointing between sessions resolves to the recording gap")
    let gapReadout = TelemetryGraph.inspectionReadout(kind: "levelGraph", target: gapTarget, window: window, value: levelValue)
    expect(gapReadout.map(level.inspectionValueText) == "No sample recorded"
           && TelemetryGraph.inspectionMarker(target: gapTarget, window: window, value: levelValue) == nil
           && TelemetryGraph.inspectionSpan(target: gapTarget) == ChartInspectionSpan(start: points[8].time, end: points[9].time)
           && gapReadout.map(TelemetryGraph.inspectionBarState) == .noSample,
           "a gap is shaded between its real samples with no point and no value")
    expect(gapReadout.map { level.inspectionValueText($0) + level.inspectionDetailText($0) }?.contains("12 %") == false,
           "a gap never borrows the last reading before it")
    // Even 100 s from the session's last sample, a time inside the gap is the gap, not that sample.
    expect(ChartInspection.target(in: window, at: points[8].time.addingTimeInterval(100)) == gapTarget,
           "100 s past the end of a session is already inside the gap, not the last sample")
    // Past the newest sample by more than half the gap threshold: no nearby sample.
    let tail = ChartInspection.target(in: window, at: points.last!.time.addingTimeInterval(TelemetryGraph.samplingGapInterval / 2 + 1))
    let tailReadout = TelemetryGraph.inspectionReadout(kind: "levelGraph", target: tail, window: window, value: levelValue)
    expect(tail == .beyondSamples(edge: points.last!.time, after: true) && tailReadout?.content == .noNearbySample(edge: points.last!.time, after: true)
           && tailReadout.map(level.inspectionValueText) == "No nearby sample"
           && TelemetryGraph.inspectionMarker(target: tail, window: window, value: levelValue) == nil,
           "pointing well after the newest sample reports no nearby sample instead of snapping to it")
    expect(ChartInspection.target(in: window, at: points.last!.time.addingTimeInterval(30)) == .sample(time: points.last!.time),
           "a pointer 30 s after the newest sample still shows that sample")
    let head = ChartInspection.target(in: window, at: start)
    expect(head == .beyondSamples(edge: points[0].time, after: false), "the empty start of the window has no nearby sample")

    // Escape ends this chart's inspection and is left alone otherwise; another chart's selection
    // is never driven by this chart's keys.
    let active = ChartInspectionSelection(metric: "levelGraph", time: points[4].time, occurrence: 1)
    let escaped = ChartInspection.handle(.escape, selection: active, metric: "levelGraph", window: window)
    expect(escaped.selection == nil && escaped.handled, "Escape ends inspection on the focused chart")
    expect(!ChartInspection.handle(.escape, selection: nil, metric: "levelGraph", window: window).handled,
           "Escape without inspection is passed on (to close a popover)")
    let foreign = ChartInspection.handle(.next, selection: ChartInspectionSelection(metric: "temperatureGraph", time: points[0].time), metric: "levelGraph", window: window)
    expect(foreign.selection == ChartInspectionSelection(metric: "levelGraph", time: points.last!.time) && foreign.handled,
           "an arrow on this chart starts its own inspection at the newest sample, ignoring another chart's selection")
    let atNewest = ChartInspection.handle(.next, selection: ChartInspectionSelection(metric: "levelGraph", time: points.last!.time), metric: "levelGraph", window: window)
    expect(atNewest.handled && atNewest.selection?.time == points.last!.time, "Right Arrow at the newest sample is consumed without moving")
    expect(ChartInspection.handle(.next, selection: nil, metric: "levelGraph", window: window[window.startIndex..<window.startIndex]) == (nil, false),
           "an empty chart ignores arrows")

    // Randomized duplicate-heavy windows: stepping always visits each raw sample once.
    var rng = SplitMix64(state: 0xD0B1E)
    for trial in 0..<300 {
        var t = start, dup: [TelemetryPoint] = []
        for _ in 0..<rng.int(0..<40) {
            if rng.int(0..<3) != 0 { t = t.addingTimeInterval(Double(rng.int(0..<3)) * 0.3 + Double(rng.int(0..<2)) * 60) }
            dup.append(TelemetryPoint(time: t, percent: Double(rng.int(0..<101)), temperature: nil, batteryWatts: 0, systemWatts: nil, health: nil, cycles: nil, plugged: nil))
        }
        let w = dup[...]
        var s: ChartInspectionSelection? = nil, seen: [Int] = []
        for _ in 0..<(dup.count + 2) {
            let r = ChartInspection.handle(.previous, selection: s, metric: "levelGraph", window: w)
            if let n = r.selection, n != s, let i = ChartInspection.sampleIndex(in: w, at: n.time, occurrence: n.occurrence) { seen.append(i) }
            s = r.selection
        }
        expect(seen == Array(w.indices.reversed()), "duplicate-heavy stepping visits each sample once (trial \(trial))")
    }
    expect(helper.calls.isEmpty, "chart inspection checks never reach the helper (calls: \(helper.calls))")
}

/// Fake battery source whose every read waits until the test releases it with a chosen snapshot,
/// so "refreshing", completion order and duplicate requests are under the test's control.
final class GatedBatteryReader: @unchecked Sendable {
    private let lock = NSLock()
    private var waiters: [CheckedContinuation<BatterySnapshot, Never>] = []
    private var count = 0
    var calls: Int { lock.withLock { count } }
    var pending: Int { lock.withLock { waiters.count } }
    func read() async -> BatterySnapshot {
        await withCheckedContinuation { continuation in lock.withLock { count += 1; waiters.append(continuation) } }
    }
    func release(_ snapshot: BatterySnapshot) {
        let continuation = lock.withLock { waiters.isEmpty ? nil : waiters.removeFirst() }
        continuation?.resume(returning: snapshot)
    }
    /// Waits (bounded) until the model's detached read has actually reached the source.
    func waitForPendingRead() async -> Bool {
        for _ in 0..<2000 where pending == 0 { try? await Task.sleep(nanoseconds: 1_000_000) }
        return pending > 0
    }
}

final class FakeClock: @unchecked Sendable {
    var now: Date
    init(_ now: Date) { self.now = now }
}

/// What a surface tells the user about the reading's freshness.
enum ShownFreshness: String { case current, lastKnown = "last known", unavailable }

/// The readout as each surface presents it, read from the same values the views draw.
struct ReadoutSurfaces {
    // Dashboard: Status card heading and sentence, charge ring percentage.
    var dashboardTitle: String, dashboardExplanation: String, dashboardPercent: String
    /// False for a mode heading (Calibration, Top Up, …), which names a helper state rather than a
    /// reading and so carries no freshness of its own; the sentence and percentage carry it.
    var headingIsPowerSource: Bool
    // Popover: header percentage, readout line, Retry button (title, enabled) when shown.
    var popoverPercent: String, popoverLine: String, popoverRetry: (String, Bool)?
    // Menu bar: title percentage, VoiceOver description, tooltip, context-menu Retry.
    var menuPercent: String, menuDescription: String, menuToolTip: String, menuRetry: (String, Bool)?

    @MainActor init(_ model: BatteryModel, now: Date) {
        let status = model.statusReadout
        dashboardTitle = status.title
        headingIsPowerSource = status.isPowerSource
        dashboardExplanation = status.explanation
        dashboardPercent = model.chargeLevelReadout.percentageText
        popoverPercent = BatteryReadoutCopy.percentageText(percent: model.battery.percent, available: model.battery.available)
        popoverLine = model.readoutLine(now: now)
        popoverRetry = model.readoutNeedsRetry(now: now) ? (BatteryReadoutCopy.buttonTitle(refreshing: model.readoutRefreshing), !model.readoutRefreshing) : nil
        let menuBattery = model.readout.snapshot
        menuPercent = model.metric("percentage", battery: menuBattery)
        let menu = MenuBarReadoutText(model: model, battery: menuBattery, now: now)
        menuDescription = menu.description
        menuToolTip = menu.toolTip
        menuRetry = MenuBarReadoutText.retryItem(model: model).map { ($0.title, $0.enabled) }
    }

    static func heading(_ title: String) -> ShownFreshness {
        title == "Power source not yet read" ? .unavailable : title.hasPrefix("Last known") ? .lastKnown : .current
    }
    static func line(_ line: String) -> ShownFreshness {
        line.contains("no successful refresh yet") ? .unavailable
            : line.hasPrefix("Battery reading current") && !line.contains("latest refresh failed") ? .current : .lastKnown
    }
    /// Every independent freshness signal on every surface, named for the failure message.
    var signals: [(String, ShownFreshness)] {
        let tipLines = menuToolTip.components(separatedBy: "\n")
        let tipHeading = String(tipLines.first?.dropFirst("ChargeGarden · ".count) ?? "").components(separatedBy: " · ").first ?? ""
        let voiceOver: ShownFreshness = menuDescription.contains("Last known") ? .lastKnown
            : menuDescription.contains("not read yet") ? .unavailable : .current
        var signals: [(String, ShownFreshness)] = [
            ("dashboard Status sentence", dashboardExplanation.hasPrefix("Last known reading.") ? .lastKnown : Self.heading(dashboardTitle) == .unavailable ? .unavailable : .current),
            ("popover readout line", Self.line(popoverLine)),
            ("menu bar tooltip readout line", Self.line(tipLines.last ?? "")),
            ("menu bar VoiceOver description", voiceOver),
        ]
        if headingIsPowerSource {
            signals += [("dashboard Status heading", Self.heading(dashboardTitle)), ("menu bar tooltip heading", Self.heading(tipHeading))]
        }
        return signals
    }
}

/// Cross-surface readout regression. One fake input sequence drives the shared readout; the
/// dashboard, popover and menu bar must agree on current / last known / unavailable at every
/// step, keep a real 0% distinct from no reading, show Retry progress without a second provider
/// call, and never let an old response replace a newer one. No helper call, no hardware access.
@MainActor func readoutCrossSurfaceRegression() async {
    let temp = FileManager.default.temporaryDirectory.appendingPathComponent("cg-harness-readout-\(UUID().uuidString)")
    try? FileManager.default.createDirectory(at: temp, withIntermediateDirectories: true)
    defer { try? FileManager.default.removeItem(at: temp) }
    let clock = FakeClock(Date(timeIntervalSinceReferenceDate: 786_000_000))
    let reader = GatedBatteryReader()
    let helper = RefusingHelper()
    let model = BatteryModel(backend: helper, store: StateStore(url: temp.appendingPathComponent("state.json")), startPolling: false,
                             batteryReader: { await reader.read() }, now: { clock.now },
                             dailyStats: DailyStatsStore(url: temp.appendingPathComponent("daily.json")))
    func reading(_ percent: Int) -> BatterySnapshot {
        var s = BatterySnapshot(); s.available = true; s.percent = percent
        s.plugged = true; s.sourceKnown = true; s.charging = false; s.chargingKnown = true; s.watts = 0
        return s
    }
    func agree(_ step: String, _ expected: ShownFreshness) -> ReadoutSurfaces {
        let shown = ReadoutSurfaces(model, now: clock.now)
        for (surface, freshness) in shown.signals {
            expect(freshness == expected, "\(step): \(surface) says \(freshness.rawValue), expected \(expected.rawValue) — heading \"\(shown.dashboardTitle)\", sentence \"\(shown.dashboardExplanation.prefix(60))…\", line \"\(shown.popoverLine)\"")
        }
        return shown
    }
    func startRetry(_ step: String) async -> Task<BatterySnapshot, Never>? {
        let task = model.requestBatteryRetry()
        expect(task != nil, "\(step): Retry starts a read")
        expect(await reader.waitForPendingRead(), "\(step): the read reached the fake source")
        return task
    }

    // 1. No first reading.
    var shown = agree("no first reading", .unavailable)
    expect(shown.dashboardPercent == "—%" && shown.popoverPercent == "—%" && shown.menuPercent == "—%",
           "no first reading: every percentage is the placeholder (\(shown.dashboardPercent), \(shown.popoverPercent), \(shown.menuPercent))")
    expect(shown.popoverRetry.map { $0 == ("Retry", true) } == true && shown.menuRetry.map { $0 == ("Retry Battery Reading", true) } == true,
           "no first reading: popover and menu bar both offer Retry")

    // 2. First Retry in progress, then a real 0% reading.
    let first = await startRetry("first read")
    shown = ReadoutSurfaces(model, now: clock.now)
    expect(shown.popoverRetry.map { $0 == ("Refreshing…", false) } == true && shown.menuRetry.map { $0 == ("Refreshing Battery Reading…", false) } == true
           && shown.popoverLine.contains("refreshing now") && shown.menuToolTip.contains("refreshing now") && shown.menuDescription.hasSuffix("· refreshing"),
           "first read: popover and menu bar both show progress and disable Retry")
    expect(model.requestBatteryRetry() == nil && model.requestBatteryRetry() == nil && reader.calls == 1,
           "first read: repeated Retry while refreshing starts no second provider read (calls \(reader.calls))")
    reader.release(reading(0))
    _ = await first?.value
    shown = agree("fresh 0% reading", .current)
    expect(shown.dashboardPercent == "0%" && shown.popoverPercent == "0%" && shown.menuPercent == "0%",
           "fresh 0% reading: a real 0% is shown as 0% everywhere, not as no reading")

    // 3. The reading ages while a refresh is pending.
    clock.now = clock.now.addingTimeInterval(100)
    let stale = await startRetry("stale refresh")
    shown = agree("stale while refreshing", .lastKnown)
    expect(shown.popoverPercent == "0%" && shown.menuPercent == "0%", "stale while refreshing: the retained 0% stays a reading")

    // 4. That refresh fails; the 0% is kept as last known.
    reader.release(BatterySnapshot())
    _ = await stale?.value
    shown = agree("failed refresh", .lastKnown)
    expect(shown.dashboardPercent == "0%" && shown.popoverPercent == "0%" && shown.menuPercent == "0%",
           "failed refresh: the last known 0% is kept, not turned into no reading")
    expect(shown.popoverRetry.map { $0 == ("Retry", true) } == true && shown.menuRetry != nil, "failed refresh: Retry is offered again")

    // 5. Recovery.
    clock.now = clock.now.addingTimeInterval(5)
    let recover = await startRetry("recovery")
    reader.release(reading(40))
    _ = await recover?.value
    shown = agree("recovered", .current)
    expect(shown.popoverPercent == "40%" && shown.menuPercent == "40%" && shown.popoverRetry == nil && shown.menuRetry == nil,
           "recovered: 40% everywhere and no Retry offered")
    let recoveredAt = clock.now

    // 6. An old response arrives after a newer refresh starts, and again after it finishes.
    clock.now = clock.now.addingTimeInterval(5)
    let newer = await startRetry("newer refresh")
    let newerStart = clock.now
    model.recordBatterySnapshot(reading(77), at: recoveredAt.addingTimeInterval(-3), background: false)
    expect(model.readout.snapshot.percent == 40 && model.battery.percent == 40,
           "an old response that began before the last accepted read is ignored while a newer refresh is pending")
    clock.now = clock.now.addingTimeInterval(1)
    reader.release(reading(41))
    _ = await newer?.value
    model.recordBatterySnapshot(reading(77), at: newerStart.addingTimeInterval(-1), background: false)
    shown = agree("after old response", .current)
    expect(model.readout.snapshot.percent == 41 && shown.popoverPercent == "41%" && shown.menuPercent == "41%" && shown.dashboardPercent == "41%",
           "an old response arriving after the newer result does not replace it (shown \(shown.popoverPercent))")
    expect(reader.calls == 4, "exactly one provider read per accepted Retry (calls \(reader.calls))")

    // 7. A mode heading (calibration phase from the helper's last status, set directly: no call)
    // with a reading that has aged: the heading stays the mode, every freshness signal says last
    // known, and VoiceOver marks the percentage itself.
    model.calibration = ["phase": "ChargeToFull"]
    shown = agree("mode heading, current", .current)
    expect(!shown.headingIsPowerSource && shown.dashboardTitle == "Calibration · Recharging until full" && !shown.menuDescription.contains("Last known"),
           "mode heading, current: the mode is the heading and nothing is marked last known")
    clock.now = clock.now.addingTimeInterval(100)
    shown = agree("mode heading, stale", .lastKnown)
    expect(shown.menuDescription.contains("· Last known 41 percent ·"),
           "mode heading, stale: VoiceOver says the 41% is last known (\(shown.menuDescription))")
    expect(helper.calls.isEmpty, "the readout checks never reach the helper (calls: \(helper.calls))")
}


// MARK: - Layout polish (pass 3): masonry, split bar, progress, contrast

/// Reference greedy placement, written independently of `MasonryLayout.frames`.
func referenceMasonry(_ heights: [CGFloat], columns: Int, columnWidth: CGFloat, gap: CGFloat) -> [CGRect] {
    var bottoms = [CGFloat?](repeating: nil, count: columns)
    func start(_ column: Int) -> CGFloat { bottoms[column].map { $0 + gap } ?? 0 }
    return heights.map { raw in
        let h = raw.isFinite ? max(0, raw) : 0
        let column = bottoms.indices.min { (start($0), $0) < (start($1), $1) }!
        let y = start(column)
        bottoms[column] = y + h
        return CGRect(x: CGFloat(column) * (columnWidth + gap), y: y, width: columnWidth, height: h)
    }
}

func masonryProperties() {
    let gap: CGFloat = 16
    // Column count: two comfortable columns need 2 × 300 + 16 = 616 pt.
    expect(MasonryLayout.columnCount(width: 615, maximum: 2, minColumnWidth: 300, spacing: gap) == 1, "masonry: 615 pt is one column")
    expect(MasonryLayout.columnCount(width: 616, maximum: 2, minColumnWidth: 300, spacing: gap) == 2, "masonry: 616 pt is two columns")
    expect(MasonryLayout.columnCount(width: 5000, maximum: 2, minColumnWidth: 300, spacing: gap) == 2, "masonry: never more than the maximum")
    for bad in [CGFloat(0), -40, .nan, .infinity] {
        expect(MasonryLayout.columnCount(width: bad, maximum: 2, minColumnWidth: 300, spacing: gap) == 1, "masonry: width \(bad) falls back to one column")
        expect(MasonryLayout.columnWidth(width: bad, columns: 2, spacing: gap) >= 0, "masonry: column width never negative for \(bad)")
    }
    // 0, 1 and 2 widgets.
    let none = MasonryLayout.frames(heights: [], width: 720, columns: 2, spacing: gap)
    expect(none.frames.isEmpty && none.height == 0, "masonry: no widgets is empty and zero height")
    let one = MasonryLayout.frames(heights: [120], width: 720, columns: 2, spacing: gap)
    expect(one.frames == [CGRect(x: 0, y: 0, width: 352, height: 120)] && one.height == 120, "masonry: one widget sits top-left (\(one.frames))")
    let two = MasonryLayout.frames(heights: [300, 80], width: 720, columns: 2, spacing: gap)
    expect(two.frames.map(\.minX) == [0, 368] && two.frames.map(\.minY) == [0, 0] && two.height == 300, "masonry: two widgets share the top row")
    // Equal heights alternate left, right, left, right.
    let equal = MasonryLayout.frames(heights: Array(repeating: 100, count: 6), width: 720, columns: 2, spacing: gap)
    expect(equal.frames.map(\.minX) == [0, 368, 0, 368, 0, 368], "masonry: equal heights alternate columns")
    expect(equal.height == 3 * 100 + 2 * gap, "masonry: equal heights stack with one gap between rows")
    // Very different heights: the short card is followed by the next card in the same column,
    // which is the hole a row-aligned grid would leave.
    let mixed = MasonryLayout.frames(heights: [600, 100, 100, 100], width: 720, columns: 2, spacing: gap)
    expect(mixed.frames.map(\.minX) == [0, 368, 368, 368] && mixed.frames[3].minY == 2 * (100 + gap), "masonry: short cards fill the shorter column (\(mixed.frames))")
    // One column below the threshold stacks in order.
    let narrow = MasonryLayout.frames(heights: [50, 70, 30], width: 400, columns: 1, spacing: gap)
    expect(narrow.frames.map(\.minY) == [0, 66, 152] && narrow.frames.allSatisfy { $0.minX == 0 && $0.width == 400 }, "masonry: one column stacks in order")

    var rng = SplitMix64(state: 0xA5_0A_51)
    for trial in 0..<3000 {
        let count = rng.int(0..<40)
        let columns = rng.int(1..<4)
        let width = CGFloat(rng.int(0..<1600))
        let heights: [CGFloat] = (0..<count).map { _ in
            switch rng.int(0..<12) {
            case 0: return .nan
            case 1: return -CGFloat(rng.int(1..<500))
            case 2: return .infinity
            case 3: return 0
            case 4: return 100
            default: return CGFloat(rng.double() * 900)
            }
        }
        let result = MasonryLayout.frames(heights: heights, width: width, columns: columns, spacing: gap)
        let columnWidth = MasonryLayout.columnWidth(width: width, columns: columns, spacing: gap)
        // Order is preserved one-to-one, so subview (VoiceOver) order is the saved widget order.
        expect(result.frames.count == count, "masonry \(trial): one frame per widget")
        expect(result.frames == referenceMasonry(heights, columns: columns, columnWidth: columnWidth, gap: gap), "masonry \(trial): matches the reference placement")
        // Reading order: card tops never move up as the order advances.
        expect(zip(result.frames, result.frames.dropFirst()).allSatisfy { $0.minY <= $1.minY }, "masonry \(trial): tops follow the saved order")
        expect(result.frames.allSatisfy { $0.minX.isFinite && $0.minY.isFinite && $0.height.isFinite && $0.height >= 0 && $0.minX >= 0 }, "masonry \(trial): frames are finite")
        expect(width < gap * CGFloat(columns - 1) || result.frames.allSatisfy { $0.maxX <= width + 0.001 }, "masonry \(trial): frames stay inside the width")
        // No two cards in a column overlap, and each pair is a gap apart.
        for x in Set(result.frames.map(\.minX)) {
            let column = result.frames.filter { $0.minX == x }
            expect(zip(column, column.dropFirst()).allSatisfy { abs($1.minY - ($0.maxY + gap)) < 0.001 }, "masonry \(trial): cards in a column are one gap apart")
        }
        expect(abs(result.height - (result.frames.map(\.maxY).max() ?? 0)) < 0.001, "masonry \(trial): height is the tallest column")
    }
}

func splitBarProperties() {
    let full = ExposureSplitBar.segments(plugged: 2, battery: 0, high: 0.1, width: 600)
    expect(full.plugged == 600 && full.battery == 0 && full.gap == 0 && abs(full.high - 30) < 0.001, "split bar: plugged only fills the bar, no gap (\(full))")
    let onlyBattery = ExposureSplitBar.segments(plugged: 0, battery: 3, high: 2, width: 600)
    expect(onlyBattery.plugged == 0 && onlyBattery.high == 0 && onlyBattery.battery == 600 && onlyBattery.gap == 0, "split bar: battery only, and above-limit time needs plugged time (\(onlyBattery))")
    let empty = ExposureSplitBar.segments(plugged: 0, battery: 0, high: 0, width: 600)
    expect(empty == .init(plugged: 0, high: 0, gap: 0, battery: 0), "split bar: zero total draws nothing")
    let over = ExposureSplitBar.segments(plugged: 1, battery: 1, high: 5, width: 202)
    expect(over.plugged == 100 && over.high == 100 && over.battery == 100 && over.gap == 2, "split bar: above-limit time is capped at plugged time (\(over))")
    expect(ExposureSplitBar.hours(.nan) == "—" && ExposureSplitBar.hours(-1) == "—" && ExposureSplitBar.hours(2.04) == "2.0 h", "split bar: hours text")
    expect(ExposureSplitBar.percent(.nan) == "—" && ExposureSplitBar.percent(140) == "100%" && ExposureSplitBar.percent(-3) == "0%" && ExposureSplitBar.percent(74.4) == "74%", "split bar: percent text is 0–100")
    expect(ExposureSplitBar.spoken(.infinity) == "not recorded" && ExposureSplitBar.spoken(1.25) == "1.2 hours" || ExposureSplitBar.spoken(1.25) == "1.3 hours", "split bar: spoken hours")

    var rng = SplitMix64(state: 0x5_B1_7B)
    func value() -> Double {
        switch rng.int(0..<10) {
        case 0: return .nan
        case 1: return .infinity
        case 2: return -rng.double() * 10
        case 3: return 0
        case 4: return rng.double() * 1e12
        case 5: return 1e-12
        default: return rng.double() * 24
        }
    }
    for trial in 0..<20000 {
        let (p, b, h) = (value(), value(), value())
        let width: CGFloat = [CGFloat.nan, 0, 1, 3, 37.5, 600, 1000.25][rng.int(0..<7)]
        let s = ExposureSplitBar.segments(plugged: p, battery: b, high: h, width: width)
        let parts = [s.plugged, s.high, s.gap, s.battery]
        expect(parts.allSatisfy { $0.isFinite && $0 >= 0 }, "split bar \(trial): parts finite and non-negative \(s)")
        expect(s.high <= s.plugged + 1e-9, "split bar \(trial): above-limit within plugged \(s)")
        let bar = width.isFinite ? width : 0
        expect(s.plugged + s.gap + s.battery <= bar + 1e-6, "split bar \(trial): parts never exceed the bar \(s) width \(width)")
        let cleanTotal = (p.isFinite && p > 0 ? p : 0) + (b.isFinite && b > 0 ? b : 0)
        if cleanTotal > 0 && cleanTotal.isFinite && bar > 0 {
            expect(abs(s.plugged + s.gap + s.battery - bar) < 1e-6, "split bar \(trial): parts fill the bar \(s) width \(width)")
        }
        expect(s.gap == 0 || (s.plugged > 0 && s.battery > 0), "split bar \(trial): a gap only between two drawn sides \(s)")
    }
}

func collectingProgressProperties() {
    expect(InsightsPage.collecting("Collecting — 0 of 21 measured days.")! == (0, 21), "progress: parses capacity reason")
    expect(InsightsPage.collecting("Collecting — 13 of 14 measured days.")! == (13, 14), "progress: parses cycle reason")
    expect(InsightsPage.collecting("Capacity has not declined in the recorded window.") == nil, "progress: other reasons stay sentences")
    // The reasons it parses are the real ones the trend maths produce.
    expect(InsightsPage.collecting(InsightsMath.capacityTrend([], now: Date()).reason ?? "")! == (0, 21), "progress: capacity trend reason parses")
    expect(InsightsPage.collecting(InsightsMath.cycleTrend([], now: Date()).reason ?? "")! == (0, 14), "progress: cycle trend reason parses")
    var rng = SplitMix64(state: 0xC0_11EC7)
    for trial in 0..<5000 {
        let done = rng.int(-50..<80), total = rng.int(-5..<40)
        let c = CollectingProgress.counts(done: done, total: total)
        expect(c.total >= 0 && c.shown >= 0 && c.shown <= c.total, "progress \(trial): shown within 0...total (\(done)/\(total) → \(c))")
        expect(c.fraction.isFinite && c.fraction >= 0 && c.fraction <= 1, "progress \(trial): fraction within 0...1")
        expect(total <= 0 ? c.fraction == 0 : true, "progress \(trial): no total is empty")
    }
    expect(CollectingProgress.counts(done: 30, total: 21) == (21, 21, 1), "progress: over the total is full, never more")
}

@MainActor func accessibleText() {
    expect(StatTile.spokenValue(value: "2.0 h", detail: nil) == "2.0 hours", "tile: hours spoken in words")
    expect(StatTile.spokenValue(value: "—", detail: "676 cycles") == "not available, 676 cycles", "tile: a dash is spoken as not available")
    expect(FlowNode.spokenValue(value: "25.6 W", active: true) == "25.6 watts", "flow node: watts spoken in words")
    expect(FlowNode.spokenValue(value: "+0.0 W", active: false) == "+0.0 watts, idle", "flow node: idle is said, not only greyed")
    expect(FlowNode.spokenValue(value: "—", active: false) == "not measured, idle", "flow node: no reading is not measured")
}

func contrastProperties() {
    typealias RGB = Contrast.RGB
    let accents: [Color] = [.cyan, .orange, .purple, Color(red: 0.54, green: 0.85, blue: 0.61)]
    let colors = Hue.all + accents
    let contexts: [Color?] = [nil] + Hue.all
    var worst: [String: Double] = [:]
    func check(_ what: String, _ a: RGB, _ b: RGB, _ minimum: Double) {
        let ratio = Contrast.ratio(a, b)
        worst[what] = min(worst[what] ?? .infinity, ratio)
        if ratio < minimum - 0.005 { expect(false, String(format: "contrast: %@ is %.2f:1, needs %.1f:1", what, ratio, minimum)) }
    }
    for dark in [false, true] {
        let mode = dark ? "dark" : "light"
        for (index, color) in colors.enumerated() {
            let tile = Contrast.tile(color)
            check("\(mode) symbol tile top", RGB(tile.ink), RGB(tile.top), Contrast.graphic)
            check("\(mode) symbol tile bottom", RGB(tile.ink), RGB(tile.bottom), Contrast.graphic)
            let solid = Contrast.solid(RGB(color), minimum: Contrast.text)
            check("\(mode) prominent pill / chip top", solid.ink, solid.fill, Contrast.text)
            check("\(mode) prominent pill / chip bottom", solid.ink, RGB(Hue.deep(solid.fill.color)), Contrast.text)
            for context in contexts {
                let pill = Contrast.tinted(color, alpha: Contrast.pillAlpha, context: context, dark: dark)
                check("\(mode) tinted pill text", Contrast.ink(color, on: pill, dark: dark), pill, Contrast.text)
                let tileBackground = Contrast.tinted(color, alpha: Contrast.tileAlpha, context: context, dark: dark)
                check("\(mode) stat tile label", Contrast.ink(color, on: tileBackground, dark: dark), tileBackground, Contrast.text)
                check("\(mode) stat tile detail", Contrast.muted(on: tileBackground, dark: dark), tileBackground, Contrast.text)
            }
            let card = Contrast.cardBackground(hue: index < Hue.all.count ? color : nil, dark: dark)
            check("\(mode) section label on card", Contrast.muted(on: card, dark: dark), card, Contrast.text)
            check("\(mode) bar or progress fill on card", Contrast.readable(RGB(color), on: card, minimum: Contrast.graphic, dark: dark), card, Contrast.graphic)
        }
        let window = Contrast.window(dark: dark)
        check("\(mode) section label on window", Contrast.muted(on: window, dark: dark), window, Contrast.text)
        // The flow strip is a power-to-adapter gradient over the window; check both ends.
        for strip in [Contrast.flowStrip(dark: dark), RGB(Hue.adapter).over(window, alpha: 0.08)] {
            for node in [Hue.adapter, Hue.charge, Hue.heat, Hue.time] {
                check("\(mode) flow node title", Contrast.ink(node, on: Contrast.flowStrip(dark: dark), dark: dark), strip, Contrast.text)
            }
            check("\(mode) flow node idle text", Contrast.muted(on: Contrast.flowStrip(dark: dark), dark: dark), strip, Contrast.text)
        }
    }
    // Any colour at all: the helpers always reach their target.
    var rng = SplitMix64(state: 0xC0_47_2A57)
    for trial in 0..<4000 {
        let color = RGB(r: rng.double(), g: rng.double(), b: rng.double())
        let background = RGB(r: rng.double(), g: rng.double(), b: rng.double())
        let dark = background.luminance < 0.18
        let solid = Contrast.solid(color, minimum: Contrast.text)
        expect(Contrast.ratio(solid.ink, solid.fill) >= Contrast.text - 0.005, "contrast fuzz \(trial): solid fill and ink")
        let readable = Contrast.readable(color, on: background, minimum: Contrast.text, dark: dark)
        let reachable = max(Contrast.ratio(.white, background), Contrast.ratio(.black, background)) >= Contrast.text
        expect(!reachable || Contrast.ratio(readable, background) >= Contrast.text - 0.005 || Contrast.ratio(dark ? .white : .black, background) < Contrast.text,
               "contrast fuzz \(trial): readable text reaches 4.5:1 when the background allows it")
    }
    let summary = worst.sorted { $0.key < $1.key }.map { String(format: "%@ %.2f", $0.key, $0.value) }.joined(separator: "; ")
    print("Contrast minimums: " + summary)
}


/// The Level line must stop at a recording gap instead of drawing readings that were never taken.
@MainActor func levelGapRegression() {
    let base = Date(timeIntervalSinceReferenceDate: 790_000_000)
    func point(_ minute: Double, _ percent: Double) -> TelemetryPoint {
        TelemetryPoint(time: base.addingTimeInterval(minute * 60), percent: percent, temperature: 30, batteryWatts: 0, systemWatts: nil,
                       health: 90, cycles: 10, plugged: true)
    }
    let value: (TelemetryPoint) -> Double? = { $0.percent }
    // 0–9 min, a 40-minute hole, then 50–59 min.
    let raw = (0..<10).map { point(Double($0), 60 + Double($0)) } + (50..<60).map { point(Double($0), 40 + Double($0)) }
    let window = raw[...]
    let gaps = TelemetryGraph.gapStartIndices(in: window)
    expect(gaps == [10], "level gap: the hole is one recording gap (\(gaps))")
    var flagged = raw
    for index in gaps { flagged[index].breakBefore = true }
    let segments = TelemetryGraph.plotSegments(kind: "levelGraph", points: flagged, value: value)
    expect(segments.count == 2 && segments[0].last?.time == raw[9].time && segments[1].first?.time == raw[10].time,
           "level gap: the line ends at the last sample before the gap and restarts after it (\(segments.map(\.count)))")
    expect(TelemetryGraph.breaksAtRecordingGaps("levelGraph") && !TelemetryGraph.breaksOnMissing("levelGraph"), "level gap: Level splits at gaps only")
    expect(TelemetryGraph.plotSegments(kind: "temperatureGraph", points: flagged, value: value).count == 1, "level gap: other auto-scaled charts are unchanged")
    let note = TelemetryGraph.chartNote(kind: "levelGraph", window: TelemetryGraphWindow(points: window, gapStarts: gaps), value: value)
    expect(note?.text == "Chart gaps: 1 gap with no recorded samples.", "level gap: the existing gap note is shown (\(note?.text ?? "nil"))")
    expect(TelemetryGraph.chartNote(kind: "levelGraph", window: TelemetryGraphWindow(points: raw[0..<10], gapStarts: []), value: value) == nil,
           "level gap: no gap, no note")

    // Thinned windows: whatever the stride keeps, no drawn segment spans a raw gap.
    var rng = SplitMix64(state: 0x1E_7E_16A9)
    let budget = TelemetryGraph.chartPointBudget
    for trial in 0..<400 {
        let count = budget + rng.int(1..<(budget * 8))
        var time = base
        var points: [TelemetryPoint] = []
        points.reserveCapacity(count)
        let gapEvery = [3, 40, 400, 100_000][rng.int(0..<4)]
        for i in 0..<count {
            time = time.addingTimeInterval(rng.int(0..<gapEvery) == 0 ? Double(rng.int(181..<20_000)) : 60)
            points.append(point(0, Double(i % 101)))
            points[i].time = time
        }
        let start = rng.int(0..<5)
        let slice = points[start...]
        let gapStarts = TelemetryGraph.gapStartIndices(in: slice)
        let stride = (slice.count + budget - 1) / budget
        let first = (slice.startIndex + stride - 1) / stride * stride
        let thinned = gapStarts.isEmpty ? Array(slice) : TelemetryGraph.strideWithGaps(window: slice, first: first, stride: stride, gapStarts: gapStarts)
        expect(thinned.count <= budget + 2 || gapStarts.isEmpty, "level gap \(trial): thinned to the budget (\(thinned.count))")
        expect(thinned.last?.time == slice.last?.time, "level gap \(trial): the newest sample is kept")
        expect(zip(thinned, thinned.dropFirst()).allSatisfy { $0.time <= $1.time }, "level gap \(trial): time order kept")
        let gapTimes = gapStarts.map { slice[$0].time }
        for segment in TelemetryGraph.plotSegments(kind: "levelGraph", points: thinned, value: value) {
            for (a, b) in zip(segment, segment.dropFirst()) {
                if gapTimes.contains(where: { $0 > a.time && $0 <= b.time }) {
                    expect(false, "level gap \(trial): a drawn line spans a recording gap between \(a.time) and \(b.time)")
                    break
                }
            }
        }
    }
}


/// Decorative continuous animation is gated on `uiVisible`. The visibility transition itself
/// must publish once even when the window is being hidden; otherwise a TimelineView or symbol
/// effect can keep running with the last visible inputs because nothing invalidates that view.
@MainActor func visibilityInvalidationRegression() {
    let temp = FileManager.default.temporaryDirectory.appendingPathComponent("cg-harness-visibility-\(UUID().uuidString)")
    try? FileManager.default.createDirectory(at: temp, withIntermediateDirectories: true)
    defer { try? FileManager.default.removeItem(at: temp) }
    var reading = BatterySnapshot(); reading.available = true; reading.percent = 77
    let fixed = reading
    let model = BatteryModel(backend: RefusingHelper(), store: StateStore(url: temp.appendingPathComponent("state.json")), startPolling: false,
                             batteryReader: { fixed }, now: { Date(timeIntervalSinceReferenceDate: 790_000_000) },
                             dailyStats: DailyStatsStore(url: temp.appendingPathComponent("daily.json")))
    let initial = model.visibilityRevision
    model.popoverShown = true
    expect(model.uiVisible && model.visibilityRevision == initial + 1,
           "visibility: appearing publishes once so animations may start (revision \(model.visibilityRevision), initial \(initial))")
    model.popoverShown = false
    expect(!model.uiVisible && model.visibilityRevision == initial + 2,
           "visibility: hiding publishes once so continuous animation pauses (revision \(model.visibilityRevision), initial \(initial))")
    model.popoverShown = false
    expect(model.visibilityRevision == initial + 2, "visibility: an unchanged state does not redraw hidden windows")
}

/// Helper missing: every surface must say the limit is not enforced and give one next step;
/// while the first connection is pending, and with a connected (even older) helper, it must not.
@MainActor func helperMissingRegression() {
    let temp = FileManager.default.temporaryDirectory.appendingPathComponent("cg-harness-helper-\(UUID().uuidString)")
    try? FileManager.default.createDirectory(at: temp, withIntermediateDirectories: true)
    defer { try? FileManager.default.removeItem(at: temp) }
    let helper = RefusingHelper()
    var reading = BatterySnapshot(); reading.available = true; reading.percent = 77
    reading.plugged = true; reading.sourceKnown = true; reading.charging = false; reading.chargingKnown = true
    let fixed = reading
    let model = BatteryModel(backend: helper, store: StateStore(url: temp.appendingPathComponent("state.json")), startPolling: false,
                             batteryReader: { fixed }, now: { Date(timeIntervalSinceReferenceDate: 790_000_000) },
                             dailyStats: DailyStatsStore(url: temp.appendingPathComponent("daily.json")))
    _ = model.recordBatterySnapshot(fixed, at: Date(timeIntervalSinceReferenceDate: 790_000_000))
    model.state.preferences.target = 80
    let now = Date(timeIntervalSinceReferenceDate: 790_000_000)
    func menu() -> MenuBarReadoutText { MenuBarReadoutText(model: model, battery: model.battery, now: now) }

    // Launch: nothing has answered or failed yet.
    expect(model.limitEnforcement == .connecting, "helper: before the first reply the state is connecting")
    expect(!menu().description.contains(LimitEnforcementCopy.menuDescription) && !menu().toolTip.contains(LimitEnforcementCopy.action),
           "helper: no 'not enforced' warning while still connecting")

    // A failed request: not installed, not running or not answering.
    model.helperUnreachable = true
    expect(model.limitEnforcement == .notEnforced, "helper: a failed request means the limit is not enforced")
    let missing = menu()
    expect(missing.description.contains("· limit not enforced, charging helper not connected ·"), "helper: VoiceOver says the limit is not enforced (\(missing.description))")
    expect(missing.toolTip.contains("Your 80% limit isn't being applied") && missing.toolTip.contains("Install Helper…"),
           "helper: the tooltip says so and names the one next step (\(missing.toolTip))")
    expect(LimitEnforcementCopy.title(limit: model.currentLimit) == "Your 80% limit isn't being applied", "helper: the banner title names the limit")
    expect(NSColor(model.stateHue).usingColorSpace(.sRGB) == NSColor(Hue.settings).usingColorSpace(.sRGB),
           "helper: the state colour is neutral, not the calm 'holding' teal")

    // Connected again (an older helper still applies the limit; only newer features need an update).
    model.ready = true; model.helperUnreachable = false; model.helperCurrent = false
    expect(model.limitEnforcement == .enforced, "helper: a connected older helper still enforces the limit")
    expect(!menu().description.contains(LimitEnforcementCopy.menuDescription) && !menu().toolTip.contains(LimitEnforcementCopy.action),
           "helper: no 'not enforced' warning once connected")
    expect(helper.calls.isEmpty, "helper: the checks never reach the helper (calls: \(helper.calls))")
}

@main struct Harness {
    @MainActor static func main() async {
        await readoutCrossSurfaceRegression()
        chartInspectionHistoryRegression()
        dailyHistoryLostWriteRegression()
        samplerFuzz()
        chartInspectionFuzz()
        invariantFuzz()
        dailyRecordFuzz()
        scheduleDateFuzz()
        automationURLRoundTrip()
        widgetOrderProperties()
        readoutStateMachine()
        parserRobustness()
        do { try settingsMigration() } catch { expect(false, "settings migration threw: \(error)") }
        insightsRegression()
        masonryProperties()
        splitBarProperties()
        collectingProgressProperties()
        accessibleText()
        contrastProperties()
        levelGapRegression()
        visibilityInvalidationRegression()
        helperMissingRegression()
        if failures == 0 { print("All harness checks passed (\(checks) checks).") } else { print("\(failures) of \(checks) harness check(s) failed."); exit(1) }
    }
}
