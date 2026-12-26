import Foundation
import OSLog
import SwiftUI
import UniformTypeIdentifiers

// MARK: - Pure analysis

enum InsightsMath {
    /// plugged state for one point: the recorded flag when present (samples before this field
    /// existed), otherwise inferred from charge power — 0 W stays unknown, never guessed.
    static func plugState(_ point: TelemetryPoint) -> Bool? {
        if let plugged = point.plugged { return plugged }
        guard let watts = point.measuredBatteryWatts else { return nil }
        if watts > 1 { return true }
        if watts < -1 { return false }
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
    /// An interval that reaches past `now` (a clock jump left future rows in history) is
    /// counted only up to `now`; the gap test still uses the raw span between samples.
    static func exposure(_ points: [TelemetryPoint], limit: Double, now: Date, gap: TimeInterval = 900) -> Exposure? {
        guard points.count > 1 else { return nil }
        let ordered = TelemetryChronology.normalized(points)
        var result = Exposure(), levelWeight = 0.0, levelSum = 0.0
        for pair in zip(ordered, ordered.dropFirst()) {
            let raw = pair.1.time.timeIntervalSince(pair.0.time)
            guard raw > 0, raw <= gap else { continue }
            let duration = min(raw, now.timeIntervalSince(pair.0.time))
            guard duration > 0, let level = pair.0.measuredPercent else { continue }
            levelSum += level * duration; levelWeight += duration
            if level >= limit - 0.5 { result.hoursAtOrAboveLimit += duration }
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
    /// wall-clock as charging time. Samples after `now` (a clock jump) are ignored.
    static func sessions(_ points: [TelemetryPoint], limit: Int = 20, now: Date = .distantFuture) -> [ChargingSession] {
        let ordered = TelemetryChronology.normalized(points)
        var found: [ChargingSession] = []
        var current: ChargingSession?
        var wattsSum = 0.0, wattsCount = 0
        var last: Bool?
        var lastTime: Date?
        for point in ordered {
            guard point.time <= now else { break }
            // Session copy carries exact start/end percentages. A corrupt level cannot become
            // NaN/negative precision there; the interval is absent evidence rather than zero.
            guard let measuredPercent = point.measuredPercent, let state = plugState(point) else { continue }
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
                    current = ChargingSession(start: point.time, end: nil, startPercent: measuredPercent, endPercent: nil, averageChargeWatts: nil)
                    wattsSum = 0; wattsCount = 0
                }
            }
            if state {
                if let watts = point.measuredBatteryWatts, watts > 1 { wattsSum += watts; wattsCount += 1 }
                if var session = current {
                    session.endPercent = measuredPercent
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

    /// Why a trend can't project yet, typed so the view never parses copy: the Portuguese UI
    /// otherwise matched a translated prefix against an English sentence and silently lost the
    /// progress bar. Copy resolution lives in AppText.Insights.trendReason.
    enum TrendReason: Equatable {
        case collecting(done: Int, total: Int)
        case notEnoughDistinctDays
        case capacityNotDeclined
        case designUnavailable
        case alreadyBelow80
        case noNewCycles
    }

    struct CapacityTrend: Equatable {
        /// mAh lost per day at the recent rate; 0 when capacity has not declined yet.
        var mAhPerDay = 0.0
        var dateAt80Percent: Date?
        /// The honest state shown instead of a number when the record can't support one.
        var reason: TrendReason?
        /// Evidence behind the projection, shown in copy rather than hidden behind "recent".
        var measuredDays = 0
        var spanDays = 0
    }
    /// Capacity decline projection. Needs three weeks of measured capacity days and an actual
    /// decline: a flat or rising fit is reported as such, never extrapolated to an invented date.
    /// Partial rows and carried placeholders never enter the fit.
    static func capacityTrend(_ entries: [DailyStat], now: Date) -> CapacityTrend {
        let measured = entries.compactMap { entry -> (key: String, value: Double, design: Int?)? in
            guard let capacity = entry.measuredCapacity else { return nil }
            return (entry.day, Double(capacity), entry.measuredDesignCapacity)
        }.sorted { $0.key < $1.key }
        let evidenceSpanDays: Int
        if let first = measured.first, let last = measured.last {
            evidenceSpanDays = max(0, DailyStat.dayOffset(last.key, from: first.key) ?? 0)
        } else {
            evidenceSpanDays = 0
        }
        guard measured.count >= 21 else {
            return CapacityTrend(mAhPerDay: 0, dateAt80Percent: nil, reason: .collecting(done: measured.count, total: 21), measuredDays: measured.count, spanDays: evidenceSpanDays)
        }
        guard let firstKey = measured.first?.key else { return CapacityTrend(reason: .notEnoughDistinctDays, measuredDays: measured.count, spanDays: evidenceSpanDays) }
        let days = measured.compactMap { item -> (day: Double, value: Double)? in
            guard let offset = DailyStat.dayOffset(item.key, from: firstKey) else { return nil }
            return (Double(offset), item.value)
        }
        guard let slope = fitSlope(days) else { return CapacityTrend(reason: .notEnoughDistinctDays, measuredDays: measured.count, spanDays: evidenceSpanDays) }
        guard slope < 0 else { return CapacityTrend(mAhPerDay: 0, dateAt80Percent: nil, reason: .capacityNotDeclined, measuredDays: measured.count, spanDays: evidenceSpanDays) }
        guard let latest = measured.last else { return CapacityTrend(reason: .notEnoughDistinctDays, measuredDays: measured.count, spanDays: evidenceSpanDays) }
        // Design capacity is a fixed battery property: use the latest measured value, even when
        // the latest capacity day itself could not report it.
        guard let design = measured.last(where: { ($0.design ?? 0) > 0 })?.design else { return CapacityTrend(mAhPerDay: -slope, reason: .designUnavailable, measuredDays: measured.count, spanDays: evidenceSpanDays) }
        let threshold = 0.8 * Double(design)
        let remaining = latest.value - threshold
        guard remaining > 0 else { return CapacityTrend(mAhPerDay: -slope, dateAt80Percent: nil, reason: .alreadyBelow80, measuredDays: measured.count, spanDays: evidenceSpanDays) }
        let daysLeft = remaining / -slope
        return CapacityTrend(mAhPerDay: -slope, dateAt80Percent: now.addingTimeInterval(daysLeft * 86400), reason: nil, measuredDays: measured.count, spanDays: evidenceSpanDays)
    }


    enum HealthTrendConfidence: String, Equatable {
        case insufficient, low, medium, high
    }

    struct HealthWindowTrend: Equatable {
        var windowDays: Int
        var measuredDays: Int
        var spanDays: Int
        var deltaMilliampHours: Double?
        var deltaPercentOfDesign: Double?
        var confidence: HealthTrendConfidence
    }

    /// Robust end-to-end capacity change for a fixed window. A least-squares fit keeps ordinary
    /// one-day measurement noise from becoming the headline, while a real step change still moves
    /// the slope. Confidence describes coverage honestly rather than pretending that two sparse
    /// points are a year-long trend.
    static func healthWindowTrend(_ entries: [DailyStat], windowDays: Int, now: Date, calendar: Calendar = CopyCalendar.current) -> HealthWindowTrend {
        let measured = entries.compactMap { entry -> (key: String, capacity: Double, design: Double)? in
            guard let capacity = entry.measuredCapacity, let design = entry.measuredDesignCapacity, design > 0 else { return nil }
            return (entry.day, Double(capacity), Double(design))
        }.sorted { $0.key < $1.key }
        guard let firstKey = measured.first?.key else {
            return HealthWindowTrend(windowDays: windowDays, measuredDays: 0, spanDays: 0, deltaMilliampHours: nil, deltaPercentOfDesign: nil, confidence: .insufficient)
        }
        func dayKey(_ date: Date) -> String? {
            let parts = calendar.dateComponents([.year, .month, .day], from: date)
            guard let year = parts.year, let month = parts.month, let day = parts.day else { return nil }
            return String(format: "%04d-%02d-%02d", year, month, day)
        }
        guard let windowStart = calendar.date(byAdding: .day, value: -windowDays, to: now),
              let windowStartKey = dayKey(windowStart), let nowKey = dayKey(now) else {
            return HealthWindowTrend(windowDays: windowDays, measuredDays: 0, spanDays: 0, deltaMilliampHours: nil, deltaPercentOfDesign: nil, confidence: .insufficient)
        }
        // Windows are calendar-day windows. Multiplying by 86,400 seconds would drop the
        // boundary row after a 25-hour autumn-back day and include too much after a 23-hour
        // spring-forward day. Comparing strict yyyy-MM-dd keys also avoids reinterpreting old
        // rows in whatever timezone the machine happens to use later.
        let rows = measured.filter { item in
            DailyStat.date(fromDayKey: item.key, calendar: calendar) != nil && item.key >= windowStartKey && item.key <= nowKey
        }
        guard rows.count >= 2, let first = rows.first, let last = rows.last,
              let firstOffset = DailyStat.dayOffset(first.key, from: firstKey, calendar: calendar),
              let span = DailyStat.dayOffset(last.key, from: first.key, calendar: calendar) else {
            return HealthWindowTrend(windowDays: windowDays, measuredDays: rows.count, spanDays: 0, deltaMilliampHours: nil, deltaPercentOfDesign: nil, confidence: .insufficient)
        }
        let values = rows.compactMap { item -> (day: Double, value: Double)? in
            guard let offset = DailyStat.dayOffset(item.key, from: first.key, calendar: calendar) else { return nil }
            return (Double(offset), item.capacity)
        }
        let minimumSpan = min(max(7, windowDays / 5), 30)
        guard span >= minimumSpan, let slope = fitSlope(values), slope.isFinite else {
            return HealthWindowTrend(windowDays: windowDays, measuredDays: rows.count, spanDays: max(0, span), deltaMilliampHours: nil, deltaPercentOfDesign: nil, confidence: .insufficient)
        }
        let delta = slope * Double(span)
        let design = rows.map(\.design).reduce(0, +) / Double(rows.count)
        let coverage = Double(rows.count) / Double(windowDays)
        let spanCoverage = Double(span) / Double(windowDays)
        let confidence: HealthTrendConfidence = coverage >= 0.5 && spanCoverage >= 0.66 ? .high : coverage >= 0.2 && spanCoverage >= 0.33 ? .medium : .low
        _ = firstOffset // keeps the first-key day-distance helper exercised without depending on row order
        return HealthWindowTrend(windowDays: windowDays, measuredDays: rows.count, spanDays: span,
                                 deltaMilliampHours: delta, deltaPercentOfDesign: delta / design * 100, confidence: confidence)
    }

    struct CycleTrend: Equatable {
        var cyclesPerDay = 0.0
        var dateNextHundred: Date?
        var dateAtThousand: Date?
        var reason: TrendReason?
        /// Evidence behind the rate, shown in copy rather than hidden behind "recent".
        var measuredDays = 0
        var spanDays = 0
    }
    /// Cycle accumulation at the recent rate: the next 100-cycle milestone and 1000 cycles.
    /// Only days that actually reported CycleCount are counted, so a real 0-cycle day is data
    /// while a missing field is not, and the rate uses the real calendar span.
    static func cycleTrend(_ entries: [DailyStat], now: Date) -> CycleTrend {
        let measured = entries.compactMap { entry -> (key: String, cycles: Int)? in
            guard let cycles = entry.measuredCycles else { return nil }
            return (entry.day, cycles)
        }.sorted { $0.key < $1.key }
        let evidenceSpanDays: Int
        if let first = measured.first, let last = measured.last {
            evidenceSpanDays = max(0, DailyStat.dayOffset(last.key, from: first.key) ?? (measured.count - 1))
        } else {
            evidenceSpanDays = 0
        }
        guard measured.count >= 14 else {
            return CycleTrend(reason: .collecting(done: measured.count, total: 14), measuredDays: measured.count, spanDays: evidenceSpanDays)
        }
        guard let first = measured.first, let last = measured.last, last.cycles > first.cycles else {
            return CycleTrend(reason: .noNewCycles, measuredDays: measured.count, spanDays: evidenceSpanDays)
        }
        let span = max(1, Double(DailyStat.dayOffset(last.key, from: first.key) ?? (measured.count - 1)))
        let perDay = Double(last.cycles - first.cycles) / span
        // The milestone after the current count: a 0-cycle battery's next 100-cycle milestone
        // is 100, not "already there".
        let nextHundred = (Int(floor(Double(last.cycles) / 100)) + 1) * 100
        return CycleTrend(cyclesPerDay: perDay,
                          dateNextHundred: now.addingTimeInterval(Double(nextHundred - last.cycles) / perDay * 86400),
                          dateAtThousand: last.cycles < 1000 ? now.addingTimeInterval(Double(1000 - last.cycles) / perDay * 86400) : nil,
                          reason: nil, measuredDays: measured.count, spanDays: evidenceSpanDays)
    }

    /// Contiguous measured capacity runs for the daily chart. A partial day breaks the run
    /// instead of connecting the line across a day whose capacity is unknown.
    static func dailyCapacitySegments(_ entries: [DailyStat]) -> [[ChartSample]] {
        var segments: [[ChartSample]] = []
        var current: [ChartSample] = []
        for entry in entries.sorted(by: { $0.day < $1.day }) {
            if let capacity = entry.measuredCapacity, let date = DailyStat.date(fromDayKey: entry.day) {
                current.append(ChartSample(time: date, value: Double(capacity)))
            } else if !current.isEmpty {
                segments.append(current)
                current = []
            }
        }
        if !current.isEmpty { segments.append(current) }
        return segments
    }

    // MARK: Charge-before planner

    /// Average charging rate in %/hour over the recorded window, from real charge-power samples.
    /// nil without enough charging samples or a readable battery — the planner then says so.
    static func measuredChargeRate(_ points: [TelemetryPoint], capacity: Int, voltage: Double, window: TimeInterval, now: Date) -> Double? {
        guard capacity > 0, voltage > 0 else { return nil }
        let cutoff = now.addingTimeInterval(-window)
        // The whole window, not a point cap: at the visible sampling rate a 300-point suffix
        // covers only ~50 minutes of a promised three-hour window. History is compacted, so
        // this scan stays a few hundred points. Rows after `now` (a clock jump) are outside
        // the window and must not raise the average, matching the runtime estimate.
        let ordered = TelemetryChronology.normalized(points)
        var sum = 0.0, count = 0
        for point in ordered where point.time >= cutoff && point.time <= now {
            guard let watts = point.measuredBatteryWatts, watts > 1 else { continue }
            sum += watts
            count += 1
        }
        guard count >= 6 else { return nil }
        let averageWatts = sum / Double(count)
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
            let temperature = point.temperature.flatMap { $0.isFinite && (-20...100).contains($0) ? $0 : nil }
            let health = point.health.flatMap { $0.isFinite && (0...100).contains($0) ? $0 : nil }
            let cycles = point.cycles.flatMap { (0...10_000).contains($0) ? $0 : nil }
            let percentText = point.measuredPercent.map { String(format: "%.1f", locale: csvLocale, $0) } ?? ""
            let temperatureText = temperature.map { String(format: "%.1f", locale: csvLocale, $0) } ?? ""
            let batteryWattsText = point.measuredBatteryWatts.map { String(format: "%.2f", locale: csvLocale, $0) } ?? ""
            let systemWattsText = point.measuredSystemWatts.map { String(format: "%.2f", locale: csvLocale, $0) } ?? ""
            let healthText = health.map { String(format: "%.0f", locale: csvLocale, $0) } ?? ""
            let cyclesText = cycles.map(String.init) ?? ""
            rows.append([formatter.string(from: point.time), percentText, temperatureText, batteryWattsText, systemWattsText,
                         plugged, healthText, cyclesText].joined(separator: ","))
        }
        return rows.joined(separator: "\n") + "\n"
    }

    /// Only measured values are exported; a partial day leaves its missing fields blank and
    /// names what was measured, so a carried-forward placeholder can never look like data.
    static func dailyCSV(_ entries: [DailyStat]) -> String {
        var rows = ["day,health_percent,max_capacity_mah,cycles,design_capacity_mah,measured_fields"]
        for entry in entries {
            let health = entry.measuredHealth.map { String(format: "%.0f", locale: csvLocale, $0) } ?? ""
            let capacity = entry.measuredCapacity.map(String.init) ?? ""
            let cycles = entry.measuredCycles.map(String.init) ?? ""
            let design = entry.measuredDesignCapacity.map(String.init) ?? ""
            let validMeasured = entry.validMeasurements
            let measured = validMeasured.isEmpty ? "none" : validMeasured.map(csvFieldName).joined(separator: "+")
            rows.append([entry.day, health, capacity, cycles, design, measured].joined(separator: ","))
        }
        return rows.joined(separator: "\n") + "\n"
    }

    private static func csvFieldName(_ field: DailyStat.Measurement) -> String {
        switch field {
        case .health: return "health"
        case .capacity: return "capacity"
        case .cycles: return "cycles"
        case .designCapacity: return "design_capacity"
        }
    }

    // MARK: Timed telemetry export

    /// Binary search: first point at or after `date`. History is time-ordered by its writer.
    private static func telemetryFirstIndex(atOrAfter date: Date, in points: [TelemetryPoint]) -> Int {
        var low = 0, high = points.count
        while low < high { let mid = (low + high) / 2; if points[mid].time < date { low = mid + 1 } else { high = mid } }
        return low
    }

    /// Binary search: first point after `date`, so a sample exactly at the captured end stays in.
    private static func telemetryFirstIndex(after date: Date, in points: [TelemetryPoint]) -> Int {
        var low = 0, high = points.count
        while low < high { let mid = (low + high) / 2; if points[mid].time <= date { low = mid + 1 } else { high = mid } }
        return low
    }

    /// One bounded history read for an export: `[now - range, now]`, both edges included, future
    /// and earlier samples excluded. The slice is raw in-memory history — never the chart sampler
    /// and never interpolated — and nothing is read from the provider or written to history.
    static func telemetryExportSelection(_ points: [TelemetryPoint], range: TelemetryExportRange, now: Date) -> TelemetryExportSelection {
        let start = now.addingTimeInterval(-Double(range.minutes) * 60)
        let lower = telemetryFirstIndex(atOrAfter: start, in: points)
        let upper = telemetryFirstIndex(after: now, in: points)
        return TelemetryExportSelection(range: range, start: start, end: now, points: lower < upper ? Array(points[lower..<upper]) : [])
    }
}
