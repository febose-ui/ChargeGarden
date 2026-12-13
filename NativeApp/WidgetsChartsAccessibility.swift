import SwiftUI
import Accessibility

/// Plain, testable form of an accessible chart description. It contains no SwiftUI or AX objects:
/// the view layer converts this value once, while headless checks compare every field directly.
struct ChartAccessibilityPoint: Equatable {
    var time: Date
    var value: Double
}

struct ChartAccessibilitySeries: Equatable {
    var name: String
    var isContinuous: Bool
    var points: [ChartAccessibilityPoint]
}

struct ChartAccessibilityDescriptorData: Equatable {
    var title: String
    var summary: String
    var xAxisTitle: String
    var yAxisTitle: String
    /// Seconds since the reference date. macOS has no date AX axis, so time is numeric and the
    /// axis value-description provider formats it back to a localized date/time for VoiceOver.
    var xRange: ClosedRange<TimeInterval>
    var yRange: ClosedRange<Double>
    /// Separate series are deliberate: a recording/measured-value gap is absence, never a zero.
    var series: [ChartAccessibilitySeries]
    var isEmpty: Bool
}

enum ChartAccessibilityDescriptorBuilder {
    static let pointBudget = TelemetryGraph.chartPointBudget

    /// Min/max thinning for series that are not already bounded by TelemetryGraph (notably the
    /// legitimate two-year Insights daily chart). Endpoints and every bucket extreme survive.
    static func thinSegment(_ segment: [ChartSample], budget: Int) -> [ChartSample] {
        guard segment.count > budget, budget >= 4 else { return segment }
        let bucketTarget = max(1, (budget - 4) / 2)
        let width = max(1, (segment.count + bucketTarget - 1) / bucketTarget)
        var wanted = Set<Int>([0, segment.count - 1])
        var minimums: [Int: (index: Int, value: Double)] = [:]
        var maximums: [Int: (index: Int, value: Double)] = [:]
        for index in segment.indices {
            let value = segment[index].value
            guard value.isFinite else { continue }
            let bucket = index / width
            if let old = minimums[bucket] {
                if value < old.value { minimums[bucket] = (index, value) }
            } else { minimums[bucket] = (index, value) }
            if let old = maximums[bucket] {
                if value > old.value { maximums[bucket] = (index, value) }
            } else { maximums[bucket] = (index, value) }
        }
        for item in minimums.values { wanted.insert(item.index) }
        for item in maximums.values { wanted.insert(item.index) }
        return wanted.sorted().map { segment[$0] }
    }

    static func thinnedSegments(_ segments: [[ChartSample]], budget: Int = pointBudget) -> [[ChartSample]] {
        let total = segments.reduce(0) { $0 + $1.count }
        guard total > budget else { return segments }
        return segments.map { segment in
            let share = max(2, budget * max(1, segment.count) / max(1, total))
            return thinSegment(segment, budget: min(segment.count, share))
        }.filter { !$0.isEmpty }
    }

    /// Pure descriptor input: plotted segments plus the chart's title/unit and display ranges.
    /// The summary names minimum, maximum, latest value and the same deadbanded trend as the
    /// fallback label. Empty and one-point inputs are explicit states rather than crashes.
    static func data(title: String, unit: String, segments: [[ChartSample]],
                     domain: ClosedRange<Date>?, yDomain: ClosedRange<Double>?,
                     valueText: (Double) -> String) -> ChartAccessibilityDescriptorData {
        let bounded = thinnedSegments(segments)
        let samples = bounded.flatMap { $0 }
        let finiteValues = samples.map(\.value).filter { $0.isFinite }
        let fallbackY = TelemetryChart.paddedValueDomain(finiteValues, includesZero: true) ?? 0...1
        let yRange = yDomain ?? fallbackY
        let lowerX: TimeInterval
        let upperX: TimeInterval
        if let domain {
            lowerX = domain.lowerBound.timeIntervalSinceReferenceDate
            upperX = domain.upperBound.timeIntervalSinceReferenceDate
        } else if let first = samples.map(\.time).min(), let last = samples.map(\.time).max() {
            lowerX = first.timeIntervalSinceReferenceDate
            upperX = max(last.timeIntervalSinceReferenceDate, lowerX + 1)
        } else {
            lowerX = 0; upperX = 1
        }
        var summary = TelemetryChart.accessibilitySummary(segments: bounded, title: title, valueText: valueText)
        if let latest = samples.max(by: { $0.time < $1.time }) {
            let stamp = DisplayFormat.abbreviatedDateTime(latest.time, time: .standard)
            summary += " " + CopyText.format("Latest: {value} at {time}.", values: ["value": valueText(latest.value), "time": stamp])
        }
        let axisTitle = unit.isEmpty ? title : title + " (" + unit + ")"
        return ChartAccessibilityDescriptorData(
            title: title,
            summary: summary,
            xAxisTitle: CopyText.tr("Time"),
            yAxisTitle: axisTitle,
            xRange: lowerX...upperX,
            yRange: yRange,
            series: bounded.map { segment in
                ChartAccessibilitySeries(name: title, isContinuous: segment.count > 1,
                                         points: segment.map { ChartAccessibilityPoint(time: $0.time, value: $0.value) })
            },
            isEmpty: samples.isEmpty)
    }

    /// Kind/preference form used by the telemetry-card tests. Production view construction passes
    /// the already localized title and unit into `data`, so no preference is read per data point.
    static func telemetryData(kind: String, title: String, segments: [[ChartSample]], domain: ClosedRange<Date>?,
                              yDomain: ClosedRange<Double>?, temperatureFahrenheit: Bool) -> ChartAccessibilityDescriptorData {
        let unit = kind == "temperatureGraph" ? (temperatureFahrenheit ? "°F" : "°C") : kind == "powerGraph" ? "W" : kind == "cyclesGraph" ? CopyText.tr("Cycles") : "%"
        let digits = kind == "temperatureGraph" || kind == "powerGraph" ? 1 : 0
        return data(title: title, unit: unit, segments: segments, domain: domain, yDomain: yDomain,
                    valueText: { DisplayFormat.decimal($0, digits: digits) + DisplayFormat.unitSpace + unit })
    }
}

/// SwiftUI/Accessibility bridge for the pure descriptor value. The closure is the same unit-aware
/// formatter already used by the fallback label; data construction remains testable without AX.
struct TelemetryChartAccessibilityDescriptor: AXChartDescriptorRepresentable {
    let data: ChartAccessibilityDescriptorData
    let valueText: (Double) -> String

    func makeChartDescriptor() -> AXChartDescriptor {
        let xAxis = AXNumericDataAxisDescriptor(title: data.xAxisTitle, range: data.xRange, gridlinePositions: []) { seconds in
            DisplayFormat.abbreviatedDateTime(Date(timeIntervalSinceReferenceDate: seconds), time: .standard)
        }
        let yAxis = AXNumericDataAxisDescriptor(title: data.yAxisTitle, range: data.yRange, gridlinePositions: [], valueDescriptionProvider: valueText)
        let series = data.series.map { series in
            AXDataSeriesDescriptor(name: series.name, isContinuous: series.isContinuous,
                                   dataPoints: series.points.map { point in
                                       AXDataPoint(x: point.time.timeIntervalSinceReferenceDate, y: point.value,
                                                   label: valueText(point.value) + ", " + DisplayFormat.abbreviatedDateTime(point.time, time: .standard))
                                   })
            }
        return AXChartDescriptor(title: data.title, summary: data.summary, xAxis: xAxis, yAxis: yAxis, series: series)
    }
}
