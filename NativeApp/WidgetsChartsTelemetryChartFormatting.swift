import SwiftUI
import Charts
import AppKit

// Accessibility summaries, trend copy, x-axis formatting and value-domain padding for TelemetryChart. Behavior is unchanged.

extension TelemetryChart {
    /// A compact spoken summary of the plotted data. It reports measured ranges and gaps without
    /// inventing values for missing samples; exact values remain available through sample inspection.
    static func accessibilitySummary(segments: [[ChartSample]], title: String,
                                     valueText: (Double) -> String = { DisplayFormat.decimal($0, digits: 1) }) -> String {
        let samples = segments.flatMap { $0 }
        guard !samples.isEmpty else { return title + AppText.WidgetsChartsTelemetryChart.noMeasuredSamples }
        let values = samples.map(\.value)
        let first = samples.map(\.time).min()!, last = samples.map(\.time).max()!
        let range = AppText.WidgetsChartsTelemetryChart.timeRange(first: first, last: last)
        let minimum = values.min()!, maximum = values.max()!
        let runs = segments.count == 1 ? AppText.WidgetsChartsTelemetryChart.oneContinuousRun : AppText.WidgetsChartsTelemetryChart.separatedRuns(segments.count)
        let sentence = AppText.WidgetsChartsTelemetryChart.accessibilitySentence(title: title, sampleCount: samples.count, range: range, minimum: valueText(minimum), maximum: valueText(maximum), runs: runs)
        guard let trend = accessibilityTrend(samples: samples, valueText: valueText) else { return sentence }
        return sentence + " " + trend
    }

    /// A concise overall direction for VoiceOver. Endpoints are factual and understandable, while
    /// the five-percent-of-spread deadband keeps ordinary sampling noise from becoming a false
    /// rising/falling claim. One instant (however many samples) has no direction.
    static func accessibilityTrend(samples: [ChartSample], valueText: (Double) -> String) -> String? {
        let ordered = samples.sorted { $0.time < $1.time }
        guard let first = ordered.first, let last = ordered.last, last.time > first.time else { return nil }
        let values = ordered.map(\.value)
        guard let low = values.min(), let high = values.max() else { return nil }
        let delta = last.value - first.value
        let tolerance = max((high - low) * 0.05, 0.000001)
        if delta > tolerance {
            return AppText.WidgetsChartsTelemetryChart.trendRising(first: valueText(first.value), last: valueText(last.value))
        }
        if delta < -tolerance {
            return AppText.WidgetsChartsTelemetryChart.trendFalling(first: valueText(first.value), last: valueText(last.value))
        }
        let mean = values.reduce(0, +) / Double(values.count)
        return AppText.WidgetsChartsTelemetryChart.trendSteady(value: valueText(mean))
    }
    /// Hours spanned by the chart's x window, used to pick hour-vs-day tick labels.
    var xSpanHours: Double {
        let times = segments.flatMap { $0 }.map(\.time)
        let lower = domain?.lowerBound ?? times.min() ?? Date()
        let upper = domain?.upperBound ?? times.max() ?? lower
        return max(0, upper.timeIntervalSince(lower) / 3600)
    }
    /// X tick format in the copy language — Swift Charts' automatic labels otherwise follow the
    /// system locale, printing English dates inside a Portuguese UI. Short windows read as clock
    /// times, medium windows as day+month, long histories as month+year.
    static func xAxisFormat(spanHours: Double) -> Date.FormatStyle {
        let base: Date.FormatStyle
        if spanHours <= 48 { base = .dateTime.hour().minute() }
        else if spanHours <= 24 * 120 { base = .dateTime.day().month(.abbreviated) }
        else { base = .dateTime.month(.abbreviated).year() }
        return base.locale(CopyText.locale)
    }

    /// A padded data range for metrics whose zero baseline hides the trend (capacity, cycles,
    /// temperature). Around a constant run the padding keeps a finite, non-empty axis.
    static func paddedValueDomain(_ values: [Double], includesZero: Bool) -> ClosedRange<Double>? {
        let finite = values.filter { $0.isFinite }
        guard let low = finite.min(), let high = finite.max() else { return nil }
        let pad = high == low ? max(0.5, abs(high) * 0.02) : (high - low) * 0.10
        let lower = includesZero ? min(0, low - pad) : low - pad
        let upper = high + pad
        return lower < upper ? lower...upper : nil
    }
}
