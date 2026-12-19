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
        let gapOffsets = gapStarts.map { $0 - window.startIndex }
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
    /// flagged so the chart still stops instead of inventing readings. Membership uses the small
    /// sorted keep list and gap list, not dense arrays sized to the raw window.
    static func sampledWithGaps(window: ArraySlice<TelemetryPoint>, sampleOffsets: Set<Int>, gapStarts: [Int],
                                value: ((TelemetryPoint) -> Double?)? = nil, missingOffsets: [Bool]? = nil) -> [TelemetryPoint] {
        let base = window.startIndex
        var baseOffsets = sampleOffsets
        baseOffsets.insert(window.count - 1)
        var keepOffsets = baseOffsets
        // Exact raw gap edges are kept whenever they fit. More than two holes per budget slot cannot
        // fit even with shared consecutive edges, so hostile histories skip the edge union entirely;
        // the first kept point after each hole is still flagged and no line crosses it.
        if gapStarts.count <= Self.chartPointBudget * 2 {
            var withGapEdges = baseOffsets
            for index in gapStarts {
                let offset = index - base
                guard offset > 0, offset < window.count else { continue }
                withGapEdges.insert(offset - 1)
                withGapEdges.insert(offset)
            }
            if withGapEdges.count <= Self.chartPointBudget { keepOffsets = withGapEdges }
        }
        let orderedOffsets = keepOffsets.sorted()
        let orderedGaps = gapStarts.map { $0 - base }
        var nextKeep = 0, nextGap = 0
        var out: [TelemetryPoint] = []
        out.reserveCapacity(min(window.count, Self.chartPointBudget + 1))
        var breakBeforeNextKeptValue = false
        for offset in 0..<window.count {
            while nextGap < orderedGaps.count && orderedGaps[nextGap] == offset {
                breakBeforeNextKeptValue = true
                nextGap += 1
            }
            if let missingOffsets {
                if missingOffsets[offset] { breakBeforeNextKeptValue = true }
            } else if let value, value(window[base + offset]) == nil {
                breakBeforeNextKeptValue = true
            }
            let keepOffset = nextKeep < orderedOffsets.count && orderedOffsets[nextKeep] == offset
            if keepOffset { nextKeep += 1 }
            guard keepOffset else { continue }
            var kept = window[base + offset]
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
    /// Keep bucket extrema, raw endpoints and the newest measurement. Preserve exact missing
    /// intervals when space permits, otherwise retain break flags so no line crosses a gap.
    static func boundedBreakPoints(window: ArraySlice<TelemetryPoint>, value: @escaping (TelemetryPoint) -> Double?, gapOffsets: [Int] = []) -> [TelemetryPoint] {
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
        // Min/max sampling alone drops the end of a flat run before an unreported field.
        // Keep both measured edges and one real missing sample per run when they fit.
        if missing.contains(true) {
            var edges = offsets
            for index in 1..<missing.count where missing[index] != missing[index - 1] {
                edges.insert(index)
                if missing[index] { edges.insert(index - 1) }
                if edges.count > budget { break }
            }
            if edges.count <= budget {
                offsets = edges
            } else if let last = latestMeasured, offsets.count < budget,
                      let gap = missing[..<last].lastIndex(of: true) {
                // A short final run still needs its first point when older gaps exhaust the budget.
                offsets.insert(gap + 1)
            }
        }
        let gapStarts = gapOffsets.map { $0 + base }
        return Self.sampledWithGaps(window: window, sampleOffsets: offsets, gapStarts: gapStarts, missingOffsets: missing)
    }

}
