import Foundation

/// Pure temperature formatting, outside BatteryModel so the harness can pin it.
enum TemperatureFormat {
    static func text(_ celsius: Double?, fahrenheit: Bool, locale: Locale = CopyText.locale) -> String {
        guard let c = celsius else { return "—" }
        return DisplayFormat.temperature(c, fahrenheit: fahrenheit, locale: locale)
    }
}

/// Pure battery-field formatting for menu-bar metrics. Returns nil for keys that
/// need model state (those stay on BatteryModel.metric). Dashes, never zeros, for
/// unavailable values.
enum MetricFormatting {

    /// macOS reports battery condition as an English enum-like string. Translate only the values
    /// we recognise; an unknown future value is preserved rather than guessed.
    static func conditionText(_ condition: String, reported: Bool) -> String {
        guard reported else { return "—" }
        switch condition {
        case "Normal": return CopyText.tr("Normal")
        case "Good": return CopyText.tr("Good")
        case "Check Battery": return CopyText.tr("Check Battery")
        case "Service Battery": return CopyText.tr("Service Battery")
        case "Fair": return CopyText.tr("Fair")
        case "Poor": return CopyText.tr("Poor")
        default: return condition
        }
    }

    static func text(_ key: String, battery: BatterySnapshot, fahrenheit: Bool, locale: Locale = CopyText.locale) -> String? {
        switch key {
        case "percentage": return BatteryReadoutCopy.percentageText(percent: battery.percent, available: battery.available)
        // Spec: whole percent, "--" when the battery management system value can't be read.
        case "hardware": return battery.hardwarePercent.map { DisplayFormat.percent($0.rounded(.down), locale: locale) } ?? "--"
        case "temperature": return TemperatureFormat.text(battery.temperature, fahrenheit: fahrenheit, locale: locale)
        case "power": return battery.available ? DisplayFormat.watts(battery.watts, signed: true, locale: locale) : "—"
        case "voltage": return battery.available ? DisplayFormat.volts(battery.voltage, locale: locale) : "—"
        case "current": return battery.available ? DisplayFormat.amps(battery.voltage > 0 ? battery.watts / battery.voltage : 0, signed: true, locale: locale) : "—"
        case "cycles": return battery.cycleCountReported ? DisplayFormat.decimal(Double(battery.cycles), digits: 0, grouped: true, locale: locale) : "—"
        case "health": return battery.healthAvailable ? DisplayFormat.percent(Double(battery.maximumHealth), locale: locale) : "—"
        case "capacity": return battery.nominalCapacityAvailable ? DisplayFormat.milliampHours(battery.capacity, locale: locale) : "—"
        case "condition": return conditionText(battery.condition, reported: battery.conditionReported)
        case "system": return battery.systemWatts.map { DisplayFormat.watts($0, locale: locale) } ?? "—"
        case "adapterPower": return battery.adapterWatts.map { DisplayFormat.watts($0, locale: locale) } ?? "—"
        // Adapter readings are only real while a charger is physically attached; without one
        // the menu bar shows nothing (the item hides) instead of live-looking zeros. A zero while
        // attached means the live telemetry channel did not report, not a measured absence of draw.
        case "adapterVoltage": return battery.physicalAdapter ? (battery.adapterVoltage > 0 ? DisplayFormat.volts(battery.adapterVoltage, locale: locale) : "—") : ""
        case "adapterCurrent": return battery.physicalAdapter ? (battery.adapterCurrent > 0 ? DisplayFormat.amps(battery.adapterCurrent, locale: locale) : "—") : ""
        default: return nil
        }
    }
}
