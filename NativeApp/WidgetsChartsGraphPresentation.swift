import SwiftUI
import Charts
import AppKit

extension TelemetryGraph {
func value(_ p: TelemetryPoint) -> Double? {
        Self.rawValue(kind: kind, point: p, temperatureFahrenheit: model.state.preferences.temperatureFahrenheit)
    }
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
    /// Colour is never the only difference between chart kinds. Each metric also owns a stable
    /// stroke rhythm; isolated/inspected samples keep point markers, while the line itself remains
    /// recognisable in greyscale, colour-blind vision and increase-contrast modes.
    static func lineDash(_ kind: String) -> [CGFloat] {
        switch kind {
        case "levelGraph": return []
        case "powerGraph": return [7, 3]
        case "temperatureGraph": return [3, 3]
        case "healthGraph": return [10, 3, 2, 3]
        case "cyclesGraph": return [1, 3]
        default: return []
        }
    }
    static func breaksOnMissing(_ kind: String) -> Bool { kind == "healthGraph" || kind == "cyclesGraph" }
    /// Charts whose line stops at a recording gap (no samples at all) instead of drawing a
    /// straight line through readings that were never taken. Level always has a value, so it
    /// splits only at recording gaps; Health and Cycles also split where a value is missing.
    static func breaksAtRecordingGaps(_ kind: String) -> Bool { true }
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
                if let value = value(point) {
                    current.append(ChartSample(time: point.time, value: value))
                } else if !current.isEmpty {
                    segments.append(current); current = []
                }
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
        let field = ChartInspection.fieldName(kind)
        var visible: [String] = []
        if gaps > 0 {
            visible.append(CopyText.format(gaps == 1 ? "{count} gap with no recorded samples" : "{count} gaps with no recorded samples",
                                           values: ["count": DisplayFormat.decimal(Double(gaps), digits: 0)]))
        }
        if missingRuns > 0 {
            visible.append(CopyText.format(missingRuns == 1 ? "{count} stretch where snapshots didn't report {field}" : "{count} stretches where snapshots didn't report {field}",
                                           values: ["count": DisplayFormat.decimal(Double(missingRuns), digits: 0), "field": field]))
        }
        let details = visible.joined(separator: "; ")
        return TelemetryChartNote(
            text: CopyText.format("Chart gaps: {details}.", values: ["details": details]),
            accessibilityText: CopyText.format("The chart has {details}.", values: ["details": details]))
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
        DisplayFormat.decimal(value, digits: kind == "temperatureGraph" || kind == "powerGraph" ? 1 : 0) + " " + unit
    }
    func headlineValueText(_ headline: TelemetryGraphHeadline) -> String? {
        headline.value.map(valueText)
    }
    /// Inspection copy. A measured sample shows its value; a sample that omitted the metric names
    /// the field instead of borrowing an earlier value; a gap never shows a value at all.
    func inspectionValueText(_ readout: ChartInspectionReadout) -> String {
        switch readout.content {
        case .measured(let value): return valueText(value)
        case .notReported(let field): return CopyText.format("Did not report {field}", values: ["field": field])
        case .gap: return CopyText.tr("No sample recorded")
        case .noNearbySample: return CopyText.tr("No nearby sample")
        }
    }
    func inspectionDetailText(_ readout: ChartInspectionReadout) -> String {
        switch readout.content {
        case .measured, .notReported:
            guard let time = readout.time else { return "" }
            let position = readout.ordinal.map {
                CopyText.format("sample {ordinal} of {count}", values: ["ordinal": DisplayFormat.decimal(Double($0), digits: 0), "count": DisplayFormat.decimal(Double(readout.count), digits: 0)])
            } ?? CopyText.tr("raw sample")
            return inspectionStamp(time) + " · " + position + sameSecondSuffix(readout)
        case .gap(let start, let end):
            return inspectionStamp(start) + " – " + inspectionStamp(end) + " · " + CopyText.tr("no recorded samples")
        case .noNearbySample(let edge, let after):
            return CopyText.format(after ? "No samples after {time}" : "No samples before {time}", values: ["time": inspectionStamp(edge)])
        }
    }
    /// Names this sample's place when the displayed second holds more than one sample.
    func sameSecondSuffix(_ readout: ChartInspectionReadout) -> String {
        readout.sameSecondCount > 1 ? CopyText.format(" · {position} of {count} in this second", values: ["position": DisplayFormat.decimal(Double(readout.sameSecondPosition), digits: 0), "count": DisplayFormat.decimal(Double(readout.sameSecondCount), digits: 0)]) : ""
    }
    func inspectionAccessibilityText(_ readout: ChartInspectionReadout) -> String {
        switch readout.content {
        case .measured(let value):
            return CopyText.format("Sample at {time} measured {value}.", values: ["time": inspectionAccessibilityStamp(readout.time), "value": valueText(value)])
        case .notReported(let field):
            return CopyText.format("Sample at {time} did not report {field}.", values: ["time": inspectionAccessibilityStamp(readout.time), "field": field])
        case .gap(let start, let end):
            return CopyText.format("No sample between {start} and {end}.", values: ["start": inspectionAccessibilityStamp(start), "end": inspectionAccessibilityStamp(end)])
        case .noNearbySample(let edge, let after):
            return CopyText.format(after ? "No nearby sample. No samples after {time}." : "No nearby sample. No samples before {time}.", values: ["time": inspectionAccessibilityStamp(edge)])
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
        Calendar.current.isDate(time, inSameDayAs: endTime) ? DisplayFormat.time(time) : DisplayFormat.abbreviatedDateTime(time, time: .standard)
    }
    func inspectionAccessibilityStamp(_ time: Date?) -> String {
        guard let time else { return CopyText.tr("an unknown time") }
        return DisplayFormat.abbreviatedDateTime(time, time: .standard)
    }
    func headlineDetailText(_ headline: TelemetryGraphHeadline) -> String? {
        guard headline.lastKnown, let measuredAt = headline.measuredAt else { return nil }
        return CopyText.format("Last known: {time}", values: ["time": DisplayFormat.time(measuredAt)])
    }
    func headlineEmptyText(_ headline: TelemetryGraphHeadline) -> String? {
        guard Self.breaksOnMissing(kind), headline.value == nil else { return nil }
        return kind == "healthGraph" ? CopyText.tr("No measured health in this window") : CopyText.tr("No measured cycles in this window")
    }
    var unit: String { kind == "temperatureGraph" ? (model.state.preferences.temperatureFahrenheit ? "°F" : "°C") : kind == "powerGraph" ? "W" : kind == "cyclesGraph" ? CopyText.tr("Cycles") : "%" }
    /// Cache key for one chart's derived series: history identity and mutation revision, the
    /// selected domain and the metric. The revision changes on every array rewrite, including
    /// compaction and same-shape restoration, so stale presentation can never be served.
    /// Empty means the window contains no telemetry at all; unavailable means samples exist but
    /// this metric was never reported in them. The distinction keeps missing health/cycle fields
    /// honest instead of looking like a gap in recording.
    static func contentState(windowCount: Int, segmentCount: Int, field: String) -> (message: String, hint: String)? {
        if windowCount == 0 { return (CopyText.tr("No readings in this time range"), CopyText.tr("Telemetry appears after ChargeGarden records samples.")) }
        if segmentCount == 0 {
            return (CopyText.format("No {field} measurements in this time range", values: ["field": field]),
                    CopyText.tr("The recorded samples did not report this field; missing values are never charted as zero."))
        }
        return nil
    }
}
