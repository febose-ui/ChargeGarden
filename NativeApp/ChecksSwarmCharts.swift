#if SELF_TEST
import Foundation
import SwiftUI

// Relay9 charts: hostile generated-history properties for the production derivation pipeline.
// The generator deliberately includes recording gaps, missing fields, duplicate and out-of-order
// timestamps, backward clock jumps, non-finite values and impossible-but-finite values. Production
// history is chronology-normalized before charting, so the properties below compare against that
// same normalized evidence rather than treating transport order as measurement order.
@MainActor func swarmChartHonestyPropertyChecks() {
    let fixtureDirectory = FileManager.default.temporaryDirectory.appendingPathComponent("cg-swarm-chart-properties-\(UUID().uuidString)")
    try? FileManager.default.createDirectory(at: fixtureDirectory, withIntermediateDirectories: true)
    let model = BatteryModel(backend: RefusingHelper(), store: StateStore(url: fixtureDirectory.appendingPathComponent("state.json")),
                             startPolling: false, dailyStats: DailyStatsStore(url: fixtureDirectory.appendingPathComponent("daily.json")))
    model.state.preferences.graphMinutes = 1440
    let history = TelemetryHistory(file: fixtureDirectory.appendingPathComponent("telemetry.json"))
    let kinds = ["levelGraph", "powerGraph", "temperatureGraph", "healthGraph", "cyclesGraph"]
    let graphs = Dictionary(uniqueKeysWithValues: kinds.map { ($0, TelemetryGraph(model: model, history: history, kind: $0, endTime: Date(timeIntervalSinceReferenceDate: 760_000_000))) })

    func bits(_ value: Double?) -> UInt64? { value?.bitPattern }
    func measurement(_ kind: String, _ point: TelemetryPoint) -> Double? {
        TelemetryGraph.rawValue(kind: kind, point: point, temperatureFahrenheit: false)
    }
    func finiteMeasurement(_ kind: String, _ point: TelemetryPoint) -> Double? {
        measurement(kind, point).flatMap { $0.isFinite ? $0 : nil }
    }
    func signature(_ points: [TelemetryPoint], kind: String) -> String {
        points.map { "\($0.time.timeIntervalSinceReferenceDate)|\(bits(measurement(kind, $0)).map(String.init) ?? "nil")|\($0.breakBefore)" }.joined(separator: ";")
    }
    func hostileSeries(seed: UInt64) -> [TelemetryPoint] {
        var rng = SplitMix64(state: seed)
        let count: Int
        switch rng.int(0..<20) {
        case 0: count = rng.int(0..<8)
        case 1...13: count = rng.int(20..<280)
        case 14...17: count = rng.int(500..<1500)
        default: count = rng.int(1500..<3000)
        }
        var time = Date(timeIntervalSinceReferenceDate: 745_000_000 + Double(rng.int(0..<20_000)))
        var rows: [TelemetryPoint] = []
        rows.reserveCapacity(count + 8)
        for index in 0..<count {
            var step = Double(rng.int(35..<95))
            // One deliberate recording hole in every non-tiny series, plus random longer holes.
            if index == count / 2 && count >= 8 { step += 600 }
            if rng.int(0..<100) < 7 { step += Double(rng.int(240..<2400)) }
            // Wall-clock corrections can move a read backwards before the writer normalizes it.
            if rng.int(0..<100) < 3 { step -= Double(rng.int(180..<3600)) }
            time = time.addingTimeInterval(step)
            let percentRoll = rng.int(0..<100)
            var percent: Double
            switch percentRoll {
            case 0..<3: percent = .nan
            case 3..<7: percent = -Double(rng.int(1..<80))
            case 7..<11: percent = 100 + Double(rng.int(1..<500))
            default: percent = rng.double() * 100
            }
            // Endpoints must remain meaningful in almost every series so endpoint exactness and
            // localized notes are not vacuous.
            if index == 0 || index == count - 1 { percent = 20 + rng.double() * 60 }
            let temperature: Double?
            switch rng.int(0..<100) {
            case 0..<24: temperature = nil
            case 24..<28: temperature = .nan
            case 28..<31: temperature = -20 - rng.double() * 30
            case 31..<34: temperature = 90 + rng.double() * 150
            default: temperature = 15 + rng.double() * 35
            }
            let systemRoll = rng.int(0..<100)
            let systemWatts: Double? = systemRoll < 35 ? nil : systemRoll < 39 ? .nan : systemRoll < 45 ? -rng.double() * 8 : 0.05 + rng.double() * 55
            let batteryWatts = rng.int(0..<100) < 4 ? .nan : -35 + rng.double() * 70
            let health: Double?
            switch rng.int(0..<100) {
            case 0..<29: health = nil
            case 29..<32: health = .nan
            case 32..<35: health = -rng.double() * 20
            case 35..<38: health = 120 + rng.double() * 200
            default: health = 55 + rng.double() * 45
            }
            let cycles: Int? = rng.int(0..<100) < 30 ? nil : rng.int(0..<100) < 4 ? -rng.int(1..<100) : rng.int(0..<2500)
            rows.append(TelemetryPoint(time: time, percent: percent, temperature: temperature,
                                       batteryWatts: batteryWatts, systemWatts: systemWatts,
                                       batteryWattsAvailable: rng.int(0..<100) < 90,
                                       health: health, cycles: cycles,
                                       healthAvailable: health != nil, cyclesAvailable: cycles != nil,
                                       plugged: rng.int(0..<2) == 0))
            // Exact duplicate timestamps occasionally arrive more than once; the later row wins.
            if rng.int(0..<100) < 4, var duplicate = rows.last {
                duplicate.percent = rng.double() * 100
                duplicate.health = rng.int(0..<2) == 0 ? nil : 70 + rng.double() * 25
                rows.append(duplicate)
            }
        }
        return rows
    }

    func bucketExtremaOffsets(_ rows: [TelemetryPoint], kind: String) -> Set<Int> {
        guard rows.count > TelemetryGraph.chartPointBudget else { return Set(0..<rows.count) }
        let budget = TelemetryGraph.chartPointBudget
        let bucketTarget = max(1, (budget - 4) / 2)
        let width = max(1, (rows.count + bucketTarget - 1) / bucketTarget)
        var result = Set<Int>([0, rows.count - 1])
        var minimums: [Int: (offset: Int, value: Double)] = [:]
        var maximums: [Int: (offset: Int, value: Double)] = [:]
        for offset in 0..<rows.count {
            guard let value = finiteMeasurement(kind, rows[offset]) else { continue }
            let bucket = offset / width
            if let existing = minimums[bucket] {
                if value < existing.value { minimums[bucket] = (offset, value) }
            } else { minimums[bucket] = (offset, value) }
            if let existing = maximums[bucket] {
                if value > existing.value { maximums[bucket] = (offset, value) }
            } else { maximums[bucket] = (offset, value) }
        }
        for item in minimums.values { result.insert(item.offset) }
        for item in maximums.values { result.insert(item.offset) }
        return result
    }

    for masterSeed in [UInt64(0xC4A7_0001), UInt64(0xC4A7_0002)] {
        for seriesIndex in 0..<5_000 {
            let seed = masterSeed &+ UInt64(seriesIndex) &* 0x9E37_79B9
            let generated = hostileSeries(seed: seed)
            let rows = TelemetryChronology.normalized(generated)
            let slice = rows[...]
            let gapStarts = TelemetryGraph.gapStartIndices(in: slice)
            let window = TelemetryGraphWindow(points: slice, gapStarts: gapStarts)
            let timeToIndex = Dictionary(uniqueKeysWithValues: rows.enumerated().map { ($0.element.time, $0.offset) })
            let gapStartSet = Set(gapStarts)
            for kind in kinds {
                guard let graph = graphs[kind] else { continue }
                let value: (TelemetryPoint) -> Double? = { measurement(kind, $0) }
                let out = graph.points(in: window)
                let outAgain = graph.points(in: window)

                // (e)+(f): bounded, strictly ordered and deterministic output.
                let ordered = zip(out, out.dropFirst()).allSatisfy { $0.time < $1.time }
                expect(out.count <= TelemetryGraph.chartPointBudget + 1 && ordered && signature(out, kind: kind) == signature(outAgain, kind: kind),
                       "chart honesty seed \(seed): \(kind) bounded ordered deterministic output")

                // (b)+(d): no interpolation, no zero-fill, exact first/latest real samples.
                var exactRealSamples = out.count == (rows.isEmpty ? 0 : out.count)
                for point in out {
                    guard let index = timeToIndex[point.time] else { exactRealSamples = false; break }
                    exactRealSamples = exactRealSamples && bits(measurement(kind, rows[index])) == bits(measurement(kind, point))
                }
                if let first = rows.first, let last = rows.last, let outFirst = out.first, let outLast = out.last {
                    exactRealSamples = exactRealSamples && outFirst.time == first.time && outLast.time == last.time
                        && bits(measurement(kind, first)) == bits(measurement(kind, outFirst))
                        && bits(measurement(kind, last)) == bits(measurement(kind, outLast))
                } else {
                    exactRealSamples = exactRealSamples && rows.isEmpty && out.isEmpty
                }
                expect(exactRealSamples, "chart honesty seed \(seed): \(kind) uses only real samples with exact endpoints and no zero-fill")

                // (c): the sampler's own min/max bucket contract and the global extremes survive.
                let outputTimes = Set(out.map(\.time))
                var extremesSurvive = true
                for offset in bucketExtremaOffsets(rows, kind: kind) {
                    if finiteMeasurement(kind, rows[offset]) != nil && !outputTimes.contains(rows[offset].time) { extremesSurvive = false; break }
                }
                let finiteValues = rows.enumerated().compactMap { offset, point -> (Int, Double)? in
                    finiteMeasurement(kind, point).map { (offset, $0) }
                }
                if let globalMin = finiteValues.min(by: { $0.1 < $1.1 }), let globalMax = finiteValues.max(by: { $0.1 < $1.1 }) {
                    extremesSurvive = extremesSurvive && outputTimes.contains(rows[globalMin.0].time) && outputTimes.contains(rows[globalMax.0].time)
                }
                expect(extremesSurvive, "chart honesty seed \(seed): \(kind) preserves every bucket and global extremum")

                // (a): no plotted segment crosses any raw recording gap, however thinning chose points.
                let segments = TelemetryGraph.plotSegments(kind: kind, points: out, value: value)
                var crossesGap = false
                for segment in segments {
                    for pair in zip(segment, segment.dropFirst()) {
                        guard let before = timeToIndex[pair.0.time], let after = timeToIndex[pair.1.time], before < after else { continue }
                        if ((before + 1)...after).contains(where: { gapStartSet.contains($0) }) { crossesGap = true; break }
                    }
                    if crossesGap { break }
                }
                expect(!crossesGap, "chart honesty seed \(seed): \(kind) keeps every raw recording gap as a plotted break")
            }

            // (g): the visible note, inspection readout and VoiceOver text all name a real no-data
            // interval in both shipped languages. Level always has a forced finite endpoint value,
            // so a non-tiny generated history with its deliberate hole exercises this property.
            if rows.count >= 8, let gapStart = gapStarts.first, gapStart > rows.startIndex, gapStart < rows.endIndex,
               let levelGraph = graphs["levelGraph"] {
                let start = rows[gapStart - 1].time
                let end = rows[gapStart].time
                let probe = start.addingTimeInterval(end.timeIntervalSince(start) / 2)
                let target = ChartInspection.target(in: slice, at: probe)
                let levelValue: (TelemetryPoint) -> Double? = { measurement("levelGraph", $0) }
                let readout = TelemetryGraph.inspectionReadout(kind: "levelGraph", target: target, window: slice, value: levelValue)
                CopyText.setPreference("english")
                let englishNote = TelemetryGraph.chartNote(kind: "levelGraph", window: window, value: levelValue)
                let englishReadout = readout.map(levelGraph.inspectionValueText)
                let englishA11y = readout.map(levelGraph.inspectionAccessibilityText)
                CopyText.setPreference("portuguese")
                let portugueseNote = TelemetryGraph.chartNote(kind: "levelGraph", window: window, value: levelValue)
                let portugueseReadout = readout.map(levelGraph.inspectionValueText)
                let portugueseA11y = readout.map(levelGraph.inspectionAccessibilityText)
                CopyText.setPreference("system")
                let gapCount = gapStarts.count
                let expectedEnglishDetail = gapCount == 1 ? "1 gap with no recorded samples" : "\(gapCount) gaps with no recorded samples"
                let expectedPortugueseDetail = gapCount == 1 ? "1 lacuna sem amostras registadas" : "\(gapCount) lacunas sem amostras registadas"
                expect(englishNote?.text.hasPrefix("Chart gaps: ") == true && englishNote?.text.contains(expectedEnglishDetail) == true &&
                       portugueseNote?.text.hasPrefix("Lacunas no gráfico: ") == true && portugueseNote?.text.contains(expectedPortugueseDetail) == true &&
                       englishReadout == "No sample recorded" && portugueseReadout == "Nenhuma amostra registada" &&
                       englishA11y?.hasPrefix("No sample between ") == true && portugueseA11y?.hasPrefix("Nenhuma amostra entre ") == true,
                       "chart honesty seed \(seed): localized chart note, inspection readout and VoiceOver no-data text")
            }
        }
    }
}

/// Keyboard inspection contract for the focused telemetry chart. The key handler itself is pure;
/// source checks pin the real focus ring, key registration, labels, hit targets and announcement post.
@MainActor func swarmChartKeyboardInspectionChecks() {
    let base = Date(timeIntervalSinceReferenceDate: 760_000_000)
    let points = (0..<6).map {
        TelemetryPoint(time: base.addingTimeInterval(Double($0) * 60), percent: Double(40 + $0), temperature: 30,
                       batteryWatts: -8, systemWatts: 9, health: 90, cycles: 100 + $0, plugged: false)
    }[...]
    var selection: ChartInspectionSelection?
    var result = ChartInspection.handle(.previous, selection: selection, metric: "levelGraph", window: points)
    expect(result.handled && result.selection?.time == points[points.endIndex - 1].time,
           "chart keyboard: Left starts inspection at the newest raw sample")
    selection = result.selection
    result = ChartInspection.handle(.previous, selection: selection, metric: "levelGraph", window: points)
    expect(result.handled && result.selection?.time == points[points.endIndex - 2].time,
           "chart keyboard: Left steps to the previous raw sample")
    result = ChartInspection.handle(.next, selection: result.selection, metric: "levelGraph", window: points)
    expect(result.handled && result.selection?.time == points[points.endIndex - 1].time,
           "chart keyboard: Right steps to the next raw sample")
    result = ChartInspection.handle(.next, selection: result.selection, metric: "levelGraph", window: points)
    expect(result.handled && result.selection?.time == points[points.endIndex - 1].time,
           "chart keyboard: Right at the newest boundary is consumed without wrapping")
    result = ChartInspection.handle(.first, selection: result.selection, metric: "levelGraph", window: points)
    expect(result.handled && result.selection?.time == points[points.startIndex].time,
           "chart keyboard: Home jumps to the oldest raw sample")
    result = ChartInspection.handle(.last, selection: result.selection, metric: "levelGraph", window: points)
    expect(result.handled && result.selection?.time == points[points.endIndex - 1].time,
           "chart keyboard: End jumps to the newest raw sample")
    result = ChartInspection.handle(.escape, selection: result.selection, metric: "levelGraph", window: points)
    expect(result.handled && result.selection == nil, "chart keyboard: Escape leaves active inspection")
    result = ChartInspection.handle(.escape, selection: nil, metric: "levelGraph", window: points)
    expect(!result.handled, "chart keyboard: inactive Escape remains available to the enclosing surface")

    let graphSource = (try? String(contentsOfFile: "NativeApp/WidgetsChartsGraph.swift", encoding: .utf8)) ?? ""
    expect(graphSource.contains(".home, .end, .escape") && graphSource.contains("press.key == .home"),
           "chart keyboard: the focused chart registers Home and End")
    expect(graphSource.contains(".overlay") && graphSource.contains("chartFocused ?") && graphSource.contains("lineWidth: 2"),
           "chart keyboard: the focused chart has a visible focus ring")
    expect(graphSource.contains("StatusBarAccessibility.postAnnouncement") && graphSource.contains("announceInspection"),
           "chart keyboard: selection changes post a VoiceOver announcement in the real app")
    let barSource = (try? String(contentsOfFile: "NativeApp/WidgetsChartsInspection.swift", encoding: .utf8)) ?? ""
    expect(barSource.contains("accessibilityLabel(AppText.WidgetsChartsInspection.previousSample)") &&
           barSource.contains("accessibilityLabel(AppText.WidgetsChartsInspection.nextSample)") &&
           barSource.contains("accessibilityLabel(AppText.WidgetsChartsInspection.stopInspectingSamples)"),
           "chart keyboard: every icon-only inspection control has an accessible label")
    expect(!barSource.contains("frame(width: 14, height: 14)") && barSource.contains("frame(width: 24, height: 24)"),
           "chart keyboard: inspection hit targets are at least the 24 pt control minimum")
    expect(barSource.contains("accessibilityAdjustableAction"),
           "chart keyboard: VoiceOver adjustable inspection steps samples without relying on pointer input")
}

#endif
