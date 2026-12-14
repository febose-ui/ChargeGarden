import SwiftUI
import Charts
import AppKit

// Inspection lookup and readout derivation for TelemetryGraph. Kept separate from view state/body; behavior is unchanged.

extension TelemetryGraph {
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
}
