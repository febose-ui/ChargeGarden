#if SELF_TEST
import Foundation
import AppKit
import SwiftUI

extension NativeCheckContext {
    func runChartInspectionChecks() async throws {
        // Historical sample inspection: opt-in, exact raw samples from the selected window (never
        // the thinned chart points), exact timestamps, an honest no-sample gap, and an honest
        // "did not report" for a sample that omitted the metric. Every fixture is in memory and
        // no provider, helper or history write is involved.
        let inspectClock = FakeClock(readoutStart)
        let inspectEnd = inspectClock.now
        let inspectStart = inspectEnd.addingTimeInterval(-3600)
        let inspectReader = FixtureBatteryReader([BatterySnapshot()])
        let inspectFake = FakeBackend()
        let inspectModel = BatteryModel(backend: inspectFake, store: StateStore(url: temp.appendingPathComponent("telemetry-inspect-model.json")), startPolling: false,
                                        batteryReader: { await inspectReader.next() }, now: { inspectClock.now })
        inspectModel.state.preferences.graphMinutes = 60
        inspectModel.state.preferences.temperatureFahrenheit = false
        func inspectPoint(_ minute: Int, health: Double? = 90, cycles: Int? = 0, percent: Double = 60,
                          temperature: Double? = 30, batteryWatts: Double = -10, systemWatts: Double? = nil) -> TelemetryPoint {
            let time = minute == 60 ? inspectEnd : inspectStart.addingTimeInterval(Double(minute) * 60)
            return TelemetryPoint(time: time, percent: percent, temperature: temperature, batteryWatts: batteryWatts,
                                  systemWatts: systemWatts, health: health, cycles: cycles,
                                  healthAvailable: health != nil, cyclesAvailable: cycles != nil, plugged: nil)
        }
        let inspectPoints = [
            inspectPoint(0, health: 90, cycles: 0, percent: 60, temperature: 30, batteryWatts: -10),
            inspectPoint(1, health: 91, cycles: 1, percent: 61, temperature: nil, batteryWatts: -11),
            inspectPoint(2, health: nil, cycles: nil, percent: 62, temperature: 31, batteryWatts: 12),
            inspectPoint(3, health: 93, cycles: 0, percent: 63, temperature: 0, batteryWatts: -5, systemWatts: 8),
            inspectPoint(4, health: nil, cycles: 0, percent: 64, temperature: 32, batteryWatts: 12, systemWatts: -3),
            inspectPoint(5, health: 95, cycles: 5, percent: 65, temperature: 33, batteryWatts: -14),
            inspectPoint(20, health: 96, cycles: 6, percent: 66, temperature: 34, batteryWatts: -15),
            inspectPoint(21, health: nil, cycles: nil, percent: 67, temperature: nil, batteryWatts: -16),
            inspectPoint(22, health: 97, cycles: 7, percent: 0, temperature: 35, batteryWatts: -17),
            inspectPoint(55, health: 98, cycles: 8, percent: 68, temperature: 36, batteryWatts: -18),
            inspectPoint(60, health: 99, cycles: 9, percent: 69, temperature: 37, batteryWatts: -19)
        ]
        let inspectHistory = TelemetryHistory(file: temp.appendingPathComponent("telemetry-inspect-sparse.json"))
        inspectHistory.points = inspectPoints
        let inspectHealthGraph = TelemetryGraph(model: inspectModel, history: inspectHistory, kind: "healthGraph", endTime: inspectEnd)
        let inspectCycleGraph = TelemetryGraph(model: inspectModel, history: inspectHistory, kind: "cyclesGraph", endTime: inspectEnd)
        let inspectLevelGraph = TelemetryGraph(model: inspectModel, history: inspectHistory, kind: "levelGraph", endTime: inspectEnd)
        let inspectTempGraph = TelemetryGraph(model: inspectModel, history: inspectHistory, kind: "temperatureGraph", endTime: inspectEnd)
        let inspectPowerGraph = TelemetryGraph(model: inspectModel, history: inspectHistory, kind: "powerGraph", endTime: inspectEnd)
        let inspectWindow = inspectHealthGraph.selectedWindow.points
        check(inspectWindow.count == inspectPoints.count && inspectWindow.first?.time == inspectPoints.first?.time
              && inspectWindow.last?.time == inspectPoints.last?.time,
              "The inspection fixture's raw window keeps every stored sample exactly")
        check(inspectHealthGraph.activeInspection == nil && !inspectHealthGraph.isInspecting
              && inspectHealthGraph.inspectionReadout == nil && inspectHealthGraph.inspectionMarker == nil,
              "A telemetry chart starts without an inspection marker or readout")
        check(ChartInspection.step(in: inspectWindow, from: nil, by: -1) == inspectPoints.last?.time
              && ChartInspection.step(in: inspectWindow, from: nil, by: 1) == inspectPoints.last?.time,
              "Starting inspection lands on the newest raw sample for either direction")
        check(ChartInspection.step(in: inspectWindow, from: inspectPoints[5].time, by: -1) == inspectPoints[4].time
              && ChartInspection.step(in: inspectWindow, from: inspectPoints[5].time, by: 1) == inspectPoints[6].time,
              "Previous and next step to the adjacent raw samples, including a sample that omitted the metric")
        check(ChartInspection.step(in: inspectWindow, from: inspectPoints[0].time, by: -1) == nil
              && ChartInspection.step(in: inspectWindow, from: inspectPoints[10].time, by: 1) == nil,
              "Inspection stops at the oldest and newest raw sample instead of wrapping")
        let gapTarget = ChartInspection.target(in: inspectWindow, at: inspectStart.addingTimeInterval(12 * 60))
        let gapReadout = TelemetryGraph.inspectionReadout(kind: "healthGraph", target: gapTarget, window: inspectWindow) { $0.health }
        check(gapTarget == .gap(start: inspectPoints[5].time, end: inspectPoints[6].time)
              && gapReadout?.content == .gap(start: inspectPoints[5].time, end: inspectPoints[6].time)
              && gapReadout?.time == nil && gapReadout?.ordinal == nil,
              "Pointing into the 15-minute no-sample interval resolves to the exact gap, not either sample")
        check(gapReadout.map { inspectHealthGraph.inspectionValueText($0) } == "No sample recorded"
              && gapReadout.map { inspectHealthGraph.inspectionDetailText($0) }?.contains("no recorded samples") == true
              && gapReadout.map { inspectHealthGraph.inspectionAccessibilityText($0) }?.contains("No sample between") == true,
              "A gap readout says there is no sample and shows no value")
        check(!(gapReadout.map { inspectHealthGraph.inspectionValueText($0) } ?? "").contains("95"),
              "A gap readout never borrows the value of the sample before it")
        check(ChartInspection.target(in: inspectWindow, at: inspectStart.addingTimeInterval(20)) == .sample(time: inspectPoints[0].time)
              && ChartInspection.target(in: inspectWindow, at: inspectStart.addingTimeInterval(40)) == .sample(time: inspectPoints[1].time)
              && ChartInspection.target(in: inspectWindow, at: inspectPoints[1].time) == .sample(time: inspectPoints[1].time),
              "Pointer inspection resolves to the nearest exact raw sample inside a normal sampling interval")
        let missingHealth = TelemetryGraph.inspectionReadout(kind: "healthGraph", target: .sample(time: inspectPoints[2].time), window: inspectWindow) { $0.health }!
        check(missingHealth.content == .notReported(field: "Health") && missingHealth.time == inspectPoints[2].time
              && missingHealth.ordinal == 3 && missingHealth.count == inspectPoints.count,
              "A sample that omitted Health keeps its own exact timestamp and ordinal")
        check(inspectHealthGraph.inspectionValueText(missingHealth) == "Did not report Health"
              && inspectHealthGraph.inspectionDetailText(missingHealth) == inspectHealthGraph.inspectionStamp(inspectPoints[2].time) + " · sample 3 of 11"
              && inspectHealthGraph.inspectionAccessibilityText(missingHealth) == "Sample at " + DisplayFormat.abbreviatedDateTime(inspectPoints[2].time, time: .standard) + " did not report Health.",
              "A missing Health sample shows the exact time and says the field was not reported")
        check(!inspectHealthGraph.inspectionValueText(missingHealth).contains("90")
              && !inspectHealthGraph.inspectionAccessibilityText(missingHealth).contains("90 %"),
              "A missing Health sample never shows an older measured value")
        let missingCycles = TelemetryGraph.inspectionReadout(kind: "cyclesGraph", target: .sample(time: inspectPoints[2].time), window: inspectWindow) { $0.cycles.map(Double.init) }!
        check(missingCycles.content == .notReported(field: "Cycles") && inspectCycleGraph.inspectionValueText(missingCycles) == "Did not report Cycles",
              "A sample that omitted Cycles says so instead of showing a zero")
        let zeroCycles = TelemetryGraph.inspectionReadout(kind: "cyclesGraph", target: .sample(time: inspectPoints[3].time), window: inspectWindow) { $0.cycles.map(Double.init) }!
        check(zeroCycles.content == .measured(0) && inspectCycleGraph.inspectionValueText(zeroCycles) == "0 Cycles"
              && zeroCycles.time == inspectPoints[3].time,
              "A real zero CycleCount is a measured inspection value, not absence")
        let zeroLevel = TelemetryGraph.inspectionReadout(kind: "levelGraph", target: .sample(time: inspectPoints[8].time), window: inspectWindow) { $0.percent }!
        check(zeroLevel.content == .measured(0) && inspectLevelGraph.inspectionValueText(zeroLevel) == "0 %",
              "A true zero battery percentage is a measured inspection value")
        let missingTemp = TelemetryGraph.inspectionReadout(kind: "temperatureGraph", target: .sample(time: inspectPoints[1].time), window: inspectWindow) { $0.temperature }!
        let zeroTemp = TelemetryGraph.inspectionReadout(kind: "temperatureGraph", target: .sample(time: inspectPoints[3].time), window: inspectWindow) { $0.temperature }!
        check(missingTemp.content == .notReported(field: "Temperature") && inspectTempGraph.inspectionValueText(missingTemp) == "Did not report Temperature"
              && zeroTemp.content == .measured(0) && inspectTempGraph.inspectionValueText(zeroTemp) == "0.0 °C",
              "An unreported temperature stays absent while a measured 0 °C stays measured")
        let dischargePower = TelemetryGraph.inspectionReadout(kind: "powerGraph", target: .sample(time: inspectPoints[0].time), window: inspectWindow) { $0.consumptionWatts }!
        let chargingPower = TelemetryGraph.inspectionReadout(kind: "powerGraph", target: .sample(time: inspectPoints[2].time), window: inspectWindow) { $0.consumptionWatts }!
        let systemPower = TelemetryGraph.inspectionReadout(kind: "powerGraph", target: .sample(time: inspectPoints[3].time), window: inspectWindow) { $0.consumptionWatts }!
        let rejectedPower = TelemetryGraph.inspectionReadout(kind: "powerGraph", target: .sample(time: inspectPoints[4].time), window: inspectWindow) { $0.consumptionWatts }!
        check(dischargePower.content == .measured(10) && inspectPowerGraph.inspectionValueText(dischargePower) == "10.0 W",
              "A negative cell wattage is inspected as the measured discharge rate")
        check(chargingPower.content == .notReported(field: "Power") && systemPower.content == .measured(8)
              && rejectedPower.content == .notReported(field: "Power"),
              "Charge power and a negative system reading are not presented as measured consumption")
        // The chart's selection is revalidated against the raw window on every render and cleared
        // when the range changes, so a sample outside the new window cannot reappear later.
        let wideSelection = ChartInspectionSelection(metric: "healthGraph", time: inspectPoints[0].time)
        let wideInspectGraph = TelemetryGraph(model: inspectModel, history: inspectHistory, kind: "healthGraph", endTime: inspectEnd, inspection: wideSelection)
        check(wideInspectGraph.activeInspection == wideSelection && wideInspectGraph.inspectionReadout?.time == inspectPoints[0].time
              && wideInspectGraph.isInspecting,
              "An injected selection is active while the raw window contains its exact sample")
        inspectModel.state.preferences.graphMinutes = 15
        let narrowInspectGraph = TelemetryGraph(model: inspectModel, history: inspectHistory, kind: "healthGraph", endTime: inspectEnd, inspection: wideSelection)
        check(narrowInspectGraph.activeInspection == nil && narrowInspectGraph.inspectionReadout == nil && narrowInspectGraph.inspectionMarker == nil,
              "A selection whose sample left the 15-minute window is cleared instead of retargeted")
        let keptSelection = ChartInspectionSelection(metric: "healthGraph", time: inspectPoints[9].time)
        let keptInspectGraph = TelemetryGraph(model: inspectModel, history: inspectHistory, kind: "healthGraph", endTime: inspectEnd, inspection: keptSelection)
        check(keptInspectGraph.activeInspection == keptSelection && keptInspectGraph.inspectionReadout?.time == inspectPoints[9].time,
              "A selection whose exact sample remains in the narrower window stays active")
        inspectModel.state.preferences.graphMinutes = 60
        let wrongMetric = ChartInspectionSelection(metric: "cyclesGraph", time: inspectPoints[0].time)
        let wrongMetricGraph = TelemetryGraph(model: inspectModel, history: inspectHistory, kind: "healthGraph", endTime: inspectEnd, inspection: wrongMetric)
        check(wrongMetricGraph.activeInspection == nil && wrongMetricGraph.inspectionReadout == nil,
              "A selection made for another metric is cleared instead of being applied to this chart")
        // Dense history: 12,000 raw samples, a 240-point chart. Inspection must resolve a sample the
        // sampler dropped, using a bounded number of comparisons rather than scanning the window.
        let denseInspectStart = inspectEnd.addingTimeInterval(-(24 * 60 * 60 - 60))
        var denseInspectPoints: [TelemetryPoint] = []
        denseInspectPoints.reserveCapacity(12000)
        for index in 0..<12000 {
            denseInspectPoints.append(TelemetryPoint(time: denseInspectStart.addingTimeInterval(Double(index) * 7),
                                                     percent: 50, temperature: nil, batteryWatts: -10, systemWatts: nil,
                                                     health: 90, cycles: index % 7, healthAvailable: true, cyclesAvailable: true, plugged: nil))
        }
        let denseInspectHistory = TelemetryHistory(file: temp.appendingPathComponent("telemetry-inspect-dense.json"))
        denseInspectHistory.points = denseInspectPoints
        inspectModel.state.preferences.graphMinutes = 1440
        let denseInspectGraph = TelemetryGraph(model: inspectModel, history: denseInspectHistory, kind: "cyclesGraph", endTime: inspectEnd)
        let denseWindow = denseInspectGraph.selectedWindow.points
        let omittedDense = denseInspectPoints[1]
        check(denseWindow.count == 12000 && denseInspectGraph.points.count <= TelemetryGraph.chartPointBudget,
              "The dense inspection fixture keeps 12,000 raw samples while the chart stays within its point budget")
        check(!denseInspectGraph.points.contains { $0.time == omittedDense.time },
              "The chart sampler omits the dense sample used by the inspection lookup")
        var denseProbes = 0
        let denseIndex = ChartInspection.sampleIndex(in: denseWindow, at: omittedDense.time, probe: { denseProbes += 1 })
        let denseReadout = TelemetryGraph.inspectionReadout(kind: "cyclesGraph", target: .sample(time: omittedDense.time), window: denseWindow) { $0.cycles.map(Double.init) }
        check(denseIndex == 1 && denseProbes <= 16 && denseReadout?.content == .measured(1)
              && denseReadout?.ordinal == 2 && denseReadout?.count == 12000,
              "Inspection resolves the raw dense sample in a bounded number of comparisons, not a scan")
        var stepProbes = 0
        let denseStepBack = ChartInspection.step(in: denseWindow, from: denseInspectPoints[6000].time, by: -1, probe: { stepProbes += 1 })
        check(denseStepBack == denseInspectPoints[5999].time && stepProbes <= 16,
              "Stepping through dense history is also bounded")
        // Out-of-inspection chart equality is unchanged; a marker or pointer mode changes it only
        // when it actually changes, never because the parent rebuilt the closure.
        let inspectSegments = TelemetryGraph.plotSegments(kind: "healthGraph", points: inspectHistory.points) { $0.health }
        let baseChart = TelemetryChart(segments: inspectSegments, title: "value", color: .red, domain: inspectStart...inspectEnd, plotsIsolatedPoints: true)
        let sameChart = TelemetryChart(segments: inspectSegments, title: "value", color: .red, domain: inspectStart...inspectEnd, plotsIsolatedPoints: true)
        let markedChart = TelemetryChart(segments: inspectSegments, title: "value", color: .red, domain: inspectStart...inspectEnd, plotsIsolatedPoints: true,
                                         inspected: ChartInspectionMarker(time: inspectPoints[0].time, value: 90))
        let sameMarkedChart = TelemetryChart(segments: inspectSegments, title: "value", color: .red, domain: inspectStart...inspectEnd, plotsIsolatedPoints: true,
                                             inspected: ChartInspectionMarker(time: inspectPoints[0].time, value: 90))
        let interactiveChart = TelemetryChart(segments: inspectSegments, title: "value", color: .red, domain: inspectStart...inspectEnd, plotsIsolatedPoints: true,
                                              inspected: ChartInspectionMarker(time: inspectPoints[0].time, value: 90), interactive: true, onPointerTime: { _ in })
        let otherInteractiveChart = TelemetryChart(segments: inspectSegments, title: "value", color: .red, domain: inspectStart...inspectEnd, plotsIsolatedPoints: true,
                                                   inspected: ChartInspectionMarker(time: inspectPoints[0].time, value: 90), interactive: true, onPointerTime: { _ in })
        check(baseChart == sameChart && baseChart.inspected == nil,
              "An uninspected chart keeps its previous Equatable inputs")
        check(markedChart != baseChart && markedChart == sameMarkedChart && interactiveChart == otherInteractiveChart && interactiveChart != markedChart,
              "Inspection changes chart equality only when the marker or pointer mode changes, not when the closure is rebuilt")
        let inspectedHealthGraph = TelemetryGraph(model: inspectModel, history: inspectHistory, kind: "healthGraph", endTime: inspectEnd,
                                                  inspection: ChartInspectionSelection(metric: "healthGraph", time: inspectPoints[0].time))
        let plainHealthGraph = TelemetryGraph(model: inspectModel, history: inspectHistory, kind: "healthGraph", endTime: inspectEnd)
        let inspectCSV = InsightsMath.telemetryCSV(inspectHistory.points)
        let inspectExport = InsightsMath.telemetryExportSelection(inspectHistory.points, range: .oneHour, now: inspectEnd)
        check(inspectedHealthGraph.headline == plainHealthGraph.headline && inspectedHealthGraph.chartNote == plainHealthGraph.chartNote
              && inspectedHealthGraph.points.map(\.time) == plainHealthGraph.points.map(\.time),
              "The latest headline, gap legend and plotted samples stay independent of inspection")
        check(inspectExport.points.count == inspectHistory.points.count && InsightsMath.telemetryCSV(inspectExport.points) == inspectCSV
              && SailingBand.range(upper: 80, delta: 5) == 75...80,
              "The range-aware CSV and sailing band stay independent of inspection")
        // Real hosted cards: the active bar must fit both widths, and a range change must clear it
        // rather than resurrect the old anchor when the wider range returns.
        for kind in ["healthGraph", "cyclesGraph"] {
            let graph = TelemetryGraph(model: inspectModel, history: inspectHistory, kind: kind, endTime: inspectEnd,
                                       inspection: ChartInspectionSelection(metric: kind, time: inspectPoints[2].time))
            let normal = chartLayout(graph, width: 408)
            let narrow = chartLayout(graph, width: 328)
            check(normal.image != nil && normal.hosted != nil && normal.size.width <= 408 && normal.size.height > 100,
                  "The real \(kind) card renders its active inspection bar at normal width")
            check(narrow.image != nil && narrow.hosted != nil && narrow.size.width <= 328 && narrow.size.height > 100,
                  "The real \(kind) card renders its active inspection bar at narrow width")
            check(graph.activeInspection != nil && graph.inspectionReadout?.content == .notReported(field: kind == "healthGraph" ? "Health" : "Cycles"),
                  "The hosted \(kind) selection resolves to the exact sample that omitted its metric")
            print("Telemetry inspection render \(kind): normal=\(normal.size.width)x\(normal.size.height) narrow=\(narrow.size.width)x\(narrow.size.height) value=\"\(graph.inspectionReadout.map { graph.inspectionValueText($0) } ?? "none")\"")
        }
        let gapBarView = ChartInspectionBar(valueText: inspectHealthGraph.inspectionValueText(gapReadout!),
                                            detailText: inspectHealthGraph.inspectionDetailText(gapReadout!),
                                            accessibilityText: inspectHealthGraph.inspectionAccessibilityText(gapReadout!),
                                            canPrevious: true, canNext: false, onPrevious: {}, onNext: {}, onEnd: {}).frame(width: 292)
        let (gapBarWindow, gapBarHosting) = hostedWindow(gapBarView, size: NSSize(width: 292, height: 120))
        gapBarHosting.layoutSubtreeIfNeeded()
        let gapBarFit = gapBarHosting.fittingSize
        let gapBarRenderer = ImageRenderer(content: gapBarView)
        gapBarRenderer.scale = 1
        let gapBarImage = gapBarRenderer.nsImage
        let gapBarHosted = hostedImage(gapBarHosting)
        gapBarWindow.orderOut(nil)
        check(gapBarImage != nil && gapBarHosted != nil && gapBarFit.width <= 292 && gapBarFit.height > 0,
              "The no-sample inspection bar renders inside the narrow card content width")
        inspectModel.state.preferences.graphMinutes = 60
        let transitionHistory = TelemetryHistory(file: temp.appendingPathComponent("telemetry-inspect-transition.json"))
        transitionHistory.points = (0...60).map { inspectPoint($0, health: 90, cycles: 0) }
        let inspectTransitionGraph = TelemetryGraph(model: inspectModel, history: transitionHistory, kind: "healthGraph", endTime: inspectEnd,
                                                    inspection: ChartInspectionSelection(metric: "healthGraph", time: inspectStart))
        let transitionView = inspectTransitionGraph.frame(width: 328)
        let (transitionWindow, transitionHosting) = hostedWindow(transitionView, size: NSSize(width: 328, height: 900))
        transitionHosting.layoutSubtreeIfNeeded()
        let activeHeight = transitionHosting.fittingSize.height
        inspectModel.state.preferences.graphMinutes = 15
        transitionHosting.rootView = TelemetryGraph(model: inspectModel, history: transitionHistory, kind: "healthGraph", endTime: inspectEnd).frame(width: 328)
        spinMainRunLoop(0.4)
        transitionHosting.layoutSubtreeIfNeeded()
        let clearedHeight = transitionHosting.fittingSize.height
        inspectModel.state.preferences.graphMinutes = 60
        transitionHosting.rootView = TelemetryGraph(model: inspectModel, history: transitionHistory, kind: "healthGraph", endTime: inspectEnd).frame(width: 328)
        spinMainRunLoop(0.4)
        transitionHosting.layoutSubtreeIfNeeded()
        let restoredHeight = transitionHosting.fittingSize.height
        transitionWindow.orderOut(nil)
        let plainTransition = TelemetryGraph(model: inspectModel, history: transitionHistory, kind: "healthGraph", endTime: inspectEnd)
        let plainTransitionLayout = chartLayout(plainTransition, width: 328)
        check(activeHeight > clearedHeight && abs(clearedHeight - plainTransitionLayout.size.height) < 1,
              "Changing the range clears the active inspection bar back to the plain card height")
        check(abs(restoredHeight - clearedHeight) < 1,
              "Returning to the wider range does not resurrect a selection cleared by the range change")
        let inspectCalls = await inspectReader.callCount()
        check(inspectHistory.points.count == inspectPoints.count && inspectHistory.points.map(\.time) == inspectPoints.map(\.time)
              && inspectHistory.points.allSatisfy { !$0.breakBefore }
              && denseInspectHistory.points.count == 12000,
              "Inspection and stepping leave the in-memory history untouched")
        check(inspectCalls == 0 && inspectFake.calls.isEmpty,
              "Inspection, stepping and rendering add no battery-provider, helper or CLI calls")
        check(!FileManager.default.fileExists(atPath: temp.appendingPathComponent("telemetry-inspect-sparse.json").path)
              && !FileManager.default.fileExists(atPath: temp.appendingPathComponent("telemetry-inspect-dense.json").path)
              && !FileManager.default.fileExists(atPath: temp.appendingPathComponent("telemetry-inspect-transition.json").path),
              "The inspection fixtures never write history to disk")
        print("Telemetry inspection: raw=\(inspectWindow.count) gap=\"\(gapReadout.map { inspectHealthGraph.inspectionValueText($0) } ?? "none")\" missingHealth=\"\(inspectHealthGraph.inspectionValueText(missingHealth))\" denseRaw=\(denseWindow.count) denseChart=\(denseInspectGraph.points.count) probes=\(denseProbes) stepProbes=\(stepProbes) heights=\(activeHeight)/\(clearedHeight)/\(restoredHeight) providerCalls=\(inspectCalls) helperCalls=\(inspectFake.calls.count)")
    }
}
#endif
