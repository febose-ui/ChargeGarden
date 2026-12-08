import Foundation

/// Pure temperature formatting, outside BatteryModel so the harness can pin it.
enum TemperatureFormat {
    static func text(_ celsius: Double?, fahrenheit: Bool) -> String {
        guard let c = celsius else { return "—" }
        return String(format: fahrenheit ? "%.1f °F" : "%.1f °C", fahrenheit ? c * 1.8 + 32 : c)
    }
}

/// Pure battery-field formatting for menu-bar metrics. Returns nil for keys that
/// need model state (those stay on BatteryModel.metric). Dashes, never zeros, for
/// unavailable values.
enum MetricFormatting {
    static func text(_ key: String, battery: BatterySnapshot, fahrenheit: Bool) -> String? {
        switch key {
        case "percentage": return BatteryReadoutCopy.percentageText(percent: battery.percent, available: battery.available)
        // Spec: whole percent, "--" when the battery management system value can't be read.
        case "hardware": return battery.hardwarePercent.map { String(format: "%.0f%%", $0.rounded(.down)) } ?? "--"
        case "temperature": return TemperatureFormat.text(battery.temperature, fahrenheit: fahrenheit)
        case "power": return battery.available ? String(format: "%+.1f W", battery.watts) : "—"
        case "voltage": return battery.available ? String(format: "%.2f V", battery.voltage) : "—"
        case "current": return battery.available ? String(format: "%+.2f A", battery.voltage > 0 ? battery.watts / battery.voltage : 0) : "—"
        case "cycles": return battery.cycleCountReported ? String(battery.cycles) : "—"
        case "health": return battery.healthAvailable ? "\(battery.maximumHealth)%" : "—"
        case "capacity": return battery.nominalCapacityAvailable ? "\(battery.capacity) mAh" : "—"
        case "condition": return battery.conditionReported ? battery.condition : "—"
        case "system": return battery.systemWatts.map { String(format: "%.1f W", $0) } ?? "—"
        case "adapterPower": return battery.adapterWatts.map { String(format: "%.1f W", $0) } ?? "—"
        // Adapter readings are only real while a charger is physically attached; without one
        // the menu bar shows nothing (the item hides) instead of live-looking zeros.
        case "adapterVoltage": return battery.physicalAdapter ? String(format: "%.2f V", battery.adapterVoltage) : ""
        case "adapterCurrent": return battery.physicalAdapter ? String(format: "%.2f A", battery.adapterCurrent) : ""
        default: return nil
        }
    }
}
