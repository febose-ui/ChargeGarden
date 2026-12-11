import SwiftUI
import Charts
import AppKit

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
    /// Passed explicitly (not read from the environment) so it participates in `==`: the chart is
    /// used with `.equatable()` and must re-layout when the text size changes (relay7 R7-45).
    var typeSize: DynamicTypeSize = .large
    /// AlDente shades the sailing band on the level graph; one rectangle covers the whole window.
    var band: ClosedRange<Double>? = nil
    /// Optional fixed x interval. Health/Cycles pass the selected window so a long trailing
    /// unknown interval still occupies the axis; nil keeps the existing auto-scaling.
    var domain: ClosedRange<Date>? = nil
    /// Optional fixed y interval. Health/Cycles/temperature pass a padded data range so a real
    /// trend is not flattened onto a zero-based axis by the area fill; level keeps 0–100 and
    /// power keeps zero included (relay7 R7-23).
    var yDomain: ClosedRange<Double>? = nil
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
    /// Unit-aware text used only in the accessibility summary; closures are excluded from equality
    /// for the same reason as pointer mapping.
    var summaryValueText: (Double) -> String = { DisplayFormat.decimal($0, digits: 1) }
    /// Unit-aware y-axis tick text, matching the headline units. Nil keeps bare numbers for kinds
    /// whose unit word is too wide for a tick (cycles).
    var axisTickText: ((Double) -> String)? = nil
    /// Metric-owned stroke rhythm. Colour remains the accent, but the series is still
    /// distinguishable in greyscale and colour-blind vision.
    var lineDash: [CGFloat] = []
    init(samples: [ChartSample], title: String, color: Color, band: ClosedRange<Double>? = nil,
         domain: ClosedRange<Date>? = nil, yDomain: ClosedRange<Double>? = nil, plotsIsolatedPoints: Bool = false,
         inspected: ChartInspectionMarker? = nil, inspectedSpan: ChartInspectionSpan? = nil,
         interactive: Bool = false, onPointerTime: ((Date?) -> Void)? = nil,
         summaryValueText: @escaping (Double) -> String = { DisplayFormat.decimal($0, digits: 1) },
         axisTickText: ((Double) -> String)? = nil, lineDash: [CGFloat] = [], typeSize: DynamicTypeSize = .large) {
        self.init(segments: [samples], title: title, color: color, band: band, domain: domain, yDomain: yDomain,
                  plotsIsolatedPoints: plotsIsolatedPoints, inspected: inspected, inspectedSpan: inspectedSpan,
                  interactive: interactive, onPointerTime: onPointerTime, summaryValueText: summaryValueText, axisTickText: axisTickText, lineDash: lineDash,
                  typeSize: typeSize)
    }
    init(segments: [[ChartSample]], title: String, color: Color, band: ClosedRange<Double>? = nil,
         domain: ClosedRange<Date>? = nil, yDomain: ClosedRange<Double>? = nil, plotsIsolatedPoints: Bool = false,
         inspected: ChartInspectionMarker? = nil, inspectedSpan: ChartInspectionSpan? = nil,
         interactive: Bool = false, onPointerTime: ((Date?) -> Void)? = nil,
         summaryValueText: @escaping (Double) -> String = { DisplayFormat.decimal($0, digits: 1) },
         axisTickText: ((Double) -> String)? = nil, lineDash: [CGFloat] = [], typeSize: DynamicTypeSize = .large) {
        self.segments = segments; self.title = title; self.color = color; self.band = band
        self.typeSize = typeSize
        self.domain = domain; self.yDomain = yDomain; self.plotsIsolatedPoints = plotsIsolatedPoints
        self.inspected = inspected; self.inspectedSpan = inspectedSpan
        self.interactive = interactive; self.onPointerTime = onPointerTime
        self.summaryValueText = summaryValueText
        self.axisTickText = axisTickText
        self.lineDash = lineDash
    }
    static func == (lhs: Self, rhs: Self) -> Bool {
        lhs.segments == rhs.segments && lhs.title == rhs.title && lhs.color == rhs.color &&
        lhs.band == rhs.band && lhs.domain == rhs.domain && lhs.yDomain == rhs.yDomain &&
        lhs.plotsIsolatedPoints == rhs.plotsIsolatedPoints &&
        lhs.inspected == rhs.inspected && lhs.inspectedSpan == rhs.inspectedSpan &&
        lhs.interactive == rhs.interactive && lhs.lineDash == rhs.lineDash && lhs.typeSize == rhs.typeSize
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
    /// An area fill is anchored to the axis bottom. With a padded data range that bottom is far
    /// below the visible samples and Charts spills the fill outside the card, so line-only is the
    /// right mark there; zero-based level/power charts keep their area.
    static func areaVisible(for yDomain: ClosedRange<Double>?) -> Bool { yDomain == nil || (yDomain?.lowerBound ?? 0) <= 0 }
    private var showsArea: Bool { Self.areaVisible(for: yDomain) }
    private var chart: some View {
        let samples = segments.flatMap { $0 }
        return Chart {
            if let band, let first = samples.first, let last = samples.last {
                RectangleMark(xStart: .value(AppText.WidgetsChartsTelemetryChart.from, first.time), xEnd: .value(AppText.WidgetsChartsTelemetryChart.to, last.time),
                              yStart: .value(AppText.WidgetsChartsTelemetryChart.lower, band.lowerBound), yEnd: .value(AppText.WidgetsChartsTelemetryChart.upper, band.upperBound))
                    .foregroundStyle(color.opacity(0.10))
            }
            ForEach(Array(segments.enumerated()), id: \.offset) { index, segment in
                if segment.count == 1, let sample = segment.first, markStyle(for: segment) == .point {
                    // A one-sample run has no line to draw; keep the real point.
                    PointMark(x: .value(AppText.WidgetsChartsTelemetryChart.time, sample.time), y: .value(title, sample.value)).foregroundStyle(color)
                } else {
                    // Indexed identity: two samples can share a timestamp, and Charts' ForEach must
                    // not collapse them by a duplicate id.
                    ForEach(Array(segment.enumerated()), id: \.offset) { _, sample in
                        // Unstacked: Charts stacks area marks that share an x value, so two
                        // samples stored at one timestamp (8% and 9%) drew a 17% spike that was
                        // never measured. Each sample's area must reach only its own value.
                        // Split at a gap, each segment is its own area series, so the fill
                        // stops where the line stops.
                        if showsArea {
                            AreaMark(x: .value(AppText.WidgetsChartsTelemetryChart.time, sample.time), y: .value(title, sample.value), series: .value(AppText.WidgetsChartsTelemetryChart.segment, index), stacking: .unstacked)
                                .foregroundStyle(LinearGradient(colors: [color.opacity(0.22), color.opacity(0.01)], startPoint: .top, endPoint: .bottom))
                                .interpolationMethod(.linear)
                        }
                        LineMark(x: .value(AppText.WidgetsChartsTelemetryChart.time, sample.time), y: .value(title, sample.value), series: .value(AppText.WidgetsChartsTelemetryChart.segment, index))
                            .foregroundStyle(color)
                            .lineStyle(StrokeStyle(lineWidth: 2, lineCap: .round, lineJoin: .round, dash: lineDash))
                            .interpolationMethod(.linear)
                    }
                }
            }
            // A no-sample interval is shaded and labelled, never drawn as a value: it must not be
            // mistaken for a low or zero reading.
            if let inspectedSpan {
                let bounds = Self.spanBounds(inspectedSpan, domain: domain, samples: samples)
                if let start = bounds.start, let end = bounds.end, start < end {
                    RectangleMark(xStart: .value(AppText.WidgetsChartsTelemetryChart.noSamplesFrom, start), xEnd: .value(AppText.WidgetsChartsTelemetryChart.noSamplesTo, end))
                        .foregroundStyle(Color.primary.opacity(0.08))
                        .annotation(position: .overlay, alignment: .top, spacing: 2) {
                            Text(AppText.WidgetsChartsTelemetryChart.noSamples).dsFont(style: .caption2).foregroundStyle(.secondary)
                        }
                }
                ForEach([inspectedSpan.start, inspectedSpan.end].compactMap { $0 }, id: \.self) { edge in
                    RuleMark(x: .value(AppText.WidgetsChartsTelemetryChart.lastSampleBeforeNoSampleInterval, edge))
                        .foregroundStyle(Color.primary.opacity(0.35))
                        .lineStyle(StrokeStyle(lineWidth: 1, dash: [3, 3]))
                }
            }
            // The inspected sample is drawn last so it stays visible over the line. A measured
            // value, including a real zero, is a solid rule and a haloed point. A sample that did
            // not report the metric keeps a dashed rule at its real time, labelled, with no point.
            if let inspected {
                if let value = inspected.value {
                    RuleMark(x: .value(AppText.WidgetsChartsTelemetryChart.inspectedSample, inspected.time))
                        .foregroundStyle(color.opacity(0.45))
                        .lineStyle(StrokeStyle(lineWidth: 1))
                    PointMark(x: .value(AppText.WidgetsChartsTelemetryChart.time, inspected.time), y: .value(title, value))
                        .foregroundStyle(Color(nsColor: .controlBackgroundColor)).symbolSize(110)
                    PointMark(x: .value(AppText.WidgetsChartsTelemetryChart.time, inspected.time), y: .value(title, value))
                        .foregroundStyle(color).symbolSize(45)
                } else {
                    RuleMark(x: .value(AppText.WidgetsChartsTelemetryChart.inspectedSample, inspected.time))
                        .foregroundStyle(Color.primary.opacity(0.4))
                        .lineStyle(StrokeStyle(lineWidth: 1, dash: [3, 3]))
                        .annotation(position: .overlay, alignment: .top, spacing: 2) {
                            Text(AppText.WidgetsChartsTelemetryChart.noReading).dsFont(style: .caption2).foregroundStyle(.secondary)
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
    private func styled<Content: View>(_ content: Content) -> some View {
        // The plot grows with the text: at accessibility sizes the scaled axis labels would
        // otherwise consume almost the whole 95 pt chart (relay7 R7-43).
        content.frame(height: typeSize.isAccessibilitySize ? 160 : 95).chartXAxis {
            AxisMarks(values: .automatic(desiredCount: 3)) { mark in
                if let date = mark.as(Date.self) {
                    AxisValueLabel {
                        Text(date.formatted(Self.xAxisFormat(spanHours: xSpanHours)))
                            .dsFont(size: DS.Font.caption2Size)
                    }
                } else {
                    AxisValueLabel()
                }
            }
        }.chartYAxis {
            AxisMarks(values: .automatic(desiredCount: 3)) { mark in
                AxisGridLine()
                if let axisTickText, let value = mark.as(Double.self) {
                    AxisValueLabel {
                        Text(axisTickText(value))
                            .dsFont(size: DS.Font.caption2Size)
                    }
                } else {
                    AxisValueLabel()
                }
            }
        }
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(Self.accessibilitySummary(segments: segments, title: title, valueText: summaryValueText))
    }
    var body: some View {
        Group {
            if let domain, let yDomain {
                styled(pointerOverlay(chart.chartXScale(domain: domain).chartYScale(domain: yDomain)))
            } else if let domain {
                styled(pointerOverlay(chart.chartXScale(domain: domain)))
            } else if let yDomain {
                styled(pointerOverlay(chart.chartYScale(domain: yDomain)))
            } else {
                styled(pointerOverlay(chart))
            }
        }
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
