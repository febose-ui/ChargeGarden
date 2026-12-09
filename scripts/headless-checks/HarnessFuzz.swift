import Foundation
import SwiftUI
import AppKit

// Headless verification harness: links the app sources but never creates an
// NSApplication, window, status item or view host, and only writes to temp files.
// Run through scripts/check-headless.sh.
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
    // implausible values (parse itself must not trap). These deterministic cases pin the edges
    // before the random dictionary fuzzer varies them.
    let missingReading = BatterySnapshot.parse([:])
    expect(missingReading.available && !missingReading.chargingKnown && !missingReading.sourceKnown && !missingReading.cycleCountReported
           && missingReading.hardwarePercent == nil && missingReading.adapterWatts == nil && missingReading.systemWatts == nil,
           "missing IORegistry keys stay absent instead of becoming measured values")
    let numericPowerSource = BatterySnapshot.parse(["ExternalConnected": NSNumber(value: 1), "IsCharging": NSNumber(value: 0),
                                                    "AppleRawExternalConnected": NSNumber(value: 1), "FullyCharged": NSNumber(value: 1)])
    expect(!numericPowerSource.sourceKnown && !numericPowerSource.plugged && !numericPowerSource.physicalAdapter
           && !numericPowerSource.chargingKnown && !numericPowerSource.full,
           "numeric zero and one are the wrong type for power-source booleans, not truthy evidence")
    for badCycles in [NSNumber(value: -3), NSNumber(value: -0.5), NSNumber(value: 1e30), NSNumber(value: Double.nan), NSNumber(value: Double.infinity)] {
        let parsed = BatterySnapshot.parse(["CycleCount": badCycles])
        expect(parsed.cycles == 0 && !parsed.cycleCountReported,
               "negative, huge and non-finite cycle counts are absent, never measured values")
    }
    let zeroCycles = BatterySnapshot.parse(["CycleCount": 0])
    expect(zeroCycles.cycles == 0 && zeroCycles.cycleCountReported, "a genuine zero cycle count remains measured")
    let signedDischarge = BatterySnapshot.parse(["Voltage": 12000, "Amperage": NSNumber(value: Int64(-1000))])
    expect(abs(signedDischarge.watts + 12) < 0.0001, "a negative current remains a genuine discharge reading")
    for badVoltage in [NSNumber(value: -12000), NSNumber(value: 1e12), NSNumber(value: Double.nan), NSNumber(value: Double.infinity)] {
        let parsed = BatterySnapshot.parse(["Voltage": badVoltage, "Amperage": NSNumber(value: Int64(-1000))])
        expect(parsed.voltage == 0 && parsed.watts == 0, "negative, huge and non-finite battery voltage cannot invent wattage")
    }
    let hugeCurrent = BatterySnapshot.parse(["Voltage": 12000, "Amperage": NSNumber(value: 1e12)])
    expect(hugeCurrent.watts == 0, "a huge current reading is rejected instead of producing impossible wattage")
    let badTelemetry = BatterySnapshot.parse(["ExternalConnected": true,
                                              "PowerTelemetryData": ["SystemPowerIn": NSNumber(value: -1),
                                                                      "SystemLoad": NSNumber(value: 1e12),
                                                                      "AdapterEfficiencyLoss": NSNumber(value: Double.nan)]])
    expect(badTelemetry.adapterWatts == nil && badTelemetry.systemWatts == nil && badTelemetry.adapterLossWatts == nil,
           "negative, huge and non-finite power telemetry stay unavailable rather than measured zeros")
    let badAdapter = BatterySnapshot.parse(["AdapterDetails": ["AdapterVoltage": NSNumber(value: -20000),
                                                               "Current": NSNumber(value: 1e12),
                                                               "Watts": NSNumber(value: Double.infinity)]])
    expect(badAdapter.adapterVoltage == 0 && badAdapter.adapterCurrent == 0 && badAdapter.adapterMaxWatts == 0 && !badAdapter.physicalAdapter,
           "negative, huge and non-finite adapter measurements cannot invent an adapter")
    let sentinelCapacities = BatterySnapshot.parse(["NominalChargeCapacity": 65535, "DesignCapacity": 65535, "AppleRawMaxCapacity": 65535])
    expect(!sentinelCapacities.nominalCapacityAvailable && !sentinelCapacities.designCapacityAvailable
           && sentinelCapacities.health == 0 && sentinelCapacities.rawMaximumCapacity == 0,
           "65535-sized capacity sentinels are not presented as real battery capacities")
    let nonFiniteHardware = BatterySnapshot.parse(["AppleRawMaxCapacity": 5000, "AppleRawCurrentCapacity": NSNumber(value: Double.nan)])
    expect(nonFiniteHardware.hardwarePercent == nil, "a non-finite raw charge cannot become a hardware percentage")
    let infiniteRawMaximum = BatterySnapshot.parse(["AppleRawMaxCapacity": NSNumber(value: Double.infinity), "AppleRawCurrentCapacity": 2500])
    expect(infiniteRawMaximum.hardwarePercent == nil && infiniteRawMaximum.rawMaximumCapacity == 0,
           "an infinite raw maximum is absent rather than a zero-percent measurement")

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
