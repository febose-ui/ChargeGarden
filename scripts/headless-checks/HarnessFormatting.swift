import Foundation
import SwiftUI
import AppKit

// Headless verification harness: links the app sources but never creates an
// NSApplication, window, status item or view host, and only writes to temp files.
// Run through scripts/check-headless.sh.

/// Pins the pure formatting extracted into Formatting.swift (item 4): every dash,
/// rounding rule and unit conversion the menu bar can show.
@MainActor func metricFormattingProperties() {
    let enUS = Locale(identifier: "en_US")
    let deDE = Locale(identifier: "de_DE")
    // Temperature: absent reads are dashes, conversion is exact, one decimal always.
    expect(TemperatureFormat.text(nil, fahrenheit: false) == "—", "temperature: missing reads are a dash")
    expect(TemperatureFormat.text(nil, fahrenheit: true) == "—", "temperature: missing reads are a dash in Fahrenheit too")
    expect(TemperatureFormat.text(30, fahrenheit: false, locale: enUS) == "30.0 °C", "temperature: Celsius passthrough")
    expect(TemperatureFormat.text(30, fahrenheit: true, locale: enUS) == "86.0 °F", "temperature: exact Fahrenheit conversion")
    expect(TemperatureFormat.text(0, fahrenheit: true, locale: enUS) == "32.0 °F", "temperature: freezing converts exactly")
    expect(TemperatureFormat.text(-5.25, fahrenheit: false, locale: enUS) == "-5.2 °C", "temperature: negative single decimal")

    let full = BatterySnapshot.parse(["CurrentCapacity": 72, "AppleRawCurrentCapacity": 3500, "AppleRawMaxCapacity": 4700,
                                      "DesignCapacity": 5000, "CycleCount": 312, "Temperature": 3100, "Voltage": 12600,
                                      "Amperage": -1500, "ExternalConnected": true, "AppleRawExternalConnected": true,
                                      "AdapterDetails": ["Watts": 60, "Voltage": 20000, "Current": 3000]])
    let empty = BatterySnapshot()

    // Percentage: live values render, unavailable reads dash.
    expect(MetricFormatting.text("percentage", battery: full, fahrenheit: false) == "72%",
           "percentage: live value renders (\(MetricFormatting.text("percentage", battery: full, fahrenheit: false)!))")
    expect(MetricFormatting.text("percentage", battery: empty, fahrenheit: false) == "—%", "percentage: unavailable reads keep the dash placeholder")

    // Hardware percent floors and never rounds up; missing BMS value is "--".
    if let hardware = full.hardwarePercent {
        let text = MetricFormatting.text("hardware", battery: full, fahrenheit: false)!
        expect(text == String(format: "%.0f%%", hardware.rounded(.down)), "hardware: floors to whole percent (\(text))")
    } else { expect(false, "fixture should carry a hardware percent") }
    expect(MetricFormatting.text("hardware", battery: empty, fahrenheit: false) == "--", "hardware: unreadable BMS value is --")

    // Power/voltage/current carry signs and units; unavailable reads dash.
    expect(MetricFormatting.text("power", battery: full, fahrenheit: false)!.hasSuffix(" W") &&
           MetricFormatting.text("power", battery: full, fahrenheit: false)!.contains("+") ||
           MetricFormatting.text("power", battery: full, fahrenheit: false)!.contains("-"),
           "power: signed watts")
    expect(MetricFormatting.text("power", battery: empty, fahrenheit: false) == "—", "power: unavailable dashes")
    expect(MetricFormatting.text("voltage", battery: empty, fahrenheit: false) == "—", "voltage: unavailable dashes")
    expect(MetricFormatting.text("current", battery: empty, fahrenheit: false) == "—", "current: unavailable dashes")

    // Zero-voltage batteries never divide to NaN.
    let zeroVolt = BatterySnapshot.parse(["CurrentCapacity": 50, "Voltage": 0, "Amperage": -1000])
    expect(MetricFormatting.text("current", battery: zeroVolt, fahrenheit: false, locale: enUS) == "+0.00 A",
           "current: zero voltage yields zero current, never NaN (\(MetricFormatting.text("current", battery: zeroVolt, fahrenheit: false)!))")

    // Health/capacity/condition/cycles reflect per-field availability, never zeros.
    expect(MetricFormatting.text("cycles", battery: full, fahrenheit: false) == "312", "cycles: measured count renders")
    expect(MetricFormatting.text("cycles", battery: empty, fahrenheit: false) == "—", "cycles: unreported dashes")
    expect(MetricFormatting.text("health", battery: empty, fahrenheit: false) == "—", "health: unavailable dashes")
    expect(MetricFormatting.text("capacity", battery: empty, fahrenheit: false) == "—", "capacity: unavailable dashes")
    expect(MetricFormatting.text("condition", battery: empty, fahrenheit: false) == "—", "condition: unreported dashes")

    // Adapter readings only exist while a charger is physically attached.
    expect(MetricFormatting.text("adapterVoltage", battery: empty, fahrenheit: false) == "",
           "adapterVoltage: no charger means no text, not zeros")
    if full.physicalAdapter {
        expect(MetricFormatting.text("adapterVoltage", battery: full, fahrenheit: false)!.hasSuffix(" V"),
               "adapterVoltage: attached charger renders volts")
    }
    expect(MetricFormatting.text("system", battery: empty, fahrenheit: false) == "—", "system: missing telemetry dashes")
    expect(MetricFormatting.text("adapterPower", battery: empty, fahrenheit: false) == "—", "adapterPower: missing telemetry dashes")

    // Explicit locales pin localized decimal separators and percent spacing without depending on
    // the host machine's language. Production defaults remain Locale.current.
    expect(TemperatureFormat.text(30, fahrenheit: false, locale: deDE) == "30,0 °C", "temperature: German decimal comma")
    expect(DisplayFormat.watts(12.5, locale: deDE) == "12,5 W", "watts: German decimal comma")
    expect(DisplayFormat.percent(72, locale: enUS) == "72%", "percent: en_US compact suffix")
    expect(DisplayFormat.percent(72, locale: deDE).contains("72") && DisplayFormat.percent(72, locale: deDE).contains("%"), "percent: localized percent keeps value and symbol")
    expect(DisplayFormat.volts(12.34, locale: deDE) == "12,34 V", "volts: German decimal comma")
    expect(DisplayFormat.amps(-1.25, locale: deDE) == "-1,25 A", "amps: German decimal comma")
    expect(DisplayFormat.decimal(1234, digits: 0, grouped: true, locale: enUS) == "1,234", "grouped number: en_US separator")
    expect(DisplayFormat.decimal(1234, digits: 0, grouped: true, locale: deDE) == "1.234", "grouped number: German separator")
    expect(DisplayFormat.compactDuration(minutes: 307, locale: enUS) == "5h 07m", "compact duration: padded minute shape")
    if let afternoon = Calendar.current.date(from: DateComponents(year: 2026, month: 1, day: 2, hour: 14, minute: 5, second: 0)) {
        expect(DisplayFormat.time(afternoon, locale: enUS).contains("PM"), "time: en_US uses a meridiem")
        expect(DisplayFormat.time(afternoon, locale: deDE).hasPrefix("14:05"), "time: German 24-hour clock")
    } else { expect(false, "time fixture should construct") }

    // State-dependent keys are out of scope for the pure formatter.
    for key in ["lastFull", "remaining", "calibration", "heat", "sailing", "topUp", "unknown"] {
        expect(MetricFormatting.text(key, battery: full, fahrenheit: false) == nil, "formatting: '\(key)' stays on the model")
    }

    // Fuzz: formatting never crashes and never emits NaN/inf text for weird parsed values.
    var rng = SplitMix64(state: 0xF007)
    let keys = ["percentage", "hardware", "temperature", "power", "voltage", "current", "cycles", "health", "capacity", "condition", "system", "adapterPower", "adapterVoltage", "adapterCurrent"]
    let batteryKeys = ["CurrentCapacity", "IsCharging", "ExternalConnected", "AppleRawExternalConnected", "FullyCharged", "NominalChargeCapacity", "DesignCapacity", "CycleCount", "AppleRawMaxCapacity", "AppleRawCurrentCapacity", "BatteryHealth", "Temperature", "Voltage", "Amperage", "PowerTelemetryData", "AdapterDetails"]
    for trial in 0..<400 {
        var values: [String: Any] = [:]
        for key in batteryKeys where rng.int(0..<3) != 0 {
            switch rng.int(0..<4) {
            case 0: values[key] = rng.int(-1000..<100000)
            case 1: values[key] = rng.double() * 200_000 - 100_000
            case 2: values[key] = rng.int(0..<2) == 0
            default: values[key] = [Double.nan, Double.infinity, -Double.infinity][rng.int(0..<3)]
            }
        }
        let snapshot = BatterySnapshot.parse(values)
        for key in keys {
            guard let text = MetricFormatting.text(key, battery: snapshot, fahrenheit: rng.int(0..<2) == 0) else { continue }
            expect(!text.contains("nan") && !text.contains("inf"), "formatting never emits non-finite text (trial \(trial), \(key): \(text))")
        }
    }
}
