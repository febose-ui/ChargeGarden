#if SELF_TEST
import Foundation
import AppKit
import SwiftUI

extension NativeCheckContext {
    func runTelemetryHistoryChecks() async throws {
        // Telemetry health/cycles must carry per-field absence from the snapshot into history and
        // the charts. Old history wrote 0 for a missing field; the new writer stores nil, decodes
        // legacy health 0 as absence and keeps legacy 0 cycles as a valid measured zero. A
        // measured → level-only → measured sequence must leave a real gap, not a false dip to
        // zero, and a real 0 CycleCount must still plot. Hosting the real chart cards at both
        // widths must not add provider or helper calls.
        let telemetryClock = FakeClock(readoutStart)
        let telemetryMeasuredA = BatterySnapshot.parse(["CurrentCapacity": 64, "ExternalConnected": true, "AppleRawExternalConnected": true, "IsCharging": false, "CycleCount": 0,
                                                        "NominalChargeCapacity": 4600, "DesignCapacity": 5000, "AppleRawMaxCapacity": 4700, "BatteryHealth": "Good",
                                                        "Amperage": 0, "Voltage": 12000])
        let telemetryPartial = BatterySnapshot.parse(["CurrentCapacity": 63, "ExternalConnected": true, "AppleRawExternalConnected": true, "IsCharging": false,
                                                      "Amperage": 0, "Voltage": 12000])
        let telemetryMeasuredB = BatterySnapshot.parse(["CurrentCapacity": 63, "ExternalConnected": true, "AppleRawExternalConnected": true, "IsCharging": false, "CycleCount": 0,
                                                        "NominalChargeCapacity": 4550, "DesignCapacity": 5000, "AppleRawMaxCapacity": 4650, "BatteryHealth": "Good",
                                                        "Amperage": 0, "Voltage": 12000])
        check(telemetryMeasuredA.healthAvailable && telemetryMeasuredA.cycleCountReported && telemetryMeasuredA.maximumHealth == 94 && telemetryMeasuredA.cycles == 0,
              "The telemetry sequence starts with measured health and a real zero CycleCount")
        check(telemetryPartial.available && !telemetryPartial.healthAvailable && !telemetryPartial.cycleCountReported,
              "The telemetry sequence's middle sample is level-only with no health or cycle fields")
        let telemetryReader = FixtureBatteryReader([telemetryMeasuredA, telemetryPartial, telemetryMeasuredB])
        let telemetryFake = FakeBackend()
        let telemetryURL = temp.appendingPathComponent("telemetry-freshness-history.json")
        let telemetryModel = BatteryModel(backend: telemetryFake, store: StateStore(url: temp.appendingPathComponent("telemetry-freshness-model.json")), startPolling: false,
                                          batteryReader: { await telemetryReader.next() }, now: { telemetryClock.now })
        let telemetryHistory = TelemetryHistory(file: telemetryURL)
        var telemetryReadings: [BatterySnapshot] = []
        for _ in 0..<3 { telemetryReadings.append(await telemetryModel.refreshBatteryReadout(allowReuse: false)) }
        for (i, reading) in telemetryReadings.enumerated() { telemetryHistory.append(reading, minimumSpacing: 0, at: Date().addingTimeInterval(Double(i - 3))) }
        telemetryHistory.flush()
        let telemetryCalls = await telemetryReader.callCount()
        check(telemetryCalls == 3 && telemetryReadings.map(\.maximumHealth) == [94, 0, 93],
              "The deterministic offline sequence reads measured, level-only, measured exactly once each")
        check(telemetryHistory.points.count == 3 && telemetryHistory.points[0].health == 94 && telemetryHistory.points[0].cycles == 0
              && telemetryHistory.points[1].health == nil && telemetryHistory.points[1].cycles == nil
              && telemetryHistory.points[2].health == 93 && telemetryHistory.points[2].cycles == 0,
              "A level-only sample is stored as explicit absence while measured values and a real zero cycles are retained")
        let healthSegments = TelemetryGraph.plotSegments(kind: "healthGraph", points: telemetryHistory.points) { $0.health }
        let cycleSegments = TelemetryGraph.plotSegments(kind: "cyclesGraph", points: telemetryHistory.points) { $0.cycles.map(Double.init) }
        check(healthSegments.count == 2 && healthSegments.map { $0.map(\.value) } == [[94], [93]],
              "The Health chart splits at the level-only sample and keeps only measured values")
        check(healthSegments.flatMap { $0 }.allSatisfy { $0.value > 0 },
              "No missing health sample is plotted as a zero")
        check(cycleSegments.count == 2 && cycleSegments.map { $0.map(\.value) } == [[0], [0]],
              "The Cycles chart keeps real zero-cycle measurements and splits at the missing sample")
        check(cycleSegments.flatMap { $0 }.allSatisfy { $0.value == 0 },
              "A real zero CycleCount is plotted as 0 rather than dropped")
        healthGraph = TelemetryGraph(model: telemetryModel, history: telemetryHistory, kind: "healthGraph")
        let cycleGraph = TelemetryGraph(model: telemetryModel, history: telemetryHistory, kind: "cyclesGraph")
        check(healthGraph.value(telemetryHistory.points[2]) == 93 && healthGraph.value(telemetryHistory.points[1]) == nil,
              "The Health chart header reads the measured value and shows nothing for absence")
        check(cycleGraph.value(telemetryHistory.points[2]) == 0 && cycleGraph.value(telemetryHistory.points[1]) == nil,
              "The Cycles chart header shows a real zero and nothing for absence")
        // Thinning must not drop the one partial sample between two measured runs; otherwise the
        // chart would interpolate a line across the gap even though the history is honest.
        let denseHistory = TelemetryHistory()
        let denseStart = Date().addingTimeInterval(-3000)
        denseHistory.points = (0..<300).map { index in
            TelemetryPoint(time: denseStart.addingTimeInterval(Double(index) * 10), percent: 50, temperature: 30, batteryWatts: 0, systemWatts: nil,
                           health: index == 151 ? nil : 90, cycles: 100)
        }
        denseGraph = TelemetryGraph(model: telemetryModel, history: denseHistory, kind: "healthGraph")
        densePoints = denseGraph.points
        let densePartial = densePoints.filter { $0.time == denseStart.addingTimeInterval(1510) }
        check(densePoints.count <= 241 && densePartial.count == 1 && densePartial[0].health == nil,
              "Chart thinning keeps the one absent sample that separates measured segments")
        denseSegments = TelemetryGraph.plotSegments(kind: "healthGraph", points: densePoints) { $0.health }
        check(denseSegments.count == 2 && denseSegments[0].last?.time == denseStart.addingTimeInterval(1500) && denseSegments[1].first?.time == denseStart.addingTimeInterval(1520),
              "A thinned Health chart still breaks at the absence instead of interpolating across it")
        // Deterministic long alternating fixture: one measured sample, one level-only sample,
        // repeated across the full 24 h window. The measured samples carry a real zero cycle
        // count. This is presentation-only history in memory; no file is written and no provider
        // is read. Baseline measurement of the existing sampler before the bounded-sampler fix.
        alternatingNow = Date()
        let alternatingStart = alternatingNow.addingTimeInterval(-(24 * 60 * 60 - 60))
        var alternatingPoints: [TelemetryPoint] = []
        alternatingPoints.reserveCapacity(1440)
        for index in 0..<1440 {
            let measured = index.isMultiple(of: 2)
            alternatingPoints.append(TelemetryPoint(time: alternatingStart.addingTimeInterval(Double(index) * 60), percent: 60, temperature: nil, batteryWatts: 0, systemWatts: nil,
                                                   health: measured ? 90 : nil, cycles: measured ? 0 : nil, healthAvailable: measured, cyclesAvailable: measured, plugged: nil))
        }
        let alternatingHistoryURL = temp.appendingPathComponent("telemetry-alternating-history.json")
        alternatingHistory = TelemetryHistory(file: alternatingHistoryURL)
        alternatingHistory.points = alternatingPoints
        let alternatingReader = FixtureBatteryReader([BatterySnapshot()])
        let alternatingFake = FakeBackend()
        alternatingModel = BatteryModel(backend: alternatingFake, store: StateStore(url: temp.appendingPathComponent("telemetry-alternating-model.json")), startPolling: false,
                                            batteryReader: { await alternatingReader.next() }, now: { self.alternatingNow })
        alternatingModel.state.preferences.graphMinutes = 1440
        @MainActor func timedChart(_ graph: TelemetryGraph, width: CGFloat, repeats: Int = 3) -> (size: NSSize, image: NSImage?, hosted: NSImage?, medianDrawMs: Double, medianRenderMs: Double) {
            var draws: [Double] = []
            var renders: [Double] = []
            var resultSize = NSSize.zero
            var resultImage: NSImage?
            var resultHosted: NSImage?
            for _ in 0..<repeats {
                let view = graph.frame(width: width)
                let (window, hosting) = hostedWindow(view, size: NSSize(width: width, height: 900))
                hosting.layoutSubtreeIfNeeded()
                let start = CFAbsoluteTimeGetCurrent()
                let hosted = hostedImage(hosting)
                draws.append((CFAbsoluteTimeGetCurrent() - start) * 1000)
                let renderStart = CFAbsoluteTimeGetCurrent()
                let renderer = ImageRenderer(content: view)
                renderer.scale = 1
                resultImage = renderer.nsImage
                renders.append((CFAbsoluteTimeGetCurrent() - renderStart) * 1000)
                resultSize = hosting.fittingSize
                resultHosted = hosted
                window.orderOut(nil)
            }
            return (resultSize, resultImage, resultHosted, draws.sorted()[draws.count / 2], renders.sorted()[renders.count / 2])
        }
        let alternatingNewestMeasured = alternatingPoints.last(where: { $0.health != nil })!
        for kind in ["healthGraph", "cyclesGraph"] {
            let graph = TelemetryGraph(model: alternatingModel, history: alternatingHistory, kind: kind)
            let sampled = graph.points
            let segments = TelemetryGraph.plotSegments(kind: kind, points: sampled) { kind == "healthGraph" ? $0.health : $0.cycles.map(Double.init) }
            let measuredValues = segments.flatMap { $0 }
            let newestMeasured = alternatingPoints.last(where: { kind == "healthGraph" ? $0.health != nil : $0.cycles != nil })
            check(sampled.count <= TelemetryGraph.chartPointBudget && sampled.count == Set(sampled.map(\.time)).count && zip(sampled, sampled.dropFirst()).allSatisfy { $0.time < $1.time },
                  "The alternating 24 h \(kind) fixture stays within the 240-point budget in time order")
            check(newestMeasured.map { newest in sampled.contains { $0.time == newest.time } } ?? false,
                  "The alternating 24 h \(kind) fixture keeps the newest measured sample")
            check(sampled.last?.time == alternatingNow,
                  "The alternating 24 h \(kind) fixture keeps the newest sample")
            check(segments.count <= TelemetryGraph.chartPointBudget / 2 && segments.allSatisfy { $0.count == 1 },
                  "The alternating 24 h \(kind) fixture keeps every plotted measured run separate from the next")
            check(measuredValues.allSatisfy { kind == "healthGraph" ? $0.value == 90 : $0.value == 0 },
                  "The alternating 24 h \(kind) fixture plots only measured values, including real zero cycles")
            let headline = graph.headline
            let expectedValue: Double = kind == "healthGraph" ? 90 : 0
            check(headline.value == expectedValue && headline.lastKnown && headline.measuredAt == alternatingNewestMeasured.time,
                  "The alternating 24 h \(kind) headline keeps the newest measured value as last known")
            check(graph.headlineDetailText(headline) == "Last known: " + DisplayFormat.time(alternatingNewestMeasured.time),
                  "The alternating 24 h \(kind) headline keeps the exact last-known wording")
            check(graph.headlineEmptyText(headline) == nil, "The alternating 24 h \(kind) headline is not empty while a measurement exists")
            let normal = timedChart(graph, width: 408)
            let narrow = timedChart(graph, width: 328)
            check(normal.image != nil && normal.hosted != nil && normal.size.width <= 408 && normal.size.height > 100,
                  "The alternating 24 h \(kind) card renders at normal width")
            check(narrow.image != nil && narrow.hosted != nil && narrow.size.width <= 328 && narrow.size.height > 100,
                  "The alternating 24 h \(kind) card renders at narrow width")
            print("Alternating 24h \(kind): history=\(alternatingPoints.count) sampled=\(sampled.count) segments=\(segments.count) measuredPoints=\(segments.reduce(0) { $0 + $1.count }) normal=\(normal.size.width)x\(normal.size.height) drawMs=\(String(format: "%.1f", normal.medianDrawMs)) renderMs=\(String(format: "%.1f", normal.medianRenderMs)) narrow=\(narrow.size.width)x\(narrow.size.height) drawMs=\(String(format: "%.1f", narrow.medianDrawMs)) renderMs=\(String(format: "%.1f", narrow.medianRenderMs))")
        }
        check(alternatingHistory.points.count == 1440, "Chart sampling leaves the in-memory 24 h history untouched")
        // A fully measured 24 h window keeps one smooth segment, and a window with no measured
        // sample keeps the exact empty wording without inventing points.
        let contiguousHistory = TelemetryHistory(file: temp.appendingPathComponent("telemetry-contiguous-history.json"))
        contiguousHistory.points = alternatingPoints.map { point in
            var measured = point
            measured.health = 90; measured.cycles = 0; measured.healthAvailable = true; measured.cyclesAvailable = true
            return measured
        }
        let emptyAlternatingHistory = TelemetryHistory(file: temp.appendingPathComponent("telemetry-empty-alternating-history.json"))
        emptyAlternatingHistory.points = alternatingPoints.map { point in
            var absent = point
            absent.health = nil; absent.cycles = nil; absent.healthAvailable = false; absent.cyclesAvailable = false
            return absent
        }
        let measuredTailHistory = TelemetryHistory(file: temp.appendingPathComponent("telemetry-measured-tail-history.json"))
        var measuredTail = Array(alternatingPoints.dropLast())
        var tailMeasured = alternatingPoints[alternatingPoints.count - 1]
        tailMeasured.health = 90; tailMeasured.cycles = 0; tailMeasured.healthAvailable = true; tailMeasured.cyclesAvailable = true
        measuredTail.append(tailMeasured)
        measuredTailHistory.points = measuredTail
        for kind in ["healthGraph", "cyclesGraph"] {
            let contiguousGraph = TelemetryGraph(model: alternatingModel, history: contiguousHistory, kind: kind)
            let contiguousSegments = TelemetryGraph.plotSegments(kind: kind, points: contiguousGraph.points) { kind == "healthGraph" ? $0.health : $0.cycles.map(Double.init) }
            check(contiguousGraph.points.count <= TelemetryGraph.chartPointBudget && contiguousSegments.count == 1 && contiguousSegments[0].count == contiguousGraph.points.count,
                  "A contiguous 24 h \(kind) chart stays one smooth segment within budget")
            let emptyGraph = TelemetryGraph(model: alternatingModel, history: emptyAlternatingHistory, kind: kind)
            let emptyHeadline = emptyGraph.headline
            check(emptyGraph.points.allSatisfy { emptyGraph.value($0) == nil } && emptyHeadline.value == nil && emptyGraph.headlineDetailText(emptyHeadline) == nil
                  && emptyGraph.headlineEmptyText(emptyHeadline) == (kind == "healthGraph" ? "No measured health in this window" : "No measured cycles in this window"),
                  "A fully absent 24 h \(kind) chart keeps the exact empty wording and plots nothing")
            let tailGraph = TelemetryGraph(model: alternatingModel, history: measuredTailHistory, kind: kind)
            let tailSegments = TelemetryGraph.plotSegments(kind: kind, points: tailGraph.points) { kind == "healthGraph" ? $0.health : $0.cycles.map(Double.init) }
            let tail = tailSegments.last ?? []
            let tailHeadline = tailGraph.headline
            check(tailGraph.points.count <= TelemetryGraph.chartPointBudget && tailGraph.points.last?.time == alternatingNow
                  && tailSegments.count <= TelemetryGraph.chartPointBudget / 2 && tail.count == 2
                  && tail.first?.time == alternatingPoints[alternatingPoints.count - 2].time && tail.last?.time == alternatingNow,
                  "A measured newest sample in a 24 h \(kind) chart keeps the newest measured point and its contiguous tail within budget")
            check(tailHeadline.value == (kind == "healthGraph" ? 90 : 0) && !tailHeadline.lastKnown && tailHeadline.measuredAt == alternatingNow,
                  "A measured newest sample in a 24 h \(kind) chart is the headline value, not last known")
        }
        let alternatingCalls = await alternatingReader.callCount()
        check(alternatingCalls == 0 && alternatingFake.calls.isEmpty,
              "The alternating 24 h fixture performs no battery-provider, helper or CLI calls")
        check(!FileManager.default.fileExists(atPath: alternatingHistoryURL.path)
              && !FileManager.default.fileExists(atPath: temp.appendingPathComponent("telemetry-contiguous-history.json").path)
              && !FileManager.default.fileExists(atPath: temp.appendingPathComponent("telemetry-empty-alternating-history.json").path)
              && !FileManager.default.fileExists(atPath: temp.appendingPathComponent("telemetry-measured-tail-history.json").path),
              "The 24 h chart fixtures never write history to disk")
        for kind in ["healthGraph", "cyclesGraph"] {
            let graph = TelemetryGraph(model: telemetryModel, history: telemetryHistory, kind: kind)
            let normal = chartLayout(graph, width: 408)
            let narrow = chartLayout(graph, width: 328)
            check(normal.image != nil && normal.size.width <= 408 && normal.size.height > 100,
                  "The real \(kind) card renders at normal width with a measured/partial/measured history")
            check(narrow.image != nil && narrow.size.width <= 328 && narrow.size.height > 100,
                  "The real \(kind) card renders at narrow width with a measured/partial/measured history")
            check(normal.hosted != nil && narrow.hosted != nil,
                  "The hosted \(kind) card draws at both widths")
            let segments = TelemetryGraph.plotSegments(kind: kind, points: telemetryHistory.points) { kind == "healthGraph" ? $0.health : $0.cycles.map(Double.init) }
            print("Telemetry \(kind) card: normal=\(normal.size.width)x\(normal.size.height) narrow=\(narrow.size.width)x\(narrow.size.height) segments=\(segments.map(\.count))")
        }
        let finalTelemetryCalls = await telemetryReader.callCount()
        check(finalTelemetryCalls == 3, "Rendering the Health/Cycles charts adds no battery-provider calls")
        check(telemetryFake.calls.isEmpty, "The telemetry freshness checks perform no helper or CLI calls")
        print("Telemetry freshness: calls=\(finalTelemetryCalls) points=\(telemetryHistory.points.map { "\($0.health.map { String(format: "%.0f", $0) } ?? "nil")/\($0.cycles.map(String.init) ?? "nil")" }) healthSegments=\(healthSegments.map(\.count)) cycleSegments=\(cycleSegments.map(\.count))")
        // Restart the disposable history and decode the same file again.
        let savedTelemetry = try JSONDecoder().decode([TelemetryPoint].self, from: Data(contentsOf: telemetryURL))
        check(savedTelemetry.count == 3 && savedTelemetry[1].health == nil && savedTelemetry[1].cycles == nil
              && savedTelemetry[0].health == 94 && savedTelemetry[2].health == 93 && savedTelemetry[0].cycles == 0 && savedTelemetry[2].cycles == 0,
              "A restarted app decodes the new history with explicit absence and real zero cycles")
        let restartedHistory = TelemetryHistory(file: telemetryURL)
        for _ in 0..<100 where restartedHistory.points.count < 3 { try await Task.sleep(nanoseconds: 10_000_000) }
        check(restartedHistory.points.count == 3 && restartedHistory.points[1].health == nil && restartedHistory.points[1].cycles == nil
              && restartedHistory.points[0].health == 94 && restartedHistory.points[2].health == 93,
              "A fresh TelemetryHistory loads the disposable file after restart without turning absence into zero")
        print("Telemetry restart: decoded=\(savedTelemetry.count) loaded=\(restartedHistory.points.count) middleHealth=\(String(describing: restartedHistory.points[1].health)) middleCycles=\(String(describing: restartedHistory.points[1].cycles))")
        // Exact shape of the previous committed TelemetryPoint: non-optional `health`, optional
        // `cycles`, the same keys and the identifier excluded. It is both the old reader and the
        // old writer in the round-trip checks below.
        struct PreviousCommittedTelemetryPoint: Codable {
            var id = UUID()
            var time = Date()
            var percent: Double
            var temperature: Double?
            var batteryWatts: Double
            var systemWatts: Double?
            var health: Double
            var cycles: Int?
            var plugged: Bool?
            private enum CodingKeys: String, CodingKey { case time, percent, temperature, batteryWatts, systemWatts, health, cycles, plugged }
        }
        let legacyData = try JSONEncoder().encode([
            PreviousCommittedTelemetryPoint(time: readoutStart, percent: 60, temperature: nil, batteryWatts: 0, systemWatts: nil, health: 0, cycles: 0, plugged: nil),
            PreviousCommittedTelemetryPoint(time: readoutStart.addingTimeInterval(60), percent: 61, temperature: nil, batteryWatts: 0, systemWatts: nil, health: 90, cycles: 120, plugged: nil)
        ])
        let legacyDecoded = try JSONDecoder().decode([TelemetryPoint].self, from: legacyData)
        check(legacyDecoded[0].health == nil && legacyDecoded[0].cycles == 0,
              "Legacy history health 0 decodes as absence while its ambiguous zero cycles stay a valid measured zero")
        check(legacyDecoded[1].health == 90 && legacyDecoded[1].cycles == 120,
              "Legacy history keeps plausible measured health and cycle points")
        print("Telemetry legacy: zeroHealth=\(String(describing: legacyDecoded[0].health)) zeroCycles=\(String(describing: legacyDecoded[0].cycles)) measuredHealth=\(String(describing: legacyDecoded[1].health)) measuredCycles=\(String(describing: legacyDecoded[1].cycles))")
        // Forward compatibility: the previous committed reader must load every row the new
        // writer produced. Its non-optional health sees the numeric 0 placeholder; an absent
        // cycle count is nil, exactly as that build already handled a missing optional key.
        let newHistoryData = try Data(contentsOf: telemetryURL)
        let oldReader = try JSONDecoder().decode([PreviousCommittedTelemetryPoint].self, from: newHistoryData)
        check(oldReader.count == 3 && oldReader.map(\.health) == [94, 0, 93]
              && oldReader.map(\.cycles) == ([0, nil, 0] as [Int?]),
              "The previous committed reader decodes every row of new history; absent health is its old 0 placeholder and absent cycles are nil")
        let newHistoryObject = try JSONSerialization.jsonObject(with: newHistoryData) as! [[String: Any]]
        check((newHistoryObject[1]["health"] as? NSNumber)?.doubleValue == 0
              && (newHistoryObject[1]["healthAvailable"] as? NSNumber)?.boolValue == false
              && newHistoryObject[1]["cycles"] == nil
              && (newHistoryObject[1]["cyclesAvailable"] as? NSNumber)?.boolValue == false,
              "New history keeps the numeric health key for old readers and marks absence explicitly; unreported cycles stay omitted")
        // Downgrade writer: the previous build re-saves the rows it decoded, dropping the
        // availability flags. Re-upgrading must keep measured values and recover the gap.
        let downgradedData = try JSONEncoder().encode(oldReader)
        let reupgraded = try JSONDecoder().decode([TelemetryPoint].self, from: downgradedData)
        check(reupgraded.count == 3 && reupgraded[0].health == 94 && reupgraded[0].cycles == 0
              && reupgraded[1].health == nil && reupgraded[1].cycles == nil
              && reupgraded[2].health == 93 && reupgraded[2].cycles == 0,
              "An old build's re-save preserves measured values and true zero cycles; re-upgrading restores the absent sample as a gap")
        let reupgradedHealth = TelemetryGraph.plotSegments(kind: "healthGraph", points: reupgraded) { $0.health }
        let reupgradedCycles = TelemetryGraph.plotSegments(kind: "cyclesGraph", points: reupgraded) { $0.cycles.map(Double.init) }
        check(reupgradedHealth.map { $0.map(\.value) } == [[94], [93]] && reupgradedCycles.map { $0.map(\.value) } == [[0], [0]],
              "The new decoder still renders measured→gap→measured and true zero cycles after a downgrade/re-upgrade round trip")
        let downgradedNewSample = try JSONEncoder().encode([
            PreviousCommittedTelemetryPoint(time: readoutStart.addingTimeInterval(120), percent: 62, temperature: nil, batteryWatts: 0, systemWatts: nil, health: 0, cycles: 0, plugged: nil)
        ])
        let downgradedSampleDecoded = try JSONDecoder().decode([TelemetryPoint].self, from: downgradedNewSample)
        check(downgradedSampleDecoded[0].health == nil && downgradedSampleDecoded[0].cycles == 0,
              "Known downgrade limit: an old build records a missing CycleCount as 0, which re-upgrades as a measured zero; absent health stays absent")
        print("Telemetry compatibility: oldRows=\(oldReader.count) oldHealth=\(oldReader.map(\.health)) oldCycles=\(oldReader.map { $0.cycles.map(String.init) ?? "nil" }) reupgradedHealth=\(reupgraded.map { $0.health.map { String(format: "%.0f", $0) } ?? "nil" }) reupgradedCycles=\(reupgraded.map { $0.cycles.map(String.init) ?? "nil" })")
        let absencePoint = TelemetryPoint(time: readoutStart, percent: 60, temperature: nil, batteryWatts: 0, systemWatts: nil, health: nil, cycles: nil, healthAvailable: false, cyclesAvailable: false, plugged: nil)
        let absenceData = try JSONEncoder().encode([absencePoint])
        let absenceObject = try JSONSerialization.jsonObject(with: absenceData) as! [[String: Any]]
        check((absenceObject[0]["health"] as? NSNumber)?.doubleValue == 0
              && (absenceObject[0]["healthAvailable"] as? NSNumber)?.boolValue == false
              && absenceObject[0]["cycles"] == nil
              && (absenceObject[0]["cyclesAvailable"] as? NSNumber)?.boolValue == false,
              "New history writes the legacy numeric health placeholder plus explicit absence, and omits unreported cycles")
        let roundTripCalls = await telemetryReader.callCount()
        check(roundTripCalls == 3, "The forward-compatibility round trip adds no battery-provider reads")
        check(telemetryFake.calls.isEmpty, "The forward-compatibility round trip performs no helper or CLI calls")
        let absentCSV = InsightsMath.telemetryCSV([TelemetryPoint(time: readoutStart, percent: 60, temperature: nil, batteryWatts: 0, systemWatts: nil, health: nil, cycles: nil, plugged: nil)])
        let absentCSVFields = absentCSV.split(separator: "\n")[1].split(separator: ",", omittingEmptySubsequences: false)
        check(absentCSVFields.count == 8 && absentCSVFields[6].isEmpty && absentCSVFields[7].isEmpty,
              "Telemetry CSV leaves unreported health and cycles empty")
        let zeroCycleCSV = InsightsMath.telemetryCSV([TelemetryPoint(time: readoutStart, percent: 60, temperature: nil, batteryWatts: 0, systemWatts: nil, health: nil, cycles: 0, plugged: nil)])
        let zeroCycleCSVFields = zeroCycleCSV.split(separator: "\n")[1].split(separator: ",", omittingEmptySubsequences: false)
        check(zeroCycleCSVFields.count == 8 && zeroCycleCSVFields[6].isEmpty && zeroCycleCSVFields[7] == "0",
              "Telemetry CSV keeps a real zero CycleCount while health stays absent")
        struct OlderTelemetryPoint: Encodable { var time: Date; var percent: Double; var batteryWatts: Double }
        let olderData = try JSONEncoder().encode([OlderTelemetryPoint(time: readoutStart, percent: 60, batteryWatts: 0)])
        let olderDecoded = try JSONDecoder().decode([TelemetryPoint].self, from: olderData)
        check(olderDecoded[0].health == nil && olderDecoded[0].cycles == nil && olderDecoded[0].plugged == nil,
              "Older history without the optional health, cycles or plugged keys still decodes")
    }
}
#endif
