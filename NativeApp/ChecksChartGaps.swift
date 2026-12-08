#if SELF_TEST
import Foundation
import AppKit
import SwiftUI

extension NativeCheckContext {
    func runChartGapChecks() async throws {
        // Recording gaps are a property of the raw history, not of the chart's thinned samples.
        // A ten-minute measured run, a two-hour interval with no snapshot at all, then another
        // measured run must stay two segments. A dense, irregular 24 h run must stay one line
        // even though thinning spaces its samples wider than the raw gap threshold. A mixed
        // history with explicit level-only samples and a two-hour no-entry interval must break
        // at both, keep the real zero-cycle run, and stay inside the 240-point budget.
        let recordClock = FakeClock(readoutStart)
        let recordEnd = recordClock.now
        let recordStart = recordEnd.addingTimeInterval(-24 * 60 * 60)
        let recordReader = FixtureBatteryReader([BatterySnapshot()])
        let recordFake = FakeBackend()
        let recordModel = BatteryModel(backend: recordFake, store: StateStore(url: temp.appendingPathComponent("telemetry-recording-gap-model.json")), startPolling: false,
                                       batteryReader: { await recordReader.next() }, now: { recordClock.now })
        recordModel.state.preferences.graphMinutes = 1440
        func recordPoint(_ offset: TimeInterval, health: Double?, cycles: Int?) -> TelemetryPoint {
            TelemetryPoint(time: recordStart.addingTimeInterval(offset), percent: 60, temperature: nil, batteryWatts: 0, systemWatts: nil,
                           health: health, cycles: cycles, healthAvailable: health != nil, cyclesAvailable: cycles != nil, plugged: nil)
        }
        let recordingGapHistory = TelemetryHistory(file: temp.appendingPathComponent("telemetry-recording-gap.json"))
        let gapFirstRun = (0...10).map { recordPoint(Double($0 * 60), health: 90, cycles: 0) }
        let gapSecondRun = (0...10).map { recordPoint(7800 + Double($0 * 60), health: 91, cycles: 1) }
        recordingGapHistory.points = gapFirstRun + gapSecondRun
        let rawGapStarts = TelemetryGraph.gapStartIndices(in: recordingGapHistory.points[...])
        let thresholdPoints = [recordPoint(0, health: 90, cycles: 0), recordPoint(180, health: 90, cycles: 0)]
        let overThresholdPoints = [recordPoint(0, health: 90, cycles: 0), recordPoint(181, health: 90, cycles: 0)]
        check(TelemetryGraph.samplingGapInterval == 180 && TelemetryGraph.samplingGapInterval == 3 * TelemetryHistory.storedSampleSpacing,
              "The recording-gap threshold is three times the writer's one-minute sampling cadence")
        check(rawGapStarts == [11],
              "A two-hour empty interval is one raw recording gap after the tenth sample")
        check(TelemetryGraph.gapStartIndices(in: thresholdPoints[...]).isEmpty && TelemetryGraph.gapStartIndices(in: overThresholdPoints[...]) == [1],
              "An interval at the cadence threshold is still sampling; one second beyond it is a recording gap")
        for kind in ["healthGraph", "cyclesGraph"] {
            let graph = TelemetryGraph(model: recordModel, history: recordingGapHistory, kind: kind, endTime: recordEnd)
            let sampled = graph.points
            let flagged = sampled.filter(\.breakBefore)
            let value: (TelemetryPoint) -> Double? = { kind == "healthGraph" ? $0.health : $0.cycles.map(Double.init) }
            let segments = TelemetryGraph.plotSegments(kind: kind, points: sampled, value: value)
            let firstExpected = gapFirstRun.map(\.time)
            let secondExpected = gapSecondRun.map(\.time)
            check(sampled.count == 22 && sampled.first?.time == recordStart && sampled.last?.time == recordStart.addingTimeInterval(8400),
                  "The recording-gap \(kind) chart keeps every raw sample and the exact selected 24 h end")
            check(graph.selectedDomain == recordStart...recordEnd && graph.chartDomain == graph.selectedDomain,
                  "The recording-gap \(kind) chart keeps its exact selected time domain")
            check(flagged.count == 1 && flagged[0].time == recordStart.addingTimeInterval(7800) && value(flagged[0]) == (kind == "healthGraph" ? 91 : 1),
                  "The recording-gap \(kind) chart flags only the first real sample after the empty interval")
            check(sampled.allSatisfy { $0.time <= recordStart.addingTimeInterval(600) || $0.time >= recordStart.addingTimeInterval(7800) },
                  "The recording-gap \(kind) chart invents no sample inside the empty interval")
            check(segments.count == 2 && segments[0].map(\.time) == firstExpected && segments[1].map(\.time) == secondExpected,
                  "The recording-gap \(kind) segments end at 10 minutes and resume at 2 h 10 m with no interpolated timestamp")
            check(segments.map { $0.map(\.value) } == (kind == "healthGraph"
                                                        ? [Array(repeating: 90, count: 11), Array(repeating: 91, count: 11)]
                                                        : [Array(repeating: 0, count: 11), Array(repeating: 1, count: 11)]),
                  "The recording-gap \(kind) chart plots only real values, including a real zero cycle count")
            let headline = graph.headline
            check(headline.value == (kind == "healthGraph" ? 91 : 1) && !headline.lastKnown && headline.measuredAt == recordStart.addingTimeInterval(8400),
                  "The recording-gap \(kind) headline names the newest measured sample, not the gap")
            for width in [408, 328] {
                let layout = chartLayout(graph, width: CGFloat(width))
                check(layout.image != nil && layout.hosted != nil && layout.size.width <= CGFloat(width) && layout.size.height > 100,
                      "The real recording-gap \(kind) card renders at \(width) pt")
            }
        }
        check(recordingGapHistory.points.count == 22 && recordingGapHistory.points.allSatisfy { !$0.breakBefore },
              "Recording-gap sampling leaves the in-memory history and its rows untouched")
        var flaggedGapSample = gapSecondRun[0]
        flaggedGapSample.breakBefore = true
        let flaggedGapData = try JSONEncoder().encode([flaggedGapSample])
        let flaggedGapObject = try JSONSerialization.jsonObject(with: flaggedGapData) as! [[String: Any]]
        check(flaggedGapObject[0]["breakBefore"] == nil,
              "The presentation-only recording-gap flag is never written to history")
        let singletonGapHistory = TelemetryHistory(file: temp.appendingPathComponent("telemetry-singleton-gap.json"))
        singletonGapHistory.points = [recordPoint(0, health: 90, cycles: 0), recordPoint(7200, health: 91, cycles: 1)]
        let singletonGapGraph = TelemetryGraph(model: recordModel, history: singletonGapHistory, kind: "cyclesGraph", endTime: recordEnd)
        let singletonGapSegments = TelemetryGraph.plotSegments(kind: "cyclesGraph", points: singletonGapGraph.points) { $0.cycles.map(Double.init) }
        let singletonGapChart = TelemetryChart(segments: singletonGapSegments, title: "value", color: .red, domain: singletonGapGraph.chartDomain,
                                               plotsIsolatedPoints: true)
        check(singletonGapGraph.points.count == 2 && singletonGapSegments.map(\.count) == [1, 1]
              && singletonGapSegments.map { singletonGapChart.markStyle(for: $0) } == [.point, .point],
              "A measured sample on each side of a recording gap renders as two singleton dots")
        var flaggedLevelPoint = recordPoint(60, health: 90, cycles: 0)
        flaggedLevelPoint.breakBefore = true
        let nonBreakSegments = TelemetryGraph.plotSegments(kind: "powerGraph", points: [recordPoint(0, health: 90, cycles: 0), flaggedLevelPoint]) { $0.percent }
        check(nonBreakSegments.count == 1 && nonBreakSegments[0].count == 2,
              "Non-break charts keep their existing single-series semantics despite the recording-gap flag")
        // Dense irregular 24 h history: every adjacent raw interval is ordinary sampling, but the
        // 240-point stride makes adjacent sampled points minutes apart. Only raw cadence may
        // decide, so this stays one smooth line.
        let denseIrregularHistory = TelemetryHistory(file: temp.appendingPathComponent("telemetry-dense-irregular.json"))
        var denseIrregular = (0..<1440).map { index -> TelemetryPoint in
            let jitter = index % 3 == 0 ? -20.0 : index % 3 == 1 ? 20.0 : 0.0
            return recordPoint(Double(index) * 60 + jitter, health: 90 + Double(index % 3), cycles: index)
        }
        denseIrregular[denseIrregular.count - 1] = recordPoint(86400, health: 93, cycles: 1440)
        denseIrregularHistory.points = denseIrregular
        check(TelemetryGraph.gapStartIndices(in: denseIrregular[...]).isEmpty,
              "Ordinary irregular 24 h sampling contains no raw recording gap")
        for kind in ["healthGraph", "cyclesGraph"] {
            let graph = TelemetryGraph(model: recordModel, history: denseIrregularHistory, kind: kind, endTime: recordEnd)
            let sampled = graph.points
            let segments = TelemetryGraph.plotSegments(kind: kind, points: sampled) { kind == "healthGraph" ? $0.health : $0.cycles.map(Double.init) }
            check(sampled.count <= TelemetryGraph.chartPointBudget && sampled.allSatisfy { !$0.breakBefore } && segments.count == 1,
                  "The dense irregular 24 h \(kind) chart stays one smooth segment within the 240-point budget")
            check(zip(sampled, sampled.dropFirst()).contains { $1.time.timeIntervalSince($0.time) > TelemetryGraph.samplingGapInterval },
                  "The dense irregular \(kind) fixture really does thin to sampled intervals wider than the raw gap threshold")
            check(sampled.last?.time == recordEnd && segments.last?.last?.time == recordEnd,
                  "The dense irregular \(kind) chart keeps its newest sample and exact selected end")
            let headline = graph.headline
            check(headline.value == (kind == "healthGraph" ? 93 : 1440) && !headline.lastKnown && headline.measuredAt == recordEnd,
                  "The dense irregular \(kind) headline reads the newest measured sample")
            for width in [408, 328] {
                let layout = chartLayout(graph, width: CGFloat(width))
                check(layout.image != nil && layout.hosted != nil && layout.size.width <= CGFloat(width) && layout.size.height > 100,
                      "The real dense irregular \(kind) card renders at \(width) pt")
            }
        }
        // Mixed 24 h history: a real zero-cycle run, an explicit level-only hour, and a two-hour
        // interval with no history rows at all. The honest set exceeds the budget, so this also
        // exercises the bounded sampler and its exact run boundaries.
        let mixedGapHistory = TelemetryHistory(file: temp.appendingPathComponent("telemetry-mixed-gap.json"))
        var mixedGapPoints: [TelemetryPoint] = []
        for index in 0..<2880 {
            if (1440...1679).contains(index) { continue }
            let levelOnly = (600...719).contains(index)
            let offset = index == 2879 ? 86400.0 : Double(index) * 30
            mixedGapPoints.append(recordPoint(offset, health: levelOnly ? nil : 90 + Double(index % 2),
                                             cycles: levelOnly ? nil : (index < 600 ? 0 : index)))
        }
        mixedGapHistory.points = mixedGapPoints
        check(mixedGapHistory.points.count == 2640 && TelemetryGraph.gapStartIndices(in: mixedGapHistory.points[...]) == [1440],
              "The mixed 24 h history has one explicit level-only hour and one two-hour no-entry recording gap")
        for kind in ["healthGraph", "cyclesGraph"] {
            let graph = TelemetryGraph(model: recordModel, history: mixedGapHistory, kind: kind, endTime: recordEnd)
            let sampled = graph.points
            let segments = TelemetryGraph.plotSegments(kind: kind, points: sampled) { kind == "healthGraph" ? $0.health : $0.cycles.map(Double.init) }
            check(sampled.count <= TelemetryGraph.chartPointBudget,
                  "The mixed \(kind) chart stays within the 240-point budget")
            check(sampled.contains { $0.time == recordStart.addingTimeInterval(600 * 30) && $0.health == nil },
                  "The mixed \(kind) chart keeps one real level-only marker at the start of the explicit gap")
            check(segments.count == 3
                  && segments[0].first?.time == recordStart && segments[0].last?.time == recordStart.addingTimeInterval(599 * 30)
                  && segments[1].first?.time == recordStart.addingTimeInterval(720 * 30) && segments[1].last?.time == recordStart.addingTimeInterval(1439 * 30)
                  && segments[2].first?.time == recordStart.addingTimeInterval(1680 * 30) && segments[2].last?.time == recordEnd,
                  "The mixed \(kind) segments keep exact boundaries at the explicit level-only hour and the two-hour no-entry interval")
            check(segments.flatMap { $0 }.allSatisfy { sample in
                let offset = sample.time.timeIntervalSince(recordStart)
                return offset <= 599 * 30 || (offset >= 720 * 30 && offset <= 1439 * 30) || offset >= 1680 * 30
            }, "The mixed \(kind) chart plots no interpolated sample inside either gap")
            if kind == "cyclesGraph" {
                check(segments[0].allSatisfy { $0.value == 0 },
                      "The mixed cycles chart keeps the real zero-cycle run instead of treating it as absence")
            }
            let headline = graph.headline
            check(headline.value == (kind == "healthGraph" ? 91 : 2879) && !headline.lastKnown && headline.measuredAt == recordEnd,
                  "The mixed \(kind) headline names the newest measured sample after both gaps")
            for width in [408, 328] {
                let layout = chartLayout(graph, width: CGFloat(width))
                check(layout.image != nil && layout.hosted != nil && layout.size.width <= CGFloat(width) && layout.size.height > 100,
                      "The real mixed \(kind) card renders at \(width) pt")
            }
        }
        check(mixedGapHistory.points.count == 2640 && mixedGapHistory.points.allSatisfy { !$0.breakBefore },
              "Mixed-gap sampling leaves the in-memory history untouched")
        check(!FileManager.default.fileExists(atPath: temp.appendingPathComponent("telemetry-recording-gap.json").path)
              && !FileManager.default.fileExists(atPath: temp.appendingPathComponent("telemetry-dense-irregular.json").path)
              && !FileManager.default.fileExists(atPath: temp.appendingPathComponent("telemetry-mixed-gap.json").path)
              && !FileManager.default.fileExists(atPath: temp.appendingPathComponent("telemetry-singleton-gap.json").path),
              "The recording-gap fixtures never write history to disk")
        let recordCalls = await recordReader.callCount()
        check(recordCalls == 0 && recordFake.calls.isEmpty,
              "Recording-gap sampling and rendering add no battery-provider, helper or CLI calls")
        let gapPrintPoints = TelemetryGraph(model: recordModel, history: recordingGapHistory, kind: "healthGraph", endTime: recordEnd).points
        print("Telemetry recording gaps: threshold=\(TelemetryGraph.samplingGapInterval) rawGapStarts=\(rawGapStarts) gapSegments=\(TelemetryGraph.plotSegments(kind: "healthGraph", points: gapPrintPoints) { $0.health }.map(\.count)) densePoints=\(TelemetryGraph(model: recordModel, history: denseIrregularHistory, kind: "healthGraph", endTime: recordEnd).points.count) mixedPoints=\(TelemetryGraph(model: recordModel, history: mixedGapHistory, kind: "cyclesGraph", endTime: recordEnd).points.count) providerCalls=\(recordCalls) helperCalls=\(recordFake.calls.count)")
    }
}
#endif
