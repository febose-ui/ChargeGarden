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

struct TelemetryGraph: View, Equatable {
    @Environment(\.accessibilityReduceMotion) private var reduce
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    /// Deliberately not observed: a live battery read republishes the whole model many times
    /// without changing this card. Production uses `.equatable()`, and the custom comparison below
    /// names exactly the model-derived values each metric displays. History remains observed so a
    /// new sample still invalidates the chart immediately.
    let model: BatteryModel
    // Immutable equality inputs. BatteryModel is a reference, so comparing its current properties
    // would compare the same mutated object on both sides and could freeze a changed window.
    private let inputGraphMinutes: Int
    private let inputRemainingAverageMinutes: Int
    private let inputCopyLanguage: String
    private let inputTemperatureFahrenheit: Bool
    private let inputUpdateInterval: TimeInterval
    private let inputVisibleUI: Bool
    private let inputSystemEstimateText: String
    private let inputRuntimeEstimateText: String
    private let inputSailingBand: ClosedRange<Double>?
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
        self.model = model
        inputGraphMinutes = model.state.preferences.graphMinutes
        inputRemainingAverageMinutes = model.state.preferences.remainingAverageMinutes
        inputCopyLanguage = model.state.preferences.copyLanguage
        inputTemperatureFahrenheit = model.state.preferences.temperatureFahrenheit
        inputUpdateInterval = model.state.preferences.updateInterval
        inputVisibleUI = model.visibleUI
        if kind == "levelGraph" {
            let estimateReadout = model.systemTimeEstimateReadout(now: endTime)
            inputSystemEstimateText = BatteryTimeCalculationCopy.text(
                measured: BatteryTimeCalculation.estimate(snapshot: model.battery, targetLimit: model.currentLimit),
                targetLimit: model.currentLimit,
                freshness: estimateReadout.freshness,
                fallback: estimateReadout.text
            )
        } else {
            inputSystemEstimateText = ""
        }
        if kind == "powerGraph" {
            let estimate = history.runtimeEstimate(snapshot: model.battery, averagingMinutes: model.state.preferences.remainingAverageMinutes, now: endTime)
            inputRuntimeEstimateText = BatteryRuntimeEstimateReadout(estimate: estimate, status: model.readoutStatus(now: endTime),
                                                                     lastSuccessfulAt: model.readout.lastSuccessfulAt, lastAttemptAt: model.readout.lastAttemptAt,
                                                                     attemptFailed: model.readoutAttemptFailed).text
        } else {
            inputRuntimeEstimateText = ""
        }
        inputSailingBand = model.activeSailingBand
        _history = ObservedObject(wrappedValue: history)
        self.kind = kind
        self.endTime = endTime
        _inspection = State(initialValue: inspection)
        _pointerTarget = State(initialValue: pointerTarget)
    }
    static func == (lhs: Self, rhs: Self) -> Bool {
        guard lhs.kind == rhs.kind, lhs.endTime == rhs.endTime, lhs.history === rhs.history,
              lhs.inputGraphMinutes == rhs.inputGraphMinutes,
              lhs.inputRemainingAverageMinutes == rhs.inputRemainingAverageMinutes,
              lhs.inputCopyLanguage == rhs.inputCopyLanguage,
              lhs.inputTemperatureFahrenheit == rhs.inputTemperatureFahrenheit,
              lhs.inputUpdateInterval == rhs.inputUpdateInterval,
              lhs.inputVisibleUI == rhs.inputVisibleUI else { return false }
        // Only the level card shows the sailing band and the OS time estimate; only the power
        // card shows the battery-only runtime estimate. Comparing the final strings avoids a
        // relayout when watts/temperature movement does not change the rounded minute/hour copy.
        if lhs.kind == "levelGraph" &&
            (lhs.inputSailingBand != rhs.inputSailingBand || lhs.inputSystemEstimateText != rhs.inputSystemEstimateText) { return false }
        if lhs.kind == "powerGraph" && lhs.inputRuntimeEstimateText != rhs.inputRuntimeEstimateText { return false }
        return true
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
    /// The y-axis policy per metric: level is a percentage (always 0–100), power keeps zero
    /// because the sign is meaningful, and capacity/cycles/temperature use a padded data range
    /// so the area fill cannot flatten a real trend onto a zero baseline (relay7 R7-23).
    static func yDomain(kind: String, points: [TelemetryPoint], value: (TelemetryPoint) -> Double?) -> ClosedRange<Double>? {
        switch kind {
        case "levelGraph": return 0...100
        case "powerGraph": return nil
        default: return TelemetryChart.paddedValueDomain(points.compactMap(value), includesZero: false)
        }
    }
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
    var runtimeEstimateText: String { inputRuntimeEstimateText }
    /// The measured time estimate shown under the Level chart. When no live measured estimate is
    /// available it falls back to the shared OS-estimate readout, including its freshness and
    /// explicit unavailable reasons. It is not the battery-only power-graph estimate above.
    var systemTimeEstimateText: String { inputSystemEstimateText }
    /// A raw interval this many times the writer's slowest cadence is a recording gap. Three
    /// missed one-minute samples tolerate timer jitter and a single late refresh while still
    /// catching a short sleep or a stopped sampler. Chart downsampling happens later, so its
    /// wider sampled intervals must never be mistaken for gaps.
    static let samplingGapInterval: TimeInterval = TelemetryHistory.storedSampleSpacing * 3
    /// Absolute history indices whose raw predecessor is more than `samplingGapInterval` earlier.
    /// Computed on the unthinned window so smooth history stays smooth after the stride.
    struct DerivedKey: Hashable {
        let historyID: ObjectIdentifier
        let revision: Int
        let kind: String
        let lower: TimeInterval
        let upper: TimeInterval
        let copyLanguage: String
        let temperatureFahrenheit: Bool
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
    var body: some View {
        let domain = selectedDomain
        let key = DerivedKey(historyID: ObjectIdentifier(history), revision: history.contentRevision,
                             kind: kind, lower: domain.lowerBound.timeIntervalSinceReferenceDate,
                             upper: domain.upperBound.timeIntervalSinceReferenceDate,
                             copyLanguage: model.state.preferences.copyLanguage,
                             temperatureFahrenheit: model.state.preferences.temperatureFahrenheit)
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
                HStack(alignment: .firstTextBaseline, spacing: DS.Space.xs) {
                    Text(DisplayFormat.decimal(value, digits: kind == "temperatureGraph" || kind == "powerGraph" ? 1 : 0))
                        .dsFont(size: DS.Font.chartHeadlineSize, weight: .bold, design: .rounded)
                        .foregroundStyle(LinearGradient(colors: [Self.hue(kind), Hue.deep(Self.hue(kind))], startPoint: .top, endPoint: .bottom))
                        .monospacedDigit()
                        .contentTransition(.numericTextUnlessReduced(reduce))
                    Text(unit)
                        .dsFont(size: DS.Font.chartCaptionSize, weight: .medium, design: .rounded)
                        .foregroundStyle(.secondary)
                }
                .accessibilityElement(children: .combine)
            }
            if let detail = headlineDetailText(headline) { Text(detail).dsFont(style: .caption).foregroundStyle(.secondary) }
            if let empty = headlineEmptyText(headline) { Text(empty).dsFont(style: .caption).foregroundStyle(.secondary) }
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
                                   domain: chartDomain, yDomain: Self.yDomain(kind: kind, points: points, value: value), plotsIsolatedPoints: true,
                                   inspected: marker, inspectedSpan: span, interactive: selection != nil,
                                   onPointerTime: { time in
                                       guard selection != nil else { return }
                                       pointerTarget = time.map { ChartInspection.target(in: window.points, at: $0) }
                                   }, summaryValueText: { self.valueText($0) },
                                      axisTickText: kind == "cyclesGraph" ? nil : { self.valueText($0) }, lineDash: Self.lineDash(kind),
                                      typeSize: dynamicTypeSize).equatable()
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
            .accessibilityHint(window.points.isEmpty ? "" : AppText.WidgetsChartsGraph.leftAndRightArrowStepThroughRecorded)
            if let note {
                Text(note.text).dsFont(style: .caption2).foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
                    .accessibilityLabel(note.accessibilityText)
            }
            if kind == "levelGraph" { Text(systemTimeEstimateText).dsFont(style: .caption).foregroundStyle(.secondary) }
            if kind == "powerGraph" {
                ScaledMenuPicker(title: AppText.WidgetsChartsGraph.estimate, selection: model.preference(\.remainingAverageMinutes), options: [
                    (title: AppText.WidgetsChartsGraph.current, value: 0),
                    (title: AppText.WidgetsChartsGraph.average15M, value: 15),
                    (title: AppText.WidgetsChartsGraph.average1H, value: 60)
                ])
                Text(runtimeEstimateText).dsFont(style: .caption).foregroundStyle(.secondary)
            }
        }
        // A range change is a new window: the old anchor is dropped rather than revalidated into
        // a different sample. Sliding/pruning windows are revalidated on every render instead.
        .onChange(of: model.state.preferences.graphMinutes) { _, _ in endInspection() }
    }
    /// The opt-in affordance. It adds no marker or readout to the chart until the user asks.
    private func inspectionAffordance(empty: Bool) -> some View {
        Button { beginInspection(); chartFocused = true } label: {
            Label(AppText.WidgetsChartsGraph.inspectSamples, systemImage: "magnifyingglass").dsFont(style: .caption)
        }
        .buttonStyle(.borderless)
        .disabled(empty)
        .help(empty ? AppText.WidgetsChartsGraph.noSamplesInThisWindow : AppText.WidgetsChartsGraph.showsTheExactRecordedSampleAndIts)
        .accessibilityHint(AppText.WidgetsChartsGraph.showsTheExactRecordedSampleUsePrevious)
    }
}
/// The opt-in inspection row under a chart: previous/next raw samples, the exact timestamp and
/// value, and a way back to the clean chart. It exists only while inspection is active, so the
/// default card keeps its previous layout and the chart keeps its previous Equatable inputs.
