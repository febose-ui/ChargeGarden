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
    expect(TemperatureFormat.text(30, fahrenheit: false, locale: enUS) == "30.0\u{00A0}°C", "temperature: Celsius passthrough")
    expect(TemperatureFormat.text(30, fahrenheit: true, locale: enUS) == "86.0\u{00A0}°F", "temperature: exact Fahrenheit conversion")
    expect(TemperatureFormat.text(0, fahrenheit: true, locale: enUS) == "32.0\u{00A0}°F", "temperature: freezing converts exactly")
    expect(TemperatureFormat.text(-5.25, fahrenheit: false, locale: enUS) == "-5.2\u{00A0}°C", "temperature: negative single decimal")

    let full = BatterySnapshot.parse(["CurrentCapacity": 72, "AppleRawCurrentCapacity": 3500, "AppleRawMaxCapacity": 4700,
                                      "DesignCapacity": 5000, "CycleCount": 312, "Temperature": 3100, "Voltage": 12600,
                                      "Amperage": -1500, "ExternalConnected": true, "AppleRawExternalConnected": true,
                                      "PowerTelemetryData": ["SystemPowerIn": 30000, "SystemVoltageIn": 20000, "SystemCurrentIn": 1500],
                                      "AdapterDetails": ["Watts": 60, "AdapterVoltage": 20000, "Current": 3000]])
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
    expect(MetricFormatting.text("power", battery: full, fahrenheit: false)!.hasSuffix(DisplayFormat.unitSpace + "W") &&
           MetricFormatting.text("power", battery: full, fahrenheit: false)!.contains("+") ||
           MetricFormatting.text("power", battery: full, fahrenheit: false)!.contains("-"),
           "power: signed watts")
    expect(MetricFormatting.text("power", battery: empty, fahrenheit: false) == "—", "power: unavailable dashes")
    expect(MetricFormatting.text("voltage", battery: empty, fahrenheit: false) == "—", "voltage: unavailable dashes")
    expect(MetricFormatting.text("current", battery: empty, fahrenheit: false) == "—", "current: unavailable dashes")

    // Current is a direct signed `Amperage` measurement. A missing/implausible voltage prevents
    // watts, but must not erase or invert the current that IOKit did report.
    let zeroVolt = BatterySnapshot.parse(["CurrentCapacity": 50, "Voltage": 0, "Amperage": -1000])
    expect(zeroVolt.watts == 0 && zeroVolt.currentAmps == -1,
           "current fixture: invalid voltage blocks derived watts but preserves measured amps")
    expect(MetricFormatting.text("current", battery: zeroVolt, fahrenheit: false, locale: enUS) == "-1.00\u{00A0}A",
           "current: invalid voltage does not erase the measured discharge current (\(MetricFormatting.text("current", battery: zeroVolt, fahrenheit: false)!))")
    let noCurrent = BatterySnapshot.parse(["CurrentCapacity": 50, "Voltage": 12000])
    expect(noCurrent.currentAmps == nil && MetricFormatting.text("current", battery: noCurrent, fahrenheit: false, locale: enUS) == "—",
           "current: absent Amperage is unavailable rather than a derived zero")
    expect(!noCurrent.batteryPowerReported && MetricFormatting.text("power", battery: noCurrent, fahrenheit: false, locale: enUS) == "—",
           "power: absent Amperage is unavailable rather than a fabricated idle zero")
    expect(MetricFormatting.text("voltage", battery: noCurrent, fahrenheit: false, locale: enUS) == "12.00\u{00A0}V",
           "voltage: a reported terminal voltage still renders without current")
    let noVoltage = BatterySnapshot.parse(["CurrentCapacity": 50, "Amperage": 0])
    expect(!noVoltage.voltageReported && MetricFormatting.text("voltage", battery: noVoltage, fahrenheit: false, locale: enUS) == "—",
           "voltage: absent Voltage is unavailable rather than 0.00\u{00A0}V")
    expect(noVoltage.currentAmps == 0 && !noVoltage.batteryPowerReported && MetricFormatting.text("power", battery: noVoltage, fahrenheit: false, locale: enUS) == "—",
           "power: absent Voltage is unavailable even when current is a measured zero")
    let measuredIdle = BatterySnapshot.parse(["CurrentCapacity": 50, "Voltage": 12000, "Amperage": 0])
    expect(measuredIdle.batteryPowerReported && MetricFormatting.text("power", battery: measuredIdle, fahrenheit: false, locale: enUS)?.contains("0") == true,
           "power: a real zero-amp reading with valid voltage remains a measured idle zero")

    // Power Flow receives the same availability fact: missing battery operands are nil, not a
    // fabricated zero that both silences the explanatory copy and invents an adapter-only Mac load.
    let missingBatteryFlow = PowerFlowModel.make(adapter: 20, battery: nil, system: nil, externalPower: true, sourceKnown: true, soc: 2)
    expect(missingBatteryFlow.batteryWatts == nil && !missingBatteryFlow.macWattsAvailable,
           "power flow: absent battery operands are unmeasured rather than idle zero")
    let missingBatteryCopy = PowerFlowModel.make(adapter: 20, battery: nil, system: 8, externalPower: true, sourceKnown: true, soc: 2)
    expect(missingBatteryCopy.caption == AppText.PowerFlow.pluggedInBatteryPowerIsnTReported,
           "power flow: missing battery operands use the not-reported explanation")

    // One consistency invariant across the menu metric, tooltip and Power Flow: missing operands
    // are unavailable everywhere; a measured zero is a zero everywhere. The three surfaces read
    // the same snapshot fields rather than applying local guesses.
    expect(MetricFormatting.text("power", battery: noVoltage, fahrenheit: false, locale: enUS) == "—"
           && MetricFormatting.text("power", battery: measuredIdle, fahrenheit: false, locale: enUS) != "—",
           "measured consistency: menu power distinguishes absent operands from a measured zero")
    expect(measuredIdle.batteryPowerReported && !noVoltage.batteryPowerReported,
           "measured consistency: one availability bit drives every battery-power surface")

    var nonZeroRetained = BatterySnapshot()
    nonZeroRetained.available = true
    nonZeroRetained.watts = -8
    expect(nonZeroRetained.batteryPowerReported && MetricFormatting.text("power", battery: nonZeroRetained, fahrenheit: false, locale: enUS)?.contains("-") == true,
           "power: a nonzero retained wattage is proof of measurement even when operands are no longer present")

    // History keeps the legacy numeric key for file compatibility, but the explicit availability
    // flag decides whether export/analysis may treat it as measured. A false missing-operand zero
    // exports blank; a real zero-amp sample exports 0.00.
    let missingHistory = TelemetryPoint(time: Date(timeIntervalSinceReferenceDate: 790_000_000), percent: 50, temperature: nil,
                                        batteryWatts: 0, systemWatts: nil, batteryWattsAvailable: false,
                                        health: nil, cycles: nil, healthAvailable: false, cyclesAvailable: false, plugged: true)
    let idleHistory = TelemetryPoint(time: Date(timeIntervalSinceReferenceDate: 790_000_060), percent: 50, temperature: nil,
                                     batteryWatts: 0, systemWatts: nil, batteryWattsAvailable: true,
                                     health: nil, cycles: nil, healthAvailable: false, cyclesAvailable: false, plugged: true)
    let historyCSV = InsightsMath.telemetryCSV([missingHistory, idleHistory])
    let csvLines = historyCSV.components(separatedBy: "\n")
    expect(csvLines.count >= 3 && csvLines[1].contains(",,,") && csvLines[2].contains("0.00"),
           "history export: missing battery power is blank while a measured zero remains 0.00 — \(historyCSV)")
    expect(missingHistory.measuredBatteryWatts == nil && idleHistory.measuredBatteryWatts == 0,
           "history availability: one flag distinguishes missing operands from a measured idle zero")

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
        expect(MetricFormatting.text("adapterVoltage", battery: full, fahrenheit: false)!.hasSuffix(DisplayFormat.unitSpace + "V"),
               "adapterVoltage: attached charger renders volts")
        expect(MetricFormatting.text("adapterCurrent", battery: full, fahrenheit: false, locale: enUS) == "1.50\u{00A0}A",
               "adapterCurrent: attached charger renders live telemetry amps")
    }
    let contractOnly = BatterySnapshot.parse(["ExternalConnected": true, "AdapterDetails": ["Watts": 60, "AdapterVoltage": 20000, "Current": 3000]])
    expect(MetricFormatting.text("adapterVoltage", battery: contractOnly, fahrenheit: false) == "—"
           && MetricFormatting.text("adapterCurrent", battery: contractOnly, fahrenheit: false) == "—",
           "adapterVoltage/current: contract ceilings dash instead of posing as live readings")
    expect(MetricFormatting.text("system", battery: empty, fahrenheit: false) == "—", "system: missing telemetry dashes")
    expect(MetricFormatting.text("adapterPower", battery: empty, fahrenheit: false) == "—", "adapterPower: missing telemetry dashes")

    // Explicit locales pin localized decimal separators and percent spacing without depending on
    // the host machine's language. Production defaults remain Locale.current.
    expect(TemperatureFormat.text(30, fahrenheit: false, locale: deDE) == "30,0\u{00A0}°C", "temperature: German decimal comma")
    expect(DisplayFormat.watts(12.5, locale: deDE) == "12,5\u{00A0}W", "watts: German decimal comma")
    expect(DisplayFormat.percent(72, locale: enUS) == "72%", "percent: en_US compact suffix")
    expect(DisplayFormat.percent(72, locale: deDE).contains("72") && DisplayFormat.percent(72, locale: deDE).contains("%"), "percent: localized percent keeps value and symbol")
    expect(DisplayFormat.volts(12.34, locale: deDE) == "12,34\u{00A0}V", "volts: German decimal comma")
    expect(DisplayFormat.amps(-1.25, locale: deDE) == "-1,25\u{00A0}A", "amps: German decimal comma")
    expect(DisplayFormat.decimal(1234, digits: 0, grouped: true, locale: enUS) == "1,234", "grouped number: en_US separator")
    expect(DisplayFormat.decimal(1234, digits: 0, grouped: true, locale: deDE) == "1.234", "grouped number: German separator")
    expect(DisplayFormat.compactDuration(minutes: 307, locale: enUS) == "5h\u{00A0}07m", "compact duration: padded minute shape")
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


// MARK: - User-facing copy source audit

/// Removes Swift interpolation segments from a source string literal. The audit only classifies
/// the literal text around them; nested parentheses inside the expression are skipped balancedly.
func copyAuditRemovingInterpolations(_ literal: String) -> String {
    var result = ""
    var index = literal.startIndex
    while index < literal.endIndex {
        let next = literal.index(after: index)
        if literal[index] == "\\", next < literal.endIndex, literal[next] == "(" {
            var depth = 1
            index = literal.index(after: next)
            while index < literal.endIndex && depth > 0 {
                if literal[index] == "(" { depth += 1 }
                if literal[index] == ")" { depth -= 1 }
                index = literal.index(after: index)
            }
        } else {
            result.append(literal[index])
            index = next
        }
    }
    return result
}

/// Conservative natural-language classifier for strings in view sources. Lower-case identifiers,
/// keys, paths and SF symbols (no spaces and no capitals) are technical. Caplitalized one-word
/// buttons, lowercase common actions and multiword prose are user copy and belong in AppText.
func copyAuditLooksLikeUserCopy(_ literal: String, prefix: String = "") -> Bool {
    if literal == "ChargeGarden.Main" { return false } // frame autosave identifier, never shown
    let trimmed = copyAuditRemovingInterpolations(literal).trimmingCharacters(in: .whitespacesAndNewlines)
    guard trimmed.range(of: "[A-Za-z]", options: .regularExpression) != nil else { return false }
    if ["W", "V", "A", "h", "s"].contains(trimmed) { return false } // unit suffixes, not prose
    let common: Set<String> = ["cancel", "done", "open", "apply", "save", "reset", "clear", "back", "start", "stop", "edit", "quit", "settings…", "automatic", "enabled", "disabled", "prevent", "target", "name", "allow", "now", "today", "yesterday", "unknown", "other", "idle", "none"]
    let lower = trimmed.lowercased()
    let wordCount = trimmed.range(of: "[A-Za-z]+", options: .regularExpression) != nil ? (try? NSRegularExpression(pattern: "[A-Za-z]+"))?.numberOfMatches(in: trimmed, range: NSRange(trimmed.startIndex..., in: trimmed)) ?? 0 : 0
    // Lowercase action words are also common wire/config values ("cancel", "automatic", "open").
    // Treat them as copy only when the immediately preceding syntax presents them to a person.
    if !trimmed.contains(" "), lower == trimmed {
        guard common.contains(lower) else { return false }
        let presentation = #"(?:Button|Text|Label|Picker|Toggle|Menu|DatePicker|TextField)\(\s*$|(?:title|message|detail|hint|withTitle)\s*:\s*$|\.(?:help|accessibilityLabel|accessibilityValue|accessibilityHint)\(\s*$"#
        return prefix.range(of: presentation, options: .regularExpression) != nil
    }
    if wordCount >= 2, trimmed.range(of: #"\s|[…→/:;,.]"#, options: .regularExpression) != nil { return true }
    if wordCount == 1, common.contains(lower) || trimmed.first?.isUppercase == true { return true }
    return false
}

/// Broad copy ratchet for view sources: any natural-language string literal in a SwiftUI/AppKit
/// view file is user-facing, whether it is a label, explanation, help string, accessibility value,
/// alert, menu item or feature-catalog detail. Moving it to AppText keeps wording consistent and
/// makes future translation extraction possible. Model files are deliberately out of scope here;
/// their state-dependent sentences are separate, typed copy.
func userFacingStringSourceAudit() {
    let appDirectory = URL(fileURLWithPath: FileManager.default.currentDirectoryPath).appendingPathComponent("NativeApp")
    let names = ((try? FileManager.default.contentsOfDirectory(atPath: appDirectory.path)) ?? []).sorted()
    expect(!names.isEmpty, "user copy audit: NativeApp sources are readable")
    let stringPattern = #""((?:[^"\\]|\\.)*)""#
    guard let stringRegex = try? NSRegularExpression(pattern: stringPattern) else {
        expect(false, "user copy audit: regex should compile")
        return
    }
    var offenders: [String] = []
    for name in names where name.hasSuffix(".swift") && !name.hasPrefix("Checks") && !name.hasPrefix("ParityChecks") && name != "Localisation.swift" && name != "SettingsSearch.swift" && !name.hasPrefix("AppTextCopy") {
        let url = appDirectory.appendingPathComponent(name)
        guard let text = try? String(contentsOf: url, encoding: .utf8) else {
            expect(false, "user copy audit: cannot read \(name)")
            continue
        }
        let isViewSource = text.range(of: #": View\b|some View\b|View \{|NSViewRepresentable|NSHosting"#, options: .regularExpression) != nil
        guard isViewSource else { continue }
        for (index, lineSubsequence) in text.split(separator: "\n", omittingEmptySubsequences: false).enumerated() {
            let line = String(lineSubsequence)
            if line.trimmingCharacters(in: .whitespaces).hasPrefix("//") { continue }
            let nsLine = line as NSString
            for match in stringRegex.matches(in: line, range: NSRange(line.startIndex..., in: line)) {
                guard match.numberOfRanges > 1 else { continue }
                let literal = nsLine.substring(with: match.range(at: 1))
                let prefix = match.range.location > 0 ? nsLine.substring(to: match.range.location) : ""
                let technicalContext = line.contains("perfLog.") || line.contains("Logger(") || line.contains("closePopover(reason:") || line.contains("URL(fileURLWithPath:") || line.contains("forClassName:") || line.contains("formatter.dateFormat") || line.contains("calibration[\"phase\"]") || line.trimmingCharacters(in: .whitespaces).hasPrefix("case ")
                if !technicalContext, copyAuditLooksLikeUserCopy(literal, prefix: prefix) {
                    let preview = copyAuditRemovingInterpolations(literal).prefix(48)
                    offenders.append("\(name):\(index + 1) ‘\(preview)’")
                }
            }
        }
    }
    expect(offenders.isEmpty, "user copy audit: \(offenders.count) hard-coded user-facing string(s), first: \(offenders.prefix(18).joined(separator: " | "))")
}
