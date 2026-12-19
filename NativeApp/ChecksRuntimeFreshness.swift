#if SELF_TEST
import Foundation
import AppKit
import SwiftUI

extension NativeCheckContext {
    func runtimeEstimateFreshnessChecks(fixtures: (now: Date, snapshot: BatterySnapshot, empty: TelemetryHistory, average: TelemetryHistory, currentEstimate: BatteryRuntimeEstimate, averageSnapshot: BatterySnapshot)) async throws {
        let runtimeNow = fixtures.now
        let currentSnapshot = fixtures.snapshot
        let emptyRuntimeHistory = fixtures.empty
        let averageHistory = fixtures.average
        let currentEstimate = fixtures.currentEstimate
        let averageSnapshot = fixtures.averageSnapshot
        // Freshness-aware presentation. The estimate math above is unchanged; these checks drive
        // the shared readout through a fake clock and provider so a current sample, a retained
        // sample after a power transition or wake, a rejected out-of-order success, a failed
        // latest read, fresh recovery and no sample all use accepted timestamps.
        func standardTime(_ date: Date) -> String { DisplayFormat.time(date) }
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
                                        startPolling: false, batteryReader: { await estimateReader.next() }, now: { estimateClock.now }, monotonicNow: { estimateClock.now.timeIntervalSinceReferenceDate })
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
        check(noSampleAverageText == "Battery-only average (0h\u{00A0}15m): — (no current battery reading)", "No accepted sample leaves the historical average unavailable")
        estimateModel.state.preferences.remainingAverageMinutes = 0
        let seeded = await estimateModel.refreshBatteryReadout(background: false, allowReuse: false)
        let freshAt = runtimeNow.addingTimeInterval(10)
        let freshGraph = TelemetryGraph(model: estimateModel, history: emptyRuntimeHistory, kind: "powerGraph", endTime: freshAt)
        let freshText = freshGraph.runtimeEstimateText
        check(seeded == currentSnapshot && estimateModel.readout.lastSuccessfulAt == runtimeNow && estimateModel.readoutStatus(now: freshAt) == .current,
              "The fake provider seeds one accepted current sample")
        check(freshText == "Battery-only estimate: 2h\u{00A0}24m" && freshGraph.runtimeEstimateReadout.freshness == .fresh,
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
        check(transitionText == "Battery-only estimate: 2h\u{00A0}24m · Last known: " + standardTime(runtimeNow),
              "A retained Current estimate says Last known with the exact sample time")
        let transitionLayouts = estimateLayouts(transitionGraph)
        runtimeRenders += transitionLayouts.renders
        check(transitionLayouts.renders == 2 && transitionLayouts.rendered, "The real power graph renders the retained power-transition estimate at 408 and 328 pt")
        let expiredAt = runtimeNow.addingTimeInterval(92)
        estimateClock.now = expiredAt
        let expiredGraph = TelemetryGraph(model: estimateModel, history: emptyRuntimeHistory, kind: "powerGraph", endTime: expiredAt)
        check(estimateModel.readoutStatus(now: expiredAt) == .unavailable, "An unresolved transition eventually makes the sample unavailable")
        check(expiredGraph.runtimeEstimateText == transitionText && expiredGraph.runtimeEstimateReadout.freshness == .lastKnown(runtimeNow),
              "An unresolved transition still shows the retained value as Last known")
        estimateClock.now = runtimeNow.addingTimeInterval(102)
        let recovered = await estimateModel.refreshBatteryReadout(background: false, allowReuse: false)
        let recoveredAt = runtimeNow.addingTimeInterval(103)
        let recoveredGraph = TelemetryGraph(model: estimateModel, history: emptyRuntimeHistory, kind: "powerGraph", endTime: recoveredAt)
        check(recovered == currentSnapshot && estimateModel.readout.lastSuccessfulAt == runtimeNow.addingTimeInterval(102) && estimateModel.readoutStatus(now: recoveredAt) == .current,
              "An accepted post-transition read clears the pending event")
        check(recoveredGraph.runtimeEstimateText == "Battery-only estimate: 2h\u{00A0}24m" && recoveredGraph.runtimeEstimateReadout.freshness == .fresh,
              "A fresh post-transition read restores the plain copy")
        estimateClock.now = runtimeNow.addingTimeInterval(110)
        estimateModel.noteReadoutEvent(.wake)
        let wakeAt = runtimeNow.addingTimeInterval(111)
        let wakeGraph = TelemetryGraph(model: estimateModel, history: emptyRuntimeHistory, kind: "powerGraph", endTime: wakeAt)
        let wakeText = wakeGraph.runtimeEstimateText
        check(estimateModel.readoutStatus(now: wakeAt) == .delayed && wakeGraph.runtimeEstimateReadout.freshness == .lastKnown(runtimeNow.addingTimeInterval(102)),
              "A wake retains the last accepted sample and its time")
        check(wakeText == "Battery-only estimate: 2h\u{00A0}24m · Last known: " + standardTime(runtimeNow.addingTimeInterval(102)),
              "A wake labels the retained estimate Last known with the exact sample time")
        estimateClock.now = runtimeNow.addingTimeInterval(121)
        _ = await estimateModel.refreshBatteryReadout(background: false, allowReuse: false)
        let wakeRecoveredGraph = TelemetryGraph(model: estimateModel, history: emptyRuntimeHistory, kind: "powerGraph", endTime: runtimeNow.addingTimeInterval(122))
        check(wakeRecoveredGraph.runtimeEstimateText == "Battery-only estimate: 2h\u{00A0}24m" && wakeRecoveredGraph.runtimeEstimateReadout.freshness == .fresh,
              "An accepted post-wake read clears the Last known state")
        // A latest failed read keeps the last successful value but must not look fresh even while
        // that retained sample is still inside the current window.
        let failureClock = FakeClock(runtimeNow)
        let freshReading = estimateSnapshot(percent: 60, capacity: 5000, voltage: 12, watts: -20)
        let failureReader = FixtureBatteryReader([currentSnapshot, BatterySnapshot(), freshReading])
        let failureFake = FakeBackend()
        let failureModel = BatteryModel(backend: failureFake, store: StateStore(url: temp.appendingPathComponent("runtime-estimate-failure.json")),
                                        startPolling: false, batteryReader: { await failureReader.next() }, now: { failureClock.now }, monotonicNow: { failureClock.now.timeIntervalSinceReferenceDate })
        failureModel.state.preferences.remainingAverageMinutes = 0
        _ = await failureModel.refreshBatteryReadout(background: false, allowReuse: false)
        failureClock.now = runtimeNow.addingTimeInterval(10)
        _ = await failureModel.refreshBatteryReadout(background: false, allowReuse: false)
        let failedAt = runtimeNow.addingTimeInterval(11)
        let failureGraph = TelemetryGraph(model: failureModel, history: emptyRuntimeHistory, kind: "powerGraph", endTime: failedAt)
        let failureText = failureGraph.runtimeEstimateText
        check(failureModel.readout.lastSuccessfulAt == runtimeNow && failureModel.readoutAttemptFailed && failureModel.readoutStatus(now: failedAt) == .current,
              "A failed latest read keeps the last sample and time while the sample is still current")
        check(failureGraph.runtimeEstimateReadout.freshness == .lastKnown(runtimeNow),
              "A recent retained sample after a failed read is still last known")
        check(failureText == "Battery-only estimate: 2h\u{00A0}24m · Last known: " + standardTime(runtimeNow),
              "A failed latest read says Last known with the exact sample time")
        let failureLayouts = estimateLayouts(failureGraph)
        runtimeRenders += failureLayouts.renders
        check(failureLayouts.renders == 2 && failureLayouts.rendered, "The real power graph renders the failed-latest-read estimate at 408 and 328 pt")
        failureClock.now = runtimeNow.addingTimeInterval(20)
        let recoveredReading = await failureModel.refreshBatteryReadout(background: false, allowReuse: false)
        let failureRecoveredAt = runtimeNow.addingTimeInterval(21)
        let failureRecoveredGraph = TelemetryGraph(model: failureModel, history: emptyRuntimeHistory, kind: "powerGraph", endTime: failureRecoveredAt)
        check(recoveredReading == freshReading && !failureModel.readoutAttemptFailed && failureModel.readoutStatus(now: failureRecoveredAt) == .current,
              "An accepted fresh read clears the failed attempt")
        check(failureRecoveredGraph.runtimeEstimateText == "Battery-only estimate: 1h\u{00A0}48m" && failureRecoveredGraph.runtimeEstimateReadout.freshness == .fresh,
              "Fresh recovery shows the new value without Last known")
        // A slow success that began before a newer failed read is rejected by the shared readout;
        // it must not clear the failed state. A later accepted success is the only thing that does.
        let rejectedClock = FakeClock(runtimeNow)
        let olderSuccess = estimateSnapshot(percent: 70, capacity: 5000, voltage: 12, watts: -20)
        let rejectedReader = HeldBatteryReader([olderSuccess])
        let rejectedFake = FakeBackend()
        let rejectedModel = BatteryModel(backend: rejectedFake, store: StateStore(url: temp.appendingPathComponent("runtime-estimate-rejected.json")),
                                         startPolling: false, batteryReader: { await rejectedReader.next() }, now: { rejectedClock.now }, monotonicNow: { rejectedClock.now.timeIntervalSinceReferenceDate })
        rejectedModel.state.preferences.remainingAverageMinutes = 0
        rejectedModel.recordBatterySnapshot(currentSnapshot, at: runtimeNow)
        let heldSuccess = Task { await rejectedModel.refreshBatteryReadout(background: false, allowReuse: false) }
        var rejectedWaits = 0
        while await rejectedReader.callCount() < 1 && rejectedWaits < 200 { rejectedWaits += 1; try? await Task.sleep(nanoseconds: 5_000_000) }
        let heldRejectedCalls = await rejectedReader.callCount()
        check(heldRejectedCalls == 1, "The out-of-order success is held after it began")
        rejectedClock.now = runtimeNow.addingTimeInterval(5)
        rejectedModel.recordBatterySnapshot(BatterySnapshot(), at: runtimeNow.addingTimeInterval(5))
        let rejectedFailedAt = runtimeNow.addingTimeInterval(6)
        let rejectedFailedGraph = TelemetryGraph(model: rejectedModel, history: emptyRuntimeHistory, kind: "powerGraph", endTime: rejectedFailedAt)
        check(rejectedModel.readoutAttemptFailed && rejectedFailedGraph.runtimeEstimateText == "Battery-only estimate: 2h\u{00A0}24m · Last known: " + standardTime(runtimeNow),
              "The newer failed read marks the estimate last known")
        rejectedClock.now = runtimeNow.addingTimeInterval(10)
        await rejectedReader.release()
        _ = await heldSuccess.value
        let afterRejectedAt = runtimeNow.addingTimeInterval(11)
        let afterRejectedGraph = TelemetryGraph(model: rejectedModel, history: emptyRuntimeHistory, kind: "powerGraph", endTime: afterRejectedAt)
        check(rejectedModel.readout.lastSuccessfulAt == runtimeNow && rejectedModel.readoutAttemptFailed,
              "A slow success that began before the failed read is rejected")
        let afterRejectedText = afterRejectedGraph.runtimeEstimateText
        check(afterRejectedText == "Battery-only estimate: 2h\u{00A0}24m · Last known: " + standardTime(runtimeNow),
              "A rejected out-of-order success cannot clear the stale estimate")
        rejectedClock.now = runtimeNow.addingTimeInterval(20)
        rejectedModel.recordBatterySnapshot(olderSuccess, at: runtimeNow.addingTimeInterval(20))
        let acceptedAt = runtimeNow.addingTimeInterval(21)
        let acceptedGraph = TelemetryGraph(model: rejectedModel, history: emptyRuntimeHistory, kind: "powerGraph", endTime: acceptedAt)
        check(!rejectedModel.readoutAttemptFailed && rejectedModel.readoutStatus(now: acceptedAt) == .current,
              "A later accepted success clears the failed attempt")
        check(acceptedGraph.runtimeEstimateText == "Battery-only estimate: 2h\u{00A0}06m" && acceptedGraph.runtimeEstimateReadout.freshness == .fresh,
              "The accepted fresh read shows the new value without Last known")
        let attemptNotSample = BatteryRuntimeEstimateReadout(estimate: currentEstimate, status: .current,
                                                             lastSuccessfulAt: runtimeNow, lastAttemptAt: runtimeNow.addingTimeInterval(5),
                                                             attemptFailed: false)
        check(attemptNotSample.freshness == .lastKnown(runtimeNow)
              && attemptNotSample.text == "Battery-only estimate: 2h\u{00A0}24m · Last known: " + standardTime(runtimeNow),
              "An accepted attempt that did not become the sample cannot clear stale UI")
        // An accepted reading that cannot supply a rate stays unavailable rather than becoming a
        // stale value or a guessed number.
        let invalidClock = FakeClock(runtimeNow)
        let invalidSnapshot = estimateSnapshot(watts: 20, plugged: true)
        let invalidReader = FixtureBatteryReader([invalidSnapshot])
        let invalidFake = FakeBackend()
        let invalidModel = BatteryModel(backend: invalidFake, store: StateStore(url: temp.appendingPathComponent("runtime-estimate-invalid.json")),
                                        startPolling: false, batteryReader: { await invalidReader.next() }, now: { invalidClock.now }, monotonicNow: { invalidClock.now.timeIntervalSinceReferenceDate })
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
                                        startPolling: false, batteryReader: { await averageReader.next() }, now: { averageClock.now }, monotonicNow: { averageClock.now.timeIntervalSinceReferenceDate })
        _ = await averageModel.refreshBatteryReadout(background: false, allowReuse: false)
        averageModel.state.preferences.remainingAverageMinutes = 15
        let avg15Graph = TelemetryGraph(model: averageModel, history: averageHistory, kind: "powerGraph", endTime: runtimeNow)
        let avg15Text = avg15Graph.runtimeEstimateText
        check(avg15Graph.runtimeEstimate.hours.map { abs($0 - 4.5) < 1e-12 } == true && avg15Graph.runtimeEstimateReadout.freshness == .historicalAverage(minutes: 15),
              "The 15 m mode keeps its 4.5 h math and is a historical average")
        check(avg15Text == "Battery-only average (0h\u{00A0}15m): 4h\u{00A0}30m", "The 15 m average is labelled as a historical average")
        let avg15Layouts = estimateLayouts(avg15Graph)
        runtimeRenders += avg15Layouts.renders
        check(avg15Layouts.renders == 2 && avg15Layouts.rendered, "The real power graph renders the 15 m historical average at 408 and 328 pt")
        averageModel.state.preferences.remainingAverageMinutes = 60
        let avg60Graph = TelemetryGraph(model: averageModel, history: averageHistory, kind: "powerGraph", endTime: runtimeNow)
        let avg60Text = avg60Graph.runtimeEstimateText
        check(avg60Graph.runtimeEstimate.hours.map { abs($0 - 135.0 / 70.0) < 1e-12 } == true && avg60Graph.runtimeEstimateReadout.freshness == .historicalAverage(minutes: 60),
              "The 1 h mode keeps its 135/70 h math and is a historical average")
        check(avg60Text == "Battery-only average (1h\u{00A0}00m): 1h\u{00A0}56m", "The 1 h average is labelled as a historical average")
        let avg60Layouts = estimateLayouts(avg60Graph)
        runtimeRenders += avg60Layouts.renders
        check(avg60Layouts.renders == 2 && avg60Layouts.rendered, "The real power graph renders the 1 h historical average at 408 and 328 pt")
        averageModel.state.preferences.remainingAverageMinutes = 15
        let emptyAvgGraph = TelemetryGraph(model: averageModel, history: emptyRuntimeHistory, kind: "powerGraph", endTime: runtimeNow)
        check(emptyAvgGraph.runtimeEstimateText == "Battery-only average (0h\u{00A0}15m): — (no samples in the averaging window)",
              "An empty averaging window keeps the explicit historical-average reason")
        let emptyAvgLayouts = estimateLayouts(emptyAvgGraph)
        runtimeRenders += emptyAvgLayouts.renders
        check(emptyAvgLayouts.renders == 2 && emptyAvgLayouts.rendered, "The real power graph renders the empty 15 m average at 408 and 328 pt")
        let delayedAverageClock = FakeClock(runtimeNow)
        let delayedAverageReader = FixtureBatteryReader([averageSnapshot])
        let delayedAverageFake = FakeBackend()
        let delayedAverageModel = BatteryModel(backend: delayedAverageFake, store: StateStore(url: temp.appendingPathComponent("runtime-estimate-delayed-average.json")),
                                               startPolling: false, batteryReader: { await delayedAverageReader.next() }, now: { delayedAverageClock.now }, monotonicNow: { delayedAverageClock.now.timeIntervalSinceReferenceDate })
        delayedAverageModel.recordBatterySnapshot(averageSnapshot, at: runtimeNow.addingTimeInterval(-120), monotonic: delayedAverageModel.monotonicNow() - 120)
        delayedAverageModel.state.preferences.remainingAverageMinutes = 15
        let delayedAvgGraph = TelemetryGraph(model: delayedAverageModel, history: averageHistory, kind: "powerGraph", endTime: runtimeNow)
        check(delayedAverageModel.readoutStatus(now: runtimeNow) == .delayed, "The delayed-average fixture starts with a delayed readout")
        check(delayedAvgGraph.runtimeEstimateText == "Battery-only average (0h\u{00A0}15m): 4h\u{00A0}30m" && delayedAvgGraph.runtimeEstimateReadout.freshness == .historicalAverage(minutes: 15),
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
        let average15HoursText = averageHistory.runtimeEstimate(snapshot: averageSnapshot, averagingMinutes: 15, now: runtimeNow).hours.map { String($0) } ?? "nil"
        let average60HoursText = averageHistory.runtimeEstimate(snapshot: averageSnapshot, averagingMinutes: 60, now: runtimeNow).hours.map { String($0) } ?? "nil"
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
