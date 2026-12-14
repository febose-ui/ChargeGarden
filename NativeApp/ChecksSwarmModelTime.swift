#if SELF_TEST
import Foundation

// Relay9 swarm model/telemetry checks: pure time, clock and history edge cases. These run in
// the headless harness; they never create an application object, window, status item or view host.

@MainActor func swarmModelTimeChecks() async {
    let base = Date(timeIntervalSinceReferenceDate: 792_000_000)

    // A backwards wall-clock correction must not make a later real read look older than the
    // read before it. The model owns both clocks; ordering has to follow monotonic time while
    // the wall timestamp remains display data.
    do {
        var wall = base
        var uptime: TimeInterval = 1_000
        func reading(_ percent: Int) -> BatterySnapshot {
            var reading = BatterySnapshot()
            reading.available = true
            reading.percent = percent
            reading.capacity = 5_000
            reading.voltage = 12
            return reading
        }
        let reader = ImmediateBatteryReader([reading(50), reading(51), reading(52)])
        let model = BatteryModel(backend: RefusingHelper(), store: StateStore(url: FileManager.default.temporaryDirectory.appendingPathComponent("cg-swarm-time-readout-\(UUID().uuidString)")), startPolling: false,
                                 batteryReader: { await reader.next() }, now: { wall }, monotonicNow: { uptime })
        _ = await model.refreshBatteryReadout(background: false, allowReuse: false)
        wall = wall.addingTimeInterval(-3_600)
        uptime += 10
        _ = await model.refreshBatteryReadout(background: false, allowReuse: false)
        expect(model.battery.percent == 51 && model.readout.hasSuccessfulSample,
               "clock backwards: a later successful read is still accepted")
        // The sample was ten real seconds old, not negative-one-hour old. At a ten-second visible
        // polling interval a further ten real seconds must age it out of the current window even
        // though the wall clock is still behind the original timestamp.
        uptime += 16
        wall = wall.addingTimeInterval(16)
        model.showReadoutForChecks()
        expect(model.readoutStatus(now: wall) == .delayed,
               "clock backwards: freshness follows elapsed monotonic time, not negative wall age")
    }

    // Transition notifications arrive in real-time order. If the wall clock is corrected backwards
    // between two of them, the second transition is still newer and must invalidate prior reads.
    do {
        var readout = BatteryReadout()
        readout.note(.powerSource, at: base)
        let generationAfterFirst = readout.generation
        readout.note(.wake, at: base.addingTimeInterval(-3_600))
        expect(readout.generation == generationAfterFirst + 1 && readout.eventAwaitingRefresh?.kind == .wake,
               "clock backwards: a later wake transition is never dropped for an earlier wall timestamp")
    }

    // Telemetry samples use the wall clock for presentation but monotonic elapsed time for the
    // writer cadence. A backward correction therefore cannot suppress samples until wall time
    // catches up, and the stored array remains time-ordered for binary-search consumers.
    do {
        let temp = FileManager.default.temporaryDirectory.appendingPathComponent("cg-swarm-telemetry-time-\(UUID().uuidString)")
        try? FileManager.default.createDirectory(at: temp, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: temp) }
        let history = TelemetryHistory(file: temp.appendingPathComponent("telemetry.json"))
        func snapshot(_ percent: Int) -> BatterySnapshot {
            var reading = BatterySnapshot()
            reading.available = true
            reading.percent = percent
            reading.capacity = 5_000
            reading.voltage = 12
            return reading
        }
        history.append(snapshot(50), minimumSpacing: 5, at: base, monotonic: 1_000)
        history.append(snapshot(51), minimumSpacing: 5, at: base.addingTimeInterval(10), monotonic: 1_010)
        history.append(snapshot(52), minimumSpacing: 5, at: base.addingTimeInterval(-3_590), monotonic: 1_020)
        expect(history.points.count == 3, "clock backwards: telemetry keeps sampling by elapsed time")
        expect(zip(history.points, history.points.dropFirst()).allSatisfy { $0.time <= $1.time },
               "clock backwards: telemetry history remains time-ordered")
    }

    // Saved/imported history can contain duplicated rows or rows out of order. Recovery keeps one
    // row per timestamp in timestamp order; duplicate evidence must not count twice in a measured
    // averaging window, because that would manufacture a rate the battery never sustained.
    do {
        let t0 = base, t1 = base.addingTimeInterval(60), t2 = base.addingTimeInterval(120)
        func point(_ time: Date, _ percent: Double, _ watts: Double) -> TelemetryPoint {
            TelemetryPoint(time: time, percent: percent, temperature: nil, batteryWatts: watts, systemWatts: nil,
                           batteryWattsAvailable: true, health: nil, cycles: nil, plugged: false)
        }
        let rows = [point(t1, 70, -20), point(t0, 71, -10), point(t1, 70, -20), point(t2, 69, -30)]
        let data = (try? JSONEncoder().encode(rows)) ?? Data()
        expect(!data.isEmpty, "duplicated history fixture encodes")
        let recovered = TelemetryHistory.savedPoints(from: data, now: base.addingTimeInterval(180))
        expect(recovered.count == 3 && zip(recovered, recovered.dropFirst()).allSatisfy { $0.time < $1.time },
               "duplicated/out-of-order history is recovered once in timestamp order")
        let rates = BatteryTimeCalculation.rates(points: recovered, windowMinutes: 15, now: base.addingTimeInterval(180))
        expect(rates.powerSamples == 3 && abs((rates.consumptionWatts ?? 0) - 20) < 0.001,
               "duplicated telemetry does not count twice in the measured estimate")
    }

    // Analysis entry points are safe even when handed evidence in arrival order rather than wall
    // order (for example a clock correction between samples). No session may end before it starts.
    do {
        func point(_ offset: TimeInterval, _ plugged: Bool) -> TelemetryPoint {
            TelemetryPoint(time: base.addingTimeInterval(offset), percent: 70, temperature: nil, batteryWatts: plugged ? 20 : -8,
                           systemWatts: nil, batteryWattsAvailable: true, health: nil, cycles: nil, plugged: plugged)
        }
        let arrivalOrder = [point(600, true), point(0, true), point(120, false)]
        let sessions = InsightsMath.sessions(arrivalOrder, now: base.addingTimeInterval(900))
        expect(sessions.allSatisfy { session in session.end.map { $0 >= session.start } ?? true },
               "out-of-order samples never create a charging session ending before it starts")
        let exposure = InsightsMath.exposure(arrivalOrder, limit: 80, now: base.addingTimeInterval(900))
        expect(exposure == nil || (exposure!.hoursPlugged >= 0 && exposure!.hoursOnBattery >= 0 && exposure!.recordedHours >= 0),
               "out-of-order samples never create negative exposure")
    }

    // Europe/Lisbon autumn-back days are 25 hours long. A thirty-calendar-day insights window
    // must still include its boundary day; measuring the window as exactly 30×86,400 seconds
    // drops that day after the clocks fall back.
    do {
        var lisbon = Calendar(identifier: .gregorian)
        lisbon.timeZone = TimeZone(identifier: "Europe/Lisbon")!
        lisbon.locale = Locale(identifier: "en_US_POSIX")
        func day(_ year: Int, _ month: Int, _ day: Int, hour: Int = 0) -> Date {
            lisbon.date(from: DateComponents(year: year, month: month, day: day, hour: hour))!
        }
        func key(_ date: Date) -> String {
            let formatter = DateFormatter()
            formatter.calendar = lisbon
            formatter.timeZone = lisbon.timeZone
            formatter.locale = Locale(identifier: "en_US_POSIX")
            formatter.dateFormat = "yyyy-MM-dd"
            return formatter.string(from: date)
        }
        var entries: [DailyStat] = []
        var cursor = day(2026, 9, 26)
        let end = day(2026, 10, 26)
        while cursor <= end {
            entries.append(DailyStat(day: key(cursor), health: 90, capacity: 4_500, cycles: 100, designCapacity: 5_000))
            cursor = lisbon.date(byAdding: .day, value: 1, to: cursor)!
        }
        let trend = InsightsMath.healthWindowTrend(entries, windowDays: 30, now: end, calendar: lisbon)
        expect(trend.measuredDays == entries.count,
               "DST autumn-back: a calendar-day health window includes the boundary day")
    }

    // Periodic history persistence is writer cadence, not wall-clock arithmetic. After a
    // backwards correction ten real minutes still trigger the batch write.
    do {
        let temp = FileManager.default.temporaryDirectory.appendingPathComponent("cg-swarm-telemetry-save-\(UUID().uuidString)")
        try? FileManager.default.createDirectory(at: temp, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: temp) }
        let file = temp.appendingPathComponent("telemetry.json")
        let history = TelemetryHistory(file: file)
        var snapshot = BatterySnapshot()
        snapshot.available = true
        snapshot.percent = 64
        snapshot.capacity = 5_000
        snapshot.voltage = 12
        let startUptime = ProcessInfo.processInfo.systemUptime
        let wall = Date()
        history.append(snapshot, minimumSpacing: 5, at: wall, monotonic: startUptime)
        snapshot.percent = 63
        history.append(snapshot, minimumSpacing: 5, at: wall.addingTimeInterval(-1_800), monotonic: startUptime + 601)
        var wrote = false
        for _ in 0..<200 {
            if let data = try? Data(contentsOf: file), !data.isEmpty { wrote = true; break }
            try? await Task.sleep(nanoseconds: 10_000_000)
        }
        expect(wrote, "clock backwards: ten real minutes still trigger telemetry persistence")
    }

    // A future milestone left by a clock jump is uncertain evidence, not an observed fact. It is
    // hidden rather than displayed as a real future full charge after the clock is corrected.
    do {
        let temp = FileManager.default.temporaryDirectory.appendingPathComponent("cg-swarm-milestone-\(UUID().uuidString)")
        try? FileManager.default.createDirectory(at: temp, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: temp) }
        let file = temp.appendingPathComponent("milestones.json")
        let future = Date().addingTimeInterval(3_600)
        let object: [String: Any] = ["lastFullCharge": future.timeIntervalSinceReferenceDate, "saturated": false]
        if let data = try? JSONSerialization.data(withJSONObject: object) { try? data.write(to: file) }
        let milestones = BatteryMilestones(url: file)
        expect(milestones.lastFullCharge == nil,
               "clock forwards: a future full-charge milestone is unknown, not an observed future event")
    }

}
#endif
