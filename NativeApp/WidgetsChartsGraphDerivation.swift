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
        switch kind {
        case "levelGraph": return point.percent
        case "temperatureGraph": return point.temperature.map { temperatureFahrenheit ? $0 * 1.8 + 32 : $0 }
        case "healthGraph": return point.health
        case "cyclesGraph": return point.cycles.map(Double.init)
        default: return point.consumptionWatts
        }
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
        let breaks = Self.breaksOnMissing(kind)
        guard window.count > Self.chartPointBudget else {
            guard Self.breaksAtRecordingGaps(kind), !gapStarts.isEmpty else { return Array(window) }
            var flagged = Array(window)
            for index in gapStarts { flagged[index - window.startIndex].breakBefore = true }
            return flagged
        }
        guard breaks else {
            let peakOffsets = Self.peakPreservingOffsets(window: window, value: measurement)
            guard !gapStarts.isEmpty else {
                let base = window.startIndex
                return peakOffsets.sorted().map { window[base + $0] }
            }
            return Self.sampledWithGaps(window: window, sampleOffsets: peakOffsets, gapStarts: gapStarts)
        }
        // Health/Cycles: mark every raw point the honest chart needs, count the union, and only
        // then emit it in window order. Building and sorting the whole extra set first (and
        // discarding it when it exceeded the budget) made alternating history an O(n log n)
        // sort on every render; the union is O(n) and allocates one flag per raw point.
        var wanted = [Bool](repeating: false, count: window.count)
        var wantedCount = 0
        func want(_ offset: Int) {
            if !wanted[offset] { wanted[offset] = true; wantedCount += 1 }
        }
        for offset in Self.peakPreservingOffsets(window: window, value: measurement) { want(offset) }
        if window.last != nil { want(window.count - 1) }
        // Thinning can otherwise skip the partial sample that separates two measured segments,
        // drawing a line across a real gap. Keep one absent sample per contiguous gap; absence
        // itself plots nothing, it only splits the line.
        var inGap = false
        var latestMeasured = -1
        for offset in 0..<window.count {
            if measurement(window[window.startIndex + offset]) == nil {
                if !inGap { want(offset) }
                inGap = true
            } else {
                inGap = false
                latestMeasured = offset
            }
        }
        // Keep the latest measured sample even when the stride skipped it: the headline must
        // name the same measured value the visible window actually contains.
        if latestMeasured >= 0 { want(latestMeasured) }
        // Keep both raw sides of every recording gap. The flagged first sample after the gap
        // ends the previous line at the exact last real sample before it, even when the stride
        // skipped one of the two.
        for index in gapStarts {
            want(index - 1 - window.startIndex)
            want(index - window.startIndex)
        }
        let gapOffsets = Set(gapStarts.map { $0 - window.startIndex })
        // Alternating measured/level-only history creates one gap per measured sample. The
        // honest set then exceeds the chart budget, so keep a bounded subset of measured runs
        // with one absent marker per kept boundary.
        guard wantedCount <= Self.chartPointBudget else {
            return Self.boundedBreakPoints(window: window, value: measurement, gapOffsets: gapOffsets)
        }
        // History is strictly time-ordered (the binary searches already rely on it), so the
        // union of offsets is exactly the deduplicated set the old sort produced.
        var out: [TelemetryPoint] = []
        out.reserveCapacity(wantedCount)
        for offset in 0..<window.count where wanted[offset] {
            var point = window[window.startIndex + offset]
            if gapOffsets.contains(offset) { point.breakBefore = true }
            if let last = out.last, last.time == point.time {
                if point.breakBefore { out[out.count - 1].breakBefore = true }
                continue
            }
            out.append(point)
        }
        return out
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
    static func sampledWithGaps(window: ArraySlice<TelemetryPoint>, sampleOffsets: Set<Int>, gapStarts: [Int]) -> [TelemetryPoint] {
        let base = window.startIndex
        var wanted = [Bool](repeating: false, count: window.count)
        var wantedCount = 0
        func want(_ offset: Int) { if offset >= 0, offset < wanted.count, !wanted[offset] { wanted[offset] = true; wantedCount += 1 } }
        for offset in sampleOffsets { want(offset) }
        want(window.count - 1)
        let strideOnly = wanted
        var isGapStart = [Bool](repeating: false, count: window.count)
        for index in gapStarts { isGapStart[index - base] = true; want(index - 1 - base); want(index - base) }
        let keep = wantedCount <= chartPointBudget + 1 ? wanted : strideOnly
        var out: [TelemetryPoint] = []
        out.reserveCapacity(min(window.count, chartPointBudget + 2))
        var gapSinceLastKept = false
        for offset in 0..<window.count {
            if isGapStart[offset] { gapSinceLastKept = true }
            guard keep[offset] else { continue }
            var point = window[base + offset]
            if gapSinceLastKept && !out.isEmpty { point.breakBefore = true }
            gapSinceLastKept = false
            if let last = out.last, last.time == point.time {
                if point.breakBefore { out[out.count - 1].breakBefore = true }
                continue
            }
            out.append(point)
        }
        return out
    }
    /// Bounded Health/Cycles sampler used when the honest gap markers no longer fit the chart
    /// budget. It keeps a subset of measured runs, samples each kept run evenly (including its
    /// newest sample), and inserts one absent marker between kept runs. A run that begins after
    /// a raw recording gap keeps both endpoints so the break stays exact. The marker is a real
    /// history point, so no line bridges an unknown gap; the newest measured sample and the
    /// newest window sample are always retained, and a real zero remains a measured value.
    static func boundedBreakPoints(window: ArraySlice<TelemetryPoint>, value: (TelemetryPoint) -> Double?, gapOffsets: Set<Int> = []) -> [TelemetryPoint] {
        let base = window.startIndex
        let count = window.count
        var runs: [Range<Int>] = []
        var runStart: Int?
        var missingCount = 0
        for offset in 0..<count {
            let point = window[base + offset]
            // A raw recording gap starts a new run even though both samples carry a value.
            let startsAfterGap = offset > 0 && gapOffsets.contains(offset)
            if value(point) != nil {
                if startsAfterGap, let start = runStart { runs.append(start..<offset); runStart = nil }
                if runStart == nil { runStart = offset }
            } else {
                missingCount += 1
                if let start = runStart { runs.append(start..<offset); runStart = nil }
            }
        }
        if let start = runStart { runs.append(start..<count) }
        guard !runs.isEmpty else { return [] }
        let measuredCount = count - missingCount
        let trailingAbsent = value(window[base + count - 1]) == nil
        // If every measured point plus one marker per gap already fits, keep all of them.
        if measuredCount + runs.count - 1 + (trailingAbsent ? 1 : 0) <= Self.chartPointBudget {
            var out: [TelemetryPoint] = []
            out.reserveCapacity(measuredCount + runs.count)
            for (index, run) in runs.enumerated() {
                for offset in run {
                    var point = window[base + offset]
                    if offset == run.lowerBound && index > 0 { point.breakBefore = true }
                    out.append(point)
                }
                if index < runs.count - 1 {
                    let separator = run.upperBound
                    if separator < count, value(window[base + separator]) == nil { out.append(window[base + separator]) }
                }
            }
            if trailingAbsent { out.append(window[base + count - 1]) }
            return out
        }
        // Each kept run costs at least one measured point plus one marker, except the last run.
        // A run starting after a recording gap also keeps its first point, so the line begins at
        // the exact sample that follows the unknown interval.
        let trailingReserve = trailingAbsent ? 1 : 0
        var keep = max(1, min(runs.count, (Self.chartPointBudget - trailingReserve + 1) / 2))
        while keep > 0 {
            var kept: [Int] = []
            kept.reserveCapacity(keep)
            for slot in 0..<keep {
                kept.append(keep == 1 ? runs.count - 1 : (slot * (runs.count - 1) + (keep - 1) / 2) / (keep - 1))
            }
            var allocations = [Int](repeating: 1, count: kept.count)
            for index in kept.indices where runs[kept[index]].count > 1 && gapOffsets.contains(runs[kept[index]].lowerBound) {
                allocations[index] = 2
            }
            var separators = 0
            for index in kept.indices.dropLast() {
                let separator = runs[kept[index]].upperBound
                if separator < count, value(window[base + separator]) == nil { separators += 1 }
            }
            var remaining = Self.chartPointBudget - trailingReserve - allocations.reduce(0, +) - separators
            guard remaining >= 0 else { keep -= 1; continue }
            while remaining > 0 {
                var best = -1
                var bestScore = 0.0
                for index in kept.indices {
                    let length = runs[kept[index]].count
                    guard allocations[index] < length else { continue }
                    let score = Double(length) / Double(allocations[index])
                    if score > bestScore { bestScore = score; best = index }
                }
                guard best >= 0 else { break }
                allocations[best] += 1
                remaining -= 1
            }
            var out: [TelemetryPoint] = []
            out.reserveCapacity(Self.chartPointBudget)
            for index in kept.indices {
                let run = runs[kept[index]]
                let allocation = allocations[index]
                for slot in 0..<allocation {
                    let offset = allocation == 1 ? run.upperBound - 1 : run.lowerBound + slot * (run.count - 1) / (allocation - 1)
                    var point = window[base + offset]
                    if slot == 0 && index > 0 { point.breakBefore = true }
                    out.append(point)
                }
                if index < kept.count - 1 {
                    let separator = run.upperBound
                    if separator < count, value(window[base + separator]) == nil { out.append(window[base + separator]) }
                }
            }
            if trailingAbsent { out.append(window[base + count - 1]) }
            return out
        }
        return []
    }
}
