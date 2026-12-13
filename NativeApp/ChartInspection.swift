import Foundation

/// A user's inspection selection on one telemetry chart. The selection is stored by the exact
/// history timestamp and the metric it was made on, never by a thinned chart point or a plot
/// coordinate. A different metric, or a window that no longer contains that exact sample, makes
/// the selection inactive instead of silently retargeting a nearby point.
struct ChartInspectionSelection: Equatable {
    var metric: String
    var time: Date
    /// Which of several samples stored at exactly `time` is selected (0 = first). Without it two
    /// samples sharing a timestamp resolve to the same one, and stepping Next from the first
    /// would land back on it forever, leaving the second unreachable.
    var occurrence: Int = 0
}

/// Where an inspection request lands inside the raw selected window. A sample case always names
/// a timestamp that exists in history. A gap case names the two real samples on either side of a
/// known no-sample interval, so the readout can say there is no measurement there instead of
/// borrowing one side's value.
enum ChartInspectionTarget: Equatable {
    case sample(time: Date)
    case gap(start: Date, end: Date)
    /// The pointer is before the oldest (`after == false`) or after the newest sample by more
    /// than half the gap threshold: no reading is near enough to show, so none is borrowed.
    case beyondSamples(edge: Date, after: Bool)
    case none
}

/// What the inspection bar presents. `time` is the exact raw sample time for measured and
/// not-reported content; a gap carries its bounding sample times instead of inventing a time
/// inside the unknown interval.
struct ChartInspectionReadout: Equatable {
    enum Content: Equatable {
        case measured(Double)
        case notReported(field: String)
        case gap(start: Date, end: Date)
        case noNearbySample(edge: Date, after: Bool)
    }
    var time: Date?
    var ordinal: Int?
    var count: Int
    var content: Content
    /// Samples whose time falls in the same displayed second, and this sample's 1-based place
    /// among them. The stamp shows whole seconds, so duplicate or sub-second-apart samples would
    /// otherwise read identically; 1/1 is the usual, unambiguous case.
    var sameSecondPosition = 1
    var sameSecondCount = 1
}

/// A marker drawn over the chart for one exact sample. `value` is nil when the sample did not
/// report the metric: the marker keeps the sample's real time but draws no value for it.
struct ChartInspectionMarker: Equatable {
    var time: Date
    var value: Double?
}

/// An interval with no recorded sample, shaded over the chart while it is inspected. A nil bound
/// is open towards the chart edge (before the oldest or after the newest sample).
struct ChartInspectionSpan: Equatable {
    var start: Date?
    var end: Date?
}

/// Keys a focused chart understands. Only the chart that has keyboard focus receives them.
enum ChartInspectionKey: Equatable { case previous, next, first, last, escape }

/// Bounded lookups and stepping over one raw telemetry window. Points are time-ordered, so every
/// lookup is a binary search in O(log n); the dense-history checks count comparisons instead of
/// timing to prove a long window is not scanned per render or per pointer move.
enum ChartInspection {
    /// First index whose time is at or after `time`. `probe` runs once per comparison so checks
    /// can prove the logarithmic bound; production passes nothing.
    static func lowerBound(in window: ArraySlice<TelemetryPoint>, at time: Date, probe: (() -> Void)? = nil) -> Int {
        var low = window.startIndex, high = window.endIndex
        while low < high {
            probe?()
            let mid = low + (high - low) / 2
            if window[mid].time < time { low = mid + 1 } else { high = mid }
        }
        return low
    }

    /// Exact raw sample at `time`, or nil. Date equality is intentional: an anchor is accepted
    /// only when it still names the same stored sample, not a nearby one.
    /// `occurrence` picks among samples stored at exactly the same time.
    static func sampleIndex(in window: ArraySlice<TelemetryPoint>, at time: Date, occurrence: Int = 0,
                            probe: (() -> Void)? = nil) -> Int? {
        guard occurrence >= 0 else { return nil }
        let first = lowerBound(in: window, at: time, probe: probe)
        let index = first + occurrence
        return index < window.endIndex && window[index].time == time ? index : nil
    }

    /// The occurrence number of the sample at `index` among samples sharing its exact time.
    static func occurrence(of index: Int, in window: ArraySlice<TelemetryPoint>) -> Int {
        index - lowerBound(in: window, at: window[index].time)
    }

    /// The selection naming the raw sample at `index`.
    static func selection(at index: Int, in window: ArraySlice<TelemetryPoint>, metric: String) -> ChartInspectionSelection {
        ChartInspectionSelection(metric: metric, time: window[index].time, occurrence: occurrence(of: index, in: window))
    }

    /// Position among samples in the same displayed (whole) second, as (1-based place, count).
    static func sameSecond(of index: Int, in window: ArraySlice<TelemetryPoint>) -> (position: Int, count: Int) {
        let second = window[index].time.timeIntervalSinceReferenceDate.rounded(.down)
        let low = lowerBound(in: window, at: Date(timeIntervalSinceReferenceDate: second))
        let high = lowerBound(in: window, at: Date(timeIntervalSinceReferenceDate: second + 1))
        return (index - low + 1, high - low)
    }

    /// The exact sample nearest a pointer time, or the known no-sample interval that time falls
    /// inside. An interval longer than `maximumInterval` is a recording gap under the same rule
    /// the chart note and gap markers use, so pointing into it must not snap to either side.
    static func target(in window: ArraySlice<TelemetryPoint>, at time: Date,
                       maximumInterval: TimeInterval = TelemetryGraph.samplingGapInterval,
                       probe: (() -> Void)? = nil) -> ChartInspectionTarget {
        guard !window.isEmpty else { return .none }
        let index = lowerBound(in: window, at: time, probe: probe)
        if index < window.endIndex, window[index].time == time { return .sample(time: time) }
        let before = index > window.startIndex ? index - 1 : nil
        let after = index < window.endIndex ? index : nil
        switch (before, after) {
        case let (before?, after?):
            let start = window[before].time, end = window[after].time
            if end.timeIntervalSince(start) > maximumInterval { return .gap(start: start, end: end) }
            // An ordinary sampling interval: the nearest real sample, with its own timestamp.
            return .sample(time: time.timeIntervalSince(start) <= end.timeIntervalSince(time) ? start : end)
        case let (before?, nil):
            // Past the newest sample there is no bounded interval to call a gap. Inside an
            // ordinary interval the nearest sample is at most half the gap threshold away; the
            // edge uses the same nearness, so a pointer further out reports no nearby sample
            // instead of snapping across the unrecorded tail.
            let edge = window[before].time
            return time.timeIntervalSince(edge) > maximumInterval / 2 ? .beyondSamples(edge: edge, after: true) : .sample(time: edge)
        case let (nil, after?):
            let edge = window[after].time
            return edge.timeIntervalSince(time) > maximumInterval / 2 ? .beyondSamples(edge: edge, after: false) : .sample(time: edge)
        case (nil, nil):
            return .none
        }
    }

    /// Previous (-1) or next (+1) raw sample. Starting without a selection lands on the newest
    /// sample; a boundary returns nil so the control is disabled instead of wrapping. Every raw
    /// sample counts, including one that did not report the selected metric.
    static func step(in window: ArraySlice<TelemetryPoint>, from time: Date?, occurrence: Int = 0, by direction: Int,
                     probe: (() -> Void)? = nil) -> Date? {
        stepIndex(in: window, from: time, occurrence: occurrence, by: direction, probe: probe).map { window[$0].time }
    }

    /// Index form of `step`, so samples sharing a timestamp are visited one by one.
    static func stepIndex(in window: ArraySlice<TelemetryPoint>, from time: Date?, occurrence: Int = 0, by direction: Int,
                          probe: (() -> Void)? = nil) -> Int? {
        guard direction != 0, !window.isEmpty else { return nil }
        guard let time, let index = sampleIndex(in: window, at: time, occurrence: occurrence, probe: probe) else {
            return window.endIndex - 1
        }
        let next = index + (direction < 0 ? -1 : 1)
        return window.indices.contains(next) ? next : nil
    }

    /// Keyboard handling for the focused chart, kept pure so it can be checked without key
    /// events. Arrows start inspection at the newest sample or step one raw sample; at either end
    /// they are consumed without moving, so focus never jumps to another control. Escape ends an
    /// active inspection and is otherwise left for the enclosing popover or window.
    static func handle(_ key: ChartInspectionKey, selection: ChartInspectionSelection?, metric: String,
                       window: ArraySlice<TelemetryPoint>) -> (selection: ChartInspectionSelection?, handled: Bool) {
        let active = selection.flatMap { $0.metric == metric ? $0 : nil }
            .flatMap { sampleIndex(in: window, at: $0.time, occurrence: $0.occurrence) != nil ? $0 : nil }
        switch key {
        case .escape:
            return (nil, active != nil)
        case .first, .last:
            guard !window.isEmpty else { return (active, false) }
            let index = key == .first ? window.startIndex : window.endIndex - 1
            return (Self.selection(at: index, in: window, metric: metric), true)
        case .previous, .next:
            guard !window.isEmpty else { return (active, false) }
            guard let index = stepIndex(in: window, from: active?.time, occurrence: active?.occurrence ?? 0,
                                        by: key == .previous ? -1 : 1) else { return (active, true) }
            return (Self.selection(at: index, in: window, metric: metric), true)
        }
    }

    /// Human name for the metric a chart plots, used by the honest "did not report" wording.
    static func fieldName(_ kind: String) -> String {
        switch kind {
        case "healthGraph": return CopyText.tr("Health")
        case "cyclesGraph": return CopyText.tr("Cycles")
        case "temperatureGraph": return CopyText.tr("Temperature")
        case "powerGraph": return CopyText.tr("Power")
        default: return CopyText.tr("Battery level")
        }
    }
}
