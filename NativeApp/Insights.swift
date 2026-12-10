import Foundation
import OSLog
import SwiftUI
import UniformTypeIdentifiers
// MARK: - Export card

struct InsightsPage: View {
    @ObservedObject var model: BatteryModel
    // The cards read recorded history, not live battery fields: observe the stores directly
    // (the pattern TelemetryGraph uses) so a new sample or daily row re-renders this page even
    // when nothing on the model itself changed.
    @ObservedObject private var history: TelemetryHistory
    @ObservedObject private var daily: DailyStatsStore
    @Environment(\.colorScheme) private var colorScheme
    private static let sessionBadgeSize: CGFloat = 18
    private static let sessionSeparatorLeading = sessionBadgeSize + DS.Space.s
    @State private var deadline: Date
    @State private var exportRange: TelemetryExportRange = .day
    @State private var exportMessage = ""

    init(model: BatteryModel) {
        self.model = model
        self.history = model.telemetry
        self.daily = model.dailyStats
        self._deadline = State(initialValue: model.now().addingTimeInterval(8 * 3600))
    }

    var body: some View {
        VStack(spacing: 20) {
            exposureCard
            trendCard
            plannerCard
            exportCard
        }
    }

    private var chargeLimit: Double { Double(model.config["limit"] as? Int ?? Int(model.state.preferences.target)) }

    private var exposureCard: some View {
        CareCard(title: AppText.Insights.chargingToday, symbol: "bolt.horizontal") {
            let now = model.now()
            let exposure = InsightsMath.exposure(history.points, limit: chargeLimit, now: now)
            if let exposure {
                let recorded = exposure.recordedHours
                let tiles = [
                    StatTile(label: AppText.Insights.pluggedIn, value: ExposureSplitBar.hours(exposure.hoursPlugged), detail: nil, symbol: "powerplug.fill", color: Hue.adapter),
                    StatTile(label: AppText.Insights.onBattery, value: ExposureSplitBar.hours(exposure.hoursOnBattery), detail: nil, symbol: "battery.75percent", color: Hue.time),
                    StatTile(label: AppText.Insights.atOrAboveLimit(chargeLimit), value: ExposureSplitBar.hours(exposure.hoursAtOrAboveLimit), detail: nil, symbol: "arrow.up.to.line", color: Hue.heat),
                    StatTile(label: AppText.Insights.averageLevel, value: ExposureSplitBar.percent(exposure.averageLevel), detail: nil, symbol: "percent", color: Hue.charge)
                ]
                ViewThatFits(in: .horizontal) {
                    HStack(spacing: DS.Space.s) { ForEach(0..<tiles.count, id: \.self) { tiles[$0].frame(minWidth: 130) } }
                    Grid(horizontalSpacing: DS.Space.s, verticalSpacing: DS.Space.s) {
                        GridRow { tiles[0]; tiles[1] }
                        GridRow { tiles[2]; tiles[3] }
                    }
                }
                ExposureSplitBar(plugged: exposure.hoursPlugged, battery: exposure.hoursOnBattery, high: exposure.hoursAtOrAboveLimit)
                Text(AppText.Insights.recordedExposure(hours: recorded))
                    .dsFont(style: .caption).foregroundStyle(.secondary)
            } else {
                EmptyState(symbol: "bolt.horizontal", message: AppText.Insights.noReadingsRecordedInTheLastDay, hint: AppText.Insights.theInsightFillsInAsChargegardenRuns)
            }
            Divider()
            Text(AppText.Insights.sessionsLastDayNewestFirst).dsFont(style: .subheadline, weight: .semibold)
            let list = Array(InsightsMath.sessions(history.points, now: now).prefix(6))
            if list.isEmpty {
                EmptyState(symbol: "bolt.horizontal", message: AppText.Insights.noChargingSessionRecordedYet)
            } else {
                VStack(spacing: DS.Space.none) {
                    ForEach(Array(list.enumerated()), id: \.element.id) { index, session in
                        HStack {
                            Image(systemName: session.end == nil ? "bolt.fill" : "bolt")
                                .font(DS.Font.sessionBadge).foregroundStyle(.white)
                                .frame(width: Self.sessionBadgeSize, height: Self.sessionBadgeSize)
                                .background(LinearGradient(colors: [Hue.charge, Hue.deep(Hue.charge)], startPoint: .top, endPoint: .bottom), in: Circle())
                                .opacity(session.end == nil ? 1 : 0.7)
                                .accessibilityHidden(true)
                            Text(Self.timeRange(session)).monospacedDigit()
                            Spacer()
                            if let gained = session.gainedPercent { Text(DisplayFormat.percent(Double(Int(gained)), signed: true)).monospacedDigit().readableForeground(model.accentColor) }
                            if let watts = session.averageChargeWatts { Text(DisplayFormat.watts(watts, digits: 0)).monospacedDigit().foregroundStyle(.secondary).frame(minWidth: 38, alignment: .trailing) }
                        }
                        .dsFont(style: .callout)
                        .accessibilityElement(children: .combine)
                        .padding(.vertical, DS.Inset.rowVertical)
                        if index < list.count - 1 {
                            Rectangle().fill(DS.hairline(dark: colorScheme == .dark)).frame(height: 1).padding(.leading, Self.sessionSeparatorLeading)
                        }
                    }
                }
            }
        }
    }

    static func timeRange(_ session: InsightsMath.ChargingSession) -> String {
        DisplayFormat.shortenedTime(session.start) + (session.end.map { "–" + DisplayFormat.shortenedTime($0) } ?? "–" + AppText.Insights.now)
    }

    private var trendCard: some View {
        CareCard(title: AppText.Insights.batteryHealthTrend, symbol: "chart.line.uptrend.xyaxis") {
            let entries = daily.entries
            let segments = InsightsMath.dailyCapacitySegments(entries)
            let samples = segments.flatMap { $0 }
            if samples.count >= 2 {
                TelemetryChart(segments: segments, title: AppText.Insights.maxCapacityMah, color: model.accentColor,
                               yDomain: TelemetryChart.paddedValueDomain(samples.map(\.value), includesZero: false),
                               summaryValueText: { DisplayFormat.milliampHours(Int($0.rounded())) }).equatable()
            } else if entries.isEmpty {
                EmptyState(symbol: "chart.line.uptrend.xyaxis", message: AppText.Insights.recordingOneRowPerDay, hint: AppText.Insights.theTrendStartsAfterAFewDays)
            } else {
                EmptyState(symbol: "chart.line.uptrend.xyaxis", message: AppText.Insights.waitingForASecondMeasuredCapacityDay, hint: AppText.Insights.partialReadingsStayBlankAndAreNever)
            }
            Text(AppText.Insights.capacityChange).dsFont(style: .caption, weight: .semibold).foregroundStyle(.secondary)
            HStack(spacing: DS.Space.s) {
                ForEach([30, 90, 365], id: \.self) { window in
                    healthWindowTile(entries, window: window)
                }
            }
            let capacity = InsightsMath.capacityTrend(entries, now: model.now())
            if let date = capacity.dateAt80Percent {
                Text(AppText.Insights.capacityDecline(mAhPerDay: capacity.mAhPerDay, date: date)).dsFont(style: .caption).foregroundStyle(.secondary)
            } else if let reason = capacity.reason {
                if let progress = Self.collecting(reason) {
                    CollectingProgress(label: AppText.Insights.capacityTrend, done: progress.done, total: progress.total, color: Hue.health)
                    Text(capacityDetail(entries)).dsFont(style: .caption).foregroundStyle(.secondary)
                } else {
                    Text(AppText.Insights.trendReason(reason) + " " + capacityDetail(entries)).dsFont(style: .caption).foregroundStyle(.secondary)
                }
            }
            let cycles = InsightsMath.cycleTrend(entries, now: model.now())
            let latestCycles = entries.last(where: { $0.measuredCycles != nil })?.measuredCycles
            if let date = cycles.dateNextHundred {
                Text(AppText.Insights.cyclesMilestone(latestCycles: latestCycles ?? 0, ratePerDay: cycles.cyclesPerDay, date: date)).dsFont(style: .caption).foregroundStyle(.secondary)
            } else if let reason = cycles.reason {
                let liveCycles = model.battery.cycleCountReported ? DisplayFormat.decimal(Double(model.battery.cycles), digits: 0, grouped: true) : AppText.Insights.notRecordedYet
                let shownCycles = latestCycles.map { DisplayFormat.decimal(Double($0), digits: 0, grouped: true) } ?? liveCycles
                if let progress = Self.collecting(reason) {
                    CollectingProgress(label: AppText.Insights.cycleTrend, done: progress.done, total: progress.total, color: Hue.cycles)
                    Text(AppText.Insights.cyclesLine(shownCycles)).dsFont(style: .caption).foregroundStyle(.secondary)
                } else {
                    Text(AppText.Insights.cyclesAfterReason(AppText.Insights.trendReason(reason), cycles: shownCycles)).dsFont(style: .caption).foregroundStyle(.secondary)
                }
            }
            let partial = entries.filter(\.isPartial)
            if let latest = partial.last {
                Text(AppText.Insights.partialReadingDays(count: partial.count, latestDay: DailyStat.displayDay(latest.day)))
                    .dsFont(style: .caption2).foregroundStyle(.secondary)
            }
        }
    }

    /// The typed reason carries the progress numbers directly; nothing parses copy.
    static func collecting(_ reason: InsightsMath.TrendReason) -> (done: Int, total: Int)? {
        guard case .collecting(let done, let total) = reason else { return nil }
        return (done, total)
    }

    private func confidenceCopy(_ confidence: InsightsMath.HealthTrendConfidence) -> String {
        switch confidence {
        case .high: return AppText.Insights.highConfidence
        case .medium: return AppText.Insights.mediumConfidence
        case .low: return AppText.Insights.lowConfidence
        case .insufficient: return AppText.Insights.notEnoughData
        }
    }

    /// The second line of a health-window tile. With no delta there is no confidence to add, and
    /// appending "Not enough data" again would print it twice; show the measured-day count alone.
    static func healthWindowDetail(measuredDays: Int, confidence: String, hasDelta: Bool) -> String {
        hasDelta ? AppText.Insights.measuredDaysConfidence(measuredDays, confidence: confidence) : AppText.Insights.measuredDays(measuredDays)
    }

    @ViewBuilder
    private func healthWindowTile(_ entries: [DailyStat], window: Int) -> some View {
        let trend = InsightsMath.healthWindowTrend(entries, windowDays: window, now: model.now())
        VStack(alignment: .leading, spacing: DS.Space.xs) {
            Text(AppText.Insights.daysWindow(window)).dsFont(style: .caption, weight: .semibold).foregroundStyle(.secondary)
            if let delta = trend.deltaMilliampHours, let percent = trend.deltaPercentOfDesign {
                Text(AppText.Insights.capacityWindowDelta(mAh: delta, percent: percent)).font(DS.Font.popoverValue)
                Text(Self.healthWindowDetail(measuredDays: trend.measuredDays, confidence: confidenceCopy(trend.confidence), hasDelta: true)).dsFont(style: .caption2).foregroundStyle(.secondary)
            } else {
                Text(AppText.Insights.notEnoughData).dsFont(style: .caption).foregroundStyle(.secondary)
                // Not the combined "N measured days · confidence" line: with insufficient data
                // that repeats "Not enough data" immediately under itself (relay7 R7-4).
                Text(Self.healthWindowDetail(measuredDays: trend.measuredDays, confidence: confidenceCopy(trend.confidence), hasDelta: false)).dsFont(style: .caption2).foregroundStyle(.secondary)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.horizontal, DS.Inset.chipHorizontal)
        .padding(.vertical, DS.Inset.rowVertical)
        .background(Color.primary.opacity(0.045), in: RoundedRectangle(cornerRadius: DS.Radius.control, style: .continuous))
        .accessibilityElement(children: .combine)
    }

    private func capacityDetail(_ entries: [DailyStat]) -> String {
        guard let latest = entries.last(where: { $0.measuredCapacity != nil }) else { return AppText.Insights.noMeasuredCapacityYet }
        return AppText.Insights.capacityDetail(capacity: latest.measuredCapacity, health: latest.measuredHealth, day: DailyStat.displayDay(latest.day))
    }

    private var plannerCard: some View {
        CareCard(title: AppText.Insights.chargeBefore, symbol: "alarm") {
            DatePicker(AppText.Insights.beFullyChargedBy, selection: $deadline, in: model.now()...model.now().addingTimeInterval(48 * 3600))
            let rate = InsightsMath.measuredChargeRate(history.points, capacity: model.battery.capacity, voltage: model.battery.voltage, window: 3 * 3600, now: model.now())
            let plan = InsightsMath.chargePlan(currentPercent: Double(model.battery.percent), target: 100, by: deadline, ratePercentPerHour: rate)
            if model.battery.percent >= 99 {
                EmptyState(symbol: "checkmark.circle", message: AppText.Insights.theBatteryIsAlreadyFullyCharged)
            } else if rate == nil {
                EmptyState(symbol: "alarm", message: AppText.Insights.noMeasuredChargingRateYet, hint: AppText.Insights.plugInAndChargeForAWhile)
            } else if let rate, let plan {
                Text(AppText.Insights.chargePlanSummary(rate: rate, neededPercent: 100 - Double(model.battery.percent), hoursNeeded: plan.hoursNeeded, start: plan.start))
                    .dsFont(style: .caption).foregroundStyle(.secondary)
                if !plan.meetsDeadline { Text(AppText.Insights.startingNowStillMissesThatTimeThe).dsFont(style: .caption).readableForeground(.orange) }
                Button(AppText.Insights.scheduleOneShotTopUp) {
                    var task = ScheduledTask()
                    task.name = AppText.Insights.topUpBefore + DisplayFormat.abbreviatedDateTime(deadline)
                    task.action = .topUp
                    task.start = plan.start
                    task.repeatRule = .once
                    model.saveSchedule(task)
                    model.message = AppText.Insights.scheduledTopUpAt + DisplayFormat.abbreviatedDateTime(plan.start) + AppText.Insights.itChargesTo100AndHoldsUntil
                    model.selectedTab = "schedule"
                }.disabled(!model.ready || model.busy || model.calibrationActive)
                Text(AppText.Insights.topUpReturnsLimit(chargeLimit)).dsFont(style: .caption2).foregroundStyle(.secondary)
            } else {
                // A measured rate exists but no plan could be made — a deadline in the past
                // (the picker's range clamps new choices, but a page left open across midnight
                // keeps its old value). Never a silent dead end.
                Text(AppText.Insights.thatTimeHasAlreadyPassedPickA).dsFont(style: .caption).foregroundStyle(.secondary)
            }
        }
    }

    private var exportCard: some View {
        TelemetryExportCard(points: history.points, dailyEntries: daily.entries, range: $exportRange,
                            previewNow: model.now(), message: exportMessage,
                            onExportTelemetry: { exportTelemetry(range: $0) },
                            onExportDaily: { exportDaily() })
    }

    /// Capture the clock once, select the raw samples once, and never open the Save panel for an
    /// empty range. CSV is rendered only after the user confirms a destination.
    private func exportTelemetry(range: TelemetryExportRange) {
        let now = model.now()
        let selection = InsightsMath.telemetryExportSelection(history.points, range: range, now: now)
        guard !selection.isEmpty else {
            exportMessage = InsightsMath.telemetryExportMessage(.empty(range))
            return
        }
        save(csv: { InsightsMath.telemetryCSV(selection.points) }, suggested: "chargegarden-telemetry-\(range.fileToken).csv")
    }

    private func exportDaily() {
        save(csv: { InsightsMath.dailyCSV(daily.entries) }, suggested: "chargegarden-daily.csv")
    }

    private func save(csv: () -> String, suggested: String) {
        let panel = NSSavePanel()
        panel.nameFieldStringValue = suggested
        panel.allowedContentTypes = [.commaSeparatedText]
        guard panel.runModal() == .OK, let url = panel.url else {
            exportMessage = InsightsMath.telemetryExportMessage(.cancelled)
            return
        }
        do {
            try Data(csv().utf8).write(to: url)
            exportMessage = InsightsMath.telemetryExportMessage(.saved(url.lastPathComponent))
        } catch {
            exportMessage = InsightsMath.telemetryExportMessage(.failed(ExportFailure.classify(error)))
        }
    }
}

/// Plugged-in against on-battery time as one split bar, with the time at or above the limit
/// marked inside the plugged-in share. Hours that were not recorded are not drawn. The
/// above-limit share is striped as well as coloured, and the legend names every part.
struct ExposureSplitBar: View {
    var plugged: Double
    var battery: Double
    var high: Double
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.cardHue) private var cardHue
    static let gap: CGFloat = 2

    struct Segments: Equatable {
        var plugged: CGFloat
        var high: CGFloat
        var gap: CGFloat
        var battery: CGFloat
    }
    /// Widths of the parts for a bar `width` wide. Negative or non-finite hours count as zero,
    /// time above the limit never exceeds plugged-in time, and the parts (plus the gap drawn
    /// between two non-empty sides) never add up to more than the bar.
    static func segments(plugged: Double, battery: Double, high: Double, width: CGFloat, gap: CGFloat = gap) -> Segments {
        func clean(_ x: Double) -> Double { x.isFinite && x > 0 ? x : 0 }
        let plugged = clean(plugged), battery = clean(battery), high = min(clean(high), plugged)
        let width = width.isFinite ? max(0, width) : 0
        let total = plugged + battery
        guard total > 0, total.isFinite, width > 0 else { return Segments(plugged: 0, high: 0, gap: 0, battery: 0) }
        func split(gap: CGFloat) -> Segments {
            let available = width - gap
            let pluggedWidth = min(available, max(0, available * CGFloat(plugged / total)))
            let batteryWidth = max(0, available - pluggedWidth)
            let highWidth = plugged > 0 ? min(pluggedWidth, max(0, pluggedWidth * CGFloat(high / plugged))) : 0
            return Segments(plugged: pluggedWidth, high: highWidth, gap: gap, battery: batteryWidth)
        }
        let gap = plugged > 0 && battery > 0 ? min(max(0, gap.isFinite ? gap : 0), width) : 0
        let parts = split(gap: gap)
        // A side too small to have any width gets no gap either, so the bar has no stray notch.
        return gap > 0 && (parts.plugged <= 0 || parts.battery <= 0) ? split(gap: 0) : parts
    }

    static func hours(_ value: Double, locale: Locale = CopyText.locale) -> String { value.isFinite && value >= 0 ? DisplayFormat.hours(value, locale: locale) : "—" }
    static func percent(_ value: Double) -> String { value.isFinite ? DisplayFormat.percent(min(100, max(0, value))) : "—" }

    var body: some View {
        let dark = colorScheme == .dark
        let background = Contrast.cardBackground(hue: cardHue, dark: dark)
        let pluggedColor = Contrast.readable(Contrast.RGB(Hue.adapter), on: background, minimum: Contrast.graphic, dark: dark).color
        let batteryColor = Contrast.readable(Contrast.RGB(Hue.time), on: background, minimum: Contrast.graphic, dark: dark).color
        let highColor = Contrast.readable(Contrast.RGB(Hue.heat), on: background, minimum: Contrast.graphic, dark: dark).color
        let muted = Contrast.muted(on: background, dark: dark).color
        VStack(alignment: .leading, spacing: 6) {
            GeometryReader { proxy in
                let parts = Self.segments(plugged: plugged, battery: battery, high: high, width: proxy.size.width)
                HStack(spacing: parts.gap) {
                    if parts.plugged > 0 {
                        ZStack(alignment: .trailing) {
                            Rectangle().fill(pluggedColor)
                            if parts.high > 0 {
                                Rectangle().fill(highColor).overlay(Stripes().stroke(Color.white.opacity(0.55), lineWidth: 1.5)).clipped()
                                    .frame(width: parts.high)
                            }
                        }
                        .frame(width: parts.plugged)
                    }
                    if parts.battery > 0 { Rectangle().fill(batteryColor).frame(width: parts.battery) }
                }
                .frame(width: proxy.size.width, alignment: .leading)
                .clipShape(Capsule())
                .background(Capsule().fill(DS.insetFill(dark: dark)))
            }
            .frame(height: 8)
            .accessibilityHidden(true)
            HStack(spacing: DS.Space.m) {
                legend(AppText.Insights.pluggedIn, pluggedColor, striped: false, text: muted)
                legend(AppText.Insights.atOrAboveLimit, highColor, striped: true, text: muted)
                legend(AppText.Insights.onBattery, batteryColor, striped: false, text: muted)
            }
            .accessibilityHidden(true)
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(AppText.Insights.timeToday)
        .accessibilityValue(AppText.Insights.exposureAccessibility(plugged: Self.spoken(plugged), high: Self.spoken(min(high, plugged)), battery: Self.spoken(battery)))
    }
    static func spoken(_ value: Double, locale: Locale = CopyText.locale) -> String {
        // Whole-word spoken duration in the copy language ("6 hours 30 minutes" / "6 horas e 30
        // minutos"), never a raw " hours" suffix or the system locale.
        value.isFinite && value >= 0 ? DisplayFormat.spokenDuration(minutes: Int((value * 60).rounded()), locale: locale) : AppText.Insights.notRecorded
    }
    private func legend(_ title: String, _ color: Color, striped: Bool, text: Color) -> some View {
        HStack(spacing: DS.Space.xs) {
            RoundedRectangle(cornerRadius: DS.Radius.micro).fill(color)
                .overlay { if striped { Stripes().stroke(Color.white.opacity(0.6), lineWidth: 1).clipShape(RoundedRectangle(cornerRadius: DS.Radius.micro)) } }
                .frame(width: 10, height: 8)
            Text(title).dsFont(style: .caption2).foregroundStyle(text)
        }
    }
}

/// Diagonal hatching, so a striped part reads differently from a solid one without colour.
struct Stripes: Shape {
    var spacing: CGFloat = 4
    func path(in rect: CGRect) -> Path {
        var path = Path()
        var x = rect.minX - rect.height
        while x < rect.maxX {
            path.move(to: CGPoint(x: x, y: rect.maxY))
            path.addLine(to: CGPoint(x: x + rect.height, y: rect.minY))
            x += spacing
        }
        return path
    }
}
