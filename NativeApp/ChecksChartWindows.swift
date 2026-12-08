#if SELF_TEST
import Foundation
import AppKit
import SwiftUI

extension NativeCheckContext {
    func runChartWindowChecks() async throws {
        // Health/Cycles headline freshness: a latest point that lacks health or cycles must not
        // suppress a measured value that is still inside the visible window. The headline names
        // the latest measured value and its timestamp as last known, says so honestly when the
        // window has no measurement at all, never reaches outside the window for a stale value,
        // and keeps a real zero CycleCount. The real cards are hosted offscreen at both widths.
        let headlineStart = Date()
        func headlinePoint(_ offset: TimeInterval, health: Double?, cycles: Int?) -> TelemetryPoint {
            TelemetryPoint(time: headlineStart.addingTimeInterval(offset), percent: 60, temperature: nil, batteryWatts: 0, systemWatts: nil,
                           health: health, cycles: cycles, healthAvailable: health != nil, cyclesAvailable: cycles != nil, plugged: nil)
        }
        let headlineReader = FixtureBatteryReader([BatterySnapshot()])
        let headlineFake = FakeBackend()
        let headlineModel = BatteryModel(backend: headlineFake, store: StateStore(url: temp.appendingPathComponent("telemetry-headline-model.json")), startPolling: false,
                                         batteryReader: { await headlineReader.next() }, now: { headlineStart })
        let headlineScenarios: [(name: String, minutes: Int, points: [TelemetryPoint])] = [
            ("latest present", 60, [headlinePoint(-120, health: 92, cycles: 10), headlinePoint(-60, health: 93, cycles: 11), headlinePoint(0, health: 94, cycles: 12)]),
            ("missing after measured", 60, [headlinePoint(-180, health: 90, cycles: 8), headlinePoint(-120, health: 91, cycles: 9), headlinePoint(-60, health: 92, cycles: 10), headlinePoint(0, health: nil, cycles: nil)]),
            ("all missing", 60, [headlinePoint(-180, health: nil, cycles: nil), headlinePoint(-120, health: nil, cycles: nil), headlinePoint(-60, health: nil, cycles: nil), headlinePoint(0, health: nil, cycles: nil)]),
            ("measured expired", 15, [headlinePoint(-1000, health: 95, cycles: 20), headlinePoint(-300, health: nil, cycles: nil), headlinePoint(-60, health: nil, cycles: nil)]),
            ("true zero", 60, [headlinePoint(-120, health: 90, cycles: 0), headlinePoint(-60, health: 90, cycles: 0), headlinePoint(0, health: nil, cycles: 0)])
        ]
        var headlineRenders = 0
        for scenario in headlineScenarios {
            headlineModel.state.preferences.graphMinutes = scenario.minutes
            for kind in ["healthGraph", "cyclesGraph"] {
                let history = TelemetryHistory(file: temp.appendingPathComponent("telemetry-headline-\(scenario.name.replacingOccurrences(of: " ", with: "-"))-\(kind).json"))
                history.points = scenario.points
                let graph = TelemetryGraph(model: headlineModel, history: history, kind: kind)
                let headline = graph.headline
                let valueText = graph.headlineValueText(headline)
                let detailText = graph.headlineDetailText(headline)
                let emptyText = graph.headlineEmptyText(headline)
                let segments = TelemetryGraph.plotSegments(kind: kind, points: graph.points) { kind == "healthGraph" ? $0.health : $0.cycles.map(Double.init) }
                let expectedValue: Double?
                let expectedLastKnown: Bool
                let expectedEmpty: String?
                switch scenario.name {
                case "latest present":
                    expectedValue = kind == "healthGraph" ? 94 : 12; expectedLastKnown = false; expectedEmpty = nil
                case "missing after measured":
                    expectedValue = kind == "healthGraph" ? 92 : 10; expectedLastKnown = true; expectedEmpty = nil
                case "all missing", "measured expired":
                    expectedValue = nil; expectedLastKnown = false
                    expectedEmpty = kind == "healthGraph" ? "No measured health in this window" : "No measured cycles in this window"
                case "true zero":
                    expectedValue = kind == "healthGraph" ? 90 : 0; expectedLastKnown = kind == "healthGraph"; expectedEmpty = nil
                default:
                    expectedValue = nil; expectedLastKnown = false; expectedEmpty = nil
                }
                check(headline.value == expectedValue && headline.lastKnown == expectedLastKnown,
                      "The \(kind) headline while \(scenario.name) uses the latest measured value in the visible window")
                check(emptyText == expectedEmpty, "The \(kind) headline while \(scenario.name) uses the honest no-measurement wording")
                if let expectedValue {
                    check(valueText == String(format: "%.0f ", expectedValue) + (kind == "cyclesGraph" ? "Cycles" : "%"),
                          "The \(kind) headline while \(scenario.name) renders the measured value, including a true zero")
                    if !expectedLastKnown { check(headline.measuredAt == headlineStart, "The \(kind) headline while \(scenario.name) dates the latest point") }
                } else {
                    check(valueText == nil, "The \(kind) headline while \(scenario.name) invents no value")
                    check(headline.measuredAt == nil, "The \(kind) headline while \(scenario.name) names no measurement time")
                }
                if expectedLastKnown {
                    check(abs((headline.measuredAt?.timeIntervalSince(headlineStart) ?? 0) + 60) < 0.001,
                          "The \(kind) headline while \(scenario.name) dates the last measured sample")
                    check(detailText == "Last known: " + headlineStart.addingTimeInterval(-60).formatted(date: .omitted, time: .standard),
                          "The \(kind) headline while \(scenario.name) labels the measured value and timestamp as last known")
                } else {
                    check(detailText == nil, "The \(kind) headline while \(scenario.name) is not labelled last known")
                }
                switch scenario.name {
                case "latest present", "missing after measured":
                    check(segments.count == 1 && segments[0].count == 3, "The \(kind) chart while \(scenario.name) keeps one measured run")
                case "all missing", "measured expired":
                    check(segments.isEmpty, "The \(kind) chart while \(scenario.name) plots no invented segment")
                case "true zero":
                    check(segments.count == 1 && segments[0].map(\.value) == (kind == "healthGraph" ? [90, 90] : [0, 0, 0]),
                          "The \(kind) chart while \(scenario.name) keeps every measured point and a real zero")
                default: break
                }
                if scenario.name == "measured expired" {
                    check(graph.points.count == 2 && graph.points.allSatisfy { kind == "healthGraph" ? $0.health == nil : $0.cycles == nil },
                          "The \(kind) headline ignores the measured sample outside the selected window")
                }
                for width in [408, 328] {
                    let layout = chartLayout(graph, width: CGFloat(width))
                    headlineRenders += 1
                    check(layout.image != nil && layout.size.width <= CGFloat(width) && layout.size.height > 100,
                          "The real \(kind) card renders at \(width) pt while \(scenario.name)")
                    check(layout.hosted != nil, "The hosted \(kind) card draws at \(width) pt while \(scenario.name)")
                }
                print("Telemetry headline \(scenario.name) \(kind): value=\(valueText ?? "none") detail=\(detailText ?? "none") empty=\(emptyText ?? "none") segments=\(segments.map(\.count))")
            }
        }
        let otherHistory = TelemetryHistory(file: temp.appendingPathComponent("telemetry-headline-other.json"))
        otherHistory.points = [headlinePoint(-120, health: nil, cycles: nil), headlinePoint(0, health: nil, cycles: nil)]
        temperatureGraph = TelemetryGraph(model: headlineModel, history: otherHistory, kind: "temperatureGraph")
        let temperatureHeadline = temperatureGraph.headline
        check(temperatureHeadline.value == nil && temperatureHeadline.measuredAt == nil && !temperatureHeadline.lastKnown
              && temperatureGraph.headlineEmptyText(temperatureHeadline) == nil && temperatureGraph.headlineDetailText(temperatureHeadline) == nil,
              "Other telemetry metrics keep their existing headline behavior")
        let headlineCalls = await headlineReader.callCount()
        check(headlineCalls == 0, "Rendering the Health/Cycles headlines and cards adds no battery-provider calls")
        check(headlineFake.calls.isEmpty, "The Health/Cycles headline checks perform no helper or CLI calls")
        check(headlineRenders == headlineScenarios.count * 2 * 2, "Every Health/Cycles scenario renders both charts at both widths")
        // Health/Cycles selected-window fixtures. A fake clock supplies one end time for sampling,
        // the x-axis domain and the headline; the histories cover a measured zero at the start with
        // a long unknown tail, two measured runs split by a real gap, and a fully unknown window.
        // The x-axis must span the whole selected interval even when the marks cover only a small
        // part of it, an isolated measured sample must still be a visible point, and changing the
        // window must move the domain and the headline together without inventing values.
        let windowClock = FakeClock(readoutStart)
        let windowEnd = windowClock.now
        let windowStart = windowEnd.addingTimeInterval(-3600)
        func windowPoint(_ minute: Int, health: Double?, cycles: Int?) -> TelemetryPoint {
            // The final sample is dated from the domain's own end so the exact-window assertion
            // cannot depend on Date arithmetic rounding a hair above or below the bound.
            let time = minute == 60 ? windowEnd : windowStart.addingTimeInterval(Double(minute) * 60)
            return TelemetryPoint(time: time, percent: 60, temperature: nil, batteryWatts: 0, systemWatts: nil,
                                  health: health, cycles: cycles, healthAvailable: health != nil, cyclesAvailable: cycles != nil, plugged: nil)
        }
        let isolatedHistory = TelemetryHistory(file: temp.appendingPathComponent("telemetry-window-isolated.json"))
        isolatedHistory.points = (0...60).map { minute in windowPoint(minute, health: minute == 0 ? 90 : nil, cycles: minute == 0 ? 0 : nil) }
        let twoRunHistory = TelemetryHistory(file: temp.appendingPathComponent("telemetry-window-two-runs.json"))
        twoRunHistory.points = (0...60).map { minute in
            let measured = (0...9).contains(minute) || (20...29).contains(minute)
            return windowPoint(minute, health: measured ? 90 + Double(minute) : nil, cycles: measured ? 100 + minute : nil)
        }
        let missingWindowHistory = TelemetryHistory(file: temp.appendingPathComponent("telemetry-window-missing.json"))
        missingWindowHistory.points = (0...60).map { windowPoint($0, health: nil, cycles: nil) }
        let windowReader = FixtureBatteryReader([BatterySnapshot()])
        let windowFake = FakeBackend()
        let windowModel = BatteryModel(backend: windowFake, store: StateStore(url: temp.appendingPathComponent("telemetry-window-model.json")), startPolling: false,
                                       batteryReader: { await windowReader.next() }, now: { windowClock.now })
        windowModel.state.preferences.graphMinutes = 60
        let twoRunLastMeasured = windowStart.addingTimeInterval(29 * 60)
        let isolatedExpected: (health: Double, cycles: Double, text: String, detail: String, style: [ChartMarkStyle]) =
            (90, 0, "90 %", "Last known: " + windowStart.formatted(date: .omitted, time: .standard), [.point])
        let isolatedHealthSegments: [[Double]] = [[90]]
        let isolatedCycleSegments: [[Double]] = [[0]]
        let twoRunExpected: (health: Double, cycles: Double, text: String, detail: String, style: [ChartMarkStyle]) =
            (119, 129, "119 %", "Last known: " + twoRunLastMeasured.formatted(date: .omitted, time: .standard), [.line, .line])
        let twoRunHealthSegments = [(0...9).map { 90 + Double($0) }, (20...29).map { 90 + Double($0) }]
        let twoRunCycleSegments = [(0...9).map { Double(100 + $0) }, (20...29).map { Double(100 + $0) }]
        var windowRenders = 0
        for kind in ["healthGraph", "cyclesGraph"] {
            let isolatedGraph = TelemetryGraph(model: windowModel, history: isolatedHistory, kind: kind, endTime: windowEnd)
            let twoRunGraph = TelemetryGraph(model: windowModel, history: twoRunHistory, kind: kind, endTime: windowEnd)
            let missingGraph = TelemetryGraph(model: windowModel, history: missingWindowHistory, kind: kind, endTime: windowEnd)
            check(isolatedGraph.selectedDomain.lowerBound == windowStart && isolatedGraph.selectedDomain.upperBound == windowEnd
                  && isolatedGraph.chartDomain == isolatedGraph.selectedDomain,
                  "The \(kind) chart pins its x-axis to the exact selected 60-minute window")
            check(isolatedGraph.points.count == 61 && isolatedGraph.points.first?.time == windowStart && isolatedGraph.points.last?.time == windowEnd,
                  "The isolated \(kind) window keeps every real history point, including the long unknown tail")
            let isolatedSegments = TelemetryGraph.plotSegments(kind: kind, points: isolatedGraph.points) { kind == "healthGraph" ? $0.health : $0.cycles.map(Double.init) }
            let isolatedChart = TelemetryChart(segments: isolatedSegments, title: "value", color: .red, domain: isolatedGraph.chartDomain,
                                               plotsIsolatedPoints: TelemetryGraph.breaksOnMissing(kind))
            check(isolatedSegments.map { $0.map(\.value) } == (kind == "healthGraph" ? isolatedHealthSegments : isolatedCycleSegments)
                  && isolatedSegments.map { isolatedChart.markStyle(for: $0) } == isolatedExpected.style,
                  "An isolated measured \(kind) sample is one point, not an invisible or bridged line")
            let isolatedHeadline = isolatedGraph.headline
            check(isolatedHeadline.value == (kind == "healthGraph" ? isolatedExpected.health : isolatedExpected.cycles) && isolatedHeadline.lastKnown
                  && isolatedHeadline.measuredAt == windowStart,
                  "The isolated \(kind) headline names the measured value at the exact start of the window as last known")
            check(isolatedGraph.headlineValueText(isolatedHeadline) == (kind == "healthGraph" ? isolatedExpected.text : "0 Cycles")
                  && isolatedGraph.headlineDetailText(isolatedHeadline) == isolatedExpected.detail
                  && isolatedGraph.headlineEmptyText(isolatedHeadline) == nil,
                  "The isolated \(kind) headline keeps the exact value, last-known time and no empty wording")
            let twoRunSegments = TelemetryGraph.plotSegments(kind: kind, points: twoRunGraph.points) { kind == "healthGraph" ? $0.health : $0.cycles.map(Double.init) }
            let twoRunChart = TelemetryChart(segments: twoRunSegments, title: "value", color: .red, domain: twoRunGraph.chartDomain,
                                             plotsIsolatedPoints: TelemetryGraph.breaksOnMissing(kind))
            check(twoRunGraph.points.count == 61 && twoRunSegments.map { $0.map(\.value) } == (kind == "healthGraph" ? twoRunHealthSegments : twoRunCycleSegments)
                  && twoRunSegments.map { twoRunChart.markStyle(for: $0) } == twoRunExpected.style,
                  "Two measured \(kind) runs separated by a real gap stay two line runs with no bridged value")
            let twoRunHeadline = twoRunGraph.headline
            check(twoRunHeadline.value == (kind == "healthGraph" ? twoRunExpected.health : twoRunExpected.cycles) && twoRunHeadline.lastKnown
                  && twoRunHeadline.measuredAt == twoRunLastMeasured,
                  "The two-run \(kind) headline names the newest measured value and its exact time")
            check(twoRunGraph.headlineValueText(twoRunHeadline) == (kind == "healthGraph" ? twoRunExpected.text : "129 Cycles")
                  && twoRunGraph.headlineDetailText(twoRunHeadline) == twoRunExpected.detail,
                  "The two-run \(kind) headline keeps the exact last-known wording")
            let missingSegments = TelemetryGraph.plotSegments(kind: kind, points: missingGraph.points) { kind == "healthGraph" ? $0.health : $0.cycles.map(Double.init) }
            let missingHeadline = missingGraph.headline
            check(missingGraph.points.count == 61 && missingSegments.isEmpty && missingGraph.chartDomain == missingGraph.selectedDomain,
                  "A fully unknown \(kind) window keeps the exact domain and plots no invented segment")
            check(missingHeadline.value == nil && !missingHeadline.lastKnown && missingHeadline.measuredAt == nil
                  && missingGraph.headlineValueText(missingHeadline) == nil
                  && missingGraph.headlineEmptyText(missingHeadline) == (kind == "healthGraph" ? "No measured health in this window" : "No measured cycles in this window"),
                  "A fully unknown \(kind) window keeps the honest empty wording and invents no value")
            for (name, graph) in [("isolated", isolatedGraph), ("two runs", twoRunGraph), ("fully missing", missingGraph)] {
                let normal = chartLayout(graph, width: 408)
                let narrow = chartLayout(graph, width: 328)
                windowRenders += 2
                check(normal.image != nil && normal.hosted != nil && normal.size.width <= 408 && normal.size.height > 100,
                      "The real \(kind) \(name) card renders at normal width with the fixed domain")
                check(narrow.image != nil && narrow.hosted != nil && narrow.size.width <= 328 && narrow.size.height > 100,
                      "The real \(kind) \(name) card renders at narrow width with the fixed domain")
                print("Telemetry window render \(kind) \(name): normal=\(normal.size.width)x\(normal.size.height) narrow=\(narrow.size.width)x\(narrow.size.height) hosted=\(normal.hosted != nil && narrow.hosted != nil)")
            }
            print("Telemetry window \(kind): isolatedDomain=\(isolatedGraph.selectedDomain.lowerBound.timeIntervalSince1970)...\(isolatedGraph.selectedDomain.upperBound.timeIntervalSince1970) isolatedPoints=\(isolatedGraph.points.count) isolatedSegments=\(isolatedSegments.map(\.count)) isolatedStyle=\(isolatedSegments.map { isolatedChart.markStyle(for: $0) }) isolatedHeadline=\(isolatedGraph.headlineValueText(isolatedHeadline) ?? "none") twoRunSegments=\(twoRunSegments.map(\.count)) twoRunHeadline=\(twoRunGraph.headlineValueText(twoRunHeadline) ?? "none") missingSegments=\(missingSegments.count)")
        }
        windowModel.state.preferences.graphMinutes = 40
        let clippedHealthSegments: [[Double]] = [(20...29).map { 90 + Double($0) }]
        let clippedCycleSegments: [[Double]] = [(20...29).map { Double(100 + $0) }]
        for kind in ["healthGraph", "cyclesGraph"] {
            let graph = TelemetryGraph(model: windowModel, history: twoRunHistory, kind: kind, endTime: windowEnd)
            let segments = TelemetryGraph.plotSegments(kind: kind, points: graph.points) { kind == "healthGraph" ? $0.health : $0.cycles.map(Double.init) }
            let headline = graph.headline
            check(graph.selectedDomain.lowerBound == windowEnd.addingTimeInterval(-2400) && graph.selectedDomain.upperBound == windowEnd
                  && graph.points.count == 41
                  && segments.map { $0.map(\.value) } == (kind == "healthGraph" ? clippedHealthSegments : clippedCycleSegments),
                  "Changing the \(kind) window to 40 minutes moves the exact domain and keeps only the measured run still inside it")
            check(headline.value == (kind == "healthGraph" ? 119 : 129) && headline.lastKnown && headline.measuredAt == twoRunLastMeasured,
                  "The 40-minute \(kind) headline follows the same selected window")
        }
        windowModel.state.preferences.graphMinutes = 15
        for kind in ["healthGraph", "cyclesGraph"] {
            let graph = TelemetryGraph(model: windowModel, history: twoRunHistory, kind: kind, endTime: windowEnd)
            let segments = TelemetryGraph.plotSegments(kind: kind, points: graph.points) { kind == "healthGraph" ? $0.health : $0.cycles.map(Double.init) }
            let headline = graph.headline
            check(graph.selectedDomain.lowerBound == windowEnd.addingTimeInterval(-900) && graph.selectedDomain.upperBound == windowEnd
                  && graph.points.count == 16 && segments.isEmpty,
                  "Changing the \(kind) window to 15 minutes moves the exact domain and plots nothing from outside it")
            check(headline.value == nil && !headline.lastKnown && headline.measuredAt == nil
                  && graph.headlineEmptyText(headline) == (kind == "healthGraph" ? "No measured health in this window" : "No measured cycles in this window"),
                  "The 15-minute \(kind) headline reads only the selected window and stays honestly empty")
        }
        levelGraph = TelemetryGraph(model: windowModel, history: isolatedHistory, kind: "levelGraph", endTime: windowEnd)
        check(levelGraph.chartDomain == nil && TelemetryChart.markStyle(segmentCount: 1, totalSegments: 1, plotsIsolatedPoints: false) == .line
              && TelemetryChart.markStyle(segmentCount: 1, totalSegments: 2, plotsIsolatedPoints: false) == .point,
              "Level and other non-break charts keep their existing auto-scaled domain and singleton mark behavior")
        check(TelemetryChart.markStyle(segmentCount: 2, totalSegments: 2, plotsIsolatedPoints: true) == .line,
              "A multi-sample Health/Cycles run is still drawn as a line")
        // Native hosted raster evidence: the isolated point must actually draw in the chart, while
        // the fully unknown window must draw no accent mark at all. Magenta is used only for this
        // check so axis labels and grid lines cannot be mistaken for a measurement.
        @MainActor func hostedAccentPixels(_ segments: [[ChartSample]], width: CGFloat) -> (size: NSSize, pixels: Int) {
            let chart = TelemetryChart(segments: segments, title: "value", color: Color(red: 1, green: 0, blue: 1), domain: windowStart...windowEnd,
                                       plotsIsolatedPoints: true).frame(width: width)
            let (window, hosting) = hostedWindow(chart, size: NSSize(width: width, height: 95))
            hosting.layoutSubtreeIfNeeded()
            let size = hosting.fittingSize
            guard let rep = hosting.bitmapImageRepForCachingDisplay(in: hosting.bounds) else { window.orderOut(nil); return (size, -1) }
            hosting.cacheDisplay(in: hosting.bounds, to: rep)
            var pixels = 0
            for y in 0..<rep.pixelsHigh {
                for x in 0..<rep.pixelsWide {
                    guard let color = rep.colorAt(x: x, y: y)?.usingColorSpace(.deviceRGB) else { continue }
                    if color.redComponent > 0.6 && color.greenComponent < 0.4 && color.blueComponent > 0.6 { pixels += 1 }
                }
            }
            window.orderOut(nil)
            return (size, pixels)
        }
        let isolatedCyclePlotSegments = TelemetryGraph.plotSegments(kind: "cyclesGraph", points: isolatedHistory.points) { $0.cycles.map(Double.init) }
        let missingCyclePlotSegments = TelemetryGraph.plotSegments(kind: "cyclesGraph", points: missingWindowHistory.points) { $0.cycles.map(Double.init) }
        for width in [408, 328] {
            let isolatedPixels = hostedAccentPixels(isolatedCyclePlotSegments, width: CGFloat(width))
            let missingPixels = hostedAccentPixels(missingCyclePlotSegments, width: CGFloat(width))
            check(isolatedPixels.size.width <= CGFloat(width) && isolatedPixels.size.height > 50 && isolatedPixels.pixels > 0,
                  "The isolated zero-cycle point rasterizes at \(width) pt")
            check(missingPixels.size.width <= CGFloat(width) && missingPixels.size.height > 50 && missingPixels.pixels == 0,
                  "The fully unknown window rasterizes no measurement mark at \(width) pt")
            print("Telemetry window raster \(width): isolatedSize=\(isolatedPixels.size.width)x\(isolatedPixels.size.height) isolatedAccentPixels=\(isolatedPixels.pixels) missingAccentPixels=\(missingPixels.pixels)")
        }
        let windowCalls = await windowReader.callCount()
        check(windowCalls == 0, "The selected-window fixtures add no battery-provider reads")
        check(windowFake.calls.isEmpty, "The selected-window fixtures perform no helper or CLI calls")
        check(!FileManager.default.fileExists(atPath: temp.appendingPathComponent("telemetry-window-isolated.json").path)
              && !FileManager.default.fileExists(atPath: temp.appendingPathComponent("telemetry-window-two-runs.json").path)
              && !FileManager.default.fileExists(atPath: temp.appendingPathComponent("telemetry-window-missing.json").path),
              "The selected-window fixtures never write history to disk")
        check(windowRenders == 12, "Every selected-window scenario renders both metrics at both widths")
        print("Telemetry window summary: kinds=2 widths=2 renders=\(windowRenders) providerCalls=\(windowCalls) helperCalls=0")
        print("Telemetry headline summary: scenarios=\(headlineScenarios.count) kinds=2 widths=2 renders=\(headlineRenders) providerCalls=\(headlineCalls) helperCalls=\(headlineFake.calls.count)")
    }
}
#endif
