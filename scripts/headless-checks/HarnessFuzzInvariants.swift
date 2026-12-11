import Foundation
import SwiftUI
import AppKit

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
    let liveAdapterTelemetry = BatterySnapshot.parse(["ExternalConnected": true,
                                                      "PowerTelemetryData": ["SystemPowerIn": 13636, "SystemVoltageIn": 20069, "SystemCurrentIn": 679, "SystemLoad": 13636],
                                                      "AdapterDetails": ["AdapterVoltage": 20000, "Current": 3400, "Watts": 68]])
    expect(abs(liveAdapterTelemetry.adapterVoltage - 20.069) < 0.0001 && abs(liveAdapterTelemetry.adapterCurrent - 0.679) < 0.0001
           && abs((liveAdapterTelemetry.adapterWatts ?? 0) - 13.636) < 0.0001 && liveAdapterTelemetry.adapterMaxWatts == 68,
           "live adapter voltage and current come from telemetry, not the contract ceiling")
    let liveImpliedPower = liveAdapterTelemetry.adapterVoltage * liveAdapterTelemetry.adapterCurrent
    expect(abs(liveImpliedPower - (liveAdapterTelemetry.adapterWatts ?? 0)) < 0.02,
           "live adapter volts, amps and watts agree within telemetry rounding")
    let contractOnlyAdapter = BatterySnapshot.parse(["ExternalConnected": true, "AdapterDetails": ["AdapterVoltage": 20000, "Current": 3400, "Watts": 68]])
    expect(contractOnlyAdapter.adapterVoltage == 0 && contractOnlyAdapter.adapterCurrent == 0 && contractOnlyAdapter.adapterWatts == nil
           && contractOnlyAdapter.adapterMaxWatts == 68 && contractOnlyAdapter.physicalAdapter,
           "the adapter contract ceiling is not presented as a live measurement")
    let pairOnlyAdapter = BatterySnapshot.parse(["ExternalConnected": true, "PowerTelemetryData": ["SystemVoltageIn": 20069, "SystemCurrentIn": 679]])
    expect(abs((pairOnlyAdapter.adapterWatts ?? 0) - 13.626851) < 0.0001,
           "live adapter power falls back to measured volts times amps when the power key is absent")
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
                                            "SystemVoltageIn": numbers[rng.int(0..<numbers.count)],
                                            "SystemCurrentIn": numbers[rng.int(0..<numbers.count)],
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
