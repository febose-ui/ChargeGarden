import SwiftUI
import Charts
import AppKit

struct TelemetryGraphHeadline: Equatable {
    var value: Double?
    var measuredAt: Date?
    var lastKnown: Bool
    static let noMeasurement = TelemetryGraphHeadline(value: nil, measuredAt: nil, lastKnown: false)
}
/// One raw read of the selected window plus the recording gaps found before thinning. The
/// sampler and the chart note both consume this, so a render locates the window once instead
/// of scanning history separately for each output.

struct TelemetryGraphWindow {
    var points: ArraySlice<TelemetryPoint>
    var gapStarts: [Int]
}
/// A single quiet line explaining why a Health/Cycles chart is not continuous. Counts are
/// aggregated from the raw selected window; the note never enumerates individual gaps and
/// never guesses a cause such as sleep or a hardware fault.

struct TelemetryChartNote: Equatable {
    var text: String
    var accessibilityText: String
}

struct TelemetryGraph: View {
    @ObservedObject var model: BatteryModel
    @ObservedObject var history: TelemetryHistory
    var kind: String
    /// Fixed end of the selected window. The view is recreated on each render, so the default is
    /// the render time; checks inject a fake-clock value so sampling, domain and headline all use
    /// the same instant instead of reading the wall clock at different moments.
    var endTime: Date = Date()
    /// Opt-in sample inspection. Production leaves this nil, so a chart renders exactly as it did
    /// before inspection existed. Checks inject a starting selection to exercise a window or
    /// metric transition without a pointer or a click.
    @State private var inspection: ChartInspectionSelection?
    /// The exact raw target under the pointer while inspection is active. nil when the pointer is
    /// away; the committed selection then decides the readout.
    @State private var pointerTarget: ChartInspectionTarget?
    /// Keyboard focus for this chart only. Arrow keys and Escape act on the focused chart, so
    /// several inspected charts on one page never respond to the same key press.
    @FocusState private var chartFocused: Bool
    /// `pointerTarget` is a check/snapshot seam like `inspection`: it renders what the pointer
    /// would show (for example a gap) without synthesizing hover events.
    init(model: BatteryModel, history: TelemetryHistory, kind: String, endTime: Date = Date(),
         inspection: ChartInspectionSelection? = nil, pointerTarget: ChartInspectionTarget? = nil) {
        _model = ObservedObject(wrappedValue: model)
        _history = ObservedObject(wrappedValue: history)
        self.kind = kind
        self.endTime = endTime
        _inspection = State(initialValue: inspection)
        _pointerTarget = State(initialValue: pointerTarget)
    }
    var definition: WidgetDefinition { WidgetDefinition.all.first(where: { $0.id == kind }) ?? WidgetDefinition.all.first(where: { $0.id == "levelGraph" })! }
    /// Ceiling for plotted points. Health/Cycles add absence markers on top of measured samples,
    /// so the bounded sampler spends this budget across measured runs and the gaps between them.
    static let chartPointBudget = 240
    /// The selected interval shared by sampling and, for Health/Cycles, the x-axis. Pinning the
    /// axis to this window keeps a long unknown tail visible instead of letting the marks shrink
    /// the axis to the measured samples.
    var selectedDomain: ClosedRange<Date> {
        let end = endTime
        return end.addingTimeInterval(-Double(model.state.preferences.graphMinutes) * 60)...end
    }
    /// Production chart windows advance in whole update-interval buckets rather than on every
    /// SwiftUI republish. Samples cannot arrive faster than that interval, so the smaller end
    /// movement is invisible while allowing the derived-series memo to hit between unrelated
    /// model republishes. Tests can still inject an exact end time.
    static func productionEndTime(_ time: Date, updateInterval: TimeInterval) -> Date {
        let bucket = max(1, min(60, updateInterval))
        let seconds = time.timeIntervalSinceReferenceDate
        return Date(timeIntervalSinceReferenceDate: (seconds / bucket).rounded(.down) * bucket)
    }
    /// Only the two metrics that can be absent opt into the fixed domain. Level, temperature and
    /// power keep their existing auto-scaled charts.
    var chartDomain: ClosedRange<Date>? { Self.breaksOnMissing(kind) ? selectedDomain : nil }
    /// The raw selected window and its recording gaps, read once per render. `points(in:)` and
    /// `chartNote` consume the same value so neither repeats the history lookup or slice.
    var selectedWindow: TelemetryGraphWindow {
        let domain = selectedDomain
        let all = history.points
        let start = history.firstIndex(atOrAfter: domain.lowerBound)
        let window = all[start...].prefix { $0.time <= domain.upperBound }
        let gapStarts = Self.breaksAtRecordingGaps(kind) ? Self.gapStartIndices(in: window) : []
        return TelemetryGraphWindow(points: window, gapStarts: gapStarts)
    }
    /// The committed selection revalidated against one raw window. Split out so a window or
    /// metric transition can be checked without a hosted view: a different metric, or a window
    /// that no longer contains the exact sample, deactivates inspection.
    static func activeSelection(_ selection: ChartInspectionSelection?, kind: String,
                                window: ArraySlice<TelemetryPoint>) -> ChartInspectionSelection? {
        guard let selection, selection.metric == kind,
              ChartInspection.sampleIndex(in: window, at: selection.time, occurrence: selection.occurrence) != nil else { return nil }
        return selection
    }
    /// Readout for one exact target. A sample that omitted the metric keeps its own timestamp and
    /// says so; no earlier measured value is substituted. A known no-sample gap carries no value.
    /// `occurrence` selects among samples stored at the same time; a pointer target uses 0.
    static func inspectionReadout(kind: String, target: ChartInspectionTarget,
                                  window: ArraySlice<TelemetryPoint>, occurrence: Int = 0,
                                  value: (TelemetryPoint) -> Double?) -> ChartInspectionReadout? {
        switch target {
        case .none:
            return nil
        case .gap(let start, let end):
            return ChartInspectionReadout(time: nil, ordinal: nil, count: window.count,
                                          content: .gap(start: start, end: end))
        case .beyondSamples(let edge, let after):
            return ChartInspectionReadout(time: nil, ordinal: nil, count: window.count,
                                          content: .noNearbySample(edge: edge, after: after))
        case .sample(let time):
            guard let index = ChartInspection.sampleIndex(in: window, at: time, occurrence: occurrence) else { return nil }
            let point = window[index]
            let content: ChartInspectionReadout.Content = value(point).map { .measured($0) }
                ?? .notReported(field: ChartInspection.fieldName(kind))
            let second = ChartInspection.sameSecond(of: index, in: window)
            return ChartInspectionReadout(time: time, ordinal: index - window.startIndex + 1,
                                          count: window.count, content: content,
                                          sameSecondPosition: second.position, sameSecondCount: second.count)
        }
    }
    static func inspectionMarker(target: ChartInspectionTarget, window: ArraySlice<TelemetryPoint>, occurrence: Int = 0,
                                 value: (TelemetryPoint) -> Double?) -> ChartInspectionMarker? {
        guard case .sample(let time) = target,
              let index = ChartInspection.sampleIndex(in: window, at: time, occurrence: occurrence) else { return nil }
        return ChartInspectionMarker(time: time, value: value(window[index]))
    }
    /// The no-sample interval to shade: a recording gap between its two real samples, or the
    /// open stretch before the oldest / after the newest sample. A sample target shades nothing.
    static func inspectionSpan(target: ChartInspectionTarget) -> ChartInspectionSpan? {
        switch target {
        case .gap(let start, let end): return ChartInspectionSpan(start: start, end: end)
        case .beyondSamples(let edge, let after): return after ? ChartInspectionSpan(start: edge, end: nil) : ChartInspectionSpan(start: nil, end: edge)
        case .sample, .none: return nil
        }
    }
    var activeInspection: ChartInspectionSelection? {
        Self.activeSelection(inspection, kind: kind, window: selectedWindow.points)
    }
    var isInspecting: Bool { activeInspection != nil }
    var inspectionReadout: ChartInspectionReadout? {
        guard let activeInspection else { return nil }
        return Self.inspectionReadout(kind: kind, target: .sample(time: activeInspection.time),
                                      window: selectedWindow.points, occurrence: activeInspection.occurrence, value: value)
    }
    var inspectionMarker: ChartInspectionMarker? {
        guard let activeInspection else { return nil }
        return Self.inspectionMarker(target: .sample(time: activeInspection.time),
                                     window: selectedWindow.points, occurrence: activeInspection.occurrence, value: value)
    }
    func beginInspection() {
        let window = selectedWindow.points
        guard !window.isEmpty else { return }
        inspection = ChartInspection.selection(at: window.endIndex - 1, in: window, metric: kind)
        pointerTarget = nil
    }
    func endInspection() {
        inspection = nil
        pointerTarget = nil
    }
    func stepInspection(_ direction: Int) {
        _ = handleInspectionKey(direction < 0 ? .previous : .next)
    }
    /// Applies a key to this chart's selection. Returns whether the key was consumed.
    func handleInspectionKey(_ key: ChartInspectionKey) -> Bool {
        let result = ChartInspection.handle(key, selection: inspection, metric: kind, window: selectedWindow.points)
        if result.selection != inspection { inspection = result.selection }
        if result.handled { pointerTarget = nil }
        return result.handled
    }
    /// The one battery-only estimate shown under the power graph. It uses the same snapshot and
    /// end time as the card, so a current rate cannot be paired with a stale percentage. The
    /// shared readout decides whether that sample is fresh or retained; no second timeout is
    /// applied here.
    var runtimeEstimate: BatteryRuntimeEstimate {
        history.runtimeEstimate(snapshot: model.battery, averagingMinutes: model.state.preferences.remainingAverageMinutes, now: endTime)
    }
    /// Freshness-aware presentation of the same estimate. A current value from a retained sample
    /// is labelled last known with its accepted sample time; an average is labelled historical.
    var runtimeEstimateReadout: BatteryRuntimeEstimateReadout {
        BatteryRuntimeEstimateReadout(estimate: runtimeEstimate, status: model.readoutStatus(now: endTime),
                                      lastSuccessfulAt: model.readout.lastSuccessfulAt, lastAttemptAt: model.readout.lastAttemptAt,
                                      attemptFailed: model.readoutAttemptFailed)
    }
    var runtimeEstimateText: String { runtimeEstimateReadout.text }
    /// The OS's own directional estimate, presented through the shared readout at the same clock
    /// as the chart. It is not the battery-only estimate above and never falls back to it.
    var systemTimeEstimateText: String { model.systemTimeEstimateReadout(now: endTime).text }
    /// A raw interval this many times the writer's slowest cadence is a recording gap. Three
    /// missed one-minute samples tolerate timer jitter and a single late refresh while still
    /// catching a short sleep or a stopped sampler. Chart downsampling happens later, so its
    /// wider sampled intervals must never be mistaken for gaps.
    static let samplingGapInterval: TimeInterval = TelemetryHistory.storedSampleSpacing * 3
    /// Absolute history indices whose raw predecessor is more than `samplingGapInterval` earlier.
    /// Computed on the unthinned window so smooth history stays smooth after the stride.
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
    /// Points in the visible window, thinned to the chart budget so each chart stays cheap to lay out.
    var points: [TelemetryPoint] { points(in: selectedWindow) }
    func points(in selected: TelemetryGraphWindow) -> [TelemetryPoint] {
        let window = selected.points
        let gapStarts = selected.gapStarts
        let breaks = Self.breaksOnMissing(kind)
        guard window.count > Self.chartPointBudget else {
            guard Self.breaksAtRecordingGaps(kind), !gapStarts.isEmpty else { return Array(window) }
            var flagged = Array(window)
            for index in gapStarts { flagged[index - window.startIndex].breakBefore = true }
            return flagged
        }
        let stride = (window.count + Self.chartPointBudget - 1) / Self.chartPointBudget
        // Anchor samples to absolute indices so that one point leaving the window does not shift
        // every sampled point (which would force a full chart re-layout).
        let first = (window.startIndex + stride - 1) / stride * stride
        guard breaks else {
            guard !gapStarts.isEmpty else {
                var sampled = Swift.stride(from: first, to: window.endIndex, by: stride).map { window[$0] }
                if let last = window.last, sampled.last?.time != last.time { sampled.append(last) }
                return sampled
            }
            return Self.strideWithGaps(window: window, first: first, stride: stride, gapStarts: gapStarts)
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
        for index in Swift.stride(from: first, to: window.endIndex, by: stride) { want(index - window.startIndex) }
        if window.last != nil { want(window.count - 1) }
        // Thinning can otherwise skip the partial sample that separates two measured segments,
        // drawing a line across a real gap. Keep one absent sample per contiguous gap; absence
        // itself plots nothing, it only splits the line.
        var inGap = false
        var latestMeasured = -1
        for offset in 0..<window.count {
            if value(window[window.startIndex + offset]) == nil {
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
            return Self.boundedBreakPoints(window: window, value: value, gapOffsets: gapOffsets)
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
        let base = window.startIndex
        var wanted = [Bool](repeating: false, count: window.count)
        var wantedCount = 0
        func want(_ offset: Int) { if offset >= 0, offset < wanted.count, !wanted[offset] { wanted[offset] = true; wantedCount += 1 } }
        for index in Swift.stride(from: first, to: window.endIndex, by: stride) { want(index - base) }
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
    func value(_ p: TelemetryPoint) -> Double? { switch kind { case "levelGraph": return p.percent; case "temperatureGraph": return p.temperature.map { model.state.preferences.temperatureFahrenheit ? $0 * 1.8 + 32 : $0 }; case "healthGraph": return p.health; case "cyclesGraph": return p.cycles.map(Double.init); default: return p.consumptionWatts } }
    /// Health and cycles are only known when the snapshot reported the field. Other metrics keep
    /// their existing single-series behavior.
    /// Each graph keeps its metric's colour on every surface.
    static func hue(_ kind: String) -> Color {
        switch kind {
        case "levelGraph": return Hue.charge
        case "temperatureGraph": return Hue.heat
        case "healthGraph": return Hue.health
        case "cyclesGraph": return Hue.cycles
        default: return Hue.power
        }
    }
    static func breaksOnMissing(_ kind: String) -> Bool { kind == "healthGraph" || kind == "cyclesGraph" }
    /// Charts whose line stops at a recording gap (no samples at all) instead of drawing a
    /// straight line through readings that were never taken. Level always has a value, so it
    /// splits only at recording gaps; Health and Cycles also split where a value is missing.
    static func breaksAtRecordingGaps(_ kind: String) -> Bool { breaksOnMissing(kind) || kind == "levelGraph" }
    /// Split health/cycle history at absence so the chart shows a real gap. No point is invented
    /// for the missing sample and no line is drawn across it; measured points on either side stay.
    static func plotSegments(kind: String, points: [TelemetryPoint], value: (TelemetryPoint) -> Double?) -> [[ChartSample]] {
        guard breaksOnMissing(kind) else {
            guard breaksAtRecordingGaps(kind) else {
                let samples = points.compactMap { point in value(point).map { ChartSample(time: point.time, value: $0) } }
                return samples.isEmpty ? [] : [samples]
            }
            var segments: [[ChartSample]] = []
            var current: [ChartSample] = []
            for point in points {
                if point.breakBefore, !current.isEmpty { segments.append(current); current = [] }
                if let value = value(point) { current.append(ChartSample(time: point.time, value: value)) }
            }
            if !current.isEmpty { segments.append(current) }
            return segments
        }
        var segments: [[ChartSample]] = []
        var current: [ChartSample] = []
        for point in points {
            // A recording gap is carried as a flag on the first real sample after it, so the
            // previous line ends at the last real sample before the unknown interval.
            if point.breakBefore, !current.isEmpty {
                segments.append(current); current = []
            }
            if let value = value(point) {
                current.append(ChartSample(time: point.time, value: value))
            } else if !current.isEmpty {
                segments.append(current); current = []
            }
        }
        if !current.isEmpty { segments.append(current) }
        return segments
    }
    /// One quiet line explaining why a Health/Cycles chart is not continuous, derived from the
    /// raw selected window before thinning. It counts two independent causes: a recording gap
    /// between raw samples (no samples at all) and a contiguous stretch of snapshots that did
    /// not report the field. A real zero is measured, so it never counts as a stretch. Counts
    /// are aggregated and the note is nil when there is no break, no measured value, or the
    /// metric does not opt into absence handling; the headline keeps the only no-data wording.
    static func chartNote(kind: String, window: TelemetryGraphWindow, value: (TelemetryPoint) -> Double?) -> TelemetryChartNote? {
        guard breaksAtRecordingGaps(kind), !window.points.isEmpty else { return nil }
        let raw = window.points
        var measuredCount = 0
        var missingRuns = 0
        var inMissingRun = false
        for point in raw {
            if value(point) == nil {
                if !inMissingRun { missingRuns += 1 }
                inMissingRun = true
            } else {
                measuredCount += 1
                inMissingRun = false
            }
        }
        // A window with no measured value is the existing "No measured … in this window"
        // state, not a broken line; a full window with no gap needs no note either.
        guard measuredCount > 0 else { return nil }
        let gaps = window.gapStarts.count
        guard gaps > 0 || missingRuns > 0 else { return nil }
        let field = kind == "healthGraph" ? "Health" : kind == "cyclesGraph" ? "Cycles" : "Level"
        var visible: [String] = []
        if gaps > 0 { visible.append("\(gaps) \(gaps == 1 ? "gap" : "gaps") with no recorded samples") }
        if missingRuns > 0 { visible.append("\(missingRuns) \(missingRuns == 1 ? "stretch" : "stretches") where snapshots didn't report \(field)") }
        return TelemetryChartNote(
            text: "Chart gaps: " + visible.joined(separator: "; ") + ".",
            accessibilityText: "The chart has " + visible.joined(separator: " and ") + ".")
    }
    var chartNote: TelemetryChartNote? { Self.chartNote(kind: kind, window: selectedWindow, value: value) }
    var headline: TelemetryGraphHeadline { Self.headlineState(kind: kind, points: points, value: value) }
    /// The latest measured value in the visible points. Other metrics keep the existing behavior:
    /// only the latest point counts. Health and cycles fall back to the latest earlier measured
    /// point in the same window and mark it last known; nothing outside the window is used.
    static func headlineState(kind: String, points: [TelemetryPoint], value: (TelemetryPoint) -> Double?) -> TelemetryGraphHeadline {
        if let last = points.last, let latest = value(last) { return TelemetryGraphHeadline(value: latest, measuredAt: last.time, lastKnown: false) }
        guard breaksOnMissing(kind), let measured = points.last(where: { value($0) != nil }), let measuredValue = value(measured) else { return .noMeasurement }
        return TelemetryGraphHeadline(value: measuredValue, measuredAt: measured.time, lastKnown: true)
    }
    func valueText(_ value: Double) -> String {
        String(format: kind == "temperatureGraph" || kind == "powerGraph" ? "%.1f " : "%.0f ", value) + unit
    }
    func headlineValueText(_ headline: TelemetryGraphHeadline) -> String? {
        headline.value.map(valueText)
    }
    /// Inspection copy. A measured sample shows its value; a sample that omitted the metric names
    /// the field instead of borrowing an earlier value; a gap never shows a value at all.
    func inspectionValueText(_ readout: ChartInspectionReadout) -> String {
        switch readout.content {
        case .measured(let value): return valueText(value)
        case .notReported(let field): return "Did not report \(field)"
        case .gap: return "No sample recorded"
        case .noNearbySample: return "No nearby sample"
        }
    }
    func inspectionDetailText(_ readout: ChartInspectionReadout) -> String {
        switch readout.content {
        case .measured, .notReported:
            guard let time = readout.time else { return "" }
            let position = readout.ordinal.map { "sample \($0) of \(readout.count)" } ?? "raw sample"
            return inspectionStamp(time) + " · " + position + sameSecondSuffix(readout)
        case .gap(let start, let end):
            return inspectionStamp(start) + " – " + inspectionStamp(end) + " · no recorded samples"
        case .noNearbySample(let edge, let after):
            return (after ? "No samples after " : "No samples before ") + inspectionStamp(edge)
        }
    }
    /// Names this sample's place when the displayed second holds more than one sample.
    func sameSecondSuffix(_ readout: ChartInspectionReadout) -> String {
        readout.sameSecondCount > 1 ? " · \(readout.sameSecondPosition) of \(readout.sameSecondCount) in this second" : ""
    }
    func inspectionAccessibilityText(_ readout: ChartInspectionReadout) -> String {
        switch readout.content {
        case .measured(let value):
            return "Sample at " + inspectionAccessibilityStamp(readout.time) + " measured " + valueText(value) + "."
        case .notReported(let field):
            return "Sample at " + inspectionAccessibilityStamp(readout.time) + " did not report " + field + "."
        case .gap(let start, let end):
            return "No sample between " + inspectionAccessibilityStamp(start) + " and " + inspectionAccessibilityStamp(end) + "."
        case .noNearbySample(let edge, let after):
            return "No nearby sample. " + (after ? "No samples after " : "No samples before ") + inspectionAccessibilityStamp(edge) + "."
        }
    }
    /// The bar's state glyph mirrors the chart mark, so a real zero never looks like no reading.
    static func inspectionBarState(_ readout: ChartInspectionReadout) -> ChartInspectionBar.State {
        switch readout.content {
        case .measured: return .measured
        case .notReported: return .notReported
        case .gap, .noNearbySample: return .noSample
        }
    }
    /// Same-day samples keep the existing time-only convention; a sample from another day adds
    /// its date so an exact timestamp is never ambiguous across a 24-hour window.
    func inspectionStamp(_ time: Date) -> String {
        time.formatted(date: Calendar.current.isDate(time, inSameDayAs: endTime) ? .omitted : .abbreviated, time: .standard)
    }
    func inspectionAccessibilityStamp(_ time: Date?) -> String {
        guard let time else { return "an unknown time" }
        return time.formatted(date: .abbreviated, time: .standard)
    }
    func headlineDetailText(_ headline: TelemetryGraphHeadline) -> String? {
        guard headline.lastKnown, let measuredAt = headline.measuredAt else { return nil }
        return "Last known: " + measuredAt.formatted(date: .omitted, time: .standard)
    }
    func headlineEmptyText(_ headline: TelemetryGraphHeadline) -> String? {
        guard Self.breaksOnMissing(kind), headline.value == nil else { return nil }
        return kind == "healthGraph" ? "No measured health in this window" : "No measured cycles in this window"
    }
    var unit: String { kind == "temperatureGraph" ? (model.state.preferences.temperatureFahrenheit ? "°F" : "°C") : kind == "powerGraph" ? "W" : kind == "cyclesGraph" ? "Cycles" : "%" }
    /// Cache key for one chart's derived series: history identity and mutation revision, the
    /// selected domain and the metric. The revision changes on every array rewrite, including
    /// compaction and same-shape restoration, so stale presentation can never be served.
    struct DerivedKey: Hashable {
        let historyID: ObjectIdentifier
        let revision: Int
        let kind: String
        let lower: TimeInterval
        let upper: TimeInterval
    }
    struct DerivedSeries {
        let window: TelemetryGraphWindow
        let points: [TelemetryPoint]
        let note: TelemetryChartNote?
    }
    /// Bounded memo of derived window/sample/note triples. Without it every republish re-scans
    /// and re-samples the whole raw window once for the chart and once for the note; a cache hit
    /// costs one dictionary lookup. Capped at 16 entries (five chart kinds times a few windows).
    static let derivedLock = NSLock()
    static var derivedCache: [DerivedKey: DerivedSeries] = [:]
    static var derivedOrder: [DerivedKey] = []
    static func cachedDerived(key: DerivedKey, compute: () -> DerivedSeries) -> DerivedSeries {
        derivedLock.lock()
        defer { derivedLock.unlock() }
        if let hit = derivedCache[key] { return hit }
        let value = compute()
        derivedCache[key] = value
        derivedOrder.append(key)
        if derivedOrder.count > 16 {
            let drop = derivedOrder.removeFirst()
            derivedCache.removeValue(forKey: drop)
        }
        return value
    }
    /// Test hook: checks clear the cache explicitly when they need a completely empty memo.
    static func clearDerivedCache() {
        derivedLock.lock()
        derivedCache = [:]; derivedOrder = []
        derivedLock.unlock()
    }
    /// Empty means the window contains no telemetry at all; unavailable means samples exist but
    /// this metric was never reported in them. The distinction keeps missing health/cycle fields
    /// honest instead of looking like a gap in recording.
    static func contentState(windowCount: Int, segmentCount: Int, field: String) -> (message: String, hint: String)? {
        if windowCount == 0 { return ("No readings in this time range", "Telemetry appears after ChargeGarden records samples.") }
        if segmentCount == 0 { return ("No \(field) measurements in this time range", "The recorded samples did not report this field; missing values are never charted as zero.") }
        return nil
    }
    var body: some View {
        let domain = selectedDomain
        let key = DerivedKey(historyID: ObjectIdentifier(history), revision: history.contentRevision,
                             kind: kind, lower: domain.lowerBound.timeIntervalSinceReferenceDate,
                             upper: domain.upperBound.timeIntervalSinceReferenceDate)
        let derived = Self.cachedDerived(key: key) {
            let rawWindow = self.selectedWindow
            return DerivedSeries(window: rawWindow, points: self.points(in: rawWindow), note: Self.chartNote(kind: self.kind, window: rawWindow, value: self.value))
        }
        let window = derived.window
        let points = derived.points
        let headline = Self.headlineState(kind: kind, points: points, value: value)
        let note = derived.note
        let selection = Self.activeSelection(inspection, kind: kind, window: window.points)
        let target: ChartInspectionTarget
        // A pointer target names the first sample at a time; the committed selection keeps its
        // own occurrence so a duplicate-timestamp sample stays the one the user stepped to.
        var occurrence = 0
        if let selection {
            if let pointerTarget, pointerTarget != .none { target = pointerTarget } else { target = .sample(time: selection.time); occurrence = selection.occurrence }
        } else { target = .none }
        let readout = Self.inspectionReadout(kind: kind, target: target, window: window.points, occurrence: occurrence, value: value)
        let marker = Self.inspectionMarker(target: target, window: window.points, occurrence: occurrence, value: value)
        let span = selection == nil ? nil : Self.inspectionSpan(target: target)
        let inspectedIndex = selection.flatMap { ChartInspection.sampleIndex(in: window.points, at: $0.time, occurrence: $0.occurrence) }
        let canPrevious = inspectedIndex.map { $0 > window.points.startIndex } ?? false
        let canNext = inspectedIndex.map { $0 + 1 < window.points.endIndex } ?? false
        return CareCard(title: definition.title, symbol: definition.symbol, hue: Self.hue(kind)) {
            if let value = headline.value {
                HStack(alignment: .firstTextBaseline, spacing: 4) {
                    Text(String(format: kind == "temperatureGraph" || kind == "powerGraph" ? "%.1f" : "%.0f", value))
                        .font(DS.Font.chartHeadline)
                        .foregroundStyle(LinearGradient(colors: [Self.hue(kind), Hue.deep(Self.hue(kind))], startPoint: .top, endPoint: .bottom))
                        .monospacedDigit()
                        .contentTransition(.numericText())
                    Text(unit)
                        .font(DS.Font.chartCaption)
                        .foregroundStyle(.secondary)
                }
                .accessibilityElement(children: .combine)
            }
            if let detail = headlineDetailText(headline) { Text(detail).font(.caption).foregroundStyle(.secondary) }
            if let empty = headlineEmptyText(headline) { Text(empty).font(.caption).foregroundStyle(.secondary) }
            let segments = Self.plotSegments(kind: kind, points: points, value: value)
            // The chart and its inspection row are one focus target. It stays in the hierarchy
            // whether or not inspection is active, so Escape or Done leaves focus on this chart
            // instead of dropping it when the bar is replaced by the Inspect button.
            // Same 13 pt spacing as CareCard's own stack, so the card's layout is unchanged.
            VStack(alignment: .leading, spacing: 13) {
                if let emptyState = Self.contentState(windowCount: window.points.count, segmentCount: segments.count, field: definition.title) {
                    EmptyState(symbol: definition.symbol, message: emptyState.message, hint: emptyState.hint)
                        .frame(maxWidth: .infinity, minHeight: 65)
                } else {
                    let band = kind == "levelGraph" ? model.activeSailingBand : nil
                    TelemetryChart(segments: segments, title: definition.title, color: Self.hue(kind), band: band,
                                   domain: chartDomain, plotsIsolatedPoints: true,
                                   inspected: marker, inspectedSpan: span, interactive: selection != nil,
                                   onPointerTime: { time in
                                       guard selection != nil else { return }
                                       pointerTarget = time.map { ChartInspection.target(in: window.points, at: $0) }
                                   }).equatable()
                }
                if let readout {
                    ChartInspectionBar(valueText: inspectionValueText(readout), detailText: inspectionDetailText(readout),
                                       accessibilityText: inspectionAccessibilityText(readout),
                                       canPrevious: canPrevious, canNext: canNext,
                                       onPrevious: { stepInspection(-1) }, onNext: { stepInspection(1) },
                                       onEnd: { endInspection(); chartFocused = true },
                                       state: Self.inspectionBarState(readout), accent: Self.hue(kind))
                } else {
                    inspectionAffordance(empty: window.points.isEmpty)
                }
            }
            .focusable(!window.points.isEmpty)
            .focused($chartFocused)
            .onKeyPress(keys: [.leftArrow, .rightArrow, .escape]) { press in
                let key: ChartInspectionKey = press.key == .escape ? .escape : press.key == .leftArrow ? .previous : .next
                return handleInspectionKey(key) ? .handled : .ignored
            }
            .accessibilityHint(window.points.isEmpty ? "" : "Left and Right Arrow step through recorded samples; Escape stops inspecting.")
            if let note {
                Text(note.text).font(.caption2).foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
                    .accessibilityLabel(note.accessibilityText)
            }
            if kind == "levelGraph" { Text(systemTimeEstimateText).font(.caption).foregroundStyle(.secondary) }
            if kind == "powerGraph" {
                Picker("Estimate", selection: model.preference(\.remainingAverageMinutes)) { Text("Current").tag(0); Text("Average · 15 m").tag(15); Text("Average · 1 h").tag(60) }.pickerStyle(.menu).font(.caption)
                Text(runtimeEstimateText).font(.caption).foregroundStyle(.secondary)
            }
        }
        // A range change is a new window: the old anchor is dropped rather than revalidated into
        // a different sample. Sliding/pruning windows are revalidated on every render instead.
        .onChange(of: model.state.preferences.graphMinutes) { _, _ in endInspection() }
    }
    /// The opt-in affordance. It adds no marker or readout to the chart until the user asks.
    private func inspectionAffordance(empty: Bool) -> some View {
        Button { beginInspection(); chartFocused = true } label: {
            Label("Inspect samples", systemImage: "magnifyingglass").font(.caption)
        }
        .buttonStyle(.borderless)
        .disabled(empty)
        .help(empty ? "No samples in this window" : "Shows the exact recorded sample and its timestamp.")
        .accessibilityHint("Shows the exact recorded sample. Use Previous sample and Next sample to step through history.")
    }
}
/// The opt-in inspection row under a chart: previous/next raw samples, the exact timestamp and
/// value, and a way back to the clean chart. It exists only while inspection is active, so the
/// default card keeps its previous layout and the chart keeps its previous Equatable inputs.

struct ChartInspectionBar: View {
    /// What the bar describes. Each state has its own glyph and weight, matching the chart mark:
    /// a filled point for a measured value (including a real zero), a dashed circle for a sample
    /// that did not report the metric, and a slashed circle where no sample was recorded.
    enum State: Equatable { case measured, notReported, noSample }
    var valueText: String
    var detailText: String
    var accessibilityText: String
    var canPrevious: Bool
    var canNext: Bool
    var onPrevious: () -> Void
    var onNext: () -> Void
    var onEnd: () -> Void
    var state: State = .measured
    var accent: Color = .accentColor
    var glyph: String {
        switch state {
        case .measured: return "circle.fill"
        case .notReported: return "circle.dashed"
        case .noSample: return "circle.slash"
        }
    }
    var body: some View {
        // Arrow keys and Escape are handled by the focused chart (TelemetryGraph), not by
        // window-wide shortcuts here, so they only ever act on the chart the user is focused on.
        HStack(spacing: 6) {
            Button(action: onPrevious) { Image(systemName: "chevron.left").frame(width: 14, height: 14) }
                .buttonStyle(.borderless)
                .disabled(!canPrevious)
                .help("Previous sample (Left Arrow while the chart is focused)")
                .accessibilityLabel("Previous sample")
            Button(action: onNext) { Image(systemName: "chevron.right").frame(width: 14, height: 14) }
                .buttonStyle(.borderless)
                .disabled(!canNext)
                .help("Next sample (Right Arrow while the chart is focused)")
                .accessibilityLabel("Next sample")
            Image(systemName: glyph)
                .font(.caption)
                .foregroundStyle(state == .measured ? AnyShapeStyle(accent) : AnyShapeStyle(.secondary))
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 2) {
                Text(valueText).font(state == .measured ? .caption.weight(.semibold) : .caption.italic())
                    .foregroundStyle(state == .measured ? AnyShapeStyle(.primary) : AnyShapeStyle(.secondary))
                    .lineLimit(2)
                Text(detailText).font(.caption2.monospacedDigit()).foregroundStyle(.secondary)
                    .lineLimit(2).fixedSize(horizontal: false, vertical: true)
            }
            .accessibilityElement(children: .ignore)
            .accessibilityLabel("Sample inspection")
            .accessibilityValue(accessibilityText)
            .accessibilityAdjustableAction { direction in
                switch direction {
                case .increment: onNext()
                case .decrement: onPrevious()
                @unknown default: break
                }
            }
            Spacer(minLength: 4)
            Button(action: onEnd) { Image(systemName: "xmark.circle.fill").frame(width: 14, height: 14) }
                .buttonStyle(.borderless)
                .help("Stop inspecting (Escape while the chart is focused)")
                .accessibilityLabel("Stop inspecting samples")
        }
    }
}
/// Exact wording for the power graph's battery-only estimate. An unavailable result names the
/// missing input instead of presenting a blank or a guessed rate. Averaging is labelled as a
/// historical average, and a retained current value carries its exact accepted sample time, so
/// neither can be read as fresh telemetry. Every result keeps the battery-only label.

enum BatteryRuntimeEstimateCopy {
    static let prefix = "Battery-only estimate: "
    static func averagePrefix(minutes: Int) -> String {
        "Battery-only average (" + (minutes == 60 ? "1 h" : "\(minutes) m") + "): "
    }
    static func duration(_ hours: Double) -> String {
        // A corrupt battery reading can produce a finite but enormous estimate; converting it
        // to Int would trap. Such a value is not a usable duration, so show the honest dash.
        guard hours.isFinite, hours >= 0, hours * 60 < Double(Int.max) else { return "—" }
        let totalMinutes = Int((hours * 60).rounded())
        return String(format: "%dh %02dm", totalMinutes / 60, totalMinutes % 60)
    }
    static func lead(_ freshness: BatteryRuntimeEstimateReadout.Freshness) -> String {
        switch freshness {
        case .fresh, .lastKnown: return prefix
        case .historicalAverage(let minutes): return averagePrefix(minutes: minutes)
        }
    }
    static func text(_ estimate: BatteryRuntimeEstimate, freshness: BatteryRuntimeEstimateReadout.Freshness) -> String {
        switch estimate {
        case .hours(let hours, _):
            let value = duration(hours)
            if case .lastKnown(let sampledAt) = freshness {
                return lead(freshness) + value + " · Last known: " + sampledAt.formatted(date: .omitted, time: .standard)
            }
            return lead(freshness) + value
        case .unavailable(let reason, _):
            return lead(freshness) + "— (" + reason.rawValue + ")"
        }
    }
}


struct ChartSample: Identifiable, Equatable {
    let time: Date
    let value: Double
    var id: Date { time }
}
/// How a contiguous run is drawn: a single sample has no line, so it is a point.

enum ChartMarkStyle: Equatable { case point, line }
/// Equatable so SwiftUI skips the (expensive) Charts layout unless the plotted samples change,
/// rather than on every live battery reading that re-renders the surrounding card.

struct TelemetryChart: View, Equatable {
    /// Contiguous measured runs. More than one run means the chart must leave a visible gap
    /// instead of connecting across absent samples.
    let segments: [[ChartSample]]
    let title: String
    let color: Color
    /// AlDente shades the sailing band on the level graph; one rectangle covers the whole window.
    var band: ClosedRange<Double>? = nil
    /// Optional fixed x interval. Health/Cycles pass the selected window so a long trailing
    /// unknown interval still occupies the axis; nil keeps the existing auto-scaling.
    var domain: ClosedRange<Date>? = nil
    /// Health/Cycles opt in so a run holding one measured sample is still visible even when it
    /// is the chart's only run. Other charts keep their previous mark behavior.
    var plotsIsolatedPoints = false
    /// The exact sample under inspection, or nil. nil is the default, so an uninspected chart has
    /// exactly its previous inputs and live readings still skip the Charts layout.
    var inspected: ChartInspectionMarker? = nil
    /// The inspected interval with no recorded sample (a gap, or beyond the oldest/newest
    /// sample), shaded so it reads as missing data rather than as a low or zero value.
    var inspectedSpan: ChartInspectionSpan? = nil
    /// Pointer inspection is attached only while the user has inspection active.
    var interactive = false
    /// Pointer-to-date mapping. It is deliberately excluded from equality: a new closure for the
    /// same visible chart must not force a Charts re-layout on every parent render.
    var onPointerTime: ((Date?) -> Void)? = nil
    init(samples: [ChartSample], title: String, color: Color, band: ClosedRange<Double>? = nil,
         domain: ClosedRange<Date>? = nil, plotsIsolatedPoints: Bool = false,
         inspected: ChartInspectionMarker? = nil, inspectedSpan: ChartInspectionSpan? = nil,
         interactive: Bool = false, onPointerTime: ((Date?) -> Void)? = nil) {
        self.init(segments: [samples], title: title, color: color, band: band, domain: domain,
                  plotsIsolatedPoints: plotsIsolatedPoints, inspected: inspected, inspectedSpan: inspectedSpan,
                  interactive: interactive, onPointerTime: onPointerTime)
    }
    init(segments: [[ChartSample]], title: String, color: Color, band: ClosedRange<Double>? = nil,
         domain: ClosedRange<Date>? = nil, plotsIsolatedPoints: Bool = false,
         inspected: ChartInspectionMarker? = nil, inspectedSpan: ChartInspectionSpan? = nil,
         interactive: Bool = false, onPointerTime: ((Date?) -> Void)? = nil) {
        self.segments = segments; self.title = title; self.color = color; self.band = band
        self.domain = domain; self.plotsIsolatedPoints = plotsIsolatedPoints
        self.inspected = inspected; self.inspectedSpan = inspectedSpan
        self.interactive = interactive; self.onPointerTime = onPointerTime
    }
    static func == (lhs: Self, rhs: Self) -> Bool {
        lhs.segments == rhs.segments && lhs.title == rhs.title && lhs.color == rhs.color &&
        lhs.band == rhs.band && lhs.domain == rhs.domain &&
        lhs.plotsIsolatedPoints == rhs.plotsIsolatedPoints &&
        lhs.inspected == rhs.inspected && lhs.inspectedSpan == rhs.inspectedSpan &&
        lhs.interactive == rhs.interactive
    }
    /// Bounds of a shaded span. An open side reaches the fixed domain edge when there is one,
    /// otherwise the outermost plotted sample; with neither, only the known bound is drawn.
    static func spanBounds(_ span: ChartInspectionSpan, domain: ClosedRange<Date>?, samples: [ChartSample]) -> (start: Date?, end: Date?) {
        (span.start ?? domain?.lowerBound ?? samples.first.map { min($0.time, span.end ?? $0.time) },
         span.end ?? domain?.upperBound ?? samples.last.map { max($0.time, span.start ?? $0.time) })
    }
    /// A one-sample run has no line to draw. Existing charts only plot it when another run
    /// proves the gap is real; Health/Cycles also plot it as their only run.
    static func markStyle(segmentCount: Int, totalSegments: Int, plotsIsolatedPoints: Bool) -> ChartMarkStyle {
        segmentCount == 1 && (totalSegments > 1 || plotsIsolatedPoints) ? .point : .line
    }
    func markStyle(for segment: [ChartSample]) -> ChartMarkStyle {
        Self.markStyle(segmentCount: segment.count, totalSegments: segments.count, plotsIsolatedPoints: plotsIsolatedPoints)
    }
    private var chart: some View {
        let samples = segments.flatMap { $0 }
        return Chart {
            if let band, let first = samples.first, let last = samples.last {
                RectangleMark(xStart: .value("From", first.time), xEnd: .value("To", last.time),
                              yStart: .value("Lower", band.lowerBound), yEnd: .value("Upper", band.upperBound))
                    .foregroundStyle(color.opacity(0.10))
            }
            ForEach(Array(segments.enumerated()), id: \.offset) { index, segment in
                if segment.count == 1, let sample = segment.first, markStyle(for: segment) == .point {
                    // A one-sample run has no line to draw; keep the real point.
                    PointMark(x: .value("Time", sample.time), y: .value(title, sample.value)).foregroundStyle(color)
                } else {
                    // Indexed identity: two samples can share a timestamp, and Charts' ForEach must
                    // not collapse them by a duplicate id.
                    ForEach(Array(segment.enumerated()), id: \.offset) { _, sample in
                        // Unstacked: Charts stacks area marks that share an x value, so two
                        // samples stored at one timestamp (8% and 9%) drew a 17% spike that was
                        // never measured. Each sample's area must reach only its own value.
                        // Split at a gap, each segment is its own area series, so the fill
                        // stops where the line stops.
                        AreaMark(x: .value("Time", sample.time), y: .value(title, sample.value), series: .value("Segment", index), stacking: .unstacked)
                            .foregroundStyle(LinearGradient(colors: [color.opacity(0.22), color.opacity(0.01)], startPoint: .top, endPoint: .bottom))
                            .interpolationMethod(.linear)
                        LineMark(x: .value("Time", sample.time), y: .value(title, sample.value), series: .value("Segment", index))
                            .foregroundStyle(color)
                            .lineStyle(StrokeStyle(lineWidth: 2, lineCap: .round, lineJoin: .round))
                            .interpolationMethod(.linear)
                    }
                }
            }
            // A no-sample interval is shaded and labelled, never drawn as a value: it must not be
            // mistaken for a low or zero reading.
            if let inspectedSpan {
                let bounds = Self.spanBounds(inspectedSpan, domain: domain, samples: samples)
                if let start = bounds.start, let end = bounds.end, start < end {
                    RectangleMark(xStart: .value("No samples from", start), xEnd: .value("No samples to", end))
                        .foregroundStyle(Color.primary.opacity(0.08))
                        .annotation(position: .overlay, alignment: .top, spacing: 2) {
                            Text("No samples").font(.caption2).foregroundStyle(.secondary)
                        }
                }
                ForEach([inspectedSpan.start, inspectedSpan.end].compactMap { $0 }, id: \.self) { edge in
                    RuleMark(x: .value("Last sample before no-sample interval", edge))
                        .foregroundStyle(Color.primary.opacity(0.35))
                        .lineStyle(StrokeStyle(lineWidth: 1, dash: [3, 3]))
                }
            }
            // The inspected sample is drawn last so it stays visible over the line. A measured
            // value, including a real zero, is a solid rule and a haloed point. A sample that did
            // not report the metric keeps a dashed rule at its real time, labelled, with no point.
            if let inspected {
                if let value = inspected.value {
                    RuleMark(x: .value("Inspected sample", inspected.time))
                        .foregroundStyle(color.opacity(0.45))
                        .lineStyle(StrokeStyle(lineWidth: 1))
                    PointMark(x: .value("Time", inspected.time), y: .value(title, value))
                        .foregroundStyle(Color(nsColor: .controlBackgroundColor)).symbolSize(110)
                    PointMark(x: .value("Time", inspected.time), y: .value(title, value))
                        .foregroundStyle(color).symbolSize(45)
                } else {
                    RuleMark(x: .value("Inspected sample", inspected.time))
                        .foregroundStyle(Color.primary.opacity(0.4))
                        .lineStyle(StrokeStyle(lineWidth: 1, dash: [3, 3]))
                        .annotation(position: .overlay, alignment: .top, spacing: 2) {
                            Text("No reading").font(.caption2).foregroundStyle(.secondary)
                        }
                }
            }
        }
    }
    /// Attaches pointer inspection only while active. The overlay reports the date under the
    /// pointer; the caller decides which exact raw sample (or gap) that date resolves to.
    @ViewBuilder private func pointerOverlay<Content: View>(_ content: Content) -> some View {
        if interactive, let onPointerTime {
            content.chartOverlay { proxy in
                GeometryReader { _ in
                    Rectangle().fill(Color.clear).contentShape(Rectangle())
                        .accessibilityHidden(true)
                        .onContinuousHover { phase in
                            switch phase {
                            case .active(let location):
                                onPointerTime(proxy.value(atX: location.x, as: Date.self))
                            case .ended:
                                onPointerTime(nil)
                            }
                        }
                }
            }
        } else {
            content
        }
    }
    /// A compact spoken summary of the plotted data. It reports measured ranges and gaps without
    /// inventing values for missing samples; exact values remain available through sample inspection.
    static func accessibilitySummary(segments: [[ChartSample]], title: String) -> String {
        let samples = segments.flatMap { $0 }
        guard !samples.isEmpty else { return title + ": no measured samples." }
        let values = samples.map(\.value)
        let first = samples.map(\.time).min()!, last = samples.map(\.time).max()!
        let range = first.formatted(date: .omitted, time: .shortened) + " to " + last.formatted(date: .omitted, time: .shortened)
        let minimum = values.min()!, maximum = values.max()!
        let runs = segments.count == 1 ? "one continuous run" : "\(segments.count) separated runs"
        return title + ": \(samples.count) measured samples from \(range). Values range from \(minimum) to \(maximum), in \(runs)."
    }
    private func styled<Content: View>(_ content: Content) -> some View {
        content.frame(height: 95).chartXAxis { AxisMarks(values: .automatic(desiredCount: 3)) }.chartYAxis { AxisMarks(values: .automatic(desiredCount: 3)) }
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(Self.accessibilitySummary(segments: segments, title: title))
    }
    var body: some View {
        if let domain { styled(pointerOverlay(chart.chartXScale(domain: domain))) } else { styled(pointerOverlay(chart)) }
    }
}
