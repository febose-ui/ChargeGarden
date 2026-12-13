import SwiftUI
import Charts
import AppKit

// Sampling, derivation and formatting for TelemetryGraph. The view state and body stay in
// WidgetsChartsGraph.swift; these methods are deterministic transformations of that state.

extension TelemetryGraph {
    static func gapStartIndices(in window: ArraySlice<TelemetryPoint>, maximumInterval: TimeInterval = samplingGapInterval) -> [Int] {
        guard window.count > 1 else { return [] }
        var starts: [Int] = []
        var previous = window[window.startIndex]
        for index in window.indices.dropFirst() {
            let point = window[index]
            if point.time.timeIntervalSince(previous.time) > maximumInterval { starts.append(index) }
            previous = point
        }
        return starts
    }

    /// Min/max bucket offsets for a bounded chart sample. Plain striding is cheap but can delete
    /// a narrow spike or trough entirely. This sampler keeps the lowest and highest measured value
    /// in each index bucket, plus the exact window endpoints, while staying inside the point budget.
    /// Buckets are aligned to absolute history indices, so one sample leaving a sliding window does
    /// not reassign every other sample to a different bucket unless the bucket width itself changes.
    /// Nil/absent values are ignored as extrema but the endpoints remain available as break markers.
    static func peakPreservingOffsets(window: ArraySlice<TelemetryPoint>, value: (TelemetryPoint) -> Double?, budget: Int = chartPointBudget) -> Set<Int> {
        guard window.count > budget, budget >= 4 else { return Set(0..<window.count) }
        // Absolute alignment can add one partial leading bucket, so reserve two endpoint slots and
        // one spare bucket. Two extrema per bucket then fit the budget even when every bucket has
        // both a distinct minimum and maximum.
        let bucketTarget = max(1, (budget - 4) / 2)
        let width = max(1, (window.count + bucketTarget - 1) / bucketTarget)
        struct Extrema {
            var minOffset: Int
            var maxOffset: Int
            var minValue: Double
            var maxValue: Double
        }
        var buckets: [Int: Extrema] = [:]
        let base = window.startIndex
        for offset in 0..<window.count {
            guard let measurement = value(window[base + offset]), measurement.isFinite else { continue }
            let bucket = (base + offset) / width
            if var existing = buckets[bucket] {
                if measurement < existing.minValue { existing.minValue = measurement; existing.minOffset = offset }
                if measurement > existing.maxValue { existing.maxValue = measurement; existing.maxOffset = offset }
                buckets[bucket] = existing
            } else {
                buckets[bucket] = Extrema(minOffset: offset, maxOffset: offset, minValue: measurement, maxValue: measurement)
            }
        }
        var offsets = Set<Int>([0, window.count - 1])
        for extrema in buckets.values {
            offsets.insert(extrema.minOffset)
            offsets.insert(extrema.maxOffset)
        }
        return offsets
    }

    static func peakPreservingPoints(window: ArraySlice<TelemetryPoint>, value: (TelemetryPoint) -> Double?, budget: Int = chartPointBudget) -> [TelemetryPoint] {
        guard window.count > budget else { return Array(window) }
        let base = window.startIndex
        return peakPreservingOffsets(window: window, value: value, budget: budget).sorted().map { window[base + $0] }
    }

    /// Extracts the metric without reading preferences once per raw sample. Temperature conversion
    /// is the only preference-dependent part; hoisting it keeps a ten-thousand-point long window
    /// linear with a small constant instead of copying the whole settings value on every point.
    static func rawValue(kind: String, point: TelemetryPoint, temperatureFahrenheit: Bool) -> Double? {
        let measured: Double?
        switch kind {
        case "levelGraph": measured = point.percent
        case "temperatureGraph": measured = point.temperature.map { temperatureFahrenheit ? $0 * 1.8 + 32 : $0 }
        case "healthGraph": measured = point.health
        case "cyclesGraph": measured = point.cycles.map(Double.init)
        default: measured = point.consumptionWatts
        }
        // Corrupt or imported history can carry a non-finite double. It is absent evidence, never
        // a plottable zero or extreme; finite impossible values remain exact measurements.
        guard let measured, measured.isFinite else { return nil }
        return measured
    }
    func measurementValue() -> (TelemetryPoint) -> Double? {
        let metric = kind
        let fahrenheit = model.state.preferences.temperatureFahrenheit
        return { Self.rawValue(kind: metric, point: $0, temperatureFahrenheit: fahrenheit) }
    }
    /// Points in the visible window, thinned to the chart budget so each chart stays cheap to lay out.
    var points: [TelemetryPoint] { points(in: selectedWindow) }
    func points(in selected: TelemetryGraphWindow) -> [TelemetryPoint] {
        let window = selected.points
        let measurement = measurementValue()
        let gapStarts = selected.gapStarts
        guard window.count > Self.chartPointBudget else {
            guard Self.breaksAtRecordingGaps(kind), !gapStarts.isEmpty else { return Array(window) }
            var flagged = Array(window)
            for index in gapStarts { flagged[index - window.startIndex].breakBefore = true }
            return flagged
        }
        let gapOffsets = Set(gapStarts.map { $0 - window.startIndex })
        return Self.boundedBreakPoints(window: window, value: measurement, gapOffsets: gapOffsets)
    }
    /// Level history thinned to the budget without bridging a recording gap. When both raw sides
    /// of every gap fit in the budget they are kept, so each line ends at the exact last sample
    /// before the gap. Otherwise only the stride is kept and the first kept sample after any gap
    /// is flagged, so the line still stops (at the last kept sample before it) instead of drawing
    /// readings that were never taken. O(n) in the window; never sorts.
    static func strideWithGaps(window: ArraySlice<TelemetryPoint>, first: Int, stride: Int, gapStarts: [Int]) -> [TelemetryPoint] {
        var offsets = Set<Int>()
        for index in Swift.stride(from: first, to: window.endIndex, by: stride) { offsets.insert(index - window.startIndex) }
        offsets.insert(window.count - 1)
        return sampledWithGaps(window: window, sampleOffsets: offsets, gapStarts: gapStarts)
    }
    /// Shared bounded sampler for exact gap preservation. `sampleOffsets` may come from the legacy
    /// stride or the production peak-preserving min/max sampler; either way, both raw sides of a
    /// recording gap are kept when they fit and otherwise the first kept sample after the gap is
    /// flagged so the chart still stops instead of inventing readings.
    static func sampledWithGaps(window: ArraySlice<TelemetryPoint>, sampleOffsets: Set<Int>, gapStarts: [Int],
                                value: ((TelemetryPoint) -> Double?)? = nil, missingOffsets: [Bool]? = nil) -> [TelemetryPoint] {
        let base = window.startIndex
        // Contiguous legitimate windows need neither the exact-gap-edge copies nor dense membership
        // arrays. Walk the small sorted keep list once while scanning for missing measurements.
        if gapStarts.isEmpty {
            let orderedOffsets = sampleOffsets.union([window.count - 1]).sorted()
            var nextKeep = 0
            var out: [TelemetryPoint] = []
            out.reserveCapacity(min(window.count, chartPointBudget + 1))
            var breakBeforeNextKeptValue = false
            for offset in 0..<window.count {
                let point = window[base + offset]
                if let missingOffsets {
                    if missingOffsets[offset] { breakBeforeNextKeptValue = true }
                } else if let value, value(point) == nil {
                    breakBeforeNextKeptValue = true
                }
                let keepOffset = nextKeep < orderedOffsets.count && orderedOffsets[nextKeep] == offset
                if keepOffset { nextKeep += 1 }
                guard keepOffset else { continue }
                var kept = point
                if breakBeforeNextKeptValue && !out.isEmpty { kept.breakBefore = true }
                breakBeforeNextKeptValue = false
                if let last = out.last, last.time == kept.time {
                    if kept.breakBefore { out[out.count - 1].breakBefore = true }
                    continue
                }
                out.append(kept)
            }
            return out
        }
        var wanted = [Bool](repeating: false, count: window.count)
        var wantedCount = 0
        func want(_ offset: Int, into flags: inout [Bool], count: inout Int) {
            if offset >= 0, offset < flags.count, !flags[offset] { flags[offset] = true; count += 1 }
        }
        for offset in sampleOffsets { want(offset, into: &wanted, count: &wantedCount) }
        want(window.count - 1, into: &wanted, count: &wantedCount)
        let strideOnly = wanted
        var isGapStart = [Bool](repeating: false, count: window.count)
        var withGapEdges = wanted
        var withGapEdgeCount = wantedCount
        for index in gapStarts {
            let offset = index - base
            guard offset > 0, offset < window.count else { continue }
            isGapStart[offset] = true
            want(offset - 1, into: &withGapEdges, count: &withGapEdgeCount)
            want(offset, into: &withGapEdges, count: &withGapEdgeCount)
        }
        // Exact raw gap edges are kept whenever they fit. When a corrupt/imported history has more
        // holes than the point budget can represent exactly, the peak/extrema sample still wins and
        // the first kept point after each hole is flagged, so no line crosses the unknown interval.
        let keep = withGapEdgeCount <= chartPointBudget ? withGapEdges : strideOnly
        var out: [TelemetryPoint] = []
        out.reserveCapacity(min(window.count, chartPointBudget + 1))
        var breakBeforeNextKeptValue = false
        for offset in 0..<window.count {
            if isGapStart[offset] { breakBeforeNextKeptValue = true }
            let point = window[base + offset]
            if let missingOffsets {
                if missingOffsets[offset] { breakBeforeNextKeptValue = true }
            } else if let value, value(point) == nil {
                breakBeforeNextKeptValue = true
            }
            guard keep[offset] else { continue }
            var kept = point
            if breakBeforeNextKeptValue && !out.isEmpty { kept.breakBefore = true }
            breakBeforeNextKeptValue = false
            if let last = out.last, last.time == kept.time {
                if kept.breakBefore { out[out.count - 1].breakBefore = true }
                continue
            }
            out.append(kept)
        }
        return out
    }
    /// Bounded Health/Cycles sampler used when the honest gap markers no longer fit the chart
    /// budget. It keeps a subset of measured runs, samples each kept run evenly (including its
    /// newest sample), and inserts one absent marker between kept runs. A run that begins after
    /// a raw recording gap keeps both endpoints so the break stays exact. The marker is a real
    /// history point, so no line bridges an unknown gap; the newest measured sample and the
    /// newest window sample are always retained, and a real zero remains a measured value.
    static func boundedBreakPoints(window: ArraySlice<TelemetryPoint>, value: @escaping (TelemetryPoint) -> Double?, gapOffsets: Set<Int> = []) -> [TelemetryPoint] {
        guard window.count > Self.chartPointBudget else { return Array(window) }
        let base = window.startIndex
        // One measured-value scan computes bucket extrema, the newest measured offset and the
        // absence bitmap together. The earlier composition repeated that closure in three scans;
        // on two-year fixtures the extra dictionary/closure traffic cost more than the drawing it
        // was meant to prepare. Dense arrays are bounded to the bucket count and avoid hashing.
        let budget = Self.chartPointBudget
        let bucketTarget = max(1, (budget - 4) / 2)
        let width = max(1, (window.count + bucketTarget - 1) / bucketTarget)
        let firstBucket = base / width
        let bucketCount = (base + window.count - 1) / width - firstBucket + 1
        var minOffsets = [Int](repeating: -1, count: bucketCount)
        var maxOffsets = [Int](repeating: -1, count: bucketCount)
        var minValues = [Double](repeating: .infinity, count: bucketCount)
        var maxValues = [Double](repeating: -.infinity, count: bucketCount)
        var missing = [Bool](repeating: false, count: window.count)
        var latestMeasured: Int?
        for offset in 0..<window.count {
            guard let measurement = value(window[base + offset]), measurement.isFinite else {
                missing[offset] = true
                continue
            }
            latestMeasured = offset
            let bucket = (base + offset) / width - firstBucket
            if measurement < minValues[bucket] { minValues[bucket] = measurement; minOffsets[bucket] = offset }
            if measurement > maxValues[bucket] { maxValues[bucket] = measurement; maxOffsets[bucket] = offset }
        }
        var offsets = Set<Int>([0, window.count - 1])
        for bucket in 0..<bucketCount {
            if minOffsets[bucket] >= 0 { offsets.insert(minOffsets[bucket]) }
            if maxOffsets[bucket] >= 0 { offsets.insert(maxOffsets[bucket]) }
        }
        // The peak sampler already keeps both raw endpoints. Add the newest measured sample as its
        // own contract: an absent newest endpoint must not hide the latest real measurement.
        if let latestMeasured { offsets.insert(latestMeasured) }
        let gapStarts = gapOffsets.map { $0 + base }.sorted()
        return Self.sampledWithGaps(window: window, sampleOffsets: offsets, gapStarts: gapStarts, missingOffsets: missing)
    }

}
