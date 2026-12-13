import Foundation
import AppKit
import CoreAudio
import IOKit

/// One rule for measured consumption, shared by the power graph, telemetry history and the
/// battery-only runtime estimate.
///
/// A finite positive SystemLoad is a direct measurement and is used even while charging.
/// Otherwise only a finite, genuinely negative cell wattage is a discharge reading. Positive
/// battery watts are charge power, and an asserted charging state makes a negative reading
/// contradictory rather than a discharge. Anything else is unavailable; callers must show "—"
/// rather than guess a rate.
enum MeasuredConsumption {
    /// The existing noise floor: below this, neither SystemLoad nor a discharge is a usable rate.
    static let minimumWatts = 0.1

    static func watts(systemWatts: Double?, batteryWatts: Double?, available: Bool = true, charging: Bool? = nil) -> Double? {
        guard available else { return nil }
        if let systemWatts, systemWatts.isFinite, systemWatts > minimumWatts { return systemWatts }
        guard let batteryWatts, batteryWatts.isFinite, charging != true else { return nil }
        let discharge = -batteryWatts
        return discharge > minimumWatts ? discharge : nil
    }
}

struct TelemetryPoint: Codable, Identifiable {
    var time = Date()
    var percent: Double
    var temperature: Double?
    var batteryWatts: Double
    var systemWatts: Double?
    /// Explicit availability written beside the legacy numeric battery-power key. nil means the
    /// row predates the flag; nonzero watts are known measurements, while zero is ambiguous and
    /// is treated as unavailable rather than exported as a fake idle measurement.
    var batteryWattsAvailable: Bool? = nil
    /// nil when the snapshot did not carry enough operands for a real health calculation.
    var health: Double?
    var cycles: Int?
    /// Explicit availability written beside the two legacy numeric keys. nil means the row
    /// predates these keys or was re-saved by an older build; those rows are decoded by the
    /// legacy policy in `init(from:)`. New rows always write both flags.
    var healthAvailable: Bool?
    var cyclesAvailable: Bool?
    /// nil in history saved before this field existed; the insights fall back to inferring
    /// plug state from charge power instead of guessing.
    var plugged: Bool?
    var id: Date { time }
    /// Presentation-only marker set on a sampled copy when the raw history has a recording gap
    /// immediately before this point. It never enters the file or the in-memory history; the
    /// chart uses it to end the previous line at the last real sample before the gap.
    var breakBefore = false
    private enum CodingKeys: String, CodingKey { case time, percent, temperature, batteryWatts, systemWatts, batteryWattsAvailable, health, cycles, healthAvailable, cyclesAvailable, plugged }
    /// Consumption for battery-only estimates and the power graph, using the shared
    /// `MeasuredConsumption` rule. History rows do not store the charging flag, so a negative
    /// cell wattage is the only signed-discharge evidence they carry.
    /// The signed battery power only when the original snapshot had both measurement operands
    /// (or, for legacy rows, when a nonzero value proves they existed). The stored zero remains
    /// for file compatibility; it is not enough evidence to export or consume as a measurement.
    var measuredBatteryWatts: Double? {
        // Parser bounds admit at most 900 W (30 V × 30 A); 1,000 W is a generous corruption
        // ceiling rather than a operating-range claim. Non-finite or absurd persisted values are
        // absent evidence, not measurements that can manufacture plug state, rates or exports.
        guard batteryWatts.isFinite, abs(batteryWatts) <= 1_000 else { return nil }
        if let batteryWattsAvailable { return batteryWattsAvailable ? batteryWatts : nil }
        return batteryWatts != 0 ? batteryWatts : nil
    }
    /// A plausible state-of-charge measurement. Insights must not let a corrupt negative,
    /// above-100 or non-finite row become an average level or a precise session percentage.
    var measuredPercent: Double? {
        percent.isFinite && (0...100).contains(percent) ? percent : nil
    }
    /// Persisted system power has no separate availability key; its measured domain is finite
    /// nonnegative power with the same generous corruption ceiling as battery power.
    var measuredSystemWatts: Double? {
        guard let systemWatts, systemWatts.isFinite, (0...1_000).contains(systemWatts) else { return nil }
        return systemWatts
    }
    var consumptionWatts: Double? {
        MeasuredConsumption.watts(systemWatts: measuredSystemWatts, batteryWatts: measuredBatteryWatts)
    }
}
/// Timestamp ordering for telemetry evidence. Wall-clock corrections and restored/merged files
/// can produce out-of-order or duplicated rows; derivations need one row per timestamp in
/// timestamp order. Ordering is stable and the later row wins an exact duplicate, matching the
/// order the evidence arrived or was stored.
enum TelemetryChronology {
    static func normalized(_ points: [TelemetryPoint]) -> [TelemetryPoint] {
        var needsOrdering = false
        var previous: Date?
        for point in points {
            if let previous, point.time <= previous { needsOrdering = true; break }
            previous = point.time
        }
        guard needsOrdering else { return points }
        let ordered = points.enumerated().sorted { left, right in
            if left.element.time == right.element.time { return left.offset < right.offset }
            return left.element.time < right.element.time
        }
        var result: [TelemetryPoint] = []
        result.reserveCapacity(ordered.count)
        for item in ordered {
            if let last = result.last, last.time == item.element.time {
                result[result.count - 1] = item.element
            } else {
                result.append(item.element)
            }
        }
        return result
    }
}

extension BatterySnapshot {
    /// Live-snapshot form of the same rule. Unlike a history row, the snapshot carries the
    /// charging flag, so a negative wattage while charging is rejected as contradictory.
    var consumptionWatts: Double? {
        MeasuredConsumption.watts(systemWatts: systemWatts, batteryWatts: batteryPowerReported ? watts : nil, available: available, charging: charging)
    }
}
extension TelemetryPoint {
    /// History compatibility, in place and without a migration or a file rewrite:
    ///
    /// * New rows always write a numeric `health` — 0 when nothing was measured — plus an
    ///   explicit `healthAvailable` flag. The previous committed reader has a non-optional
    ///   `health` and would reject a row whose key was omitted. `cycles` remains optional and
    ///   is written only when measured, with `cyclesAvailable` beside it.
    /// * The previous committed reader decodes every row of new history. Measured values are
    ///   unchanged; an absent health sample appears as the old 0 placeholder (exactly what
    ///   that build wrote for missing operands), and an absent cycle count as nil/no point.
    /// * If a downgraded build re-saves the file it drops the two availability flags.
    ///   Re-upgrading applies the legacy policy below: health 0 is absence, health > 0 is
    ///   measured, cycles present (including 0) is measured and cycles missing is absence.
    ///   No row or measured value is lost. The one unavoidable ambiguity is that an old build
    ///   recording a missing CycleCount writes 0, which re-upgrades as a measured zero.
    /// * Legacy files, and rows re-saved by an old build, have no flags: health 0 is absence
    ///   because a measured 0% maximum capacity is not plausible on a working battery; cycles 0
    ///   stays measured because a real 0-cycle battery is valid and the old file cannot
    ///   distinguish it from a missing key.
    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        time = try container.decode(Date.self, forKey: .time)
        percent = try container.decode(Double.self, forKey: .percent)
        temperature = try container.decodeIfPresent(Double.self, forKey: .temperature)
        batteryWatts = try container.decode(Double.self, forKey: .batteryWatts)
        systemWatts = try container.decodeIfPresent(Double.self, forKey: .systemWatts)
        batteryWattsAvailable = try container.decodeIfPresent(Bool.self, forKey: .batteryWattsAvailable)
        let storedHealth = try container.decodeIfPresent(Double.self, forKey: .health)
        if let available = try container.decodeIfPresent(Bool.self, forKey: .healthAvailable) {
            healthAvailable = available
            health = available ? storedHealth : nil
        } else {
            healthAvailable = nil
            health = storedHealth.flatMap { $0 > 0 ? $0 : nil }
        }
        let storedCycles = try container.decodeIfPresent(Int.self, forKey: .cycles)
        if let available = try container.decodeIfPresent(Bool.self, forKey: .cyclesAvailable) {
            cyclesAvailable = available
            cycles = available ? storedCycles : nil
        } else {
            cyclesAvailable = nil
            cycles = storedCycles
        }
        plugged = try container.decodeIfPresent(Bool.self, forKey: .plugged)
    }

    func encode(to encoder: Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        try container.encode(time, forKey: .time)
        try container.encode(percent, forKey: .percent)
        try container.encodeIfPresent(temperature, forKey: .temperature)
        try container.encode(batteryWatts, forKey: .batteryWatts)
        try container.encodeIfPresent(systemWatts, forKey: .systemWatts)
        try container.encodeIfPresent(batteryWattsAvailable, forKey: .batteryWattsAvailable)
        // The previous committed reader requires this key. 0 is that reader's own placeholder
        // for missing operands; the flag, which it ignores, tells this build it is absence.
        try container.encode(health ?? 0, forKey: .health)
        try container.encodeIfPresent(cycles, forKey: .cycles)
        try container.encodeIfPresent(healthAvailable, forKey: .healthAvailable)
        try container.encodeIfPresent(cyclesAvailable, forKey: .cyclesAvailable)
        try container.encodeIfPresent(plugged, forKey: .plugged)
    }
}
/// A battery-only runtime estimate, or the explicit reason one cannot be computed.
///
/// It is deliberately not a prediction of wall-clock runtime under a charger: it divides the
/// present state of charge by a measured consumption rate. Current mode uses the latest battery
/// snapshot's percent/capacity/voltage and never a historical percentage; the averaging modes
/// keep the existing last-15-minute/last-hour window and take the state of charge from the newest
/// sample inside that same window.
enum BatteryRuntimeEstimate: Equatable {
    enum Basis: Equatable {
        case currentSnapshot
        case average(minutes: Int)
    }
    enum Unavailable: String, Equatable {
        // Raw values are machine source constants, never copy: every user-visible reason is
        // mapped through BatteryRuntimeEstimateCopy.unavailableReason and the raw-copy audit
        // exempts `case name = "…"` for exactly this shape.
        case noBatteryReading = "no current battery reading"
        case incompleteBatteryReading = "current battery reading is incomplete"
        case noCurrentStateOfCharge = "no current state of charge"
        case noMeasuredConsumption = "no measured consumption"
        case noSamplesInWindow = "no samples in the averaging window"
        case noMeasuredConsumptionInWindow = "no measured consumption in the averaging window"
        case noStateOfChargeInWindow = "no state of charge in the averaging window"
    }

    case hours(Double, basis: Basis)
    case unavailable(Unavailable, basis: Basis)

    var hours: Double? {
        if case .hours(let hours, _) = self { return hours }
        return nil
    }
    var basis: Basis {
        switch self {
        case .hours(_, let basis), .unavailable(_, let basis): return basis
        }
    }
    var unavailable: Unavailable? {
        if case .unavailable(let reason, _) = self { return reason }
        return nil
    }
    /// The result is always derived from battery capacity and a measured rate; it is never a
    /// prediction of runtime under a charger.
    var isBatteryOnly: Bool { true }
}
