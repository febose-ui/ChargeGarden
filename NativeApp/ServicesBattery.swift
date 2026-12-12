import Foundation
import AppKit
import IOKit
import SwiftUI

/// The OS's own time estimate, with the direction and the observed fact that made it applicable.
/// Time-to-full and time-to-empty are different values for different conditions; keeping the
/// direction in the value prevents a stale `AvgTimeToEmpty` from being presented as time to full
/// (or the reverse) just because `IsCharging` was false or missing.
struct BatterySystemTimeEstimate: Equatable {
    enum Direction: String, Equatable { case toFull, toEmpty }
    /// Why the OS minutes describe this reading. `charging` and `unplugged` are explicit source
    /// facts; `signedDischarge` is a confirmed negative cell current, used when the source is
    /// plugged in or its key is missing. It keeps a time-to-empty valid without asserting that
    /// the Mac is on battery (the copy only says "while plugged in" when that was observed).
    enum Basis: String, Equatable { case charging, unplugged, signedDischarge }
    var direction: Direction
    var minutes: Int
    var basis: Basis
}

struct BatterySnapshot: Equatable {
    var percent = 0
    var hardwarePercent: Double?
    var charging = false
    /// Whether IOKit actually reported `IsCharging`. A missing key is not "not charging".
    var chargingKnown = false
    var plugged = false
    /// Whether IOKit actually reported `ExternalConnected`. A missing key is not "unplugged".
    var sourceKnown = false
    var physicalAdapter = false
    var full = false
    var cycles = 0
    /// Whether IOKit actually reported CycleCount. `cycles` remains 0 when the key is absent,
    /// so presentation must use this flag to tell a real 0-cycle battery from a missing field.
    var cycleCountAvailable = false
    var health = 0
    var temperature: Double?
    var watts = 0.0
    var adapterWatts: Double?
    var systemWatts: Double?
    /// Power lost converting adapter input for the Mac (charger/regulator inefficiency).
    var adapterLossWatts: Double?
    var available = false
    /// Affirmative evidence that no smart-battery service exists (a desktop Mac), as opposed
    /// to a laptop whose latest telemetry attempt merely failed. The default is false because
    /// an empty fixture/manual snapshot is an unavailable read, not proof that hardware is absent.
    var hardwareMissing = false
    /// nil when macOS did not report a name; the view chooses localised fallback copy.
    var adapterName: String?
    var voltage = 0.0
    /// Signed battery current in amps, exactly as reported by `Amperage` after unit conversion.
    /// It is stored independently of voltage: a missing/implausible voltage must not erase a real
    /// current measurement merely because watts cannot be calculated from the pair.
    var currentAmps: Double?
    var capacity = 0
    var design = 0
    var condition = "Unknown"
    var adapterVoltage = 0.0
    var adapterCurrent = 0.0
    var adapterMaxWatts = 0.0
    var adapterManufacturer = "—"
    var adapterFirmware: String?
    /// The OS estimate accepted for this reading, already matched to the observed condition.
    var systemTimeEstimate: BatterySystemTimeEstimate?
    var rawMaximumCapacity = 0
    /// The fields that drive the menu bar icon, title and charging logic. The watt sign is
    /// included because a plugged-in Mac running from its battery is a different live state
    /// even when the plug and charging booleans do not change.
    var menuFingerprint: [Int] {
        [percent, charging ? 1 : 0, chargingKnown ? 1 : 0, plugged ? 1 : 0, sourceKnown ? 1 : 0,
         physicalAdapter ? 1 : 0, full ? 1 : 0, available ? 1 : 0, watts < -0.5 ? 1 : 0]
    }
    var maximumHealth: Int { design > 0 && rawMaximumCapacity > 0 ? Self.clampedPercent(Double(rawMaximumCapacity) / Double(design) * 100) : health }
    /// A ratio as a 0...100 percentage. Corrupt operands can make the ratio non-finite or
    /// larger than `Int` can hold, and `Int(_:)` traps on both; a missing value is 0 and an
    /// overflowing one is capped at 100.
    static func clampedPercent(_ ratio: Double) -> Int {
        guard ratio.isFinite else { return 0 }
        return min(100, max(0, Int(exactly: ratio.rounded()) ?? 100))
    }
    /// IOKit omits health keys rather than reporting measured zeros, so the model's 0/"Unknown"
    /// defaults mean "not reported". These gates keep presentation from turning a missing key into
    /// a real 0 mAh capacity, an Unknown condition, or a 0% health reading.
    var designCapacityAvailable: Bool { available && design > 0 }
    var maximumCapacityAvailable: Bool { available && rawMaximumCapacity > 0 }
    var nominalCapacityAvailable: Bool { available && capacity > 0 }
    var conditionReported: Bool {
        guard available else { return false }
        let text = condition.trimmingCharacters(in: .whitespacesAndNewlines)
        return !text.isEmpty && text.caseInsensitiveCompare("Unknown") != .orderedSame
    }
    /// Positive raw/design operands are affirmative health evidence even when the ratio rounds
    /// down to 0% on an extremely worn battery. The capacity-derived fallback has no separate
    /// operands, so its zero remains ambiguous and unavailable as before.
    var healthAvailable: Bool {
        guard available else { return false }
        if design > 0 && rawMaximumCapacity > 0 { return true }
        return maximumHealth > 0
    }
    var cycleCountReported: Bool { available && cycleCountAvailable }
    /// A real terminal-voltage key. Zero/negative values are sentinel or missing data for a Mac
    /// battery, not a measurable operating voltage.
    var voltageReported: Bool { available && voltage > 0 }
    /// Signed watts are measured when both operands existed. A nonzero wattage is also proof that
    /// they existed when the value was produced (useful for retained/test snapshots); only the
    /// default zero is ambiguous and therefore not evidence of an idle battery.
    var batteryPowerReported: Bool {
        guard available else { return false }
        return (voltageReported && currentAmps != nil) || (watts.isFinite && watts != 0)
    }
    static func temperatureCelsius(raw: Double) -> Double? {
        guard raw > 0 else { return nil }
        let value = raw / 10 - 273.15
        return (-20...100).contains(value) ? value : nil
    }
    private static var cachedCondition: (value: String, readAt: Date)?
    private static let conditionLock = NSLock()

    /// CoreFoundation numbers and booleans both bridge in surprising ways: `NSNumber(value: 1)`
    /// casts to `true`, and `true` casts to `NSNumber`. IOKit uses real CFBoolean values for its
    /// boolean keys, so accepting numeric zero/one would turn wrong types into power-source facts.
    private static func booleanValue(_ value: Any?) -> Bool? {
        guard let value else { return nil }
        let object = value as CFTypeRef
        guard CFGetTypeID(object) == CFBooleanGetTypeID() else { return nil }
        return CFBooleanGetValue((object as! CFBoolean))
    }
    private static func numberValue(_ value: Any?) -> NSNumber? {
        guard let value else { return nil }
        let object = value as CFTypeRef
        guard CFGetTypeID(object) == CFNumberGetTypeID() else { return nil }
        return value as? NSNumber
    }
    private static func finiteNumber(_ value: Any?) -> Double? {
        guard let number = numberValue(value)?.doubleValue, number.isFinite else { return nil }
        return number
    }
    private static func number(_ value: Any?, in range: ClosedRange<Double>) -> Double? {
        guard let number = finiteNumber(value), range.contains(number) else { return nil }
        return number
    }
    private static func integer(_ value: Any?, in range: ClosedRange<Int>) -> Int? {
        guard let raw = finiteNumber(value),
              raw >= Double(range.lowerBound), raw <= Double(range.upperBound),
              let integer = Int(exactly: raw.rounded(.towardZero)) else { return nil }
        return integer
    }

    /// IOKit reports 65535 (and sometimes 0) for "unknown". Reject non-finite values before
    /// converting to `Int`, which would trap; only a positive, non-sentinel number is a real
    /// estimate the UI may show.
    static func validEstimateMinutes(_ raw: Double) -> Int? {
        guard raw.isFinite, raw > 0, raw < 65535 else { return nil }
        let minutes = Int(raw)
        return minutes > 0 ? minutes : nil
    }
    /// Match each OS estimate to the condition it describes. `AvgTimeToEmpty` is only meaningful
    /// when the Mac is actually on battery or is confirmed to be discharging; a plugged, paused
    /// reading must not borrow it. `AvgTimeToFull` is only meaningful while charging is explicitly
    /// reported and the source is not explicitly unplugged. A missing source or charging key is
    /// not evidence for either direction, except that a confirmed negative cell current is real
    /// signed-discharge evidence on its own.
    static func systemTimeEstimate(values: [String: Any], charging: Bool, chargingKnown: Bool,
                                   plugged: Bool, sourceKnown: Bool, watts: Double) -> BatterySystemTimeEstimate? {
        func n(_ key: String) -> Double { finiteNumber(values[key]) ?? 0 }
        let explicitlyCharging = chargingKnown && charging
        let explicitlyUnplugged = sourceKnown && !plugged
        if explicitlyCharging {
            guard !explicitlyUnplugged, let minutes = validEstimateMinutes(n("AvgTimeToFull")) else { return nil }
            return .init(direction: .toFull, minutes: minutes, basis: .charging)
        }
        guard let minutes = validEstimateMinutes(n("AvgTimeToEmpty")) else { return nil }
        if explicitlyUnplugged { return .init(direction: .toEmpty, minutes: minutes, basis: .unplugged) }
        if watts < -0.5 { return .init(direction: .toEmpty, minutes: minutes, basis: .signedDischarge) }
        return nil
    }
    static func read() -> Self {
        let service = IOServiceGetMatchingService(kIOMainPortDefault, IOServiceMatching("AppleSmartBattery"))
        guard service != 0 else { var missing = Self(); missing.hardwareMissing = true; return missing }
        defer { IOObjectRelease(service) }
        var properties: Unmanaged<CFMutableDictionary>?
        guard IORegistryEntryCreateCFProperties(service, &properties, kCFAllocatorDefault, 0) == KERN_SUCCESS,
              let values = properties?.takeRetainedValue() as? [String: Any] else { return Self() }
        var snapshot = parse(values)
        snapshot.condition = conditionLock.withLock { batteryCondition(fallback: snapshot.condition) }
        return snapshot
    }

    private static func batteryCondition(fallback: String) -> String {
        let now = Date()
        if let cached = cachedCondition, now.timeIntervalSince(cached.readAt) < 300 {
            return cached.value
        }
        var condition = fallback
        if let info = IOPSCopyPowerSourcesInfo()?.takeRetainedValue(), let sources = IOPSCopyPowerSourcesList(info)?.takeRetainedValue() as? [CFTypeRef] {
            for source in sources {
                if let description = IOPSGetPowerSourceDescription(info, source)?.takeUnretainedValue() as? [String: Any] {
                    let reportedCondition = description["BatteryHealthCondition"] as? String ?? ""
                    let health = description["BatteryHealth"] as? String ?? ""
                    if !reportedCondition.isEmpty { condition = reportedCondition }
                    else if !health.isEmpty { condition = health }
                }
            }
            if condition != "Unknown" { cachedCondition = (condition, now) }
        }
        return condition
    }
    static func parse(_ values: [String: Any]) -> Self {
        func n(_ key: String) -> Double { finiteNumber(values[key]) ?? 0 }
        func i(_ key: String, in range: ClosedRange<Int>) -> Int { integer(values[key], in: range) ?? 0 }
        var s = Self(); s.available = true
        s.percent = i("CurrentCapacity", in: 0...100)
        if let chargingValue = booleanValue(values["IsCharging"]) {
            s.chargingKnown = true
            s.charging = chargingValue
        }
        if let sourceValue = booleanValue(values["ExternalConnected"]) {
            s.sourceKnown = true
            s.plugged = sourceValue
        }
        s.physicalAdapter = booleanValue(values["AppleRawExternalConnected"]) ?? s.plugged
        s.full = booleanValue(values["FullyCharged"]) ?? false
        // Mac notebook capacities are far below 30 Ah. The generous upper bound still rejects
        // the 65,535 sentinel and other impossible values instead of presenting them as measured.
        s.capacity = i("NominalChargeCapacity", in: 0...30_000)
        s.design = i("DesignCapacity", in: 0...30_000)
        if let cycles = integer(values["CycleCount"], in: 0...10_000) {
            s.cycles = cycles
            s.cycleCountAvailable = true
        }
        s.health = s.design > 0 ? Self.clampedPercent(Double(s.capacity) / Double(s.design) * 100) : 0
        s.rawMaximumCapacity = i("AppleRawMaxCapacity", in: 0...30_000)
        if s.rawMaximumCapacity > 0, let rawCurrent = number(values["AppleRawCurrentCapacity"], in: 0...30_000) {
            let percent = rawCurrent / Double(s.rawMaximumCapacity) * 100
            if percent.isFinite { s.hardwarePercent = min(100, max(0, percent)) }
        }
        s.condition = values["BatteryHealth"] as? String ?? "Unknown"
        s.temperature = temperatureCelsius(raw: n("Temperature"))
        // Battery terminal voltage is millivolts and current is signed milliamps: negative current
        // is a real discharge, but negative/implausible voltage cannot produce a meaningful wattage.
        let millivolts = number(values["Voltage"], in: 0...30_000)
        s.voltage = (millivolts ?? 0) / 1000
        if let milliamps = number(values["Amperage"], in: -30_000...30_000) {
            s.currentAmps = milliamps / 1000
            if let millivolts, millivolts > 0 {
                s.watts = milliamps * millivolts / 1_000_000
            }
        }
        s.systemTimeEstimate = systemTimeEstimate(values: values, charging: s.charging, chargingKnown: s.chargingKnown,
                                                  plugged: s.plugged, sourceKnown: s.sourceKnown, watts: s.watts)
        if let telemetry = values["PowerTelemetryData"] as? [String: Any] {
            // Telemetry uses millivolts/milliamps/milliwatts. Negative, non-finite and absurdly
            // large values mean the measurement is unavailable; they must not become displayed zeros.
            if let mw = number(telemetry["SystemPowerIn"], in: 0...1_000_000) { s.adapterWatts = mw / 1000 }
            if let mv = number(telemetry["SystemVoltageIn"], in: 0...60_000) { s.adapterVoltage = mv / 1000 }
            if let ma = number(telemetry["SystemCurrentIn"], in: 0...30_000) { s.adapterCurrent = ma / 1000 }
            if s.adapterWatts == nil, s.adapterVoltage > 0, s.adapterCurrent > 0 { s.adapterWatts = s.adapterVoltage * s.adapterCurrent }
            if let mw = number(telemetry["SystemLoad"], in: 0...1_000_000) { s.systemWatts = mw / 1000 }
            if let mw = number(telemetry["AdapterEfficiencyLoss"], in: 0...1_000_000), s.adapterWatts ?? 0 > 0 { s.adapterLossWatts = mw / 1000 }
        }
        if let adapter = values["AdapterDetails"] as? [String: Any] {
            s.adapterFirmware = adapter["FwVersion"] as? String
            s.adapterName = adapter["Name"] as? String
            s.adapterManufacturer = adapter["Manufacturer"] as? String ?? "—"
            // AdapterDetails' voltage/current are the negotiated contract ceiling, not the live
            // draw. Live readings come only from PowerTelemetryData above; Rated Power remains
            // the contract value and live rows stay unavailable when telemetry is absent.
            s.adapterMaxWatts = number(adapter["Watts"], in: 0...500) ?? 0
            s.physicalAdapter = s.physicalAdapter || s.adapterMaxWatts > 0
        }
        return s
    }
}
