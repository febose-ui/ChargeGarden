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
    /// A measurement flag says the row was written as measured, but a persisted/corrupt value
    /// still has to satisfy the same bounds as the parser that would have produced it. Values
    /// outside those bounds are unavailable evidence, never precise negative or impossible data.
    var measuredHealth: Double? {
        isMeasured(.health) && health.isFinite && (0...100).contains(health) ? health : nil
    }
    var measuredCapacity: Int? {
        isMeasured(.capacity) && (1...30_000).contains(capacity) ? capacity : nil
    }
    var measuredCycles: Int? {
        isMeasured(.cycles) && (0...10_000).contains(cycles) ? cycles : nil
    }
    var measuredDesignCapacity: Int? {
        isMeasured(.designCapacity) && (1...30_000).contains(designCapacity) ? designCapacity : nil
    }
    func hasValidMeasurement(_ field: Measurement) -> Bool {
        switch field {
        case .health: return measuredHealth != nil
        case .capacity: return measuredCapacity != nil
        case .cycles: return measuredCycles != nil
        case .designCapacity: return measuredDesignCapacity != nil
        }
    }
    var validMeasurements: [Measurement] { Measurement.allCases.filter(hasValidMeasurement) }
    var isPartial: Bool { validMeasurements.count < Measurement.allCases.count }

    mutating func markMeasured(_ field: Measurement) {
        guard !measured.contains(field) else { return }
        measured = Measurement.allCases.filter { $0 == field || measured.contains($0) }
    }

    private enum CodingKeys: String, CodingKey { case day, health, capacity, cycles, designCapacity, measured }

    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        let decodedDay = try container.decode(String.self, forKey: .day)
        // decodeIfPresent returns nil for an absent key (a legitimate older-version row) but
        // throws for a wrong-typed value. Letting that throw fail the row keeps corruption
        // from silently becoming a measured zero.
        let decodedHealth = try container.decodeIfPresent(Double.self, forKey: .health) ?? 0
        let decodedCapacity = try container.decodeIfPresent(Int.self, forKey: .capacity) ?? 0
        let decodedCycles = try container.decodeIfPresent(Int.self, forKey: .cycles) ?? 0
        let decodedDesign = try container.decodeIfPresent(Int.self, forKey: .designCapacity) ?? 0
        day = decodedDay
        health = decodedHealth
        capacity = decodedCapacity
        cycles = decodedCycles
        designCapacity = decodedDesign
        if let stored = try container.decodeIfPresent([String].self, forKey: .measured) {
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
    /// Strict machine-day-key parsing in the caller's calendar. Day keys are calendar dates,
    /// not instants tied to one timezone offset; interpreting them in the active calendar keeps
    /// DST and travel/timezone changes from shifting trend arithmetic by an hour.
    static func date(fromDayKey key: String, calendar: Calendar = CopyCalendar.current) -> Date? {
        let parts = key.split(separator: "-", omittingEmptySubsequences: false)
        guard parts.count == 3, parts[0].count == 4, parts[1].count == 2, parts[2].count == 2,
              let year = Int(parts[0]), let month = Int(parts[1]), let day = Int(parts[2]) else { return nil }
        return calendar.date(from: DateComponents(year: year, month: month, day: day))
    }
    /// The UI form of the machine day key. CSV export and trend math keep the stable key.
    static func displayDay(_ key: String, locale: Locale = CopyText.locale) -> String {
        guard let date = date(fromDayKey: key) else { return key }
        return DisplayFormat.abbreviatedDate(date, locale: locale)
    }
    /// Strict ordinal for a valid proleptic-Gregorian key. Civil-date subtraction is exact
    /// integer arithmetic: DST rules change instants, never the number of calendar dates between
    /// two `yyyy-MM-dd` keys. This keeps year-long trend scans linear in cost as well as correct.
    private static func gregorianOrdinal(_ key: String) -> Int? {
        let parts = key.split(separator: "-", omittingEmptySubsequences: false)
        guard parts.count == 3, parts[0].count == 4, parts[1].count == 2, parts[2].count == 2,
              let year = Int(parts[0]), let month = Int(parts[1]), let day = Int(parts[2]),
              (1...12).contains(month) else { return nil }
        let leap = year % 4 == 0 && (year % 100 != 0 || year % 400 == 0)
        let monthDays = [31, leap ? 29 : 28, 31, 30, 31, 30, 31, 31, 30, 31, 30, 31][month - 1]
        guard (1...monthDays).contains(day) else { return nil }
        let a = (14 - month) / 12
        let adjustedYear = year + 4800 - a
        let adjustedMonth = month + 12 * a - 3
        return day + (153 * adjustedMonth + 2) / 5 + 365 * adjustedYear + adjustedYear / 4 - adjustedYear / 100 + adjustedYear / 400 - 32045
    }
    /// Calendar-day distance, so a trend slope is per real day even when partial days are skipped.
    static func dayOffset(_ key: String, from first: String, calendar: Calendar = CopyCalendar.current) -> Int? {
        if calendar.identifier == .gregorian, let end = gregorianOrdinal(key), let start = gregorianOrdinal(first) {
            return end - start
        }
        guard let keyDate = date(fromDayKey: key, calendar: calendar), let firstDate = date(fromDayKey: first, calendar: calendar) else { return nil }
        return calendar.dateComponents([.day], from: firstDate, to: keyDate).day
    }
}

@MainActor final class DailyStatsStore: ObservableObject {
    @Published private(set) var entries: [DailyStat] = []
    /// True when an existing history file could not be read at all. Corrupt-but-readable files use
    /// the quarantine/recovery path instead; this bit means “unknown existing history”, not empty.
    @Published private(set) var loadFailed = false
    private let url: URL
    private var pendingSave = false
    private var lastSaveAttempt = Date.distantPast
    private static let log = Logger(subsystem: "local.chargegarden.app", category: "daily-history")
    init(url: URL = FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Library/Application Support/ChargeGarden/daily-stats.json")) {
        self.url = url
        do {
            let data = try Data(contentsOf: url)
            let recovery = Self.recoveredRows(from: data)
            if recovery.damaged { _ = PersistenceRecovery.quarantine(file: url, data: data) }
            entries = recovery.rows
        } catch {
            if !Self.isMissingFile(error) {
                loadFailed = true
                Self.log.error("Could not read daily battery history: \(error.localizedDescription, privacy: .private)")
            }
        }
    }
    private nonisolated static func isMissingFile(_ error: Error) -> Bool {
        let nsError = error as NSError
        return (nsError.domain == NSCocoaErrorDomain && nsError.code == NSFileReadNoSuchFileError)
            || (nsError.domain == NSPOSIXErrorDomain && nsError.code == Int(ENOENT))
    }
    /// Decodes the persisted record with the same philosophy as the telemetry history: a
    /// truncated tail is repaired at the last complete row boundary; a row whose values carry
    /// corrupt types loses only that row, because exact JSON object boundaries are unambiguous;
    /// syntactic damage inside rows fails the file honestly rather than resurrecting guesses.
    /// This record is the multi-year health history, so no valid row is sacrificed to a
    /// neighbour's damage.
    nonisolated static func loadRows(from data: Data) -> [DailyStat] {
        recoveredRows(from: data).rows
    }
    /// Load rows and report whether any repair/per-row salvage was needed. A strict decode of
    /// the original bytes is clean; every other path means the source file must be quarantined
    /// before normal operation can replace it.
    nonisolated static func recoveredRows(from data: Data) -> (rows: [DailyStat], damaged: Bool) {
        let decoder = JSONDecoder()
        if let rows = try? decoder.decode([DailyStat].self, from: data) { return (merged(rows), false) }
        for candidate in [TelemetryHistory.repairedTail(data)].compactMap({ $0 }) {
            if let rows = try? decoder.decode([DailyStat].self, from: candidate) { return (merged(rows), true) }
        }
        for candidate in [data, TelemetryHistory.repairedTail(data)].compactMap({ $0 }) {
            let salvaged = salvagedRows(from: candidate)
            if !salvaged.isEmpty { return (merged(salvaged), true) }
        }
        return ([], true)
    }
    /// Per-row recovery through exact JSON object boundaries: the array syntax must be intact,
    /// and each row is decoded strictly on its own.
    private nonisolated static func salvagedRows(from data: Data) -> [DailyStat] {
        guard let array = try? JSONSerialization.jsonObject(with: data) as? [Any] else { return [] }
        let decoder = JSONDecoder()
        return array.compactMap { element in
            guard let rowData = try? JSONSerialization.data(withJSONObject: element) else { return nil }
            return try? decoder.decode(DailyStat.self, from: rowData)
        }
    }
    /// Two rows for one day can only appear after a manual merge or restore. The row with more
    /// measured fields carries more real data and wins; a tie keeps the later-written row.
    private nonisolated static func merged(_ rows: [DailyStat]) -> [DailyStat] {
        var byDay: [String: DailyStat] = [:]
        for row in rows {
            if let existing = byDay[row.day], existing.measured.count > row.measured.count { continue }
            byDay[row.day] = row
        }
        return byDay.values.sorted { $0.day < $1.day }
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
        entries.last { $0.day < key && $0.hasValidMeasurement(field) }
            ?? entries.first { $0.day > key && $0.hasValidMeasurement(field) }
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
    #if SELF_TEST
    /// Deterministic renderer/harness seam for replacing the in-memory fixture without touching
    /// the user's real multi-year record. Compiled out of production.
    func replaceEntriesForChecks(_ rows: [DailyStat]) {
        entries = rows
        pendingSave = false
    }
    #endif
    static func dayKey(_ date: Date) -> String { DailyStat.dayFormatter.string(from: date) }
    static func date(fromDayKey key: String) -> Date? { DailyStat.date(fromDayKey: key) }
}
