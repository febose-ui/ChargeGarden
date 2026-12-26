import Foundation
import SwiftUI
import AppKit
import Combine

/// The Level line must stop at a recording gap instead of drawing readings that were never taken.
@MainActor func levelGapRegression() {
    let base = Date(timeIntervalSinceReferenceDate: 790_000_000)
    func point(_ minute: Double, _ percent: Double) -> TelemetryPoint {
        TelemetryPoint(time: base.addingTimeInterval(minute * 60), percent: percent, temperature: 30, batteryWatts: 0, systemWatts: nil,
                       health: 90, cycles: 10, plugged: true)
    }
    let value: (TelemetryPoint) -> Double? = { $0.percent }
    // 0–9 min, a 40-minute hole, then 50–59 min.
    let raw = (0..<10).map { point(Double($0), 60 + Double($0)) } + (50..<60).map { point(Double($0), 40 + Double($0)) }
    let window = raw[...]
    let gaps = TelemetryGraph.gapStartIndices(in: window)
    expect(gaps == [10], "level gap: the hole is one recording gap (\(gaps))")
    var flagged = raw
    for index in gaps { flagged[index].breakBefore = true }
    let segments = TelemetryGraph.plotSegments(kind: "levelGraph", points: flagged, value: value)
    expect(segments.count == 2 && segments[0].last?.time == raw[9].time && segments[1].first?.time == raw[10].time,
           "level gap: the line ends at the last sample before the gap and restarts after it (\(segments.map(\.count)))")
    expect(TelemetryGraph.breaksAtRecordingGaps("levelGraph") && !TelemetryGraph.breaksOnMissing("levelGraph"), "level gap: Level splits at gaps only")
    expect(TelemetryGraph.plotSegments(kind: "temperatureGraph", points: flagged, value: value).count == 2,
           "level gap: temperature also stops at a recording gap instead of interpolating it")
    let note = TelemetryGraph.chartNote(kind: "levelGraph", window: TelemetryGraphWindow(points: window, gapStarts: gaps), value: value)
    expect(note?.text == "Chart gaps: 1 gap with no recorded samples.", "level gap: the existing gap note is shown (\(note?.text ?? "nil"))")
    expect(TelemetryGraph.chartNote(kind: "levelGraph", window: TelemetryGraphWindow(points: raw[0..<10], gapStarts: []), value: value) == nil,
           "level gap: no gap, no note")

    // Thinned windows: whatever the stride keeps, no drawn segment spans a raw gap.
    var rng = SplitMix64(state: 0x1E_7E_16A9)
    let budget = TelemetryGraph.chartPointBudget
    for trial in 0..<400 {
        let count = budget + rng.int(1..<(budget * 8))
        var time = base
        var points: [TelemetryPoint] = []
        points.reserveCapacity(count)
        let gapEvery = [3, 40, 400, 100_000][rng.int(0..<4)]
        for i in 0..<count {
            time = time.addingTimeInterval(rng.int(0..<gapEvery) == 0 ? Double(rng.int(181..<20_000)) : 60)
            points.append(point(0, Double(i % 101)))
            points[i].time = time
        }
        let start = rng.int(0..<5)
        let slice = points[start...]
        let gapStarts = TelemetryGraph.gapStartIndices(in: slice)
        let stride = (slice.count + budget - 1) / budget
        let first = (slice.startIndex + stride - 1) / stride * stride
        let thinned = gapStarts.isEmpty ? Array(slice) : TelemetryGraph.strideWithGaps(window: slice, first: first, stride: stride, gapStarts: gapStarts)
        expect(thinned.count <= budget + 2 || gapStarts.isEmpty, "level gap \(trial): thinned to the budget (\(thinned.count))")
        expect(thinned.last?.time == slice.last?.time, "level gap \(trial): the newest sample is kept")
        expect(zip(thinned, thinned.dropFirst()).allSatisfy { $0.time <= $1.time }, "level gap \(trial): time order kept")
        let gapTimes = gapStarts.map { slice[$0].time }
        for segment in TelemetryGraph.plotSegments(kind: "levelGraph", points: thinned, value: value) {
            for (a, b) in zip(segment, segment.dropFirst()) {
                if gapTimes.contains(where: { $0 > a.time && $0 <= b.time }) {
                    expect(false, "level gap \(trial): a drawn line spans a recording gap between \(a.time) and \(b.time)")
                    break
                }
            }
        }
    }
}

/// Peak-preserving min/max downsampling: a narrow measured spike or trough must survive thinning,
/// output stays bounded and ordered, endpoints are exact, and every chart kind owns a distinct
/// non-colour stroke rhythm.
@MainActor func chartPeakSamplingRegression() {
    let base = Date(timeIntervalSinceReferenceDate: 790_000_000)
    func point(_ index: Int, _ percent: Double) -> TelemetryPoint {
        TelemetryPoint(time: base.addingTimeInterval(Double(index) * 60), percent: percent,
                       temperature: 30, batteryWatts: 0, systemWatts: nil,
                       health: 90, cycles: 10, plugged: true)
    }
    let count = 2_400
    var values = (0..<count).map { _ in 50.0 }
    values[317] = 97
    values[1_733] = 3
    let points = values.enumerated().map { point($0.offset, $0.element) }
    let window = points[...]
    let value: (TelemetryPoint) -> Double? = { $0.percent }
    let offsets = TelemetryGraph.peakPreservingOffsets(window: window, value: value)
    expect(offsets.contains(317), "peak sampling: the narrow high spike survives at its exact raw index")
    expect(offsets.contains(1_733), "peak sampling: the narrow low trough survives at its exact raw index")
    expect(offsets.contains(0) && offsets.contains(count - 1), "peak sampling: exact window endpoints survive")
    expect(offsets.count <= TelemetryGraph.chartPointBudget,
           "peak sampling: output stays within the chart budget (\(offsets.count) of \(TelemetryGraph.chartPointBudget))")
    let shiftedRaw = (0..<17).map { point($0 - 17, 50) } + points
    let shiftedWindow = shiftedRaw[17...]
    let shiftedOffsets = TelemetryGraph.peakPreservingOffsets(window: shiftedWindow, value: value)
    expect(shiftedOffsets.count <= TelemetryGraph.chartPointBudget,
           "peak sampling: a non-zero history base stays within budget (\(shiftedOffsets.count))")
    expect(shiftedOffsets.contains(317) && shiftedOffsets.contains(1_733), "peak sampling: shifted window keeps both extrema")
    let sampled = TelemetryGraph.peakPreservingPoints(window: window, value: value)
    expect(sampled.count == offsets.count, "peak sampling: point output has no duplicates")
    expect(zip(sampled, sampled.dropFirst()).allSatisfy { $0.time < $1.time }, "peak sampling: output remains strictly time ordered")
    expect(sampled.contains { $0.percent == 97 } && sampled.contains { $0.percent == 3 }, "peak sampling: point output keeps both extrema")
    expect(sampled.first?.time == points.first?.time && sampled.last?.time == points.last?.time, "peak sampling: first and last plotted times are exact")

    // The same property holds through the production instance method, including the newest endpoint.
    let temp = FileManager.default.temporaryDirectory.appendingPathComponent("cg-peak-chart-\(UUID().uuidString)")
    try? FileManager.default.createDirectory(at: temp, withIntermediateDirectories: true)
    defer { try? FileManager.default.removeItem(at: temp) }
    let history = TelemetryHistory(file: temp.appendingPathComponent("telemetry.json"))
    history.points = points
    let model = BatteryModel(store: StateStore(url: temp.appendingPathComponent("state.json")), startPolling: false,
                             dailyStats: DailyStatsStore(url: temp.appendingPathComponent("daily.json")))
    model.state.preferences.graphMinutes = count
    let graph = TelemetryGraph(model: model, history: history, kind: "levelGraph", endTime: points.last!.time)
    let plotted = graph.points(in: TelemetryGraphWindow(points: window, gapStarts: []))
    expect(plotted.contains { $0.percent == 97 } && plotted.contains { $0.percent == 3 }, "peak sampling: production level chart keeps spike and trough")
    expect(plotted.count <= TelemetryGraph.chartPointBudget, "peak sampling: production level chart stays bounded (\(plotted.count))")

    let dashes = ["levelGraph", "powerGraph", "temperatureGraph", "healthGraph", "cyclesGraph"].map(TelemetryGraph.lineDash)
    expect(Set(dashes).count == dashes.count, "chart distinction: every chart kind owns a distinct stroke rhythm")
    expect(dashes.contains { !$0.isEmpty }, "chart distinction: at least one series is distinguishable without colour")
    expect(TelemetryGraph.lineDash("levelGraph").isEmpty, "chart distinction: the primary level line remains calm and solid")
}

/// The chart series memo must never serve stale data: appending a sample invalidates the entry,
/// compaction (which drops points) invalidates it, and the explicit clear hook forces re-derivation.
@MainActor func chartSeriesCacheRegression() {
    let base = Date(timeIntervalSinceReferenceDate: 700_000_000)
    let historyURL = URL(fileURLWithPath: NSTemporaryDirectory()).appendingPathComponent("cache-regression-\(UUID().uuidString).json")
    defer { try? FileManager.default.removeItem(at: historyURL) }
    let history = TelemetryHistory(file: historyURL)
    let statsURL = URL(fileURLWithPath: NSTemporaryDirectory()).appendingPathComponent("cache-regression-daily-\(UUID().uuidString).json")
    defer { try? FileManager.default.removeItem(at: statsURL) }
    let model = BatteryModel(store: StateStore(url: URL(fileURLWithPath: NSTemporaryDirectory()).appendingPathComponent("cache-regression-state-\(UUID().uuidString).json")), startPolling: false, dailyStats: DailyStatsStore(url: statsURL))
    model.state.preferences.graphMinutes = 1440
    var points: [TelemetryPoint] = []
    for minute in 0..<600 {
        points.append(TelemetryPoint(time: base.addingTimeInterval(Double(minute) * 60), percent: 60 + Double(minute % 20), temperature: 30, batteryWatts: -8, systemWatts: nil, health: minute % 2 == 0 ? 90 : nil, cycles: minute % 2 == 0 ? 100 : nil, plugged: false))
    }
    history.points = points
    let graph = TelemetryGraph(model: model, history: history, kind: "healthGraph", endTime: base.addingTimeInterval(600 * 60))
    TelemetryGraph.clearDerivedCache()
    let domain = graph.selectedDomain
    func key() -> TelemetryGraph.DerivedKey {
        TelemetryGraph.DerivedKey(historyID: ObjectIdentifier(history), revision: history.contentRevision,
                                  kind: graph.kind, lower: domain.lowerBound.timeIntervalSinceReferenceDate,
                                  upper: domain.upperBound.timeIntervalSinceReferenceDate,
                                  copyLanguage: model.state.preferences.copyLanguage,
                                  temperatureFahrenheit: model.state.preferences.temperatureFahrenheit)
    }
    func derive(_ k: TelemetryGraph.DerivedKey) -> TelemetryGraph.DerivedSeries {
        TelemetryGraph.cachedDerived(key: k) {
            let w = graph.selectedWindow
            return TelemetryGraph.DerivedSeries(window: w, points: graph.points(in: w), note: TelemetryGraph.chartNote(kind: graph.kind, window: w, value: graph.value))
        }
    }
    // TelemetryPoint is not Equatable; compare the shape that matters for a cached series.
    func shape(_ s: TelemetryGraph.DerivedSeries) -> (Int, TimeInterval, Double) {
        (s.points.count, s.points.first?.time.timeIntervalSinceReferenceDate ?? -1, s.points.last?.percent ?? -1)
    }
    let first = derive(key())
    let second = derive(key())
    expect(shape(first) == shape(second), "cache hit returns the identical series")
    expect(TelemetryGraph.derivedCache.count == 1, "one memo entry per key")

    history.points.append(TelemetryPoint(time: base.addingTimeInterval(600 * 60), percent: 80, temperature: 30, batteryWatts: -8, systemWatts: nil, health: 90, cycles: 100, plugged: false))
    let grown = derive(key())
    expect(grown.points.count != first.points.count || grown.window.points.last?.time != first.window.points.last?.time,
           "appending a sample invalidates the memo")

    // Compaction drops points, so a post-compaction key can never hit a pre-compaction entry.
    let preRewriteKey = key()
    var rewritten = history.points
    rewritten[rewritten.count - 1].health = 91
    history.points = rewritten
    expect(key() != preRewriteKey, "a same-count same-timestamp history rewrite invalidates the memo")

    history.compact(before: base.addingTimeInterval(600 * 60 - 3600), spacing: 120)
    let compacted = derive(key())
    expect(compacted.window.points.count < grown.window.points.count, "compaction re-derives on the smaller array")
    expect(TelemetryGraph.derivedCache.count <= 16, "memo stays bounded (\(TelemetryGraph.derivedCache.count) entries)")

    let bucketed = TelemetryGraph.productionEndTime(Date(timeIntervalSinceReferenceDate: 129.9), updateInterval: 10)
    expect(bucketed == Date(timeIntervalSinceReferenceDate: 120), "production chart ends use update-interval buckets")
    expect(TelemetryGraph.productionEndTime(Date(timeIntervalSinceReferenceDate: 129.9), updateInterval: 2) == Date(timeIntervalSinceReferenceDate: 128),
           "a faster update interval keeps a finer chart-end bucket")

    // Cached chart notes are user-visible localized copy. Switching the app language must not hit
    // the old note entry merely because history, metric and window are unchanged.
    let noteHistoryURL = URL(fileURLWithPath: NSTemporaryDirectory()).appendingPathComponent("cache-language-\(UUID().uuidString).json")
    defer { try? FileManager.default.removeItem(at: noteHistoryURL) }
    let noteHistory = TelemetryHistory(file: noteHistoryURL)
    noteHistory.points = [
        TelemetryPoint(time: base, percent: 70, temperature: 30, batteryWatts: -8, systemWatts: nil, health: 90, cycles: 100, plugged: false),
        TelemetryPoint(time: base.addingTimeInterval(60), percent: 70, temperature: 30, batteryWatts: -8, systemWatts: nil, health: nil, cycles: nil, plugged: false),
        TelemetryPoint(time: base.addingTimeInterval(120), percent: 70, temperature: 30, batteryWatts: -8, systemWatts: nil, health: 90, cycles: 100, plugged: false),
    ]
    model.customize { $0.copyLanguage = "english"; $0.graphMinutes = 60 }
    TelemetryGraph.clearDerivedCache()
    let noteEnd = base.addingTimeInterval(180)
    _ = TelemetryGraph(model: model, history: noteHistory, kind: "healthGraph", endTime: noteEnd).body
    let englishCacheCount = TelemetryGraph.derivedCache.count
    let englishNote = TelemetryGraph.derivedCache.values.compactMap(\.note?.text).first
    expect(englishCacheCount == 1 && englishNote?.hasPrefix("Chart gaps:") == true,
           "cache language: English note is memoized before the switch (\(englishNote ?? "nil"))")
    model.customize { $0.copyLanguage = "portuguese" }
    _ = TelemetryGraph(model: model, history: noteHistory, kind: "healthGraph", endTime: noteEnd).body
    let portugueseNote = TelemetryGraph.derivedCache.values.compactMap(\.note?.text).first { $0 != englishNote }
    expect(TelemetryGraph.derivedCache.count == englishCacheCount + 1,
           "cache language: switching copy language derives a new entry instead of hitting the old one")
    expect(portugueseNote?.hasPrefix("Lacunas no gráfico:") == true,
           "cache language: the new entry contains Portuguese copy (\(portugueseNote ?? "nil"))")
    model.customize { $0.copyLanguage = "system"; $0.graphMinutes = 1440 }

    // Temperature conversion is an input to the metric's value closure. Even though cached points
    // are raw telemetry, the memo key names the unit so a future derived value cannot reuse a
    // Celsius-shaped series after the visible unit changes.
    model.customize { $0.temperatureFahrenheit = false }
    TelemetryGraph.clearDerivedCache()
    _ = TelemetryGraph(model: model, history: history, kind: "temperatureGraph", endTime: noteEnd).body
    let celsiusCacheCount = TelemetryGraph.derivedCache.count
    model.customize { $0.temperatureFahrenheit = true }
    _ = TelemetryGraph(model: model, history: history, kind: "temperatureGraph", endTime: noteEnd).body
    expect(TelemetryGraph.derivedCache.count == celsiusCacheCount + 1,
           "cache units: switching temperature units derives a new entry instead of hitting the old one")
    model.customize { $0.temperatureFahrenheit = false }

    TelemetryGraph.clearDerivedCache()
    expect(TelemetryGraph.derivedCache.isEmpty, "the clear hook empties the memo")
    let fresh = derive(key())
    expect(shape(fresh) == shape(compacted), "re-derivation after clearing reproduces the series")
}

/// Chart cards are precise equatable leaves in production. A live battery read must not rebuild
/// Health/Cycles/Temperature cards whose inputs did not change, while any input the card actually
/// displays (window, language, sailing band or estimate copy) still invalidates it.
@MainActor func telemetryGraphEqualityRegression() {
    let temp = FileManager.default.temporaryDirectory.appendingPathComponent("cg-graph-equality-\(UUID().uuidString)")
    try? FileManager.default.createDirectory(at: temp, withIntermediateDirectories: true)
    defer { try? FileManager.default.removeItem(at: temp) }
    var fixed = BatterySnapshot()
    fixed.available = true; fixed.percent = 74; fixed.plugged = true; fixed.sourceKnown = true
    let initialFixed = fixed
    let model = BatteryModel(backend: RefusingHelper(), store: StateStore(url: temp.appendingPathComponent("state.json")), startPolling: false,
                             batteryReader: { initialFixed }, now: { Date(timeIntervalSinceReferenceDate: 790_000_000) },
                             dailyStats: DailyStatsStore(url: temp.appendingPathComponent("daily.json")))
    let history = TelemetryHistory(file: temp.appendingPathComponent("telemetry.json"))
    let end = Date(timeIntervalSinceReferenceDate: 790_000_000)
    func graph(_ kind: String, endTime: Date = end) -> TelemetryGraph {
        TelemetryGraph(model: model, history: history, kind: kind, endTime: endTime)
    }
    let healthBefore = graph("healthGraph")
    let cyclesBefore = graph("cyclesGraph")
    let levelBefore = graph("levelGraph")
    expect(healthBefore == graph("healthGraph"), "graph equality: identical health inputs compare equal")

    // A battery-only republish changes neither Health nor Cycles: those cards display only history,
    // their selected window and copy language. This is the redraw-pruning contract.
    fixed.percent = 75; fixed.watts = -12.5
    model.recordBatterySnapshot(fixed, at: end)
    expect(healthBefore == graph("healthGraph"), "graph equality: battery-only republish does not invalidate Health")
    expect(cyclesBefore == graph("cyclesGraph"), "graph equality: battery-only republish does not invalidate Cycles")

    expect(healthBefore != graph("healthGraph", endTime: end.addingTimeInterval(60)),
           "graph equality: a changed end time invalidates the chart")
    expect(healthBefore == graph("healthGraph"), "graph equality: unchanged inputs compare equal again")
    model.customize { $0.graphMinutes += 60 }
    expect(healthBefore != graph("healthGraph"), "graph equality: a changed selected window invalidates the chart")
    model.customize { $0.graphMinutes -= 60 }

    let temperatureBefore = graph("temperatureGraph")
    model.customize { $0.temperatureFahrenheit = true }
    expect(temperatureBefore != graph("temperatureGraph"),
           "graph equality: switching temperature units invalidates the Temperature card")
    model.customize { $0.temperatureFahrenheit = false }

    model.config = ["limit": 80, "lowerLimitDelta": 5]
    expect(levelBefore != graph("levelGraph"), "graph equality: the visible sailing band invalidates only the Level card")
    expect(healthBefore == graph("healthGraph"), "graph equality: helper sailing state does not invalidate Health")

    if let text = try? String(contentsOfFile: "NativeApp/WidgetsCore.swift", encoding: .utf8) {
        expect(text.contains("TelemetryGraph(model: model, history: model.telemetry, kind: id") && text.contains(")).equatable()"),
               "graph equality: production dashboard/popover chart construction uses equatable pruning")
    } else {
        expect(false, "graph equality: production widget source is readable")
    }
}

/// Visible history mutations are coalesced before they invalidate charts, but no mutation is
/// lost: the revision still increments immediately, the next due sample publishes every skipped
/// change, and becoming visible flushes a trailing skipped/hidden change.
@MainActor func telemetryPublicationCoalescingRegression() {
    let temp = FileManager.default.temporaryDirectory.appendingPathComponent("cg-telemetry-publish-\(UUID().uuidString)")
    try? FileManager.default.createDirectory(at: temp, withIntermediateDirectories: true)
    defer { try? FileManager.default.removeItem(at: temp) }
    let history = TelemetryHistory(file: temp.appendingPathComponent("telemetry.json"))
    var clock = Date(timeIntervalSinceReferenceDate: 790_000_000)
    history.publicationClock = { clock }
    history.visiblePublishInterval = 15
    var publications = 0
    let cancellable = history.objectWillChange.sink { _ in publications += 1 }
    func point(_ offset: TimeInterval) -> TelemetryPoint {
        TelemetryPoint(time: clock.addingTimeInterval(offset), percent: 70, temperature: 30, batteryWatts: -8, systemWatts: nil,
                       health: 90, cycles: 10, plugged: false)
    }
    func mutate(_ advance: TimeInterval) {
        clock = clock.addingTimeInterval(advance)
        history.points.append(point(0))
    }
    mutate(0)
    expect(publications == 1, "telemetry publication: first visible mutation publishes immediately")
    mutate(4); mutate(4); mutate(4)
    expect(publications == 1, "telemetry publication: visible mutations inside the interval are coalesced")
    expect(history.contentRevision == 4, "telemetry publication: skipped redraws still advance the data revision")
    mutate(4)
    expect(publications == 2, "telemetry publication: the first due sample publishes skipped history")
    history.publishesChanges = false
    mutate(5)
    expect(publications == 2, "telemetry publication: hidden mutations do not redraw charts")
    history.publishesChanges = true
    expect(publications == 3, "telemetry publication: becoming visible flushes hidden history once")
    let snapshot = history.points
    history.points = (0...20).map { offset in
        var sample = point(Double(offset - 20) * 60)
        sample.plugged = offset.isMultiple(of: 2)
        return sample
    }
    func checkSummary(_ limit: Double, _ now: Date) {
        let summary = history.chargingSummary(limit: limit, now: now)
        expect(summary.exposure == InsightsMath.exposure(history.points, limit: limit, now: now),
               "charging summary: exposure matches uncached intervals")
        expect(summary.sessions == Array(InsightsMath.sessions(history.points, now: now).prefix(6)),
               "charging summary: six newest sessions match uncached transitions")
    }
    checkSummary(80, clock)
    checkSummary(80, clock.addingTimeInterval(30))
    checkSummary(65, clock)
    checkSummary(65, clock.addingTimeInterval(-90))
    checkSummary(65, clock.addingTimeInterval(-75))
    let saved = history.points
    history.points[19].percent = 40
    history.points[19].plugged = true
    checkSummary(65, clock)
    expect(saved[19].percent == 70 && snapshot.count == 6, "telemetry mutation preserves prior snapshots")
    let revision = history.contentRevision
    history.compact(before: clock, spacing: 60)
    expect(history.contentRevision == revision, "already compact history keeps cached revision")
    history.compact(before: clock, spacing: 180)
    expect(history.points.map(\.time) == [0, 3, 6, 9, 12, 15, 18, 20].map { saved[$0].time },
           "compaction preserves the first row and exclusive cutoff")
    checkSummary(65, clock)
    _ = cancellable

    expect(TelemetryHistory.visiblePublishInterval(pollInterval: 2) == 12,
           "telemetry publication: fast polling is bounded to a 12 s chart cadence")
    expect(TelemetryHistory.visiblePublishInterval(pollInterval: 5) == 15,
           "telemetry publication: default polling publishes charts about every third sample")
    expect(TelemetryHistory.visiblePublishInterval(pollInterval: 20) == 30,
           "telemetry publication: slow polling is capped at a 30 s chart cadence")

    if let text = try? String(contentsOfFile: "NativeApp/ModelRefresh.swift", encoding: .utf8) {
        expect(text.contains("TelemetryHistory.visiblePublishInterval(pollInterval: pollInterval)"),
               "telemetry publication: production refresh applies the bounded visible cadence")
    } else {
        expect(false, "telemetry publication: production refresh source is readable")
    }
}

/// Slow hardware dashboard cards are precise equatable leaves. Watts-only live movement must not
/// rebuild them; any value they actually render (temperature, capacity, cycles, plug state,
/// language/visibility) still invalidates the exact card.
@MainActor func hardwareWidgetEqualityRegression() {
    let temp = FileManager.default.temporaryDirectory.appendingPathComponent("cg-hardware-equality-\(UUID().uuidString)")
    try? FileManager.default.createDirectory(at: temp, withIntermediateDirectories: true)
    defer { try? FileManager.default.removeItem(at: temp) }
    var fixed = BatterySnapshot()
    fixed.available = true; fixed.percent = 74; fixed.hardwarePercent = 73.8; fixed.watts = 8.5
    fixed.plugged = true; fixed.sourceKnown = true; fixed.physicalAdapter = true
    fixed.temperature = 30; fixed.design = 5_000; fixed.rawMaximumCapacity = 4_500; fixed.capacity = 4_600
    fixed.cycles = 120; fixed.cycleCountAvailable = true; fixed.condition = "Normal"
    fixed.adapterWatts = 52; fixed.adapterVoltage = 20; fixed.adapterCurrent = 2.6; fixed.adapterMaxWatts = 67
    let initialFixed = fixed
    let model = BatteryModel(backend: RefusingHelper(), store: StateStore(url: temp.appendingPathComponent("state.json")), startPolling: false,
                             batteryReader: { initialFixed }, now: { Date(timeIntervalSinceReferenceDate: 790_000_000) },
                             dailyStats: DailyStatsStore(url: temp.appendingPathComponent("daily.json")))
    let at = Date(timeIntervalSinceReferenceDate: 790_000_000)
    model.recordBatterySnapshot(fixed, at: at, background: false)

    let specsBefore = SpecificationsWidget(model: model, type: "specs")
    let healthBefore = SpecificationsWidget(model: model, type: "health")
    let adapterBefore = SpecificationsWidget(model: model, type: "adapter")
    let gaugeBefore = BatteryHealthGauge(model: model)
    fixed.watts = 7.9
    model.recordBatterySnapshot(fixed, at: at, background: false)
    expect(specsBefore == SpecificationsWidget(model: model, type: "specs"), "hardware equality: watts-only movement does not invalidate specifications")
    expect(healthBefore == SpecificationsWidget(model: model, type: "health"), "hardware equality: watts-only movement does not invalidate health rows")
    expect(adapterBefore == SpecificationsWidget(model: model, type: "adapter"), "hardware equality: watts-only movement does not invalidate adapter rows")
    expect(gaugeBefore == BatteryHealthGauge(model: model), "hardware equality: watts-only movement does not invalidate the health gauge")

    fixed.temperature = 31
    model.recordBatterySnapshot(fixed, at: at, background: false)
    expect(specsBefore != SpecificationsWidget(model: model, type: "specs"), "hardware equality: a rendered temperature change invalidates specifications")

    fixed.rawMaximumCapacity = 4_400
    model.recordBatterySnapshot(fixed, at: at, background: false)
    expect(healthBefore != SpecificationsWidget(model: model, type: "health"), "hardware equality: a rendered capacity change invalidates health rows")
    expect(gaugeBefore != BatteryHealthGauge(model: model), "hardware equality: a rendered capacity change invalidates the gauge")

    fixed.plugged = false
    model.recordBatterySnapshot(fixed, at: at, background: false)
    expect(adapterBefore != SpecificationsWidget(model: model, type: "adapter"), "hardware equality: unplugging invalidates the adapter card")

    if let text = try? String(contentsOfFile: "NativeApp/WidgetsCore.swift", encoding: .utf8) {
        for fragment in ["type: \"specs\").equatable()", "type: \"health\").equatable()", "type: \"adapter\").equatable()", "BatteryHealthGauge(model: model).equatable()"] {
            expect(text.contains(fragment), "hardware equality: production construction missing \(fragment)")
        }
    } else {
        expect(false, "hardware equality: production widget source is readable")
    }
}

/// Power Mode, Energy and Sleep Control are precise equatable dashboard leaves. Battery watts do
/// not redraw them, but the exact helper/preference/measured state each renders still does.
@MainActor func controlWidgetEqualityRegression() {
    let temp = FileManager.default.temporaryDirectory.appendingPathComponent("cg-control-equality-\(UUID().uuidString)")
    try? FileManager.default.createDirectory(at: temp, withIntermediateDirectories: true)
    defer { try? FileManager.default.removeItem(at: temp) }
    var fixed = BatterySnapshot()
    fixed.available = true; fixed.percent = 74; fixed.watts = 8.5; fixed.plugged = true; fixed.sourceKnown = true
    let initialFixed = fixed
    let model = BatteryModel(backend: RefusingHelper(), store: StateStore(url: temp.appendingPathComponent("state.json")), startPolling: false,
                             batteryReader: { initialFixed }, now: { Date(timeIntervalSinceReferenceDate: 790_000_000) },
                             dailyStats: DailyStatsStore(url: temp.appendingPathComponent("daily.json")))
    let at = Date(timeIntervalSinceReferenceDate: 790_000_000)
    model.recordBatterySnapshot(fixed, at: at, background: false)
    expect(!model.lowPowerSupported && !model.lowPowerSupportKnown, "power capability truthfulness: missing helper evidence is unknown, not support")
    let powerBefore = PowerModeWidget(model: model)
    let energyBefore = EnergyWidget(model: model)
    let sleepBefore = ManualSleepWidget(model: model)

    fixed.watts = -9.25
    model.recordBatterySnapshot(fixed, at: at, background: false)
    expect(powerBefore == PowerModeWidget(model: model), "control equality: watts-only movement does not invalidate Power Mode")
    expect(energyBefore == EnergyWidget(model: model), "control equality: watts-only movement does not invalidate Energy")
    expect(sleepBefore == ManualSleepWidget(model: model), "control equality: watts-only movement does not invalidate Sleep Control")

    model.powerModes["lowSupported"] = true
    expect(powerBefore != PowerModeWidget(model: model), "control equality: affirmative low-power support invalidates Power Mode")
    model.powerModes["battery"] = "low"
    expect(powerBefore != PowerModeWidget(model: model), "control equality: a rendered power-mode change invalidates Power Mode")
    model.energyApps = [EnergyApp(pid: 123, name: "Example", impact: 42, regular: true)]
    expect(energyBefore != EnergyWidget(model: model), "control equality: a measured app row invalidates Energy")
    model.careValues["manualSleep"] = true
    expect(sleepBefore != ManualSleepWidget(model: model), "control equality: starting sleep prevention invalidates Sleep Control")

    if let text = try? String(contentsOfFile: "NativeApp/WidgetsCore.swift", encoding: .utf8) {
        for fragment in ["PowerModeWidget(model: model).equatable()", "EnergyWidget(model: model).equatable()", "ManualSleepWidget(model: model).equatable()"] {
            expect(text.contains(fragment), "control equality: production construction missing \(fragment)")
        }
    } else {
        expect(false, "control equality: production widget source is readable")
    }
}

/// Active-mode chips depend on mode boundaries rather than every power reading. A watts-only move
/// leaves the strip equal; a real mode owner appearing invalidates it.
@MainActor func activeModesEqualityRegression() {
    let temp = FileManager.default.temporaryDirectory.appendingPathComponent("cg-active-modes-equality-\(UUID().uuidString)")
    try? FileManager.default.createDirectory(at: temp, withIntermediateDirectories: true)
    defer { try? FileManager.default.removeItem(at: temp) }
    var fixed = BatterySnapshot()
    fixed.available = true; fixed.percent = 74; fixed.watts = 8.5; fixed.plugged = true; fixed.sourceKnown = true
    let initialFixed = fixed
    let model = BatteryModel(backend: RefusingHelper(), store: StateStore(url: temp.appendingPathComponent("state.json")), startPolling: false,
                             batteryReader: { initialFixed }, now: { Date(timeIntervalSinceReferenceDate: 790_000_000) },
                             dailyStats: DailyStatsStore(url: temp.appendingPathComponent("daily.json")))
    let at = Date(timeIntervalSinceReferenceDate: 790_000_000)
    model.recordBatterySnapshot(fixed, at: at, background: false)
    let before = ActiveModesStrip(model: model)
    fixed.watts = -9.25
    model.recordBatterySnapshot(fixed, at: at, background: false)
    expect(before == ActiveModesStrip(model: model), "active modes equality: watts-only movement does not invalidate the strip")
    var care = GardenStatus()
    care.heatHeld = true
    model.care = care
    expect(before != ActiveModesStrip(model: model), "active modes equality: heat protection invalidates the strip")
    if let popover = try? String(contentsOfFile: "NativeApp/Popover.swift", encoding: .utf8), let charge = try? String(contentsOfFile: "NativeApp/WidgetCharge.swift", encoding: .utf8) {
        expect(popover.contains("ActiveModesStrip(model: model).equatable()"), "active modes equality: popover construction is not equatable")
        expect(charge.contains("ActiveModesStrip(model: model).equatable()"), "active modes equality: charge widget construction is not equatable")
    } else {
        expect(false, "active modes equality: production construction sources are readable")
    }
}

/// Level/power chart equality uses the exact displayed estimate strings rather than whole battery
/// snapshots. Temperature movement and watt jitter that leave the rounded copy unchanged do not
/// redraw either chart; a watt change that alters either measured estimate does.
@MainActor func telemetryEstimateEqualityRegression() {
    let temp = FileManager.default.temporaryDirectory.appendingPathComponent("cg-estimate-equality-\(UUID().uuidString)")
    try? FileManager.default.createDirectory(at: temp, withIntermediateDirectories: true)
    defer { try? FileManager.default.removeItem(at: temp) }
    var fixed = BatterySnapshot()
    fixed.available = true; fixed.percent = 50; fixed.watts = -10; fixed.plugged = false; fixed.physicalAdapter = false
    fixed.charging = false; fixed.chargingKnown = true; fixed.sourceKnown = true; fixed.capacity = 3_805; fixed.voltage = 12.23; fixed.temperature = 29
    let initialFixed = fixed
    let at = Date(timeIntervalSinceReferenceDate: 790_000_000)
    let model = BatteryModel(backend: RefusingHelper(), store: StateStore(url: temp.appendingPathComponent("state.json")), startPolling: false,
                             batteryReader: { initialFixed }, now: { at },
                             dailyStats: DailyStatsStore(url: temp.appendingPathComponent("daily.json")))
    model.state.preferences.remainingAverageMinutes = 0
    model.recordBatterySnapshot(fixed, at: at, background: false)
    let levelBefore = TelemetryGraph(model: model, history: model.telemetry, kind: "levelGraph", endTime: at)
    let powerBefore = TelemetryGraph(model: model, history: model.telemetry, kind: "powerGraph", endTime: at)
    expect(levelBefore.systemTimeEstimateText == "Time Remaining: 2h\u{00A0}20m",
           "level chart uses the same measured runtime as the dashboard tile, even when macOS reports none (\(levelBefore.systemTimeEstimateText))")
    expect(model.measuredTimeEstimate(now: at) == BatteryTimeCalculation.Estimate(kind: .runtimeOnBattery, minutes: 140)
           && model.metric("remaining") == "↓2h20",
           "hero, level chart and menu metric use the same measured estimate in current mode")

    model.state.preferences.remainingAverageMinutes = 15
    let lowConfidenceLevel = TelemetryGraph(model: model, history: model.telemetry, kind: "levelGraph", endTime: at)
    expect(model.measuredTimeEstimate(now: at)?.lowConfidence == true
           && lowConfidenceLevel.systemTimeEstimateText == "Time Remaining: roughly 2h\u{00A0}20m"
           && model.metric("remaining") == "~↓2h20",
           "an undersampled average is marked low-confidence identically on every time surface")
    model.state.preferences.remainingAverageMinutes = 0

    fixed.temperature = 31.4
    model.recordBatterySnapshot(fixed, at: at, background: false)
    expect(levelBefore == TelemetryGraph(model: model, history: model.telemetry, kind: "levelGraph", endTime: at), "estimate equality: temperature movement does not invalidate the level chart")
    expect(powerBefore == TelemetryGraph(model: model, history: model.telemetry, kind: "powerGraph", endTime: at), "estimate equality: temperature movement does not invalidate the power chart")

    fixed.watts = -10.0001
    model.recordBatterySnapshot(fixed, at: at, background: false)
    expect(levelBefore == TelemetryGraph(model: model, history: model.telemetry, kind: "levelGraph", endTime: at), "estimate equality: watt jitter that leaves the rounded level copy unchanged does not invalidate the chart")
    fixed.watts = -12
    model.recordBatterySnapshot(fixed, at: at, background: false)
    expect(levelBefore != TelemetryGraph(model: model, history: model.telemetry, kind: "levelGraph", endTime: at), "estimate equality: a changed measured level estimate invalidates the level chart")
    expect(powerBefore != TelemetryGraph(model: model, history: model.telemetry, kind: "powerGraph", endTime: at), "estimate equality: a changed power estimate invalidates the power chart")
}
