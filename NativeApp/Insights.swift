import Foundation
import OSLog
import SwiftUI
import UniformTypeIdentifiers
// MARK: - Insights page

struct InsightsPage: View {
    @ObservedObject var model: BatteryModel
    // The cards read recorded history, not live battery fields: observe the stores directly
    // (the pattern TelemetryGraph uses) so a new sample or daily row re-renders this page even
    // when nothing on the model itself changed.
    @ObservedObject private var history: TelemetryHistory
    @ObservedObject private var daily: DailyStatsStore
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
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
            if history.loadFailed || daily.loadFailed { persistenceWarning }
            exposureCard
            trendCard
            plannerCard
            exportCard
        }
    }

    private var persistenceWarning: some View {
        HStack(alignment: .top, spacing: DS.Space.s) {
            Image(systemName: "exclamationmark.triangle.fill")
                .readableForeground(.orange)
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: DS.Space.xs) {
                Text(AppText.Insights.recordedHistoryCouldNotBeRead).dsFont(style: .callout, weight: .semibold)
                Text(AppText.Insights.recordedHistoryReadFailureDetail).dsFont(style: .caption).foregroundStyle(.secondary)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(DS.Space.m)
        .cardSurface(hue: .orange)
        .accessibilityElement(children: .combine)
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
                               summaryValueText: { DisplayFormat.milliampHours(Int($0.rounded())) },
                               typeSize: dynamicTypeSize, accessibilityUnit: "mAh").equatable()
            } else if entries.isEmpty {
                EmptyState(symbol: "chart.line.uptrend.xyaxis", message: AppText.Insights.recordingOneRowPerDay, hint: AppText.Insights.theTrendStartsAfterAFewDays)
            } else {
                EmptyState(symbol: "chart.line.uptrend.xyaxis", message: AppText.Insights.waitingForASecondMeasuredCapacityDay, hint: AppText.Insights.partialReadingsStayBlankAndAreNever)
            }
            Text(AppText.Insights.capacityChange).dsFont(style: .caption, weight: .semibold).foregroundStyle(.secondary)
            ViewThatFits(in: .horizontal) {
                HStack(spacing: DS.Space.s) {
                    ForEach([30, 90, 365], id: \.self) { window in
                        healthWindowTile(entries, window: window)
                    }
                }
                VStack(alignment: .leading, spacing: DS.Space.s) {
                    ForEach([30, 90, 365], id: \.self) { window in
                        healthWindowTile(entries, window: window)
                    }
                }
            }
            let capacity = InsightsMath.capacityTrend(entries, now: model.now())
            if let date = capacity.dateAt80Percent {
                Text(AppText.Insights.capacityDecline(mAhPerDay: capacity.mAhPerDay, date: date, measuredDays: capacity.measuredDays, spanDays: capacity.spanDays)).dsFont(style: .caption).foregroundStyle(.secondary)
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
                Text(AppText.Insights.cyclesMilestone(latestCycles: latestCycles ?? 0, ratePerDay: cycles.cyclesPerDay, date: date, measuredDays: cycles.measuredDays, spanDays: cycles.spanDays)).dsFont(style: .caption).foregroundStyle(.secondary)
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
                Text(AppText.Insights.capacityWindowDelta(mAh: delta, percent: percent)).dsFont(size: DS.Font.popoverValueSize, weight: .bold, design: .rounded)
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
            ScaledDatePicker(title: AppText.Insights.beFullyChargedBy, selection: $deadline, range: model.now()...model.now().addingTimeInterval(48 * 3600))
            let rate = InsightsMath.measuredChargeRate(history.points, capacity: model.battery.capacity, voltage: model.battery.voltage, window: 3 * 3600, now: model.now())
            let plan = InsightsMath.chargePlan(currentPercent: Double(model.battery.percent), target: 100, by: deadline, ratePercentPerHour: rate)
            if model.battery.percent >= 99 {
                EmptyState(symbol: "checkmark.circle", message: AppText.Insights.theBatteryIsAlreadyFullyCharged)
            } else if rate == nil {
                EmptyState(symbol: "alarm", message: AppText.Insights.noMeasuredChargingRateYet, hint: AppText.Insights.plugInAndChargeForAWhile)
            } else if let rate, let plan {
                Text(AppText.Insights.chargePlanSummary(rate: rate, neededPercent: 100 - Double(model.battery.percent), hoursNeeded: plan.hoursNeeded, start: plan.start, windowMinutes: 180))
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
