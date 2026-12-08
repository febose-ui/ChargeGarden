#if SELF_TEST
import Foundation
import AppKit
import SwiftUI

extension NativeCheckContext {
    func runRuntimeEstimateChecks() async throws {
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
        // Freshness-aware presentation. The estimate math above is unchanged; these checks drive
        // the shared readout through a fake clock and provider so a current sample, a retained
        // sample after a power transition or wake, a rejected out-of-order success, a failed
        // latest read, fresh recovery and no sample all use accepted timestamps.
        func standardTime(_ date: Date) -> String { date.formatted(date: .omitted, time: .standard) }
        @MainActor func estimateLayouts(_ graph: TelemetryGraph) -> (renders: Int, rendered: Bool) {
            var renders = 0
            var rendered = true
            for width in [408, 328] {
                let layout = chartLayout(graph, width: CGFloat(width))
                renders += 1
                rendered = rendered && layout.image != nil && layout.hosted != nil && layout.size.width <= CGFloat(width) && layout.size.height > 100
            }
            return (renders, rendered)
        }
        var runtimeRenders = 0
        let estimateClock = FakeClock(runtimeNow)
        let estimateReader = FixtureBatteryReader([currentSnapshot])
        let estimateFake = FakeBackend()
        let estimateModel = BatteryModel(backend: estimateFake, store: StateStore(url: temp.appendingPathComponent("runtime-estimate-freshness.json")),
                                        startPolling: false, batteryReader: { await estimateReader.next() }, now: { estimateClock.now })
        estimateModel.state.preferences.remainingAverageMinutes = 0
        let noSampleGraph = TelemetryGraph(model: estimateModel, history: emptyRuntimeHistory, kind: "powerGraph", endTime: runtimeNow)
        let noSampleText = noSampleGraph.runtimeEstimateText
        check(noSampleText == "Battery-only estimate: — (no current battery reading)", "No accepted sample remains unavailable")
        check(noSampleGraph.runtimeEstimateReadout.lastSuccessfulAt == nil && !noSampleText.contains("Last known"),
              "No sample is never labelled last known")
        let noSampleLayouts = estimateLayouts(noSampleGraph)
        runtimeRenders += noSampleLayouts.renders
        check(noSampleLayouts.renders == 2 && noSampleLayouts.rendered, "The real power graph renders the no-sample estimate at 408 and 328 pt")
        estimateModel.state.preferences.remainingAverageMinutes = 15
        let noSampleAverageGraph = TelemetryGraph(model: estimateModel, history: averageHistory, kind: "powerGraph", endTime: runtimeNow)
        let noSampleAverageText = noSampleAverageGraph.runtimeEstimateText
        check(noSampleAverageText == "Battery-only average (15 m): — (no current battery reading)", "No accepted sample leaves the historical average unavailable")
        estimateModel.state.preferences.remainingAverageMinutes = 0
        let seeded = await estimateModel.refreshBatteryReadout(background: false)
        let freshAt = runtimeNow.addingTimeInterval(10)
        let freshGraph = TelemetryGraph(model: estimateModel, history: emptyRuntimeHistory, kind: "powerGraph", endTime: freshAt)
        let freshText = freshGraph.runtimeEstimateText
        check(seeded == currentSnapshot && estimateModel.readout.lastSuccessfulAt == runtimeNow && estimateModel.readoutStatus(now: freshAt) == .current,
              "The fake provider seeds one accepted current sample")
        check(freshText == "Battery-only estimate: 2h 24m" && freshGraph.runtimeEstimateReadout.freshness == .fresh,
              "A fresh Current estimate keeps the plain battery-only copy")
        let freshLayouts = estimateLayouts(freshGraph)
        runtimeRenders += freshLayouts.renders
        check(freshLayouts.renders == 2 && freshLayouts.rendered, "The real power graph renders the fresh current estimate at 408 and 328 pt")
        estimateClock.now = runtimeNow.addingTimeInterval(30)
        estimateModel.noteReadoutEvent(.powerSource)
        let transitionAt = runtimeNow.addingTimeInterval(31)
        let transitionGraph = TelemetryGraph(model: estimateModel, history: emptyRuntimeHistory, kind: "powerGraph", endTime: transitionAt)
        let transitionText = transitionGraph.runtimeEstimateText
        check(estimateModel.readoutStatus(now: transitionAt) == .delayed, "A power transition leaves the pre-event sample delayed")
        check(transitionGraph.runtimeEstimateReadout.freshness == .lastKnown(runtimeNow), "A retained Current estimate carries its accepted sample time")
        check(transitionText == "Battery-only estimate: 2h 24m · Last known: " + standardTime(runtimeNow),
              "A retained Current estimate says Last known with the exact sample time")
        let transitionLayouts = estimateLayouts(transitionGraph)
        runtimeRenders += transitionLayouts.renders
        check(transitionLayouts.renders == 2 && transitionLayouts.rendered, "The real power graph renders the retained power-transition estimate at 408 and 328 pt")
        let expiredAt = runtimeNow.addingTimeInterval(92)
        let expiredGraph = TelemetryGraph(model: estimateModel, history: emptyRuntimeHistory, kind: "powerGraph", endTime: expiredAt)
        check(estimateModel.readoutStatus(now: expiredAt) == .unavailable, "An unresolved transition eventually makes the sample unavailable")
        check(expiredGraph.runtimeEstimateText == transitionText && expiredGraph.runtimeEstimateReadout.freshness == .lastKnown(runtimeNow),
              "An unresolved transition still shows the retained value as Last known")
        estimateClock.now = runtimeNow.addingTimeInterval(102)
        let recovered = await estimateModel.refreshBatteryReadout(background: false)
        let recoveredAt = runtimeNow.addingTimeInterval(103)
        let recoveredGraph = TelemetryGraph(model: estimateModel, history: emptyRuntimeHistory, kind: "powerGraph", endTime: recoveredAt)
        check(recovered == currentSnapshot && estimateModel.readout.lastSuccessfulAt == runtimeNow.addingTimeInterval(102) && estimateModel.readoutStatus(now: recoveredAt) == .current,
              "An accepted post-transition read clears the pending event")
        check(recoveredGraph.runtimeEstimateText == "Battery-only estimate: 2h 24m" && recoveredGraph.runtimeEstimateReadout.freshness == .fresh,
              "A fresh post-transition read restores the plain copy")
        estimateClock.now = runtimeNow.addingTimeInterval(110)
        estimateModel.noteReadoutEvent(.wake)
        let wakeAt = runtimeNow.addingTimeInterval(111)
        let wakeGraph = TelemetryGraph(model: estimateModel, history: emptyRuntimeHistory, kind: "powerGraph", endTime: wakeAt)
        let wakeText = wakeGraph.runtimeEstimateText
        check(estimateModel.readoutStatus(now: wakeAt) == .delayed && wakeGraph.runtimeEstimateReadout.freshness == .lastKnown(runtimeNow.addingTimeInterval(102)),
              "A wake retains the last accepted sample and its time")
        check(wakeText == "Battery-only estimate: 2h 24m · Last known: " + standardTime(runtimeNow.addingTimeInterval(102)),
              "A wake labels the retained estimate Last known with the exact sample time")
        estimateClock.now = runtimeNow.addingTimeInterval(121)
        _ = await estimateModel.refreshBatteryReadout(background: false)
        let wakeRecoveredGraph = TelemetryGraph(model: estimateModel, history: emptyRuntimeHistory, kind: "powerGraph", endTime: runtimeNow.addingTimeInterval(122))
        check(wakeRecoveredGraph.runtimeEstimateText == "Battery-only estimate: 2h 24m" && wakeRecoveredGraph.runtimeEstimateReadout.freshness == .fresh,
              "An accepted post-wake read clears the Last known state")
        // A latest failed read keeps the last successful value but must not look fresh even while
        // that retained sample is still inside the current window.
        let failureClock = FakeClock(runtimeNow)
        let freshReading = estimateSnapshot(percent: 60, capacity: 5000, voltage: 12, watts: -20)
        let failureReader = FixtureBatteryReader([currentSnapshot, BatterySnapshot(), freshReading])
        let failureFake = FakeBackend()
        let failureModel = BatteryModel(backend: failureFake, store: StateStore(url: temp.appendingPathComponent("runtime-estimate-failure.json")),
                                        startPolling: false, batteryReader: { await failureReader.next() }, now: { failureClock.now })
        failureModel.state.preferences.remainingAverageMinutes = 0
        _ = await failureModel.refreshBatteryReadout(background: false)
        failureClock.now = runtimeNow.addingTimeInterval(10)
        _ = await failureModel.refreshBatteryReadout(background: false)
        let failedAt = runtimeNow.addingTimeInterval(11)
        let failureGraph = TelemetryGraph(model: failureModel, history: emptyRuntimeHistory, kind: "powerGraph", endTime: failedAt)
        let failureText = failureGraph.runtimeEstimateText
        check(failureModel.readout.lastSuccessfulAt == runtimeNow && failureModel.readoutAttemptFailed && failureModel.readoutStatus(now: failedAt) == .current,
              "A failed latest read keeps the last sample and time while the sample is still current")
        check(failureGraph.runtimeEstimateReadout.freshness == .lastKnown(runtimeNow),
              "A recent retained sample after a failed read is still last known")
        check(failureText == "Battery-only estimate: 2h 24m · Last known: " + standardTime(runtimeNow),
              "A failed latest read says Last known with the exact sample time")
        let failureLayouts = estimateLayouts(failureGraph)
        runtimeRenders += failureLayouts.renders
        check(failureLayouts.renders == 2 && failureLayouts.rendered, "The real power graph renders the failed-latest-read estimate at 408 and 328 pt")
        failureClock.now = runtimeNow.addingTimeInterval(20)
        let recoveredReading = await failureModel.refreshBatteryReadout(background: false)
        let failureRecoveredAt = runtimeNow.addingTimeInterval(21)
        let failureRecoveredGraph = TelemetryGraph(model: failureModel, history: emptyRuntimeHistory, kind: "powerGraph", endTime: failureRecoveredAt)
        check(recoveredReading == freshReading && !failureModel.readoutAttemptFailed && failureModel.readoutStatus(now: failureRecoveredAt) == .current,
              "An accepted fresh read clears the failed attempt")
        check(failureRecoveredGraph.runtimeEstimateText == "Battery-only estimate: 1h 48m" && failureRecoveredGraph.runtimeEstimateReadout.freshness == .fresh,
              "Fresh recovery shows the new value without Last known")
        // A slow success that began before a newer failed read is rejected by the shared readout;
        // it must not clear the failed state. A later accepted success is the only thing that does.
        let rejectedClock = FakeClock(runtimeNow)
        let olderSuccess = estimateSnapshot(percent: 70, capacity: 5000, voltage: 12, watts: -20)
        let rejectedReader = HeldBatteryReader([olderSuccess])
        let rejectedFake = FakeBackend()
        let rejectedModel = BatteryModel(backend: rejectedFake, store: StateStore(url: temp.appendingPathComponent("runtime-estimate-rejected.json")),
                                         startPolling: false, batteryReader: { await rejectedReader.next() }, now: { rejectedClock.now })
        rejectedModel.state.preferences.remainingAverageMinutes = 0
        rejectedModel.recordBatterySnapshot(currentSnapshot, at: runtimeNow)
        let heldSuccess = Task { await rejectedModel.refreshBatteryReadout(background: false) }
        var rejectedWaits = 0
        while await rejectedReader.callCount() < 1 && rejectedWaits < 200 { rejectedWaits += 1; try? await Task.sleep(nanoseconds: 5_000_000) }
        let heldRejectedCalls = await rejectedReader.callCount()
        check(heldRejectedCalls == 1, "The out-of-order success is held after it began")
        rejectedClock.now = runtimeNow.addingTimeInterval(5)
        rejectedModel.recordBatterySnapshot(BatterySnapshot(), at: runtimeNow.addingTimeInterval(5))
        let rejectedFailedAt = runtimeNow.addingTimeInterval(6)
        let rejectedFailedGraph = TelemetryGraph(model: rejectedModel, history: emptyRuntimeHistory, kind: "powerGraph", endTime: rejectedFailedAt)
        check(rejectedModel.readoutAttemptFailed && rejectedFailedGraph.runtimeEstimateText == "Battery-only estimate: 2h 24m · Last known: " + standardTime(runtimeNow),
              "The newer failed read marks the estimate last known")
        rejectedClock.now = runtimeNow.addingTimeInterval(10)
        await rejectedReader.release()
        _ = await heldSuccess.value
        let afterRejectedAt = runtimeNow.addingTimeInterval(11)
        let afterRejectedGraph = TelemetryGraph(model: rejectedModel, history: emptyRuntimeHistory, kind: "powerGraph", endTime: afterRejectedAt)
        check(rejectedModel.readout.lastSuccessfulAt == runtimeNow && rejectedModel.readoutAttemptFailed,
              "A slow success that began before the failed read is rejected")
        let afterRejectedText = afterRejectedGraph.runtimeEstimateText
        check(afterRejectedText == "Battery-only estimate: 2h 24m · Last known: " + standardTime(runtimeNow),
              "A rejected out-of-order success cannot clear the stale estimate")
        rejectedClock.now = runtimeNow.addingTimeInterval(20)
        rejectedModel.recordBatterySnapshot(olderSuccess, at: runtimeNow.addingTimeInterval(20))
        let acceptedAt = runtimeNow.addingTimeInterval(21)
        let acceptedGraph = TelemetryGraph(model: rejectedModel, history: emptyRuntimeHistory, kind: "powerGraph", endTime: acceptedAt)
        check(!rejectedModel.readoutAttemptFailed && rejectedModel.readoutStatus(now: acceptedAt) == .current,
              "A later accepted success clears the failed attempt")
        check(acceptedGraph.runtimeEstimateText == "Battery-only estimate: 2h 06m" && acceptedGraph.runtimeEstimateReadout.freshness == .fresh,
              "The accepted fresh read shows the new value without Last known")
        let attemptNotSample = BatteryRuntimeEstimateReadout(estimate: currentEstimate, status: .current,
                                                             lastSuccessfulAt: runtimeNow, lastAttemptAt: runtimeNow.addingTimeInterval(5),
                                                             attemptFailed: false)
        check(attemptNotSample.freshness == .lastKnown(runtimeNow)
              && attemptNotSample.text == "Battery-only estimate: 2h 24m · Last known: " + standardTime(runtimeNow),
              "An accepted attempt that did not become the sample cannot clear stale UI")
        // An accepted reading that cannot supply a rate stays unavailable rather than becoming a
        // stale value or a guessed number.
        let invalidClock = FakeClock(runtimeNow)
        let invalidSnapshot = estimateSnapshot(watts: 20, plugged: true)
        let invalidReader = FixtureBatteryReader([invalidSnapshot])
        let invalidFake = FakeBackend()
        let invalidModel = BatteryModel(backend: invalidFake, store: StateStore(url: temp.appendingPathComponent("runtime-estimate-invalid.json")),
                                        startPolling: false, batteryReader: { await invalidReader.next() }, now: { invalidClock.now })
        invalidModel.state.preferences.remainingAverageMinutes = 0
        invalidModel.recordBatterySnapshot(invalidSnapshot, at: runtimeNow)
        let invalidGraph = TelemetryGraph(model: invalidModel, history: emptyRuntimeHistory, kind: "powerGraph", endTime: runtimeNow.addingTimeInterval(1))
        check(invalidGraph.runtimeEstimateText == "Battery-only estimate: — (no measured consumption)",
              "An accepted sample with no measured rate remains unavailable")
        check(!invalidGraph.runtimeEstimateText.contains("Last known"), "An invalid value is not labelled last known")
        // The 15 m and 1 h modes keep their existing math but are labelled as historical averages,
        // not fresh telemetry. A delayed readout does not hide a valid average.
        let averageClock = FakeClock(runtimeNow)
        let averageReader = FixtureBatteryReader([averageSnapshot])
        let averageFake = FakeBackend()
        let averageModel = BatteryModel(backend: averageFake, store: StateStore(url: temp.appendingPathComponent("runtime-estimate-average.json")),
                                        startPolling: false, batteryReader: { await averageReader.next() }, now: { averageClock.now })
        _ = await averageModel.refreshBatteryReadout(background: false)
        averageModel.state.preferences.remainingAverageMinutes = 15
        let avg15Graph = TelemetryGraph(model: averageModel, history: averageHistory, kind: "powerGraph", endTime: runtimeNow)
        let avg15Text = avg15Graph.runtimeEstimateText
        check(avg15Graph.runtimeEstimate.hours.map { abs($0 - 4.5) < 1e-12 } == true && avg15Graph.runtimeEstimateReadout.freshness == .historicalAverage(minutes: 15),
              "The 15 m mode keeps its 4.5 h math and is a historical average")
        check(avg15Text == "Battery-only average (15 m): 4h 30m", "The 15 m average is labelled as a historical average")
        let avg15Layouts = estimateLayouts(avg15Graph)
        runtimeRenders += avg15Layouts.renders
        check(avg15Layouts.renders == 2 && avg15Layouts.rendered, "The real power graph renders the 15 m historical average at 408 and 328 pt")
        averageModel.state.preferences.remainingAverageMinutes = 60
        let avg60Graph = TelemetryGraph(model: averageModel, history: averageHistory, kind: "powerGraph", endTime: runtimeNow)
        let avg60Text = avg60Graph.runtimeEstimateText
        check(avg60Graph.runtimeEstimate.hours.map { abs($0 - 135.0 / 70.0) < 1e-12 } == true && avg60Graph.runtimeEstimateReadout.freshness == .historicalAverage(minutes: 60),
              "The 1 h mode keeps its 135/70 h math and is a historical average")
        check(avg60Text == "Battery-only average (1 h): 1h 56m", "The 1 h average is labelled as a historical average")
        let avg60Layouts = estimateLayouts(avg60Graph)
        runtimeRenders += avg60Layouts.renders
        check(avg60Layouts.renders == 2 && avg60Layouts.rendered, "The real power graph renders the 1 h historical average at 408 and 328 pt")
        averageModel.state.preferences.remainingAverageMinutes = 15
        let emptyAvgGraph = TelemetryGraph(model: averageModel, history: emptyRuntimeHistory, kind: "powerGraph", endTime: runtimeNow)
        check(emptyAvgGraph.runtimeEstimateText == "Battery-only average (15 m): — (no samples in the averaging window)",
              "An empty averaging window keeps the explicit historical-average reason")
        let emptyAvgLayouts = estimateLayouts(emptyAvgGraph)
        runtimeRenders += emptyAvgLayouts.renders
        check(emptyAvgLayouts.renders == 2 && emptyAvgLayouts.rendered, "The real power graph renders the empty 15 m average at 408 and 328 pt")
        let delayedAverageClock = FakeClock(runtimeNow)
        let delayedAverageReader = FixtureBatteryReader([averageSnapshot])
        let delayedAverageFake = FakeBackend()
        let delayedAverageModel = BatteryModel(backend: delayedAverageFake, store: StateStore(url: temp.appendingPathComponent("runtime-estimate-delayed-average.json")),
                                               startPolling: false, batteryReader: { await delayedAverageReader.next() }, now: { delayedAverageClock.now })
        delayedAverageModel.recordBatterySnapshot(averageSnapshot, at: runtimeNow.addingTimeInterval(-120))
        delayedAverageModel.state.preferences.remainingAverageMinutes = 15
        let delayedAvgGraph = TelemetryGraph(model: delayedAverageModel, history: averageHistory, kind: "powerGraph", endTime: runtimeNow)
        check(delayedAverageModel.readoutStatus(now: runtimeNow) == .delayed, "The delayed-average fixture starts with a delayed readout")
        check(delayedAvgGraph.runtimeEstimateText == "Battery-only average (15 m): 4h 30m" && delayedAvgGraph.runtimeEstimateReadout.freshness == .historicalAverage(minutes: 15),
              "A delayed readout does not hide or relabel a valid historical average")
        let delayedAvgLayouts = estimateLayouts(delayedAvgGraph)
        runtimeRenders += delayedAvgLayouts.renders
        check(delayedAvgLayouts.renders == 2 && delayedAvgLayouts.rendered, "The real power graph renders the delayed-readout 15 m average at 408 and 328 pt")
        check(runtimeRenders == 16, "Every estimate copy state renders at normal and narrow widths")
        let estimateCalls = await estimateReader.callCount()
        let failureCalls = await failureReader.callCount()
        let rejectedCalls = await rejectedReader.callCount()
        let averageCalls = await averageReader.callCount()
        let delayedAverageCalls = await delayedAverageReader.callCount()
        let invalidCalls = await invalidReader.callCount()
        let currentHoursText = currentEstimate.hours.map { String($0) } ?? "nil"
        let average15HoursText = average15.hours.map { String($0) } ?? "nil"
        let average60HoursText = average60.hours.map { String($0) } ?? "nil"
        print("Runtime estimate freshness: current=\(currentHoursText) avg15=\(average15HoursText) avg60=\(average60HoursText) noSample=[\(noSampleText)] noSampleAverage=[\(noSampleAverageText)] fresh=[\(freshText)] transition=[\(transitionText)] wake=[\(wakeText)] failed=[\(failureText)] rejected=[\(afterRejectedText)] recovered=[\(failureRecoveredGraph.runtimeEstimateText)] avg15=[\(avg15Text)] avg60=[\(avg60Text)] emptyAvg=[\(emptyAvgGraph.runtimeEstimateText)] delayedAvg=[\(delayedAvgGraph.runtimeEstimateText)] renders=\(runtimeRenders) providerCalls=estimate:\(estimateCalls),failure:\(failureCalls),rejected:\(rejectedCalls),average:\(averageCalls),delayedAverage:\(delayedAverageCalls),invalid:\(invalidCalls) helperCalls=estimate:\(estimateFake.calls.count),failure:\(failureFake.calls.count),rejected:\(rejectedFake.calls.count),average:\(averageFake.calls.count),delayedAverage:\(delayedAverageFake.calls.count),invalid:\(invalidFake.calls.count)")
        check(estimateCalls == 3 && failureCalls == 3 && rejectedCalls == 1 && averageCalls == 1 && delayedAverageCalls == 0 && invalidCalls == 0,
              "Rendering and copy checks add no provider calls beyond the scripted reads")
        check(estimateFake.calls.isEmpty && failureFake.calls.isEmpty && rejectedFake.calls.isEmpty && averageFake.calls.isEmpty && delayedAverageFake.calls.isEmpty && invalidFake.calls.isEmpty,
              "The estimate freshness checks perform no helper or CLI calls")
        check(!FileManager.default.fileExists(atPath: temp.appendingPathComponent("telemetry-runtime.json").path)
              && !FileManager.default.fileExists(atPath: temp.appendingPathComponent("telemetry-runtime-average.json").path),
              "The estimate fixtures never write history to disk")
    }
}
#endif
