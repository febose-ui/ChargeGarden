#if SELF_TEST
import Foundation
import AppKit
import SwiftUI

// One measured-consumption rule is shared by the live snapshot, history and the
// battery-only estimate. A finite positive SystemLoad wins; otherwise only a finite
// signed discharge counts. Positive battery watts are charge power, not consumption.
func estimateSnapshot(percent: Int = 80, capacity: Int = 5000, voltage: Double = 12,
                      watts: Double, systemWatts: Double? = nil,
                      charging: Bool = false, plugged: Bool = false,
                      available: Bool = true) -> BatterySnapshot {
    var snapshot = BatterySnapshot()
    snapshot.available = available
    snapshot.percent = percent
    snapshot.capacity = capacity
    snapshot.voltage = voltage
    snapshot.watts = watts
    snapshot.systemWatts = systemWatts
    snapshot.charging = charging
    snapshot.plugged = plugged
    return snapshot
        }

extension NativeCheckContext {
    func runRuntimeEstimateChecks() async throws {
        let fixtures = try await runtimeEstimateMathChecks()
        try await runtimeEstimateFreshnessChecks(fixtures: fixtures)
    }

    @discardableResult
    func runtimeEstimateMathChecks() async throws -> (now: Date, snapshot: BatterySnapshot, empty: TelemetryHistory, average: TelemetryHistory, currentEstimate: BatteryRuntimeEstimate, averageSnapshot: BatterySnapshot) {
        // One measured-consumption rule is shared by the live snapshot, history and the
        // battery-only estimate. A finite positive SystemLoad wins; otherwise only a finite
        // signed discharge counts. Positive battery watts are charge power, not consumption.
        let liveDischarge = estimateSnapshot(watts: -20)
        check(liveDischarge.consumptionWatts == 20, "A finite signed discharge is measured consumption")
        let livePositive = estimateSnapshot(watts: 20, plugged: true)
        check(livePositive.consumptionWatts == nil, "Positive watts while plugged but not charging is charge power, not consumption")
        let liveCharging = estimateSnapshot(watts: 20, charging: true, plugged: true)
        check(liveCharging.consumptionWatts == nil, "Charging without SystemLoad has no measured consumption")
        let liveChargingLoad = estimateSnapshot(watts: 20, systemWatts: 12, charging: true, plugged: true)
        check(liveChargingLoad.consumptionWatts == 12, "A measured SystemLoad is consumption while charging")
        let liveHoldingLoad = estimateSnapshot(watts: 20, systemWatts: 12, charging: false, plugged: true)
        check(liveHoldingLoad.consumptionWatts == 12, "A measured SystemLoad is consumption while holding charge; positive battery watts are ignored")
        let liveContradictoryLoad = estimateSnapshot(watts: -5, systemWatts: 20, charging: true, plugged: true)
        check(liveContradictoryLoad.consumptionWatts == 20, "A measured SystemLoad remains usable when the battery sign contradicts the charging flag")
        let liveZeroLoad = estimateSnapshot(watts: 20, systemWatts: 0, charging: true, plugged: true)
        check(liveZeroLoad.consumptionWatts == nil, "A zero SystemLoad is not a measured consumption rate")
        let liveNaNLoad = estimateSnapshot(watts: -20, systemWatts: .nan)
        check(liveNaNLoad.consumptionWatts == 20, "A nonfinite SystemLoad falls back to a trustworthy discharge")
        let liveInfiniteLoad = estimateSnapshot(watts: -20, systemWatts: .infinity)
        check(liveInfiniteLoad.consumptionWatts == 20, "An infinite SystemLoad falls back to a trustworthy discharge")
        let liveNegativeLoad = estimateSnapshot(watts: -20, systemWatts: -5)
        check(liveNegativeLoad.consumptionWatts == 20, "A negative SystemLoad is not a measured consumption rate")
        let liveNaNCell = estimateSnapshot(watts: .nan)
        check(liveNaNCell.consumptionWatts == nil, "A nonfinite cell wattage is unavailable")
        let liveInfiniteCell = estimateSnapshot(watts: -.infinity)
        check(liveInfiniteCell.consumptionWatts == nil, "An infinite cell wattage is unavailable")
        let liveUnavailable = estimateSnapshot(watts: -20, available: false)
        check(liveUnavailable.consumptionWatts == nil, "An unavailable snapshot cannot supply consumption")
        let liveContradictory = estimateSnapshot(watts: -5, charging: true, plugged: true)
        check(liveContradictory.consumptionWatts == nil, "Charging plus a negative cell wattage is contradictory, not a discharge")
        let liveNoise = estimateSnapshot(watts: -0.05)
        check(liveNoise.consumptionWatts == nil, "A sub-threshold discharge is unavailable")
        let livePositiveNoise = estimateSnapshot(watts: 0.05, plugged: true)
        check(livePositiveNoise.consumptionWatts == nil, "A sub-threshold positive wattage is not consumption")
        // History uses the same rule but cannot carry the live charging flag.
        let pointNaNLoad = TelemetryPoint(percent: 80, temperature: nil, batteryWatts: -7, systemWatts: .nan, health: nil, cycles: nil)
        check(pointNaNLoad.consumptionWatts == 7, "A history row with an invalid SystemLoad falls back to signed discharge")
        let pointNaNCell = TelemetryPoint(percent: 80, temperature: nil, batteryWatts: .nan, systemWatts: nil, health: nil, cycles: nil)
        check(pointNaNCell.consumptionWatts == nil, "A history row with a nonfinite cell wattage is unavailable")
        let pointPositive = TelemetryPoint(percent: 80, temperature: nil, batteryWatts: 18, systemWatts: nil, health: nil, cycles: nil)
        let pointDischarge = TelemetryPoint(percent: 80, temperature: nil, batteryWatts: -7, systemWatts: nil, health: nil, cycles: nil)
        let pointSystem = TelemetryPoint(percent: 80, temperature: nil, batteryWatts: 18, systemWatts: 12, health: nil, cycles: nil)
        check(pointPositive.consumptionWatts == nil && pointDischarge.consumptionWatts == 7 && pointSystem.consumptionWatts == 12,
              "History and live consumption agree: ignore charge power, use system load, fall back to discharge")
        // Exact arithmetic for the battery-only estimate. Current mode must use the latest
        // snapshot's percent/capacity/voltage; averaging must keep its window and use the newest
        // state of charge inside that same window. Future rows are outside the window.
        let runtimeNow = date("2026-12-02T12:00:00Z")
        func runtimePoint(minutesAgo: Double, percent: Double, watts: Double, systemWatts: Double? = nil) -> TelemetryPoint {
            TelemetryPoint(time: runtimeNow.addingTimeInterval(-minutesAgo * 60), percent: percent, temperature: nil,
                           batteryWatts: watts, systemWatts: systemWatts, health: nil, cycles: nil)
        }
        let runtimeHistory = TelemetryHistory(file: temp.appendingPathComponent("telemetry-runtime.json"))
        let currentSnapshot = estimateSnapshot(percent: 80, capacity: 5000, voltage: 12, watts: -20)
        runtimeHistory.points = [runtimePoint(minutesAgo: 5, percent: 90, watts: -10)]
        let currentEstimate = runtimeHistory.runtimeEstimate(snapshot: currentSnapshot, averagingMinutes: 0, now: runtimeNow)
        check(currentEstimate.hours.map { abs($0 - 2.4) < 1e-12 } == true
              && currentEstimate.basis == .currentSnapshot && currentEstimate.isBatteryOnly && currentEstimate.unavailable == nil,
              "Current uses the snapshot's 80% (2.4 h), not the history's stale 90%")
        let emptyRuntimeHistory = TelemetryHistory(file: temp.appendingPathComponent("telemetry-runtime-empty.json"))
        let emptyCurrent = emptyRuntimeHistory.runtimeEstimate(snapshot: currentSnapshot, averagingMinutes: 0, now: runtimeNow)
        check(emptyCurrent.hours.map { abs($0 - 2.4) < 1e-12 } == true, "Current works with a valid latest snapshot and empty history")
        let staleRuntimeHistory = TelemetryHistory(file: temp.appendingPathComponent("telemetry-runtime-stale.json"))
        staleRuntimeHistory.points = [runtimePoint(minutesAgo: 120, percent: 95, watts: -5)]
        let staleCurrent = staleRuntimeHistory.runtimeEstimate(snapshot: currentSnapshot, averagingMinutes: 0, now: runtimeNow)
        check(staleCurrent.hours.map { abs($0 - 2.4) < 1e-12 } == true, "Current ignores a stale history percentage")
        let customCurrent = estimateSnapshot(percent: 80, capacity: 4000, voltage: 10, watts: -10)
        let customCurrentEstimate = emptyRuntimeHistory.runtimeEstimate(snapshot: customCurrent, averagingMinutes: 0, now: runtimeNow)
        check(customCurrentEstimate.hours.map { abs($0 - 3.2) < 1e-12 } == true, "Current uses the snapshot's capacity and voltage")
        let nanLoadCurrent = emptyRuntimeHistory.runtimeEstimate(snapshot: estimateSnapshot(watts: -20, systemWatts: .nan), averagingMinutes: 0, now: runtimeNow)
        check(nanLoadCurrent.hours.map { abs($0 - 2.4) < 1e-12 } == true, "Current falls back to discharge when SystemLoad is nonfinite")
        let infiniteLoadCurrent = emptyRuntimeHistory.runtimeEstimate(snapshot: estimateSnapshot(watts: -20, systemWatts: .infinity), averagingMinutes: 0, now: runtimeNow)
        check(infiniteLoadCurrent.hours.map { abs($0 - 2.4) < 1e-12 } == true, "Current falls back to discharge when SystemLoad is infinite")
        let chargingLoadCurrent = emptyRuntimeHistory.runtimeEstimate(snapshot: estimateSnapshot(watts: 30, systemWatts: 20, charging: true, plugged: true), averagingMinutes: 0, now: runtimeNow)
        check(chargingLoadCurrent.hours.map { abs($0 - 2.4) < 1e-12 } == true, "Charging with a valid SystemLoad uses that load, not charge watts")
        func unavailableCase(_ snapshot: BatterySnapshot, minutes: Int = 0) -> BatteryRuntimeEstimate.Unavailable? {
            emptyRuntimeHistory.runtimeEstimate(snapshot: snapshot, averagingMinutes: minutes, now: runtimeNow).unavailable
        }
        check(unavailableCase(estimateSnapshot(watts: -20, available: false)) == .noBatteryReading, "An unavailable snapshot has no runtime estimate")
        check(unavailableCase(estimateSnapshot(capacity: 0, watts: -20)) == .incompleteBatteryReading, "Zero capacity has no runtime estimate")
        check(unavailableCase(estimateSnapshot(voltage: 0, watts: -20)) == .incompleteBatteryReading, "Zero voltage has no runtime estimate")
        check(unavailableCase(estimateSnapshot(voltage: .nan, watts: -20)) == .incompleteBatteryReading, "Nonfinite voltage has no runtime estimate")
        check(unavailableCase(estimateSnapshot(percent: 0, watts: -20)) == .noCurrentStateOfCharge, "A zero current percent has no current estimate")
        check(unavailableCase(estimateSnapshot(percent: 101, watts: -20)) == .noCurrentStateOfCharge, "An out-of-range current percent has no current estimate")
        check(unavailableCase(estimateSnapshot(watts: 5, plugged: true)) == .noMeasuredConsumption, "Positive watts while plugged but not charging never estimate runtime")
        check(unavailableCase(estimateSnapshot(watts: 30, charging: true, plugged: true)) == .noMeasuredConsumption, "Charging without SystemLoad has no estimate")
        check(unavailableCase(estimateSnapshot(watts: -5, charging: true, plugged: true)) == .noMeasuredConsumption, "A contradictory charging/discharge sample has no estimate")
        check(unavailableCase(estimateSnapshot(watts: .nan)) == .noMeasuredConsumption, "Nonfinite battery watts have no estimate")
        check(unavailableCase(estimateSnapshot(watts: -.infinity)) == .noMeasuredConsumption, "Infinite battery watts have no estimate")
        // Averaging keeps the last-15-minute/last-hour semantics. The 15 m window contains the
        // -10 m consumption and the -5 m level-only state of charge; the 60 m window adds the
        // -20 m and -50 m consumption but excludes the -90 m stale row and the +5 m future row.
        let averageSnapshot = estimateSnapshot(percent: 50, capacity: 5000, voltage: 12, watts: 30, charging: true, plugged: true)
        let averageHistory = TelemetryHistory(file: temp.appendingPathComponent("telemetry-runtime-average.json"))
        averageHistory.points = [
            runtimePoint(minutesAgo: 90, percent: 95, watts: -5),
            runtimePoint(minutesAgo: 50, percent: 90, watts: -40),
            runtimePoint(minutesAgo: 20, percent: 85, watts: -20),
            runtimePoint(minutesAgo: 10, percent: 80, watts: -10),
            runtimePoint(minutesAgo: 5, percent: 75, watts: 0),
            TelemetryPoint(time: runtimeNow.addingTimeInterval(300), percent: 99, temperature: nil, batteryWatts: -100, systemWatts: nil, health: nil, cycles: nil)
        ]
        let average15 = averageHistory.runtimeEstimate(snapshot: averageSnapshot, averagingMinutes: 15, now: runtimeNow)
        check(average15.hours.map { abs($0 - 4.5) < 1e-12 } == true && average15.basis == .average(minutes: 15),
              "15 m average uses only in-window consumption and the newest in-window 75%")
        let average60 = averageHistory.runtimeEstimate(snapshot: averageSnapshot, averagingMinutes: 60, now: runtimeNow)
        check(average60.hours.map { abs($0 - 135.0 / 70.0) < 1e-12 } == true && average60.basis == .average(minutes: 60),
              "60 m average excludes stale and future samples and averages 10/20/40 W")
        let positiveAverageHistory = TelemetryHistory(file: temp.appendingPathComponent("telemetry-runtime-positive.json"))
        positiveAverageHistory.points = [runtimePoint(minutesAgo: 5, percent: 75, watts: 20)]
        check(positiveAverageHistory.runtimeEstimate(snapshot: averageSnapshot, averagingMinutes: 15, now: runtimeNow).unavailable == .noMeasuredConsumptionInWindow,
              "Averaging never counts positive charge watts as consumption")
        let chargingAverageHistory = TelemetryHistory(file: temp.appendingPathComponent("telemetry-runtime-charging.json"))
        chargingAverageHistory.points = [runtimePoint(minutesAgo: 5, percent: 75, watts: 30, systemWatts: 20)]
        let chargingAverage = chargingAverageHistory.runtimeEstimate(snapshot: averageSnapshot, averagingMinutes: 15, now: runtimeNow)
        check(chargingAverage.hours.map { abs($0 - 2.25) < 1e-12 } == true,
              "Averaging uses measured SystemLoad while charging instead of charge watts")
        let chargingNoLoadHistory = TelemetryHistory(file: temp.appendingPathComponent("telemetry-runtime-charging-no-load.json"))
        chargingNoLoadHistory.points = [runtimePoint(minutesAgo: 5, percent: 75, watts: 30)]
        check(chargingNoLoadHistory.runtimeEstimate(snapshot: averageSnapshot, averagingMinutes: 15, now: runtimeNow).unavailable == .noMeasuredConsumptionInWindow,
              "Averaging has no estimate while charging without SystemLoad")
        let mixedAverageHistory = TelemetryHistory(file: temp.appendingPathComponent("telemetry-runtime-mixed.json"))
        mixedAverageHistory.points = [runtimePoint(minutesAgo: 10, percent: 80, watts: 18, systemWatts: 12),
                                      runtimePoint(minutesAgo: 5, percent: 75, watts: -8)]
        let mixedAverage = mixedAverageHistory.runtimeEstimate(snapshot: averageSnapshot, averagingMinutes: 15, now: runtimeNow)
        check(mixedAverage.hours.map { abs($0 - 4.5) < 1e-12 } == true,
              "A mixed window averages measured SystemLoad and signed discharge with one rule")
        let mixedPositiveHistory = TelemetryHistory(file: temp.appendingPathComponent("telemetry-runtime-mixed-positive.json"))
        mixedPositiveHistory.points = [runtimePoint(minutesAgo: 10, percent: 80, watts: -10),
                                       runtimePoint(minutesAgo: 5, percent: 75, watts: 20)]
        let mixedPositive = mixedPositiveHistory.runtimeEstimate(snapshot: averageSnapshot, averagingMinutes: 15, now: runtimeNow)
        check(mixedPositive.hours.map { abs($0 - 4.5) < 1e-12 } == true,
              "A mixed window ignores positive charge watts but keeps the newest state of charge")
        let nanConsumptionHistory = TelemetryHistory(file: temp.appendingPathComponent("telemetry-runtime-nan-consumption.json"))
        nanConsumptionHistory.points = [runtimePoint(minutesAgo: 5, percent: 75, watts: .nan)]
        check(nanConsumptionHistory.runtimeEstimate(snapshot: averageSnapshot, averagingMinutes: 15, now: runtimeNow).unavailable == .noMeasuredConsumptionInWindow,
              "Averaging ignores nonfinite consumption and has no estimate")
        let emptyAverage = emptyRuntimeHistory.runtimeEstimate(snapshot: averageSnapshot, averagingMinutes: 15, now: runtimeNow)
        check(emptyAverage.unavailable == .noSamplesInWindow, "An empty history has no averaging-window samples")
        let staleAverage = staleRuntimeHistory.runtimeEstimate(snapshot: averageSnapshot, averagingMinutes: 15, now: runtimeNow)
        check(staleAverage.unavailable == .noSamplesInWindow, "A stale-only history has no averaging-window samples")
        check(emptyRuntimeHistory.runtimeEstimate(snapshot: averageSnapshot, averagingMinutes: 60, now: runtimeNow).unavailable == .noSamplesInWindow,
              "An empty 60 m window has no samples")
        check(staleRuntimeHistory.runtimeEstimate(snapshot: averageSnapshot, averagingMinutes: 60, now: runtimeNow).unavailable == .noSamplesInWindow,
              "A stale-only 60 m window has no samples")
        let noConsumptionHistory = TelemetryHistory(file: temp.appendingPathComponent("telemetry-runtime-no-consumption.json"))
        noConsumptionHistory.points = [runtimePoint(minutesAgo: 5, percent: 75, watts: 0)]
        check(noConsumptionHistory.runtimeEstimate(snapshot: averageSnapshot, averagingMinutes: 15, now: runtimeNow).unavailable == .noMeasuredConsumptionInWindow,
              "An averaging window with only level-only samples has no measured consumption")
        let noPercentHistory = TelemetryHistory(file: temp.appendingPathComponent("telemetry-runtime-no-percent.json"))
        noPercentHistory.points = [TelemetryPoint(time: runtimeNow.addingTimeInterval(-300), percent: .nan, temperature: nil, batteryWatts: -10, systemWatts: nil, health: nil, cycles: nil)]
        check(noPercentHistory.runtimeEstimate(snapshot: averageSnapshot, averagingMinutes: 15, now: runtimeNow).unavailable == .noStateOfChargeInWindow,
              "A nonfinite newest state of charge has no averaged estimate")
        let zeroPercentHistory = TelemetryHistory(file: temp.appendingPathComponent("telemetry-runtime-zero-percent.json"))
        zeroPercentHistory.points = [runtimePoint(minutesAgo: 5, percent: 0, watts: -10)]
        check(zeroPercentHistory.runtimeEstimate(snapshot: averageSnapshot, averagingMinutes: 15, now: runtimeNow).unavailable == .noStateOfChargeInWindow,
              "A zero newest state of charge has no averaged estimate")
        let futureOnlyHistory = TelemetryHistory(file: temp.appendingPathComponent("telemetry-runtime-future.json"))
        futureOnlyHistory.points = [TelemetryPoint(time: runtimeNow.addingTimeInterval(300), percent: 75, temperature: nil, batteryWatts: -10, systemWatts: nil, health: nil, cycles: nil)]
        check(futureOnlyHistory.runtimeEstimate(snapshot: averageSnapshot, averagingMinutes: 15, now: runtimeNow).unavailable == .noSamplesInWindow,
              "A future-only history has no averaging-window samples")
        check(averageHistory.runtimeEstimate(snapshot: estimateSnapshot(watts: -20, available: false), averagingMinutes: 15, now: runtimeNow).unavailable == .noBatteryReading,
              "Averaging still needs an available snapshot for capacity and voltage")
        check(averageHistory.runtimeEstimate(snapshot: estimateSnapshot(capacity: 0, watts: -20), averagingMinutes: 15, now: runtimeNow).unavailable == .incompleteBatteryReading,
              "Averaging still needs a real capacity")
        let zeroCurrentPercentAverage = averageHistory.runtimeEstimate(snapshot: estimateSnapshot(percent: 0, capacity: 5000, voltage: 12, watts: -20), averagingMinutes: 15, now: runtimeNow)
        check(zeroCurrentPercentAverage.hours.map { abs($0 - 4.5) < 1e-12 } == true,
              "Averaging uses the window's state of charge, not the current percent")
        return (runtimeNow, currentSnapshot, emptyRuntimeHistory, averageHistory, currentEstimate, averageSnapshot)
    }
}
#endif
