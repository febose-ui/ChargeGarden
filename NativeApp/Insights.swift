import Foundation
import OSLog
import SwiftUI
import UniformTypeIdentifiers

// Battery Insights: everything here is derived from recorded data — the day of telemetry samples
// the app already keeps, plus one small per-day row this module starts collecting now. No value
// is invented: not enough data is a displayed state, not a guess.

// MARK: - Long-term daily record

/// One row per day: the long-term record behind the health and cycle estimates.
///
/// Availability is explicit: `measured` lists the fields the battery actually reported that
/// day. A partial read never writes a zero in place of a missing field and never replaces a
/// value measured earlier that day. `health`, `capacity`, `cycles` and `designCapacity` stay
/// non-optional and are always encoded so an older build can decode every row; when a field was
/// never measured they hold the latest measured value (or 0 only when no measurement exists yet)
/// and this build never treats them as data. A level-only day with no prior measurements is not
/// written at all.
///
/// Downgrade behavior: an older build ignores `measured` and reads the four legacy keys. Fully
/// measured days are unchanged. A partial day shows its carried-forward value (or an explicit 0
/// placeholder) as if measured; it cannot know the day was partial. If the older build saves the
/// file it drops `measured`; re-upgrading derives availability from plausibility (health,
/// capacity and design > 0; cycles, including a real 0, are always measured). No row or value is
/// dropped in either direction. Tests use disposable files; the real history is never touched.
struct DailyStat: Codable, Equatable, Identifiable {
    enum Measurement: String, Codable, CaseIterable {
        case health, capacity, cycles, designCapacity
    }
    var day: String
    var health: Double
    /// Maximum capacity in mAh — the most granular Apple-reported wear figure (health % is
    /// whole-percent quantized and moves too slowly to trend over weeks). Raw maximum capacity is
    /// used when reported; nominal capacity is the explicit fallback.
    var capacity: Int
    var cycles: Int
    var designCapacity: Int
    /// Fields actually reported that day. Always written by this build. A file from an older
    /// build has no key; those values are decoded by plausibility in `init(from:)`.
    var measured: [Measurement]
    var id: String { day }

    init(day: String, health: Double, capacity: Int, cycles: Int, designCapacity: Int,
         measured: [Measurement] = Measurement.allCases) {
        self.day = day
        self.health = health
        self.capacity = capacity
        self.cycles = cycles
        self.designCapacity = designCapacity
        self.measured = measured
    }

    func isMeasured(_ field: Measurement) -> Bool { measured.contains(field) }
    var measuredHealth: Double? { isMeasured(.health) ? health : nil }
    var measuredCapacity: Int? { isMeasured(.capacity) ? capacity : nil }
    var measuredCycles: Int? { isMeasured(.cycles) ? cycles : nil }
    var measuredDesignCapacity: Int? { isMeasured(.designCapacity) ? designCapacity : nil }
    var isPartial: Bool { measured.count < Measurement.allCases.count }

    mutating func markMeasured(_ field: Measurement) {
        guard !measured.contains(field) else { return }
        measured = Measurement.allCases.filter { $0 == field || measured.contains($0) }
    }

    private enum CodingKeys: String, CodingKey { case day, health, capacity, cycles, designCapacity, measured }

    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        let decodedDay = try container.decode(String.self, forKey: .day)
        let decodedHealth = (try? container.decodeIfPresent(Double.self, forKey: .health)) ?? 0
        let decodedCapacity = (try? container.decodeIfPresent(Int.self, forKey: .capacity)) ?? 0
        let decodedCycles = (try? container.decodeIfPresent(Int.self, forKey: .cycles)) ?? 0
        let decodedDesign = (try? container.decodeIfPresent(Int.self, forKey: .designCapacity)) ?? 0
        day = decodedDay
        health = decodedHealth
        capacity = decodedCapacity
        cycles = decodedCycles
        designCapacity = decodedDesign
        if let stored = try? container.decodeIfPresent([String].self, forKey: .measured) {
            measured = Measurement.allCases.filter { stored.contains($0.rawValue) }
        } else {
            // Legacy rows always wrote all four fields, using 0 when IOKit omitted one. A
            // measured 0% health, 0 mAh capacity or 0 mAh design is not plausible on a working
            // battery, so those zeros are absence. A real 0-cycle battery is valid, so legacy
            // cycles 0 stays measured. No value is changed and no row is dropped.
            measured = Measurement.allCases.filter { field in
                switch field {
                case .health: return decodedHealth > 0
                case .capacity: return decodedCapacity > 0
                case .cycles: return true
                case .designCapacity: return decodedDesign > 0
                }
            }
        }
    }

    func encode(to encoder: Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        try container.encode(day, forKey: .day)
        try container.encode(health, forKey: .health)
        try container.encode(capacity, forKey: .capacity)
        try container.encode(cycles, forKey: .cycles)
        try container.encode(designCapacity, forKey: .designCapacity)
        try container.encode(measured, forKey: .measured)
    }

    static let dayFormatter: DateFormatter = {
        let formatter = DateFormatter()
        formatter.dateFormat = "yyyy-MM-dd"
        formatter.locale = Locale(identifier: "en_US_POSIX")
        return formatter
    }()
    static func date(fromDayKey key: String) -> Date? { dayFormatter.date(from: key) }
    /// Calendar-day distance, so a trend slope is per real day even when partial days are skipped.
    static func dayOffset(_ key: String, from first: String) -> Int? {
        guard let keyDate = date(fromDayKey: key), let firstDate = date(fromDayKey: first) else { return nil }
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone.current
        return calendar.dateComponents([.day], from: firstDate, to: keyDate).day
    }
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
    /// Records today's row from the fields the snapshot actually reported. A level-only read
    /// records nothing: no row is created and a day that already has a measured value is left
    /// untouched. Fields the read did not report keep the day's earlier value; on a new day they
    /// are carried forward from the latest measured value so the legacy row shape stays complete
    /// for an older build, and `measured` keeps them out of this build's chart and CSV.
    func record(_ battery: BatterySnapshot, now: Date = Date()) {
        guard battery.available else { return }
        let key = Self.dayKey(now)
        let existingIndex = entries.lastIndex { $0.day == key }
        var row = existingIndex.map { entries[$0] }
            ?? DailyStat(day: key, health: 0, capacity: 0, cycles: 0, designCapacity: 0, measured: [])

        if battery.healthAvailable {
            row.health = Double(battery.maximumHealth)
            row.markMeasured(.health)
        }
        if let capacity = Self.measuredCapacity(battery) {
            row.capacity = capacity
            row.markMeasured(.capacity)
        }
        if battery.cycleCountReported {
            row.cycles = battery.cycles
            row.markMeasured(.cycles)
        }
        if battery.designCapacityAvailable {
            row.designCapacity = battery.design
            row.markMeasured(.designCapacity)
        }

        if existingIndex == nil {
            var complete = true
            if !row.isMeasured(.health) {
                if let value = latestMeasured(.health, before: key)?.health { row.health = value } else { complete = false }
            }
            if !row.isMeasured(.capacity) {
                if let value = latestMeasured(.capacity, before: key)?.capacity { row.capacity = value } else { complete = false }
            }
            if !row.isMeasured(.cycles) {
                if let value = latestMeasured(.cycles, before: key)?.cycles { row.cycles = value } else { complete = false }
            }
            if !row.isMeasured(.designCapacity) {
                if let value = latestMeasured(.designCapacity, before: key)?.designCapacity { row.designCapacity = value } else { complete = false }
            }
            // A level-only read has no daily measurement. Record a partial day only when every
            // legacy field can be carried from a real measurement; otherwise there is no complete
            // legacy row to write and inventing zeros is exactly the bug being fixed.
            if row.measured.isEmpty && !complete {
                retryPendingSave(now: now)
                return
            }
        }

        if let existingIndex {
            guard entries[existingIndex] != row else {
                retryPendingSave(now: now)
                return
            }
            // The day key does not change, so replacing one row cannot reorder the record.
            entries[existingIndex] = row
        } else {
            entries.append(row)
            // Order by calendar day only when the clock moved backwards: the normal
            // newest-day append is already ordered, so it neither copies nor sorts.
            if entries.count > 1, entries[entries.count - 2].day > row.day { entries.sort { $0.day < $1.day } }
            if entries.count > 730 { entries.removeFirst(entries.count - 730) }
        }
        pendingSave = true
        flush(now: now)
    }
    private func retryPendingSave(now: Date) {
        if pendingSave && (now < lastSaveAttempt || now.timeIntervalSince(lastSaveAttempt) >= 60) {
            flush(now: now)
        }
    }
    private static func measuredCapacity(_ battery: BatterySnapshot) -> Int? {
        if battery.maximumCapacityAvailable { return battery.rawMaximumCapacity }
        if battery.nominalCapacityAvailable { return battery.capacity }
        return nil
    }
    /// Latest real measurement for a field, preferring the last day before `key`; a later day is
    /// used only when the clock moved backwards and no earlier measurement exists.
    private func latestMeasured(_ field: DailyStat.Measurement, before key: String) -> DailyStat? {
        entries.last { $0.day < key && $0.isMeasured(field) }
            ?? entries.first { $0.day > key && $0.isMeasured(field) }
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
    static func dayKey(_ date: Date) -> String { DailyStat.dayFormatter.string(from: date) }
    static func date(fromDayKey key: String) -> Date? { DailyStat.date(fromDayKey: key) }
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
    /// An interval that reaches past `now` (a clock jump left future rows in history) is
    /// counted only up to `now`; the gap test still uses the raw span between samples.
    static func exposure(_ points: [TelemetryPoint], limit: Double, now: Date, gap: TimeInterval = 900) -> Exposure? {
        guard points.count > 1 else { return nil }
        var result = Exposure(), levelWeight = 0.0, levelSum = 0.0
        for pair in zip(points, points.dropFirst()) {
            let raw = pair.1.time.timeIntervalSince(pair.0.time)
            guard raw > 0, raw <= gap else { continue }
            let duration = min(raw, now.timeIntervalSince(pair.0.time))
            guard duration > 0 else { continue }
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
    /// wall-clock as charging time. Samples after `now` (a clock jump) are ignored.
    static func sessions(_ points: [TelemetryPoint], limit: Int = 20, now: Date = .distantFuture) -> [ChargingSession] {
        var found: [ChargingSession] = []
        var current: ChargingSession?
        var wattsSum = 0.0, wattsCount = 0
        var last: Bool?
        var lastTime: Date?
        for point in points {
            guard point.time <= now else { break }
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
    /// Capacity decline projection. Needs three weeks of measured capacity days and an actual
    /// decline: a flat or rising fit is reported as such, never extrapolated to an invented date.
    /// Partial rows and carried placeholders never enter the fit.
    static func capacityTrend(_ entries: [DailyStat], now: Date) -> CapacityTrend {
        let measured = entries.compactMap { entry -> (key: String, value: Double, design: Int?)? in
            guard let capacity = entry.measuredCapacity else { return nil }
            return (entry.day, Double(capacity), entry.measuredDesignCapacity)
        }.sorted { $0.key < $1.key }
        guard measured.count >= 21 else { return CapacityTrend(mAhPerDay: 0, dateAt80Percent: nil, reason: "Collecting — \(measured.count) of 21 measured days.") }
        guard let firstKey = measured.first?.key else { return CapacityTrend(reason: "Not enough distinct days yet.") }
        let days = measured.compactMap { item -> (day: Double, value: Double)? in
            guard let offset = DailyStat.dayOffset(item.key, from: firstKey) else { return nil }
            return (Double(offset), item.value)
        }
        guard let slope = fitSlope(days) else { return CapacityTrend(reason: "Not enough distinct days yet.") }
        guard slope < 0 else { return CapacityTrend(mAhPerDay: 0, dateAt80Percent: nil, reason: "Capacity has not declined in the recorded window.") }
        guard let latest = measured.last else { return CapacityTrend(reason: "Not enough distinct days yet.") }
        // Design capacity is a fixed battery property: use the latest measured value, even when
        // the latest capacity day itself could not report it.
        guard let design = measured.last(where: { ($0.design ?? 0) > 0 })?.design else { return CapacityTrend(mAhPerDay: -slope, reason: "Design capacity is unavailable.") }
        let threshold = 0.8 * Double(design)
        let remaining = latest.value - threshold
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
    /// Only days that actually reported CycleCount are counted, so a real 0-cycle day is data
    /// while a missing field is not, and the rate uses the real calendar span.
    static func cycleTrend(_ entries: [DailyStat], now: Date) -> CycleTrend {
        let measured = entries.compactMap { entry -> (key: String, cycles: Int)? in
            guard let cycles = entry.measuredCycles else { return nil }
            return (entry.day, cycles)
        }.sorted { $0.key < $1.key }
        guard measured.count >= 14 else { return CycleTrend(reason: "Collecting — \(measured.count) of 14 measured days.") }
        guard let first = measured.first, let last = measured.last, last.cycles > first.cycles else {
            return CycleTrend(reason: "No new cycles in the recorded window.")
        }
        let span = max(1, Double(DailyStat.dayOffset(last.key, from: first.key) ?? (measured.count - 1)))
        let perDay = Double(last.cycles - first.cycles) / span
        // The milestone after the current count: a 0-cycle battery's next 100-cycle milestone
        // is 100, not "already there".
        let nextHundred = (Int(floor(Double(last.cycles) / 100)) + 1) * 100
        return CycleTrend(cyclesPerDay: perDay,
                          dateNextHundred: now.addingTimeInterval(Double(nextHundred - last.cycles) / perDay * 86400),
                          dateAtThousand: last.cycles < 1000 ? now.addingTimeInterval(Double(1000 - last.cycles) / perDay * 86400) : nil,
                          reason: nil)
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
        let charging = points.filter { $0.time >= cutoff && $0.time <= now && $0.batteryWatts > 1 }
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
                         point.health.map { String(format: "%.0f", locale: csvLocale, $0) } ?? "", point.cycles.map(String.init) ?? ""].joined(separator: ","))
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
            let measured = entry.measured.isEmpty ? "none" : entry.measured.map(csvFieldName).joined(separator: "+")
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

// MARK: - Timed telemetry export

/// The graph's own windows, reused so a CSV covers the interval the user was looking at.
enum TelemetryExportRange: Int, CaseIterable, Identifiable {
    case fifteenMinutes = 15
    case oneHour = 60
    case sixHours = 360
    case day = 1440

    var id: Int { rawValue }
    var minutes: Int { rawValue }
    var title: String {
        switch self {
        case .fifteenMinutes: return "15 minutes"
        case .oneHour: return "1 hour"
        case .sixHours: return "6 hours"
        case .day: return "24 hours"
        }
    }
    var shortTitle: String {
        switch self {
        case .fifteenMinutes: return "15m"
        case .oneHour: return "1h"
        case .sixHours: return "6h"
        case .day: return "24h"
        }
    }
    var fileToken: String { shortTitle }
}

struct TelemetryExportSelection {
    var range: TelemetryExportRange
    var start: Date
    var end: Date
    var points: [TelemetryPoint]
    var isEmpty: Bool { points.isEmpty }
}

enum TelemetryExportOutcome: Equatable {
    case cancelled
    case empty(TelemetryExportRange)
    case saved(String)
    case failed(String)
}

enum TelemetryExportCopy {
    static let pickerLabel = "Telemetry export range"
    static let pickerHint = "Chooses how far back the raw telemetry export goes."
    static let exportHint = "Exports every raw sample in the selected range as CSV. Opens a Save panel."
    static let dailyHint = "Exports one measured row per day as CSV. Opens a Save panel."

    static func preview(count: Int, range: TelemetryExportRange) -> String {
        "\(count) raw sample\(count == 1 ? "" : "s") in the last \(range.title) — no chart thinning."
    }
    static func empty(range: TelemetryExportRange) -> String {
        "No recorded samples in the last \(range.title). Nothing will be exported."
    }
    static func dailyCount(_ entries: [DailyStat]) -> String {
        entries.isEmpty ? "No daily rows recorded yet." : "\(entries.count) daily row\(entries.count == 1 ? "" : "s") recorded."
    }
}

extension InsightsMath {
    /// A cancelled Save panel clears any earlier success instead of leaving a file name that was
    /// never written on screen.
    static func telemetryExportMessage(_ outcome: TelemetryExportOutcome) -> String {
        switch outcome {
        case .cancelled: return ""
        case .empty(let range): return "No recorded samples in the last \(range.title). Nothing was exported."
        case .saved(let name): return "Saved " + name
        case .failed(let reason): return "Could not save: " + reason
        }
    }
}

// MARK: - Export card

struct TelemetryExportCard: View {
    var points: [TelemetryPoint]
    var dailyEntries: [DailyStat]
    @Binding var range: TelemetryExportRange
    /// Captured once per render for the preview only; the export itself captures its own clock
    /// when the button is pressed.
    var previewNow: Date = Date()
    var message: String = ""
    var onExportTelemetry: (TelemetryExportRange) -> Void = { _ in }
    var onExportDaily: () -> Void = {}
    @Environment(\.colorScheme) private var colorScheme

    private var preview: TelemetryExportSelection {
        InsightsMath.telemetryExportSelection(points, range: range, now: previewNow)
    }

    var body: some View {
        CareCard(title: "Export", symbol: "square.and.arrow.up") {
            Text("Your recorded data, as plain CSV.").font(.caption).foregroundStyle(.secondary)
            // Two independent exports: the raw telemetry window and the one-row-per-day record.
            telemetrySection
            Divider()
            dailySection
            if !message.isEmpty { statusLine }
        }
    }

    private var telemetrySection: some View {
        SettingsGroup {
            VStack(alignment: .leading, spacing: DS.Space.s) {
                Text("Telemetry").font(.subheadline.weight(.semibold))
                Picker("Telemetry range", selection: $range) {
                    ForEach(TelemetryExportRange.allCases) { option in
                        Text(option.shortTitle).tag(option)
                    }
                }
                .pickerStyle(.segmented)
                .controlSize(.small)
                .accessibilityLabel(TelemetryExportCopy.pickerLabel)
                .accessibilityValue(range.title)
                .accessibilityHint(TelemetryExportCopy.pickerHint)
                let preview = preview
                Text(preview.isEmpty
                     ? TelemetryExportCopy.empty(range: range)
                     : TelemetryExportCopy.preview(count: preview.points.count, range: range))
                    .font(.caption).foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
                Button("Export Telemetry…") { onExportTelemetry(range) }
                    .buttonStyle(PillButtonStyle(color: Hue.time, prominent: true))
                    .accessibilityHint(TelemetryExportCopy.exportHint)
            }
            .padding(DS.Space.m)
            .frame(maxWidth: .infinity, alignment: .leading)
        }
    }

    private var dailySection: some View {
        SettingsGroup {
            VStack(alignment: .leading, spacing: DS.Space.s) {
                Text("Daily history").font(.subheadline.weight(.semibold))
                Text("One row per day, independent of the telemetry range.")
                    .font(.caption).foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
                Text(TelemetryExportCopy.dailyCount(dailyEntries))
                    .font(.caption.monospacedDigit()).foregroundStyle(.secondary)
                Button("Daily history…") { onExportDaily() }
                    .buttonStyle(PillButtonStyle(color: Hue.time))
                    .accessibilityHint(TelemetryExportCopy.dailyHint)
            }
            .padding(DS.Space.m)
            .frame(maxWidth: .infinity, alignment: .leading)
        }
    }

    /// The result of the last export. The wording is unchanged; the symbol just says whether it
    /// saved, failed or had nothing to write.
    private var statusLine: some View {
        let dark = colorScheme == .dark
        let saved = message.hasPrefix("Saved ")
        let failed = message.hasPrefix("Could not save")
        let symbol = saved ? "checkmark.circle.fill" : failed ? "exclamationmark.triangle.fill" : "info.circle"
        let tint = Contrast.readable(Contrast.RGB(saved ? Hue.charge : failed ? Hue.heat : Hue.time),
                                     on: Contrast.cardBackground(hue: Hue.time, dark: dark),
                                     minimum: Contrast.graphic, dark: dark).color
        return HStack(alignment: .firstTextBaseline, spacing: 6) {
            Image(systemName: symbol).font(.caption).foregroundStyle(tint).accessibilityHidden(true)
            Text(message).font(.caption).foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
            Spacer(minLength: 0)
        }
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
    @Environment(\.colorScheme) private var colorScheme
    @State private var deadline: Date
    @State private var exportRange: TelemetryExportRange = .day
    @State private var exportMessage = ""

    init(model: BatteryModel) {
        self.model = model
        self.history = model.telemetry
        self.daily = model.dailyStats
        _deadline = State(initialValue: model.now().addingTimeInterval(8 * 3600))
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 20) {
            exposureCard
            trendCard
            // The one action the history supports sits beside the data-out card once the page is
            // wide enough; below that both keep their full width in one column.
            MasonryLayout(columns: 2, spacing: 20, minColumnWidth: 340) {
                plannerCard
                exportCard
            }
        }
    }

    private var chargeLimit: Double { Double(model.config["limit"] as? Int ?? Int(model.state.preferences.target)) }

    private var exposureCard: some View {
        CareCard(title: "Charging Today", symbol: "bolt.horizontal") {
            let now = model.now()
            let exposure = InsightsMath.exposure(history.points, limit: chargeLimit, now: now)
            if let exposure {
                let tiles = [
                    StatTile(label: "Plugged in", value: ExposureSplitBar.hours(exposure.hoursPlugged), detail: nil, symbol: "powerplug.fill", color: Hue.adapter),
                    StatTile(label: "On battery", value: ExposureSplitBar.hours(exposure.hoursOnBattery), detail: nil, symbol: "battery.75percent", color: Hue.time),
                    StatTile(label: "At or above \(Int(chargeLimit.rounded()))%", value: ExposureSplitBar.hours(exposure.hoursAtOrAboveLimit), detail: nil, symbol: "arrow.up.to.line", color: Hue.heat),
                    StatTile(label: "Average level", value: ExposureSplitBar.percent(exposure.averageLevel), detail: nil, symbol: "percent", color: Hue.charge)
                ]
                exposureTiles(tiles)
                exposurePanel(exposure)
            } else {
                EmptyState(symbol: "bolt.horizontal", message: "No readings recorded in the last day yet.", hint: "The insight fills in as ChargeGarden runs.")
            }
            Divider()
            sessionsSection(now: now)
        }
    }

    /// Four equal tiles while they fit on one line, a 2×2 grid when the page is narrow. The tiles
    /// are the reading; the bar below is the same numbers as one picture.
    @ViewBuilder
    private func exposureTiles(_ tiles: [StatTile]) -> some View {
        ViewThatFits(in: .horizontal) {
            HStack(spacing: DS.Space.s) {
                ForEach(0..<tiles.count, id: \.self) { tiles[$0].frame(minWidth: 130) }
            }
            Grid(horizontalSpacing: DS.Space.s, verticalSpacing: DS.Space.s) {
                GridRow { tiles[0]; tiles[1] }
                GridRow { tiles[2]; tiles[3] }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
    }

    /// The split bar, its legend and the sample-coverage note framed as one figure, so the bar
    /// never reads as a loose stripe between other rows.
    private func exposurePanel(_ exposure: InsightsMath.Exposure) -> some View {
        let recorded = exposure.recordedHours
        return SettingsGroup {
            VStack(alignment: .leading, spacing: DS.Space.s) {
                ExposureSplitBar(plugged: exposure.hoursPlugged, battery: exposure.hoursOnBattery, high: exposure.hoursAtOrAboveLimit)
                HStack(alignment: .top, spacing: 6) {
                    Image(systemName: "info.circle").font(.caption2).foregroundStyle(.secondary)
                        .accessibilityHidden(true)
                    Text("From \(String(format: "%.1f", recorded)) h of recorded readings. Time at high charge — not cycle count — is what ages a battery; the sailing band and a lower limit keep this number down.")
                        .font(.caption).foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
            .padding(DS.Space.m)
            .frame(maxWidth: .infinity, alignment: .leading)
        }
    }

    /// The charged sessions as a ruled list under their own heading, matching the settings rows
    /// used elsewhere in the app.
    private func sessionsSection(now: Date) -> some View {
        let list = Array(InsightsMath.sessions(history.points, now: now).prefix(6))
        return VStack(alignment: .leading, spacing: DS.Space.s) {
            Text("Sessions (last day, newest first)")
                .font(.subheadline.weight(.semibold))
                .accessibilityAddTraits(.isHeader)
            if list.isEmpty {
                EmptyState(symbol: "bolt.horizontal", message: "No charging session recorded yet.")
            } else {
                SettingsGroup {
                    ForEach(Array(list.enumerated()), id: \.element.id) { index, session in
                        sessionRow(session, first: index == 0)
                    }
                }
            }
        }
    }

    private func sessionRow(_ session: InsightsMath.ChargingSession, first: Bool) -> some View {
        let dark = colorScheme == .dark
        let disc = Contrast.tile(Hue.charge)
        return VStack(spacing: 0) {
            if !first {
                Rectangle().fill(DS.hairline(dark: dark)).frame(height: 1).padding(.leading, 10 + 22 + DS.Space.m)
            }
            HStack(spacing: DS.Space.m) {
                Image(systemName: session.end == nil ? "bolt.fill" : "bolt")
                    .font(.system(size: 10, weight: .bold))
                    .foregroundStyle(disc.ink)
                    .frame(width: 22, height: 22)
                    .background(LinearGradient(colors: [disc.top, disc.bottom], startPoint: .top, endPoint: .bottom), in: Circle())
                    .opacity(session.end == nil ? 1 : 0.7)
                    .accessibilityHidden(true)
                Text(Self.timeRange(session)).font(.callout).monospacedDigit()
                    .frame(maxWidth: .infinity, alignment: .leading)
                if let gained = session.gainedPercent {
                    Text((gained >= 0 ? "+" : "") + "\(Int(gained))%")
                        .font(.callout.weight(.semibold)).monospacedDigit()
                        .foregroundStyle(Contrast.readable(Contrast.RGB(model.accentColor),
                                                          on: Contrast.cardBackground(hue: Hue.charge, dark: dark),
                                                          minimum: Contrast.text, dark: dark).color)
                }
                if let watts = session.averageChargeWatts {
                    Text(String(format: "%.0f W", watts)).font(.caption).monospacedDigit().foregroundStyle(.secondary)
                        .frame(minWidth: 38, alignment: .trailing)
                }
            }
            .padding(.horizontal, 10).padding(.vertical, 8)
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
            let segments = InsightsMath.dailyCapacitySegments(entries)
            let samples = segments.flatMap { $0 }
            if samples.count >= 2 {
                SettingsGroup {
                    TelemetryChart(segments: segments, title: "Max capacity (mAh)", color: model.accentColor).equatable()
                        .padding(.horizontal, DS.Space.s).padding(.vertical, DS.Space.s)
                }
            } else if entries.isEmpty {
                EmptyState(symbol: "chart.line.uptrend.xyaxis", message: "Recording one row per day — the trend starts after a few days.")
            } else {
                EmptyState(symbol: "chart.line.uptrend.xyaxis", message: "Waiting for a second measured capacity day — partial readings are not charted as zero.")
            }
            trendStatus(entries)
            let partial = entries.filter(\.isPartial)
            if let latest = partial.last {
                Text("\(partial.count) day\(partial.count == 1 ? "" : "s") have partial readings; missing fields stay blank and are never charted as zero. Latest partial day: \(latest.day).")
                    .font(.caption2).foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
    }

    /// A collecting trend in its own tinted well: the shared progress component draws its track
    /// in the inset fill, which would disappear on the card, so it gets a surface one step tinted
    /// toward its own hue. The count stays as text inside the component.
    private func collectingWell(label: String, done: Int, total: Int, color: Color) -> some View {
        let dark = colorScheme == .dark
        let background = Contrast.tinted(color, alpha: (dark: 0.09, light: 0.07),
                                         context: Hue.insights, dark: dark)
        return CollectingProgress(label: label, done: done, total: total, color: color)
            .padding(.horizontal, 10).padding(.vertical, 8)
            .background(background.color, in: RoundedRectangle(cornerRadius: DS.Radius.control, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: DS.Radius.control, style: .continuous)
                .strokeBorder(color.opacity(dark ? 0.30 : 0.22), lineWidth: 1))
    }

    /// The trend's two answers — capacity wear and cycle accumulation — as status rows: a forecast
    /// sentence when the record supports one, and a labelled bar while it is still being collected.
    @ViewBuilder
    private func trendStatus(_ entries: [DailyStat]) -> some View {
        let capacity = InsightsMath.capacityTrend(entries, now: model.now())
        let cycles = InsightsMath.cycleTrend(entries, now: model.now())
        let latestCycles = entries.last(where: { $0.measuredCycles != nil })?.measuredCycles
        VStack(spacing: 0) {
            InsightStatusRow(symbol: "heart.fill", color: Hue.health, first: true) {
                if let date = capacity.dateAt80Percent {
                    Text(String(format: "Recent decline: %.0f mAh/day. At that rate the battery reaches 80%% of design around %@. A trend from your recent rates, not a guarantee — wear is not linear.", capacity.mAhPerDay, date.formatted(date: .abbreviated, time: .omitted)))
                        .font(.caption).foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                } else if let reason = capacity.reason {
                    if let progress = Self.collecting(reason) {
                        collectingWell(label: "Capacity trend", done: progress.done, total: progress.total, color: Hue.health)
                        Text(capacityDetail(entries)).font(.caption).foregroundStyle(.secondary)
                            .fixedSize(horizontal: false, vertical: true)
                    } else {
                        Text(reason + " " + capacityDetail(entries)).font(.caption).foregroundStyle(.secondary)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                }
            }
            InsightStatusRow(symbol: "arrow.triangle.2.circlepath", color: Hue.cycles) {
                if let date = cycles.dateNextHundred {
                    Text(String(format: "Cycles: %d (rate %.2f/day) — the next 100-cycle milestone lands around %@.", latestCycles ?? 0, cycles.cyclesPerDay, date.formatted(date: .abbreviated, time: .omitted)))
                        .font(.caption).foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                } else if let reason = cycles.reason {
                    let liveCycles = model.battery.cycleCountReported ? String(model.battery.cycles) : "not recorded yet"
                    if let progress = Self.collecting(reason) {
                        collectingWell(label: "Cycle trend", done: progress.done, total: progress.total, color: Hue.cycles)
                        Text("Cycles: " + (latestCycles.map(String.init) ?? liveCycles) + ".").font(.caption).foregroundStyle(.secondary)
                            .fixedSize(horizontal: false, vertical: true)
                    } else {
                        Text(reason + " Cycles: " + (latestCycles.map(String.init) ?? liveCycles) + ".").font(.caption).foregroundStyle(.secondary)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                }
            }
        }
    }

    /// Reads "Collecting — N of M measured days." back into numbers for a progress bar;
    /// any other reason stays a sentence.
    static func collecting(_ reason: String) -> (done: Int, total: Int)? {
        guard reason.hasPrefix("Collecting") else { return nil }
        let numbers = reason.split(whereSeparator: { !$0.isNumber }).compactMap { Int($0) }
        guard numbers.count == 2, numbers[1] > 0 else { return nil }
        return (numbers[0], numbers[1])
    }

    private func capacityDetail(_ entries: [DailyStat]) -> String {
        guard let latest = entries.last(where: { $0.measuredCapacity != nil }) else { return "No measured capacity yet." }
        let value = latest.measuredCapacity.map { "\($0) mAh" } ?? "capacity unavailable"
        let health = latest.measuredHealth.map { " (\(Int($0))%)" } ?? ""
        return "Latest measured: \(value)\(health) on \(latest.day)."
    }

    private var plannerCard: some View {
        CareCard(title: "Charge Before…", symbol: "alarm") {
            let now = model.now()
            let rate = InsightsMath.measuredChargeRate(history.points, capacity: model.battery.capacity, voltage: model.battery.voltage, window: 3 * 3600, now: now)
            let plan = InsightsMath.chargePlan(currentPercent: Double(model.battery.percent), target: 100, by: deadline, ratePercentPerHour: rate, now: now)
            // The only input first, as a labelled settings row, so the date field never floats.
            SettingsGroup {
                SettingsRow(title: "Be fully charged by", first: true) {
                    DatePicker("Be fully charged by", selection: $deadline, in: now...now.addingTimeInterval(48 * 3600))
                        .labelsHidden()
                        .fixedSize()
                        .accessibilityLabel("Be fully charged by")
                }
            }
            if model.battery.percent >= 99 {
                EmptyState(symbol: "battery.100", message: "The battery is already fully charged.")
            } else if rate == nil {
                EmptyState(symbol: "bolt.slash", message: "No measured charging rate yet — plug in and charge for a while, then come back to plan a timed full charge.")
            } else if let rate, let plan {
                planPanel(rate: rate, plan: plan)
            } else {
                // A measured rate exists but no plan could be made — a deadline in the past
                // (the picker's range clamps new choices, but a page left open across midnight
                // keeps its old value). Never a silent dead end.
                EmptyState(symbol: "clock", message: "That time has already passed — pick a time within the next 48 hours to plan a full charge.")
            }
        }
    }

    /// The plan as its own framed result: the measured rate and start time in reading size, the
    /// action directly under it, and the caveat last.
    private func planPanel(rate: Double, plan: InsightsMath.ChargePlan) -> some View {
        let dark = colorScheme == .dark
        let warningInk = Contrast.readable(Contrast.RGB(Hue.heat),
                                           on: Contrast.cardBackground(hue: Hue.automation, dark: dark),
                                           minimum: Contrast.text, dark: dark).color
        return SettingsGroup {
            VStack(alignment: .leading, spacing: DS.Space.m) {
                Text(String(format: "Your recent charging rate is %.0f%%/hour. Charging %.0f%% takes about %.1f h — start a one-shot Top Up at %@.", rate, 100 - Double(model.battery.percent), plan.hoursNeeded, plan.start.formatted(date: .abbreviated, time: .shortened)))
                    .font(.callout)
                    .fixedSize(horizontal: false, vertical: true)
                if !plan.meetsDeadline {
                    Label("Starting now still misses that time — the plan begins immediately.", systemImage: "exclamationmark.triangle.fill")
                        .font(.caption).foregroundStyle(warningInk)
                        .fixedSize(horizontal: false, vertical: true)
                }
                Button {
                    var task = ScheduledTask()
                    task.name = "Top up before " + deadline.formatted(date: .abbreviated, time: .shortened)
                    task.action = .topUp
                    task.start = plan.start
                    task.repeatRule = .once
                    model.saveSchedule(task)
                    model.message = "Scheduled: Top Up at " + plan.start.formatted(date: .abbreviated, time: .shortened) + ". It charges to 100% and holds until you unplug."
                    model.selectedTab = "schedule"
                } label: {
                    Label("Schedule One-Shot Top Up", systemImage: "calendar.badge.plus")
                }
                .buttonStyle(PillButtonStyle(color: Hue.charge, prominent: true))
                .disabled(!model.ready || model.busy || model.calibrationActive)
                Text("The Top Up holds 100% until you unplug, then your \(Int(chargeLimit.rounded()))% limit returns. The estimate needs the Mac to stay plugged in from the start time.")
                    .font(.caption2).foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            .padding(DS.Space.m)
            .frame(maxWidth: .infinity, alignment: .leading)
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
            exportMessage = InsightsMath.telemetryExportMessage(.failed(error.localizedDescription))
        }
    }
}

/// One status row in the health-trend card: a tinted symbol, then the measured state or the
/// progress toward having one. It follows the hairline rhythm of SettingsRow without a control.
private struct InsightStatusRow<Content: View>: View {
    var symbol: String
    var color: Color
    var first = false
    @ViewBuilder var content: () -> Content
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.cardHue) private var cardHue
    var body: some View {
        let dark = colorScheme == .dark
        let disc = Contrast.tinted(color, alpha: Contrast.tileAlpha, context: cardHue, dark: dark)
        VStack(spacing: 0) {
            if !first { Rectangle().fill(DS.hairline(dark: dark)).frame(height: 1) }
            HStack(alignment: .top, spacing: DS.Space.m) {
                Image(systemName: symbol)
                    .font(.system(size: 10, weight: .bold))
                    .foregroundStyle(Contrast.ink(color, on: disc, dark: dark).color)
                    .frame(width: 22, height: 22)
                    .background(disc.color, in: Circle())
                    .accessibilityHidden(true)
                VStack(alignment: .leading, spacing: 6) { content() }
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
            .padding(.horizontal, DS.Space.m)
            .padding(.vertical, 9)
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

    static func hours(_ value: Double) -> String { value.isFinite && value >= 0 ? String(format: "%.1f h", value) : "—" }
    static func percent(_ value: Double) -> String { value.isFinite ? String(format: "%.0f%%", min(100, max(0, value))) : "—" }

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
            .frame(height: 10)
            .accessibilityHidden(true)
            HStack(spacing: DS.Space.m) {
                legend("Plugged in", pluggedColor, striped: false, text: muted)
                legend("At or above limit", highColor, striped: true, text: muted)
                legend("On battery", batteryColor, striped: false, text: muted)
            }
            .accessibilityHidden(true)
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Time today")
        .accessibilityValue("Plugged in \(Self.spoken(plugged)), of which \(Self.spoken(min(high, plugged))) at or above the limit; on battery \(Self.spoken(battery))")
    }
    static func spoken(_ value: Double) -> String {
        value.isFinite && value >= 0 ? String(format: "%.1f hours", value) : "not recorded"
    }
    private func legend(_ title: String, _ color: Color, striped: Bool, text: Color) -> some View {
        HStack(spacing: 4) {
            RoundedRectangle(cornerRadius: 2).fill(color)
                .overlay { if striped { Stripes().stroke(Color.white.opacity(0.6), lineWidth: 1).clipShape(RoundedRectangle(cornerRadius: 2)) } }
                .frame(width: 10, height: 10)
            Text(title).font(.caption2).foregroundStyle(text)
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
