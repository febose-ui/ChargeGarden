// R4 honest-number properties: seeded synthetic battery histories across healthy, degraded,
// gapped, flapping, plugged-in, battery-only, sleep/wake, clock-jump, DST, year-long, corrupt,
// Low Power Mode and MagSafe-shaped mixes. The generator is deterministic; every aggregate
// property names the seed and scenario that broke it so the minimal case can be promoted to a
// named regression instead of hidden as fuzz noise.
#if SELF_TEST
import Foundation

private enum R4HistoryScenario: Int, CaseIterable {
    case healthy, degraded, longGapsRestarts, flappingAdapter, pluggedForWeeks, alwaysOnBattery
    case sleepWake, clockJumps, dst, yearLongDailyStore, corruptValues, lowPowerMagSafeMix

    var name: String {
        switch self {
        case .healthy: return "healthy"
        case .degraded: return "degraded"
        case .longGapsRestarts: return "long gaps/restarts"
        case .flappingAdapter: return "flapping adapter"
        case .pluggedForWeeks: return "plugged for weeks"
        case .alwaysOnBattery: return "always on battery"
        case .sleepWake: return "sleep/wake"
        case .clockJumps: return "clock jumps"
        case .dst: return "DST"
        case .yearLongDailyStore: return "year-long daily store"
        case .corruptValues: return "corrupt values"
        case .lowPowerMagSafeMix: return "low-power/MagSafe mix"
        }
    }
}

private struct R4SyntheticHistory {
    var seed: UInt64
    var scenario: R4HistoryScenario
    var now: Date
    var points: [TelemetryPoint]
    var daily: [DailyStat]
    var snapshots: [BatterySnapshot]
    var lowPower: Bool
    var magSafe: Bool
}

private enum R4SyntheticHistoryGenerator {
    static func make(seed: UInt64) -> R4SyntheticHistory {
        var rng = SplitMix64(state: seed)
        let scenario = R4HistoryScenario.allCases[Int(seed % UInt64(R4HistoryScenario.allCases.count))]
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "Europe/Lisbon") ?? .current
        let defaultNow = Date(timeIntervalSince1970: 1_797_728_800) // 2026-12-13, fixed evidence clock
        let now: Date
        if scenario == .dst {
            now = calendar.date(from: DateComponents(year: 2026, month: 4, day: 1, hour: 12)) ?? defaultNow
        } else {
            now = defaultNow.addingTimeInterval(Double(rng.int(0..<3600)))
        }
        let lowPower = scenario == .lowPowerMagSafeMix ? rng.int(0..<2) == 0 : rng.int(0..<100) < 8
        let magSafe = scenario == .lowPowerMagSafeMix ? rng.int(0..<2) == 0 : rng.int(0..<100) < 15
        let points = telemetry(seed: seed, scenario: scenario, now: now, lowPower: lowPower, magSafe: magSafe)
        let daily = dailyRows(seed: seed, scenario: scenario, now: now, calendar: calendar)
        return R4SyntheticHistory(seed: seed, scenario: scenario, now: now, points: points, daily: daily,
                                  snapshots: snapshots(points: points, scenario: scenario), lowPower: lowPower, magSafe: magSafe)
    }

    private static func telemetry(seed: UInt64, scenario: R4HistoryScenario, now: Date, lowPower: Bool, magSafe: Bool) -> [TelemetryPoint] {
        var rng = SplitMix64(state: seed ^ 0xA53A_9D01)
        let count: Int
        switch scenario {
        case .pluggedForWeeks: count = rng.int(90..<180)
        case .yearLongDailyStore: count = rng.int(35..<90)
        default: count = rng.int(55..<240)
        }
        let span: TimeInterval
        switch scenario {
        case .pluggedForWeeks: span = Double(rng.int(14..<28)) * 86400
        case .dst: span = 72 * 3600
        default: span = Double(rng.int(8..<42)) * 3600
        }
        var time = now.addingTimeInterval(-span)
        var usedTimestamps = Set<TimeInterval>()
        var percent = 20 + rng.double() * 65
        var health = 78 + rng.double() * 20
        var cycles = rng.int(0..<900)
        var rows: [TelemetryPoint] = []
        rows.reserveCapacity(count + 12)
        for index in 0..<count {
            var step = max(45, span / Double(count))
            switch scenario {
            case .flappingAdapter:
                step = 60 // the hostile plug/unplug-every-minute shape exactly
            case .longGapsRestarts:
                if index % max(8, count / 5) == 0 && index > 0 { step += Double(rng.int(3..<30)) * 3600 }
            case .sleepWake:
                if index % 9 == 4 { step += 8 * 3600 }
            case .clockJumps:
                if rng.int(0..<100) < 12 { step -= Double(rng.int(120..<7200)) } // backwards correction
                if rng.int(0..<100) < 8 { step += Double(rng.int(900..<14400)) } // forwards correction
            default:
                if rng.int(0..<100) < 7 { step += Double(rng.int(240..<2400)) }
            }
            // Clock jumps make rows out of order, but independent rows still get distinct
            // instants. Exact-colliding rows with different content are genuinely ambiguous
            // evidence; production resolves those by arrival order, so they are outside the
            // order-independence property rather than silently re-randomized here.
            var candidate = time.addingTimeInterval(step)
            var collisionAdjustment = 0.0
            while usedTimestamps.contains(candidate.timeIntervalSinceReferenceDate) {
                collisionAdjustment += 0.001
                candidate = time.addingTimeInterval(step + collisionAdjustment)
            }
            time = candidate
            usedTimestamps.insert(time.timeIntervalSinceReferenceDate)

            let plugged: Bool
            switch scenario {
            case .flappingAdapter: plugged = index % 2 == 0
            case .pluggedForWeeks: plugged = true
            case .alwaysOnBattery: plugged = false
            case .clockJumps, .sleepWake, .longGapsRestarts: plugged = rng.int(0..<100) < 72
            default: plugged = rng.int(0..<100) < 55
            }
            let charging = plugged && percent < 99 && rng.int(0..<100) < 82
            var watts: Double
            if charging {
                watts = 8 + rng.double() * (magSafe ? 20 : 42)
                if lowPower { watts *= 0.55 + rng.double() * 0.25 }
                percent = min(100, percent + watts / Double(rng.int(35..<70)))
            } else if plugged {
                watts = rng.int(0..<100) < 70 ? 0 : -0.2 - rng.double() * 3
                percent = max(0, percent - rng.double() * 0.15)
            } else {
                watts = -(4 + rng.double() * (lowPower ? 9 : 22))
                percent = max(0, percent + watts / Double(rng.int(45..<95)))
            }
            var systemWatts: Double? = lowPower ? 3 + rng.double() * 9 : 6 + rng.double() * 28
            if rng.int(0..<100) < 18 { systemWatts = nil }
            if rng.int(0..<100) < 3 { watts = 0.101 + rng.double() * 0.03 } // tiny measured rates exercise the cap
            health = max(45, min(100, health - rng.double() * 0.002))
            if plugged && rng.int(0..<100) < 30 { cycles += rng.int(0..<2) }

            if scenario == .corruptValues {
                switch rng.int(0..<100) {
                case 0..<5: percent = .nan
                case 5..<9: percent = -Double(rng.int(1..<100))
                case 9..<13: percent = 101 + rng.double() * 300
                default: break
                }
                switch rng.int(0..<100) {
                case 0..<4: watts = .nan
                case 4..<7: watts = .infinity
                case 7..<10: watts = -1_000 - rng.double() * 10_000
                default: break
                }
                if rng.int(0..<100) < 5 { systemWatts = .nan }
                if rng.int(0..<100) < 4 { systemWatts = -rng.double() * 30 }
                if rng.int(0..<100) < 5 { health = .nan }
                if rng.int(0..<100) < 3 { health = -rng.double() * 20 }
                if rng.int(0..<100) < 3 { health = 101 + rng.double() * 150 }
                if rng.int(0..<100) < 4 { cycles = -rng.int(1..<1000) }
            }

            rows.append(TelemetryPoint(time: time, percent: percent, temperature: temperatureValue(scenario: scenario, rng: &rng),
                                       batteryWatts: watts, systemWatts: systemWatts,
                                       batteryWattsAvailable: rng.int(0..<100) < 94,
                                       health: rng.int(0..<100) < 18 ? nil : health,
                                       cycles: rng.int(0..<100) < 16 ? nil : cycles,
                                       healthAvailable: rng.int(0..<100) < 92,
                                       cyclesAvailable: rng.int(0..<100) < 92,
                                       plugged: rng.int(0..<100) < 10 ? nil : plugged))
            if (scenario == .clockJumps || scenario == .corruptValues || rng.int(0..<100) < 3), let duplicate = rows.last {
                rows.append(duplicate) // exact duplicate evidence must collapse deterministically
            }
        }
        if scenario == .clockJumps || scenario == .corruptValues {
            // Stored/restored order is transport order, not measurement order. Derivations must normalize it.
            R4SyntheticHistoryGeneratorShuffler.shuffle(&rows, rng: &rng)
        }
        return rows
    }

    private static func temperatureValue(scenario: R4HistoryScenario, rng: inout SplitMix64) -> Double? {
        if rng.int(0..<100) < 22 { return nil }
        if scenario == .corruptValues {
            switch rng.int(0..<100) {
            case 0..<5: return .nan
            case 5..<9: return -30 - rng.double() * 20
            case 9..<13: return 101 + rng.double() * 100
            default: break
            }
        }
        return 18 + rng.double() * 29
    }

    private static func dayKey(_ date: Date, calendar: Calendar) -> String {
        let parts = calendar.dateComponents([.year, .month, .day], from: date)
        return String(format: "%04d-%02d-%02d", parts.year ?? 0, parts.month ?? 0, parts.day ?? 0)
    }

    private static func dailyRows(seed: UInt64, scenario: R4HistoryScenario, now: Date, calendar: Calendar) -> [DailyStat] {
        var rng = SplitMix64(state: seed ^ 0xD417_E5E0)
        let days = scenario == .yearLongDailyStore ? rng.int(360..<380) : rng.int(18..<130)
        let design = rng.int(4_200..<5_600)
        var capacity = Double(design) * (scenario == .degraded ? 0.91 : 0.98)
        var healthCapacity = capacity
        var cycles = rng.int(0..<700)
        var rows: [DailyStat] = []
        rows.reserveCapacity(days)
        for offset in stride(from: days - 1, through: 0, by: -1) {
            guard let date = calendar.date(byAdding: .day, value: -offset, to: now) else { continue }
            // Missing days are part of real multi-year evidence; a year-long store is dense but not perfect.
            if rng.int(0..<100) < (scenario == .yearLongDailyStore ? 4 : 10) { continue }
            let decline = scenario == .degraded ? 0.35 + rng.double() * 0.8 : 0.01 + rng.double() * 0.08
            capacity = max(Double(design) * 0.45, capacity - decline + (rng.double() - 0.5) * 3)
            healthCapacity = capacity
            var health = healthCapacity / Double(design) * 100
            cycles += rng.int(0..<100) < 55 ? rng.int(0..<3) : 0
            var measured = DailyStat.Measurement.allCases
            if rng.int(0..<100) < 16 {
                measured = measured.filter { field in
                    switch field {
                    case .health: return rng.int(0..<100) < 78
                    case .capacity: return rng.int(0..<100) < 78
                    case .cycles: return rng.int(0..<100) < 84
                    case .designCapacity: return rng.int(0..<100) < 88
                    }
                }
            }
            var storedCapacity = Int(capacity.rounded())
            var storedDesign = design
            var storedCycles = cycles
            if scenario == .corruptValues {
                if rng.int(0..<100) < 5 { health = .nan }
                if rng.int(0..<100) < 3 { health = -rng.double() * 30 }
                if rng.int(0..<100) < 3 { health = 120 + rng.double() * 150 }
                if rng.int(0..<100) < 4 { storedCapacity = -rng.int(1..<2000) }
                if rng.int(0..<100) < 3 { storedDesign = 0 }
                if rng.int(0..<100) < 3 { storedCycles = -rng.int(1..<1000) }
            }
            rows.append(DailyStat(day: dayKey(date, calendar: calendar), health: health, capacity: storedCapacity,
                                  cycles: storedCycles, designCapacity: storedDesign, measured: measured))
        }
        if scenario == .clockJumps || scenario == .corruptValues { R4SyntheticHistoryGeneratorShuffler.shuffle(&rows, rng: &rng) }
        return rows
    }

    private static func snapshots(points: [TelemetryPoint], scenario: R4HistoryScenario) -> [BatterySnapshot] {
        guard !points.isEmpty else { return [] }
        var result: [BatterySnapshot] = []
        let strideCount = max(1, points.count / 24)
        for index in stride(from: 0, to: points.count, by: strideCount) {
            let point = points[index]
            var snapshot = BatterySnapshot()
            snapshot.available = scenario == .corruptValues ? index % 11 != 0 : true
            snapshot.percent = point.percent.isFinite ? Int(point.percent.rounded()) : 0
            snapshot.capacity = scenario == .corruptValues && index % 13 == 0 ? 0 : 5_000
            snapshot.rawMaximumCapacity = snapshot.capacity
            snapshot.design = scenario == .corruptValues && index % 17 == 0 ? 0 : 5_500
            snapshot.voltage = scenario == .corruptValues && index % 19 == 0 ? 0 : 11.4 + Double(index % 9) * 0.13
            snapshot.watts = point.batteryWatts
            snapshot.systemWatts = point.systemWatts
            snapshot.currentAmps = snapshot.voltage > 0 && point.batteryWatts.isFinite ? point.batteryWatts / snapshot.voltage : nil
            snapshot.plugged = point.plugged ?? (point.batteryWatts > 1)
            snapshot.sourceKnown = point.plugged != nil
            snapshot.charging = point.batteryWatts > 1
            snapshot.chargingKnown = true
            snapshot.full = snapshot.percent == 100
            snapshot.cycles = point.cycles ?? 0
            snapshot.cycleCountAvailable = point.cycles != nil
            result.append(snapshot)
        }
        return result
    }

}

@MainActor func swarmNumberHonestyPropertyChecks() {
    let historyCount = 3_000
    let temp = FileManager.default.temporaryDirectory.appendingPathComponent("cg-r4-number-properties-\(UUID().uuidString)")
    try? FileManager.default.createDirectory(at: temp, withIntermediateDirectories: true)
    defer { try? FileManager.default.removeItem(at: temp) }
    let runtimeHistory = TelemetryHistory(file: temp.appendingPathComponent("telemetry.json"))
    let capText = CopyText.tr("more than 24 hours")
    let capMinutes = BatteryTimeCalculation.presentationCapMinutes

    var failuresByProperty: [String: String] = [:]
    func record(_ property: String, _ ok: Bool, _ detail: @autoclosure () -> String) {
        guard !ok, failuresByProperty[property] == nil else { return }
        failuresByProperty[property] = detail()
    }
    func nearlyEqual(_ left: Double, _ right: Double, tolerance: Double = 0.000_001) -> Bool {
        left == right || abs(left - right) <= tolerance
    }
    func shuffled<T>(_ input: [T], seed: UInt64) -> [T] {
        var copy = input
        var rng = SplitMix64(state: seed)
        R4SyntheticHistoryGeneratorShuffler.shuffle(&copy, rng: &rng)
        return copy
    }
    func withExactDuplicates(_ input: [TelemetryPoint], seed: UInt64) -> [TelemetryPoint] {
        guard !input.isEmpty else { return input }
        var rng = SplitMix64(state: seed ^ 0xD0D1CA7E)
        var output = input
        for _ in 0..<min(8, input.count) {
            output.append(input[rng.int(0..<input.count)])
        }
        R4SyntheticHistoryGeneratorShuffler.shuffle(&output, rng: &rng)
        return output
    }

    // Availability flags are measurement evidence, not presentation metadata. Positive watts whose
    // operands were absent cannot infer a plug state, a charge rate, or a session average.
    do {
        let unavailable = (0..<6).map { minute in
            TelemetryPoint(time: Date(timeIntervalSince1970: 1_797_728_800).addingTimeInterval(TimeInterval(minute - 6) * 60),
                           percent: 50, temperature: nil, batteryWatts: 30, systemWatts: nil,
                           batteryWattsAvailable: false, health: nil, cycles: nil,
                           healthAvailable: false, cyclesAvailable: false, plugged: nil)
        }
        expect(InsightsMath.plugState(unavailable[0]) == nil,
               "R4 numbers: unavailable positive watts cannot infer a plugged state")
        expect(InsightsMath.measuredChargeRate(unavailable, capacity: 5_000, voltage: 12, window: 600, now: Date(timeIntervalSince1970: 1_797_728_800)) == nil,
               "R4 numbers: unavailable positive watts cannot manufacture a measured charge rate")
        expect(InsightsMath.sessions(unavailable, now: Date(timeIntervalSince1970: 1_797_728_800)).isEmpty,
               "R4 numbers: unavailable positive watts cannot manufacture a charging session")
    }

    // Named minimal corrupt-measurement regressions reduced from seed 10747906: a corrupt level
    // cannot become negative/NaN session precision or exposure weight, and corrupt daily fields do
    // not become decline evidence or exported numbers merely because a legacy measured flag exists.
    do {
        let start = Date(timeIntervalSince1970: 1_797_728_800)
        func point(_ offset: TimeInterval, percent: Double) -> TelemetryPoint {
            TelemetryPoint(time: start.addingTimeInterval(offset), percent: percent, batteryWatts: 8, batteryWattsAvailable: true, plugged: true)
        }
        let corruptSessions = InsightsMath.sessions([point(0, percent: 50), point(600, percent: .nan)], now: start.addingTimeInterval(900))
        let corruptExposure = InsightsMath.exposure([point(0, percent: .nan), point(900, percent: 60)], limit: 80, now: start.addingTimeInterval(900))
        expect(corruptSessions.allSatisfy { session in
            [session.startPercent, session.endPercent].compactMap { $0 }.allSatisfy { $0.isFinite && (0...100).contains($0) }
        } && (corruptExposure == nil || corruptExposure!.averageLevel.isFinite),
               "R4 numbers: corrupt percent cannot manufacture session precision or exposure weight")

        let corruptDay = DailyStat(day: "2026-12-13", health: -5, capacity: -100, cycles: -2, designCapacity: 0, measured: DailyStat.Measurement.allCases)
        let dailyCSV = InsightsMath.dailyCSV([corruptDay])
        expect(InsightsMath.capacityTrend([corruptDay], now: start).reason != nil
               && InsightsMath.cycleTrend([corruptDay], now: start).reason != nil
               && dailyCSV.contains("2026-12-13,,,,,none"),
               "R4 numbers: corrupt measured flags cannot manufacture decline evidence or exported precision")

        let corruptCSV = InsightsMath.telemetryCSV([TelemetryPoint(time: start, percent: .nan, temperature: .infinity, batteryWatts: 20, systemWatts: -4, batteryWattsAvailable: false, health: 120, cycles: -1, plugged: true)])
        let corruptFields = corruptCSV.split(separator: "\n").last.map { $0.split(separator: ",", omittingEmptySubsequences: false).map(String.init) } ?? []
        expect(corruptFields.count == 8 && [1, 2, 3, 4, 6, 7].allSatisfy { corruptFields[$0].isEmpty } && corruptFields[5] == "1",
               "R4 numbers: telemetry CSV exports corrupt/unavailable values as blanks")

        let clean = [point(0, percent: 40), point(300, percent: 45), point(600, percent: 50)]
        let duplicated = [clean[0], clean[1], clean[0], clean[2]]
        expect(InsightsMath.exposure(clean, limit: 80, now: start.addingTimeInterval(600)) == InsightsMath.exposure(duplicated, limit: 80, now: start.addingTimeInterval(600))
               && InsightsMath.sessions(clean, now: start.addingTimeInterval(600)) == InsightsMath.sessions(duplicated, now: start.addingTimeInterval(600)),
               "R4 numbers: exact duplicate rows cannot count twice in exposure or sessions")
    }

    // Generator sanity: consecutive seeds cover every required scenario, the hostile adapter case
    // really flaps once per minute, and the year-long case really carries a year of daily rows.
    do {
        var seen: Set<R4HistoryScenario> = []
        var flappingSteps: [TimeInterval] = []
        var yearRows = 0
        var yearSpan = 0
        for offset in 0..<R4HistoryScenario.allCases.count {
            let fixture = R4SyntheticHistoryGenerator.make(seed: UInt64(0xA40000 + offset))
            seen.insert(fixture.scenario)
            if fixture.scenario == .flappingAdapter {
                let uniqueChronology = TelemetryChronology.normalized(fixture.points)
                flappingSteps = zip(uniqueChronology, uniqueChronology.dropFirst()).map { $0.1.time.timeIntervalSince($0.0.time) }
            }
            if fixture.scenario == .yearLongDailyStore {
                yearRows = fixture.daily.count
                if let first = fixture.daily.first, let last = fixture.daily.last {
                    yearSpan = DailyStat.dayOffset(last.day, from: first.day) ?? 0
                }
            }
        }
        expect(seen.count == R4HistoryScenario.allCases.count,
               "R4 generator: seeds cover healthy/degraded/gap/flap/plugged/battery/sleep/clock/DST/year/corrupt/power-mode scenarios")
        expect(!flappingSteps.isEmpty && flappingSteps.allSatisfy { abs($0 - 60) < 0.000_001 },
               "R4 generator: flapping adapter history plugs and unplugs every minute")
        expect(yearRows >= 330 && yearSpan >= 360,
               "R4 generator: year-long daily store spans at least 360 days with a dense row count")
    }

    // Named minimal restore regression: the first full event survives a restart unchanged when the
    // same held-full state is observed again, while a real discharge/refill is a new event.
    do {
        let file = temp.appendingPathComponent("named-milestones.json")
        var full = BatterySnapshot()
        full.available = true; full.percent = 100; full.full = true; full.charging = false; full.watts = 0.8
        let start = Date().addingTimeInterval(-600)
        let first = BatteryMilestones(url: file)
        first.observe(full, now: start)
        let restored = BatteryMilestones(url: file)
        restored.observe(full, now: start.addingTimeInterval(60))
        let stable = restored.lastFullCharge == start
        var below = full
        below.percent = 90; below.full = false; below.watts = -4
        restored.observe(below, now: start.addingTimeInterval(120))
        restored.observe(full, now: start.addingTimeInterval(180))
        expect(stable && restored.lastFullCharge == start.addingTimeInterval(180),
               "R4 numbers: restored saturation is idempotent and only a genuine refill moves the milestone")
    }

    for masterSeed in [UInt64(0xA40000), UInt64(0xB51E00)] {
    for index in 0..<historyCount {
        let actualSeed = masterSeed &+ UInt64(index)
        let fixture = R4SyntheticHistoryGenerator.make(seed: actualSeed)
        let label = "master \(String(format: "%06x", masterSeed)) seed \(actualSeed) \(fixture.scenario.name)"

        // 1. Every presented measured time estimate is positive, bounded and explicitly capped.
        var estimateBounded = true
        runtimeHistory.points = fixture.points
        for snapshot in fixture.snapshots {
            if let estimate = BatteryTimeCalculation.estimate(snapshot: snapshot, targetLimit: 80) {
                let live = BatteryTimeCalculationCopy.liveText(estimate, targetLimit: 80)
                let menu = BatteryTimeCalculationCopy.menuText(estimate)
                if estimate.minutes < 1 || estimate.minutes > capMinutes
                    || (estimate.cappedAtPresentationLimit && (!live.contains(capText) || !menu.contains(">24h")))
                    || (!estimate.cappedAtPresentationLimit && live.contains(capText)) {
                    estimateBounded = false
                    break
                }
            }
            let runtime = runtimeHistory.runtimeEstimate(snapshot: snapshot, averagingMinutes: 0, now: fixture.now)
            if case .hours(let hours, _) = runtime {
                let duration = BatteryRuntimeEstimateCopy.duration(hours)
                if !hours.isFinite || hours < 0 || (hours * 60 > Double(capMinutes) && duration != capText) {
                    estimateBounded = false
                    break
                }
            }
        }
        record("bounded estimates", estimateBounded, "\(label): a measured estimate escaped the 24-hour honesty bound")

        // 2. At constant measured power, time-to-empty is nondecreasing with level and
        // time-to-limit is nonincreasing as the level approaches the target.
        var monotonic = true
        let capacity = 4_500 + index % 900
        let voltage = 11.2 + Double(index % 17) * 0.1
        let dischargeWatts = 4 + Double(index % 23) * 0.37
        let chargeWatts = 9 + Double(index % 19) * 0.71
        var previousRuntime: Int?
        var previousCharge: Int?
        for percent in 0...100 {
            var snapshot = BatterySnapshot()
            snapshot.available = true; snapshot.percent = percent; snapshot.capacity = capacity; snapshot.rawMaximumCapacity = capacity
            snapshot.design = 5_500; snapshot.voltage = voltage; snapshot.sourceKnown = true; snapshot.chargingKnown = true
            snapshot.plugged = false; snapshot.charging = false; snapshot.systemWatts = dischargeWatts
            if let estimate = BatteryTimeCalculation.estimate(snapshot: snapshot, targetLimit: 80), estimate.kind == .runtimeOnBattery {
                if let previousRuntime, estimate.minutes < previousRuntime { monotonic = false; break }
                previousRuntime = estimate.minutes
            }
            snapshot.plugged = true; snapshot.charging = true; snapshot.systemWatts = nil
            snapshot.watts = chargeWatts; snapshot.currentAmps = chargeWatts / voltage
            if percent < 80, let estimate = BatteryTimeCalculation.estimate(snapshot: snapshot, targetLimit: 80), estimate.kind == .chargingToLimit {
                if let previousCharge, estimate.minutes > previousCharge { monotonic = false; break }
                previousCharge = estimate.minutes
            }
        }
        record("monotonic estimates", monotonic, "\(label): constant-power time estimates moved the wrong way with level")

        // 3. Health percentages are bounded; a flat/rising capacity record never becomes a
        // decline projection. Measurement increases are evidence/recalibration, not extra wear.
        var healthHonest = true
        for snapshot in fixture.snapshots where snapshot.available {
            if !(0...100).contains(snapshot.maximumHealth) { healthHonest = false; break }
        }
        for row in fixture.daily {
            if let health = row.measuredHealth, !health.isFinite || !(0...100).contains(health) { healthHonest = false; break }
            if let capacity = row.measuredCapacity, !(1...30_000).contains(capacity) { healthHonest = false; break }
            if let cycles = row.measuredCycles, !(0...10_000).contains(cycles) { healthHonest = false; break }
            if let design = row.measuredDesignCapacity, !(1...30_000).contains(design) { healthHonest = false; break }
        }
        var risingRows: [DailyStat] = []
        for day in 0..<30 {
            risingRows.append(DailyStat(day: String(format: "2026-10-%02d", day + 1), health: 80, capacity: 4_000 + day * 2,
                                        cycles: 100 + day, designCapacity: 5_000))
        }
        let risingTrend = InsightsMath.capacityTrend(risingRows, now: fixture.now)
        if risingTrend.mAhPerDay < 0 || risingTrend.dateAt80Percent != nil { healthHonest = false }
        let generatedTrend = InsightsMath.capacityTrend(fixture.daily, now: fixture.now)
        if generatedTrend.mAhPerDay < 0 || generatedTrend.dateAt80Percent.map({ !$0.timeIntervalSinceReferenceDate.isFinite || $0 <= fixture.now }) == true { healthHonest = false }
        record("bounded health", healthHonest, "\(label): health escaped 0...100 or rising capacity became decline evidence")

        // 4/5. Exposure is within the wall-clock evidence window, and known plugged + battery
        // time exactly accounts for the recorded time it claims to explain.
        var exposureBounded = true
        var exposureBalanced = true
        if let exposure = InsightsMath.exposure(fixture.points, limit: 80, now: fixture.now) {
            let ordered = TelemetryChronology.normalized(fixture.points)
            if let first = ordered.first {
                let lastEvidence = min(ordered.last?.time ?? fixture.now, fixture.now)
                let wallHours = max(0, lastEvidence.timeIntervalSince(first.time)) / 3600
                exposureBounded = exposure.recordedHours <= wallHours + 0.000_001
                    && exposure.hoursPlugged <= exposure.recordedHours + 0.000_001
                    && exposure.hoursOnBattery <= exposure.recordedHours + 0.000_001
                    && exposure.hoursAtOrAboveLimit <= wallHours + 0.000_001
                    && exposure.averageLevel.isFinite
                exposureBalanced = nearlyEqual(exposure.hoursPlugged + exposure.hoursOnBattery, exposure.recordedHours, tolerance: 0.000_001)
            }
        }
        record("exposure bounded", exposureBounded, "\(label): exposure exceeded its wall-clock evidence or became non-finite")
        record("exposure balanced", exposureBalanced, "\(label): plugged + battery hours did not equal recorded hours")

        // 6. Unit conversions are exact at the conversion boundary: decikelvin→Celsius,
        // Celsius→Fahrenheit display, millivolt/milliamp→watts, and capacity energy Wh in the
        // measured charging-rate conversion.
        var conversions = true
        var unitRng = SplitMix64(state: actualSeed ^ 0xCAFE)
        let rawTemperature = Double(unitRng.int(2_532..<3_400))
        if let celsius = BatterySnapshot.temperatureCelsius(raw: rawTemperature),
           nearlyEqual(celsius, rawTemperature / 10 - 273.15, tolerance: 0.000_000_001) {
            let fahrenheitText = DisplayFormat.temperature(celsius, fahrenheit: true, locale: Locale(identifier: "en_US_POSIX"))
            let expectedFahrenheit = String(format: "%.1f", locale: Locale(identifier: "en_US_POSIX"), celsius * 1.8 + 32) + DisplayFormat.unitSpace + "°F"
            let millivolts = Double(unitRng.int(10_500..<13_000))
            let milliamps = Double(unitRng.int(-8_000..<8_000))
            let parsed = BatterySnapshot.parse(["CurrentCapacity": 50, "Voltage": millivolts, "Amperage": milliamps])
            let expectedWatts = milliamps * millivolts / 1_000_000
            let ratePoints = (0..<6).map { minute in
                TelemetryPoint(time: fixture.now.addingTimeInterval(TimeInterval(minute - 6) * 60), percent: 50, temperature: nil,
                               batteryWatts: 24, systemWatts: nil, batteryWattsAvailable: true, health: nil, cycles: nil,
                               healthAvailable: false, cyclesAvailable: false, plugged: true)
            }
            let expectedRate = 24.0 / (4_800.0 / 1000.0 * 12.0) * 100.0
            conversions = fahrenheitText == expectedFahrenheit
                && nearlyEqual(parsed.watts, expectedWatts, tolerance: 0.000_000_001)
                && InsightsMath.measuredChargeRate(ratePoints, capacity: 4_800, voltage: 12, window: 600, now: fixture.now).map { nearlyEqual($0, expectedRate, tolerance: 0.000_000_001) } == true
        } else {
            conversions = false
        }
        record("unit conversions", conversions, "\(label): C/F, W or Wh conversion was inexact")

        // 7. Chronology-normalized derivations are independent of stored sample order and exact
        // duplicate rows.
        var orderIndependent = true
        let reordered = withExactDuplicates(shuffled(fixture.points, seed: actualSeed), seed: actualSeed)
        let originalExposure = InsightsMath.exposure(fixture.points, limit: 80, now: fixture.now)
        let reorderedExposure = InsightsMath.exposure(reordered, limit: 80, now: fixture.now)
        let originalSessions = InsightsMath.sessions(fixture.points, now: fixture.now)
        let reorderedSessions = InsightsMath.sessions(reordered, now: fixture.now)
        let originalRate = InsightsMath.measuredChargeRate(fixture.points, capacity: 4_800, voltage: 12, window: 3 * 3600, now: fixture.now)
        let reorderedRate = InsightsMath.measuredChargeRate(reordered, capacity: 4_800, voltage: 12, window: 3 * 3600, now: fixture.now)
        let originalCapacityTrend = InsightsMath.capacityTrend(fixture.daily, now: fixture.now)
        let reorderedCapacityTrend = InsightsMath.capacityTrend(shuffled(fixture.daily, seed: actualSeed), now: fixture.now)
        let originalCycleTrend = InsightsMath.cycleTrend(fixture.daily, now: fixture.now)
        let reorderedCycleTrend = InsightsMath.cycleTrend(shuffled(fixture.daily, seed: actualSeed), now: fixture.now)
        orderIndependent = originalExposure == reorderedExposure && originalSessions == reorderedSessions
            && originalRate == reorderedRate && originalCapacityTrend == reorderedCapacityTrend && originalCycleTrend == reorderedCycleTrend
        record("order independence", orderIndependent, "\(label): order or exact duplicates changed a derived number")

        // 8. Pure derivations are idempotent: evaluating the same evidence twice cannot invent
        // a different number.
        let exposureAgain = InsightsMath.exposure(fixture.points, limit: 80, now: fixture.now)
        let sessionsAgain = InsightsMath.sessions(fixture.points, now: fixture.now)
        let rateAgain = InsightsMath.measuredChargeRate(fixture.points, capacity: 4_800, voltage: 12, window: 3 * 3600, now: fixture.now)
        let capacityAgain = InsightsMath.capacityTrend(fixture.daily, now: fixture.now)
        let cyclesAgain = InsightsMath.cycleTrend(fixture.daily, now: fixture.now)
        let idempotent = originalExposure == exposureAgain && originalSessions == sessionsAgain
            && originalRate == rateAgain && originalCapacityTrend == capacityAgain && originalCycleTrend == cyclesAgain
        record("idempotence", idempotent, "\(label): repeated evaluation changed a derived number")

        // 9. Thin evidence produces an explicit uncertainty/unavailable state, never a precise
        // projection. These controlled suffixes are derived from the generated history itself.
        var uncertainty = true
        let onePoint = Array(fixture.points.prefix(1))
        if InsightsMath.exposure(onePoint, limit: 80, now: fixture.now) != nil { uncertainty = false }
        let thinDaily = Array(fixture.daily.prefix(20))
        if InsightsMath.capacityTrend(thinDaily, now: fixture.now).reason == nil { uncertainty = false }
        if InsightsMath.cycleTrend(Array(fixture.daily.prefix(13)), now: fixture.now).reason == nil { uncertainty = false }
        let thinRate = InsightsMath.measuredChargeRate(Array(fixture.points.prefix(3)), capacity: 4_800, voltage: 12, window: 3 * 3600, now: fixture.now)
        if thinRate == nil, InsightsMath.chargePlan(currentPercent: 40, target: 100, by: fixture.now.addingTimeInterval(3_600), ratePercentPerHour: thinRate, now: fixture.now) != nil { uncertainty = false }
        if thinRate != nil { uncertainty = false } // three samples must remain below the six-sample evidence floor
        record("low evidence uncertainty", uncertainty, "\(label): thin evidence produced a precise value instead of an uncertain state")

        // 10. A saturation event already latched before restart is not fired again merely because
        // the restored state is observed repeatedly. A genuinely new discharge/refill may update it.
        var milestoneIdempotent = true
        let milestoneFile = temp.appendingPathComponent("milestones.json")
        try? FileManager.default.removeItem(at: milestoneFile)
        let milestones = BatteryMilestones(url: milestoneFile)
        var full = BatterySnapshot()
        full.available = true; full.percent = 100; full.full = true; full.charging = false; full.watts = 0.8
        let base = Date().addingTimeInterval(-3_600)
        milestones.observe(full, now: base)
        milestones.observe(full, now: base.addingTimeInterval(60))
        guard let firstFull = milestones.lastFullCharge else {
            milestoneIdempotent = false
            record("milestone restore", milestoneIdempotent, "\(label): initial saturation did not latch")
            continue
        }
        let restored = BatteryMilestones(url: milestoneFile)
        restored.observe(full, now: base.addingTimeInterval(120))
        restored.observe(full, now: base.addingTimeInterval(180))
        if restored.lastFullCharge != firstFull { milestoneIdempotent = false }
        record("milestone restore", milestoneIdempotent, "\(label): restored full-charge milestone fired twice")
    }
    }

    let properties = [
        ("bounded estimates", "R4 property: no negative or absurd measured estimate; multi-day values are capped and say more than 24 hours"),
        ("monotonic estimates", "R4 property: time to full/empty is monotonic with level at constant power"),
        ("bounded health", "R4 property: health stays within 0...100 and rising capacity is never invented decline"),
        ("exposure bounded", "R4 property: exposure never exceeds the window's wall-clock evidence"),
        ("exposure balanced", "R4 property: plugged + battery hours equal recorded hours"),
        ("unit conversions", "R4 property: C/F, W and Wh conversions are exact"),
        ("order independence", "R4 property: derivations are independent of sample order and exact duplicates"),
        ("idempotence", "R4 property: repeated derivation over unchanged evidence is idempotent"),
        ("low evidence uncertainty", "R4 property: low-evidence inputs produce explicit uncertainty rather than precise values"),
        ("milestone restore", "R4 property: full-charge milestones never fire twice after restore")
    ]
    for (key, name) in properties {
        if let detail = failuresByProperty[key] {
            expect(false, "\(name) — first failure: \(detail)")
        } else {
            expect(true, "\(name) (\(historyCount * 2) histories across two master seeds)")
        }
    }
}

// Local function nesting cannot capture a type method that does not exist; this tiny namespace
// keeps deterministic shuffling shared by the generator and order-independence property.
private enum R4SyntheticHistoryGeneratorShuffler {
    static func shuffle<T>(_ values: inout [T], rng: inout SplitMix64) {
        guard values.count > 1 else { return }
        for index in stride(from: values.count - 1, through: 1, by: -1) {
            let other = rng.int(0..<(index + 1))
            if other != index { values.swapAt(index, other) }
        }
    }
}
#endif
