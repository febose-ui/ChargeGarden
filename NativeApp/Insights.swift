import Foundation
import OSLog
import SwiftUI
import UniformTypeIdentifiers

// Battery Insights: everything here is derived from recorded data — the day of telemetry samples
// the app already keeps, plus one small per-day row this module starts collecting now. No value
// is invented: not enough data is a displayed state, not a guess.

// MARK: - Long-term daily record

/// One row per day: the long-term record behind the health and cycle estimates. The latest
/// reading of the day wins, so the row always reflects what the battery reported today.
struct DailyStat: Codable, Equatable, Identifiable {
    var day: String
    var health: Double
    /// Maximum capacity in mAh — the most granular Apple-reported wear figure (health % is
    /// whole-percent quantized and moves too slowly to trend over weeks).
    var capacity: Int
    var cycles: Int
    var designCapacity: Int
    var id: String { day }
}

@MainActor final class DailyStatsStore: ObservableObject {
    @Published private(set) var entries: [DailyStat] = []
    private let url: URL
    private var pendingSave = false
    private var lastSaveAttempt = Date.distantPast
    private static let log = Logger(subsystem: "local.chargegarden.app", category: "daily-history")
    init(url: URL = FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Library/Application Support/ChargeGarden/daily-stats.json")) {
        self.url = url
        if let data = try? Data(contentsOf: url), let saved = try? JSONDecoder().decode([DailyStat].self, from: data) {
            entries = saved.sorted { $0.day < $1.day }
        }
    }
    /// Records today's row and retries a pending write after a transient failure.
    func record(_ battery: BatterySnapshot, now: Date = Date()) {
        guard battery.available else { return }
        let key = Self.dayKey(now)
        let capacity = battery.rawMaximumCapacity > 0 ? battery.rawMaximumCapacity : battery.capacity
        let row = DailyStat(day: key, health: Double(battery.maximumHealth), capacity: capacity, cycles: battery.cycles, designCapacity: battery.design)
        let existingIndex = entries.lastIndex { $0.day == key }
        if let existingIndex, entries[existingIndex] == row {
            if pendingSave && (now < lastSaveAttempt || now.timeIntervalSince(lastSaveAttempt) >= 60) {
                flush(now: now)
            }
            return
        }
        var updated = entries
        if let index = existingIndex {
            updated[index] = row
        } else {
            updated.append(row)
        }
        // Keep two years; the projections need a few weeks, not a decade.
        if updated.count > 730 { updated.removeFirst(updated.count - 730) }
        // Day order follows the calendar even if the clock ever moves backwards
        // (manual change, timezone travel): the trends read first/last as oldest/newest.
        updated.sort { $0.day < $1.day }
        guard updated != entries else { return }
        entries = updated
        pendingSave = true
        flush(now: now)
    }
    func flush(now: Date = Date()) {
        guard pendingSave else { return }
        lastSaveAttempt = now
        do {
            let data = try JSONEncoder().encode(entries)
            try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
            try data.write(to: url, options: .atomic)
            pendingSave = false
        } catch {
            Self.log.error("Could not save daily battery history: \(error.localizedDescription, privacy: .private)")
        }
    }
    static func dayKey(_ date: Date) -> String { dayFormatter.string(from: date) }
    static func date(fromDayKey key: String) -> Date? { dayFormatter.date(from: key) }
    private static let dayFormatter: DateFormatter = {
        let formatter = DateFormatter()
        formatter.dateFormat = "yyyy-MM-dd"
        formatter.locale = Locale(identifier: "en_US_POSIX")
        return formatter
    }()
}

// MARK: - Pure analysis

enum InsightsMath {
    /// plugged state for one point: the recorded flag when present (samples before this field
    /// existed), otherwise inferred from charge power — 0 W stays unknown, never guessed.
    static func plugState(_ point: TelemetryPoint) -> Bool? {
        if let plugged = point.plugged { return plugged }
        if point.batteryWatts > 1 { return true }
        if point.batteryWatts < -1 { return false }
        return nil
    }

    // MARK: Charging exposure

    struct Exposure: Equatable {
        var hoursPlugged = 0.0
        var hoursOnBattery = 0.0
        /// Time at or above the charge limit — the level that actually drives cell aging.
        var hoursAtOrAboveLimit = 0.0
        var averageLevel = 0.0
        /// How much wall-clock the plugged/battery split could actually account for.
        var recordedHours = 0.0
    }
    /// Time-weighted charging exposure over the recorded window. Readings more than `gap`
    /// apart mean the app was closed or the Mac asleep — that interval is unknown and
    /// contributes nothing, so `recordedHours` says how much wall-clock the split covers.
    static func exposure(_ points: [TelemetryPoint], limit: Double, now: Date, gap: TimeInterval = 900) -> Exposure? {
        guard points.count > 1 else { return nil }
        var result = Exposure(), levelWeight = 0.0, levelSum = 0.0
        for pair in zip(points, points.dropFirst()) {
            let duration = pair.1.time.timeIntervalSince(pair.0.time)
            guard duration > 0, duration <= gap else { continue }
            levelSum += pair.0.percent * duration; levelWeight += duration
            if pair.0.percent >= limit - 0.5 { result.hoursAtOrAboveLimit += duration }
            guard let state = plugState(pair.0) else { continue }
            if state { result.hoursPlugged += duration } else { result.hoursOnBattery += duration }
            result.recordedHours += duration
        }
        guard levelWeight > 0 else { return nil }
        result.averageLevel = levelSum / levelWeight
        result.hoursPlugged /= 3600; result.hoursOnBattery /= 3600; result.hoursAtOrAboveLimit /= 3600; result.recordedHours /= 3600
        guard result.recordedHours >= 0.25 else { return nil }
        return result
    }

    // MARK: Charging sessions

    struct ChargingSession: Equatable, Identifiable {
        var start: Date
        var end: Date?
        var startPercent: Double
        var endPercent: Double?
        var averageChargeWatts: Double?
        var gainedPercent: Double? { endPercent.map { ($0 - startPercent).rounded(.up) } }
        var id: Date { start }
    }
    /// Plug/unplug transitions from the recorded day, newest first. A session still open at the
    /// last sample ends there (charging now). A gap longer than 15 minutes (app closed or
    /// asleep) closes a session at its last seen point, so no session absorbs unknown
    /// wall-clock as charging time.
    static func sessions(_ points: [TelemetryPoint], limit: Int = 20) -> [ChargingSession] {
        var found: [ChargingSession] = []
        var current: ChargingSession?
        var wattsSum = 0.0, wattsCount = 0
        var last: Bool?
        var lastTime: Date?
        for point in points {
            guard let state = plugState(point) else { continue }
            let gapped = lastTime.map { point.time.timeIntervalSince($0) > 900 } ?? false
            if gapped, var session = current {
                session.end = lastTime
                session.averageChargeWatts = wattsCount > 0 ? wattsSum / Double(wattsCount) : nil
                found.append(session)
                current = nil
                last = nil // the transition logic below opens a fresh session if still plugged
            }
            if state != last {
                if var session = current {
                    if !state { session.end = point.time }
                    session.averageChargeWatts = wattsCount > 0 ? wattsSum / Double(wattsCount) : nil
                    found.append(session)
                    current = nil
                }
                if state {
                    current = ChargingSession(start: point.time, end: nil, startPercent: point.percent, endPercent: nil, averageChargeWatts: nil)
                    wattsSum = 0; wattsCount = 0
                }
            }
            if state {
                if point.batteryWatts > 1 { wattsSum += point.batteryWatts; wattsCount += 1 }
                if var session = current {
                    session.endPercent = point.percent
                    current = session
                }
            }
            last = state
            lastTime = point.time
        }
        if var session = current {
            session.averageChargeWatts = wattsCount > 0 ? wattsSum / Double(wattsCount) : nil
            found.append(session)
        }
        return Array(found.suffix(limit).reversed())
    }

    // MARK: Long-term trends

    /// Least-squares slope of value over day number; nil without at least two distinct days.
    static func fitSlope(_ values: [(day: Double, value: Double)]) -> Double? {
        guard values.count >= 2 else { return nil }
        let count = Double(values.count)
        let sumX = values.reduce(0) { $0 + $1.day }, sumY = values.reduce(0) { $0 + $1.value }
        let sumXY = values.reduce(0) { $0 + $1.day * $1.value }, sumXX = values.reduce(0) { $0 + $1.day * $1.day }
        let denominator = count * sumXX - sumX * sumX
        guard denominator != 0 else { return nil }
        return (count * sumXY - sumX * sumY) / denominator
    }

    struct CapacityTrend: Equatable {
        /// mAh lost per day at the recent rate; 0 when capacity has not declined yet.
        var mAhPerDay = 0.0
        var dateAt80Percent: Date?
        /// The honest state shown instead of a number when the record can't support one.
        var reason: String?
    }
    /// Capacity decline projection. Needs three weeks of rows and an actual decline: a flat or
    /// rising fit is reported as such, never extrapolated to an invented date.
    static func capacityTrend(_ entries: [DailyStat], now: Date) -> CapacityTrend {
        guard entries.count >= 21 else { return CapacityTrend(mAhPerDay: 0, dateAt80Percent: nil, reason: "Collecting — \(entries.count) of 21 days recorded.") }
        let days = entries.enumerated().map { (day: Double($0.offset), value: Double($0.element.capacity)) }
        guard let slope = fitSlope(days) else { return CapacityTrend(reason: "Not enough distinct days yet.") }
        guard slope < 0 else { return CapacityTrend(mAhPerDay: 0, dateAt80Percent: nil, reason: "Capacity has not declined in the recorded window.") }
        let latest = entries.last!
        guard latest.designCapacity > 0 else { return CapacityTrend(reason: "Design capacity is unavailable.") }
        let threshold = 0.8 * Double(latest.designCapacity)
        let remaining = Double(latest.capacity) - threshold
        guard remaining > 0 else { return CapacityTrend(mAhPerDay: -slope, dateAt80Percent: nil, reason: "Capacity is already below 80% of design.") }
        let daysLeft = remaining / -slope
        return CapacityTrend(mAhPerDay: -slope, dateAt80Percent: now.addingTimeInterval(daysLeft * 86400), reason: nil)
    }

    struct CycleTrend: Equatable {
        var cyclesPerDay = 0.0
        var dateNextHundred: Date?
        var dateAtThousand: Date?
        var reason: String?
    }
    /// Cycle accumulation at the recent rate: the next 100-cycle milestone and 1000 cycles.
    static func cycleTrend(_ entries: [DailyStat], now: Date) -> CycleTrend {
        guard entries.count >= 14 else { return CycleTrend(reason: "Collecting — \(entries.count) of 14 days recorded.") }
        guard let first = entries.first, let last = entries.last, last.cycles > first.cycles else {
            return CycleTrend(reason: "No new cycles in the recorded window.")
        }
        let span = max(1, Double(entries.count - 1))
        let perDay = Double(last.cycles - first.cycles) / span
        let nextHundred = (Int(ceil(Double(last.cycles) / 100))) * 100
        return CycleTrend(cyclesPerDay: perDay,
                          dateNextHundred: now.addingTimeInterval(Double(nextHundred - last.cycles) / perDay * 86400),
                          dateAtThousand: last.cycles < 1000 ? now.addingTimeInterval(Double(1000 - last.cycles) / perDay * 86400) : nil,
                          reason: nil)
    }

    // MARK: Charge-before planner

    /// Average charging rate in %/hour over the recorded window, from real charge-power samples.
    /// nil without enough charging samples or a readable battery — the planner then says so.
    static func measuredChargeRate(_ points: [TelemetryPoint], capacity: Int, voltage: Double, window: TimeInterval, now: Date) -> Double? {
        guard capacity > 0, voltage > 0 else { return nil }
        let cutoff = now.addingTimeInterval(-window)
        // The whole window, not a point cap: at the visible sampling rate a 300-point suffix
        // covers only ~50 minutes of a promised three-hour window. History is compacted, so
        // this scan stays a few hundred points.
        let charging = points.filter { $0.time >= cutoff && $0.batteryWatts > 1 }
        guard charging.count >= 6 else { return nil }
        let averageWatts = charging.reduce(0.0) { $0 + $1.batteryWatts } / Double(charging.count)
        // Full-cell energy is capacity(Ah) × voltage(V) watt-hours; percent per hour is
        // watts divided by that, times 100.
        return averageWatts / (Double(capacity) / 1000 * voltage) * 100
    }

    struct ChargePlan: Equatable {
        /// When to begin the one-shot Top Up.
        var start: Date
        var hoursNeeded: Double
        /// False means even starting now misses the deadline; the plan still starts now.
        var meetsDeadline: Bool
    }
    /// Plans a one-shot Top Up that reaches `target` by `deadline`, using the measured rate
    /// plus a safety margin. nil when a plan is impossible (no measured rate, or already there).
    static func chargePlan(currentPercent: Double, target: Double, by deadline: Date, ratePercentPerHour: Double?, safety: TimeInterval = 20 * 60, now: Date = Date()) -> ChargePlan? {
        guard target - currentPercent > 0.5, deadline > now else { return nil }
        guard let rate = ratePercentPerHour, rate > 0.5 else { return nil }
        let hoursNeeded = (target - currentPercent) / rate
        let latestStart = deadline.addingTimeInterval(-safety).addingTimeInterval(-hoursNeeded * 3600)
        return latestStart > now
            ? ChargePlan(start: latestStart, hoursNeeded: hoursNeeded, meetsDeadline: true)
            : ChargePlan(start: now, hoursNeeded: hoursNeeded, meetsDeadline: false)
    }

    // MARK: CSV export

    /// CSV numbers must stay machine-stable: String(format:) follows the user's locale for %f,
    /// which turns decimals into commas on many locales and corrupts the fields. Pin POSIX.
    private static let csvLocale = Locale(identifier: "en_US_POSIX")

    static func telemetryCSV(_ points: [TelemetryPoint]) -> String {
        let formatter = ISO8601DateFormatter()
        var rows = ["time,percent,temperature_c,charge_watts,system_watts,plugged,health_percent,cycles"]
        for point in points {
            let plugged = point.plugged.map { $0 ? "1" : "0" } ?? ""
            rows.append([formatter.string(from: point.time), String(format: "%.1f", locale: csvLocale, point.percent), point.temperature.map { String(format: "%.1f", locale: csvLocale, $0) } ?? "",
                         String(format: "%.2f", locale: csvLocale, point.batteryWatts), point.systemWatts.map { String(format: "%.2f", locale: csvLocale, $0) } ?? "", plugged,
                         String(format: "%.0f", locale: csvLocale, point.health), point.cycles.map(String.init) ?? ""].joined(separator: ","))
        }
        return rows.joined(separator: "\n") + "\n"
    }

    static func dailyCSV(_ entries: [DailyStat]) -> String {
        var rows = ["day,health_percent,max_capacity_mah,cycles,design_capacity_mah"]
        for entry in entries {
            rows.append("\(entry.day),\(String(format: "%.0f", locale: csvLocale, entry.health)),\(entry.capacity),\(entry.cycles),\(entry.designCapacity)")
        }
        return rows.joined(separator: "\n") + "\n"
    }
}

// MARK: - Insights page

struct InsightsPage: View {
    @ObservedObject var model: BatteryModel
    // The cards read recorded history, not live battery fields: observe the stores directly
    // (the pattern TelemetryGraph uses) so a new sample or daily row re-renders this page even
    // when nothing on the model itself changed.
    @ObservedObject private var history: TelemetryHistory
    @ObservedObject private var daily: DailyStatsStore
    @State private var deadline = Date().addingTimeInterval(8 * 3600)
    @State private var exportResult = ""

    init(model: BatteryModel) {
        self.model = model
        self.history = model.telemetry
        self.daily = model.dailyStats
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
        CareCard(title: "Charging Today", symbol: "bolt.horizontal") {
            let exposure = InsightsMath.exposure(history.points, limit: chargeLimit, now: Date())
            if let exposure {
                let recorded = exposure.recordedHours
                Grid(alignment: .leading, horizontalSpacing: 24, verticalSpacing: 6) {
                    GridRow { Text("Plugged in").foregroundStyle(.secondary); Text(String(format: "%.1f h", exposure.hoursPlugged)) }
                    GridRow { Text("On battery").foregroundStyle(.secondary); Text(String(format: "%.1f h", exposure.hoursOnBattery)) }
                    GridRow { Text("At or above \(Int(chargeLimit.rounded()))%").foregroundStyle(.secondary); Text(String(format: "%.1f h", exposure.hoursAtOrAboveLimit)) }
                    GridRow { Text("Average level").foregroundStyle(.secondary); Text(String(format: "%.0f%%", exposure.averageLevel)) }
                }.font(.callout)
                Text("From \(String(format: "%.1f", recorded)) h of recorded readings. Time at high charge — not cycle count — is what ages a battery; the sailing band and a lower limit keep this number down.")
                    .font(.caption).foregroundStyle(.secondary)
            } else {
                Text("No readings recorded in the last day yet. The insight fills in as ChargeGarden runs.").font(.caption).foregroundStyle(.secondary)
            }
            Divider()
            Text("Sessions (last day, newest first)").font(.subheadline.weight(.semibold))
            let list = Array(InsightsMath.sessions(history.points).prefix(6))
            if list.isEmpty {
                Text("No charging session recorded yet.").font(.caption).foregroundStyle(.secondary)
            } else {
                ForEach(Array(list)) { session in
                    HStack {
                        Text(Self.timeRange(session)).monospacedDigit()
                        Spacer()
                        if let gained = session.gainedPercent { Text("+\(Int(gained))%").foregroundStyle(model.accentColor) }
                        if let watts = session.averageChargeWatts { Text(String(format: "%.0f W", watts)).foregroundStyle(.secondary) }
                    }.font(.callout)
                }
            }
        }
    }

    static func timeRange(_ session: InsightsMath.ChargingSession) -> String {
        Self.clockFormatter.string(from: session.start) + (session.end.map { "–" + Self.clockFormatter.string(from: $0) } ?? "–now")
    }
    private static let clockFormatter: DateFormatter = {
        let formatter = DateFormatter()
        formatter.dateFormat = "HH:mm"
        return formatter
    }()

    private var trendCard: some View {
        CareCard(title: "Battery Health Trend", symbol: "chart.line.uptrend.xyaxis") {
            let entries = daily.entries
            if entries.count >= 2 {
                let samples = entries.compactMap { entry -> ChartSample? in
                    guard let day = DailyStatsStore.date(fromDayKey: entry.day) else { return nil }
                    return ChartSample(time: day, value: Double(entry.capacity))
                }
                if samples.count >= 2 {
                    TelemetryChart(samples: samples, title: "Max capacity (mAh)", color: model.accentColor).equatable()
                }
            } else {
                Text("Recording one row per day — the trend starts after a few days.").font(.caption).foregroundStyle(.secondary)
            }
            let capacity = InsightsMath.capacityTrend(entries, now: Date())
            if let date = capacity.dateAt80Percent {
                Text(String(format: "Recent decline: %.0f mAh/day. At that rate the battery reaches 80%% of design around %@. A trend from your recent rates, not a guarantee — wear is not linear.", capacity.mAhPerDay, date.formatted(date: .abbreviated, time: .omitted))).font(.caption).foregroundStyle(.secondary)
            } else if let reason = capacity.reason {
                Text(reason + " Capacity: \(entries.last.map { "\($0.capacity) mAh (\(Int($0.health))%)" } ?? "unavailable").").font(.caption).foregroundStyle(.secondary)
            }
            let cycles = InsightsMath.cycleTrend(entries, now: Date())
            if let date = cycles.dateNextHundred {
                Text(String(format: "Cycles: %d (rate %.2f/day) — the next 100-cycle milestone lands around %@.", entries.last?.cycles ?? 0, cycles.cyclesPerDay, date.formatted(date: .abbreviated, time: .omitted))).font(.caption).foregroundStyle(.secondary)
            } else if let reason = cycles.reason {
                Text(reason + " Cycles: \(entries.last?.cycles ?? model.battery.cycles).").font(.caption).foregroundStyle(.secondary)
            }
        }
    }

    private var plannerCard: some View {
        CareCard(title: "Charge Before…", symbol: "alarm") {
            DatePicker("Be fully charged by", selection: $deadline, in: Date()...Date().addingTimeInterval(48 * 3600))
            let rate = InsightsMath.measuredChargeRate(history.points, capacity: model.battery.capacity, voltage: model.battery.voltage, window: 3 * 3600, now: Date())
            let plan = InsightsMath.chargePlan(currentPercent: Double(model.battery.percent), target: 100, by: deadline, ratePercentPerHour: rate)
            if model.battery.percent >= 99 {
                Text("The battery is already fully charged.").font(.caption).foregroundStyle(.secondary)
            } else if rate == nil {
                Text("No measured charging rate yet — plug in and charge for a while, then come back to plan a timed full charge.").font(.caption).foregroundStyle(.secondary)
            } else if let rate, let plan {
                Text(String(format: "Your recent charging rate is %.0f%%/hour. Charging %.0f%% takes about %.1f h — start a one-shot Top Up at %@.", rate, 100 - Double(model.battery.percent), plan.hoursNeeded, plan.start.formatted(date: .abbreviated, time: .shortened)))
                    .font(.caption).foregroundStyle(.secondary)
                if !plan.meetsDeadline { Text("Starting now still misses that time — the plan begins immediately.").font(.caption).foregroundStyle(.orange) }
                Button("Schedule One-Shot Top Up") {
                    var task = ScheduledTask()
                    task.name = "Top up before " + deadline.formatted(date: .abbreviated, time: .shortened)
                    task.action = .topUp
                    task.start = plan.start
                    task.repeatRule = .once
                    model.saveSchedule(task)
                    model.message = "Scheduled: Top Up at " + plan.start.formatted(date: .abbreviated, time: .shortened) + ". It charges to 100% and holds until you unplug."
                    model.selectedTab = "schedule"
                }.disabled(!model.ready || model.busy || model.calibrationActive)
                Text("The Top Up holds 100% until you unplug, then your \(Int(chargeLimit.rounded()))% limit returns. The estimate needs the Mac to stay plugged in from the start time.").font(.caption2).foregroundStyle(.secondary)
            } else {
                // A measured rate exists but no plan could be made — a deadline in the past
                // (the picker's range clamps new choices, but a page left open across midnight
                // keeps its old value). Never a silent dead end.
                Text("That time has already passed — pick a time within the next 48 hours to plan a full charge.").font(.caption).foregroundStyle(.secondary)
            }
        }
    }

    private var exportCard: some View {
        CareCard(title: "Export", symbol: "square.and.arrow.up") {
            Text("Your recorded data, as plain CSV.").font(.caption).foregroundStyle(.secondary)
            HStack {
                Button("Telemetry (last day)…") { export(csv: InsightsMath.telemetryCSV(history.points), suggested: "chargegarden-telemetry.csv") }
                Button("Daily history…") { export(csv: InsightsMath.dailyCSV(daily.entries), suggested: "chargegarden-daily.csv") }
            }
            if !exportResult.isEmpty { Text(exportResult).font(.caption).foregroundStyle(.secondary) }
        }
    }

    private func export(csv: String, suggested: String) {
        let panel = NSSavePanel()
        panel.nameFieldStringValue = suggested
        panel.allowedContentTypes = [.commaSeparatedText]
        guard panel.runModal() == .OK, let url = panel.url else { return }
        do { try Data(csv.utf8).write(to: url); exportResult = "Saved " + url.lastPathComponent }
        catch { exportResult = "Could not save: " + error.localizedDescription }
    }
}
