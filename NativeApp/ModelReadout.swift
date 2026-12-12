import SwiftUI
import AppKit
import ServiceManagement

enum DiagnosticsReport {
    static func make(osVersion: String, percent: Int, temperature: String, details: String, homeDirectory: String = NSHomeDirectory()) -> String {
        // Support reports follow the copy language like the rest of the app: the old header was a
        // raw English "Battery: NN% · …" with a locale-independent percent.
        let batteryLine = CopyText.format("Battery: {percent} · {temperature}", values: ["percent": DisplayFormat.percent(Double(percent)), "temperature": temperature])
        return redact("ChargeGarden 3\n" + osVersion + "\n" + batteryLine + "\n\n" + details, homeDirectory: homeDirectory)
    }
    /// Diagnostics are meant to be shared. They contain helper state, never credentials; this
    /// second line of defence strips secret-looking JSON values and private home paths anyway.
    static func redact(_ text: String, homeDirectory: String = NSHomeDirectory()) -> String {
        var result = text
        if !homeDirectory.isEmpty { result = result.replacingOccurrences(of: homeDirectory, with: "<home>") }
        result = replacing(#"/Users/[^/\s"',]+"#, in: result, with: "/Users/<redacted>")
        result = replacing(#"(?i)("[^"]*(?:password|secret|token|api[-_]?key)[^"]*"\s*:\s*")([^"]*)""#, in: result, with: "$1<redacted>")
        return result
    }
    private static func replacing(_ pattern: String, in text: String, with template: String) -> String {
        guard let expression = try? NSRegularExpression(pattern: pattern) else { return text }
        return expression.stringByReplacingMatches(in: text, range: NSRange(text.startIndex..., in: text), withTemplate: template)
    }
}

extension BatteryModel {
    func setPowerMode(_ mode: String, source: String) async {
        guard gardenReady && !busy else { return }; busy = true
        do { _ = try await backend.request("/garden/power", payload: ["source": source, "mode": mode]); message = AppText.ActionCopy.energyModeUpdated; lastActivityRead = .distantPast }
        catch { message = error.localizedDescription }
        busy = false; await refresh()
    }
    func setLowPowerPolicy(_ policy: LowPowerPolicy) async {
        do { try await applyEnergyPolicy(policy.rawValue, high: false); message = AppText.ActionCopy.lowPowerPolicy(policy.title); lastActivityRead = .distantPast }
        catch { message = error.localizedDescription }
        await refresh()
    }
    func manualSleep(_ enabled: Bool, minutes: Int? = nil) async {
        guard gardenReady && !busy else { return }
        if enabled && state.preferences.sleepOnUnplug {
            let reading = await refreshBatteryReadout(background: false)
            if !reading.physicalAdapter {
                message = blocked(AppText.ActionCopy.preventSleepUnpluggedTitle, AppText.ActionCopy.preventSleepUnpluggedDetail).localizedDescription
                return
            }
        }
        busy = true
        do {
            _ = try await backend.request("/garden/sleep", payload: ["enabled": enabled, "threshold": state.preferences.sleepBatteryThreshold, "onUnplug": state.preferences.sleepOnUnplug, "minutes": enabled ? (minutes ?? state.preferences.manualSleepDurationMinutes) : 0])
            message = enabled ? AppText.ActionCopy.manualSleepPreventionEnabled : AppText.ActionCopy.normalSleepRestored
        } catch { message = error.localizedDescription }
        busy = false; await refresh()
    }
    func stopManualSleepForQuit() async throws {
        guard gardenReady, careValues["manualSleep"] as? Bool == true else { return }
        _ = try await backend.request("/garden/sleep", payload: ["enabled": false, "threshold": state.preferences.sleepBatteryThreshold, "onUnplug": state.preferences.sleepOnUnplug, "minutes": 0])
    }
    func finishUI() {
        sleepExtras.restoreMute(); awake.update(system: false, display: false); telemetry.flush()
        dailyStats.flush()
    }
    /// Text for a menu bar item or Specifications row. The menu bar passes its own, more frequently
    /// read snapshot so live values refresh without republishing the whole model.
    func metric(_ key: String, battery b: BatterySnapshot? = nil) -> String {
        let battery = b ?? self.battery
        if let pure = MetricFormatting.text(key, battery: battery, fahrenheit: state.preferences.temperatureFahrenheit) { return pure }
        switch key {
        case "lastFull": return milestones.lastFullCharge.map { DisplayFormat.abbreviatedDateTime($0) } ?? CopyText.tr("Not observed yet")
        // The menu uses the same measured calculation as the hero and Level chart. A retained
        // value is withheld here (the graph names its freshness) so a pre-wake, pre-unplug or
        // failed-refresh estimate cannot masquerade as live in the menu strip.
        case "remaining":
            guard case .live = systemTimeEstimateReadout().freshness else { return "—" }
            return measuredTimeEstimate(snapshot: battery).map { BatteryTimeCalculationCopy.menuText($0) } ?? "—"
        // Status items appear only while the feature is actually doing something.
        case "calibration": return calibrationActive ? CopyText.tr("Calibrating") : ""
        case "heat": return care?.heatHeld == true ? CopyText.tr("Cooling") : ""
        case "sailing":
            // The only metric that needs the policy inputs; build them here instead of on
            // every menu-bar update for every item.
            var inputs = policyInputs; inputs.percent = battery.percent; inputs.charging = battery.charging
            inputs.physicalAdapter = battery.physicalAdapter; inputs.externalPower = battery.plugged; inputs.batteryWatts = battery.watts
            return ChargePolicy.sailingActive(inputs) ? CopyText.tr("Sailing") : ""
        case "topUp": return care?.topUp == true ? CopyText.tr("Top Up") : ""
        default: return "—"
        }
    }
    @discardableResult
    func moveWidget(_ source: String, relativeTo target: String, placement: WidgetOrder.Placement = .before) -> Bool {
        guard let order = WidgetOrder.moving(source, relativeTo: target, in: state.preferences.widgetOrder, placement: placement) else { return false }
        state.preferences.widgetOrder = order
        persist()
        return true
    }
    func exportDiagnostics() {
        let panel = NSSavePanel(); panel.nameFieldStringValue = "ChargeGarden-Diagnostics.txt"
        guard panel.runModal() == .OK, let url = panel.url else { return }
        let report = DiagnosticsReport.make(osVersion: ProcessInfo.processInfo.operatingSystemVersionString, percent: battery.percent, temperature: temperatureText, details: details)
        do { try report.write(to: url, atomically: true, encoding: .utf8); message = AppText.ActionCopy.diagnosticsSaved } catch { message = TelemetryExportCopy.failureMessage(ExportFailure.classify(error)) }
    }
    func backupSettings() {
        let panel = NSSavePanel(); panel.nameFieldStringValue = "ChargeGarden-Settings.json"
        guard panel.runModal() == .OK, let url = panel.url else { return }
        do { try StateStore(url: url).save(state, explicitlyReplacing: true); message = AppText.ActionCopy.settingsBackupSaved } catch { message = TelemetryExportCopy.failureMessage(ExportFailure.classify(error)) }
    }
    func chooseSettingsRestoreFile() -> URL? {
        let panel = NSOpenPanel(); panel.canChooseDirectories = false
        guard panel.runModal() == .OK else { return nil }
        return panel.url
    }
    func restoreSettings(from url: URL) {
        do {
            try replaceSettings(StateStore(url: url).load(), backupExtension: "before-restore")
            message = AppText.ActionCopy.settingsRestored
        } catch is DecodingError {
            message = AppText.ActionCopy.settingsFileInvalid
        } catch { message = AppText.ActionCopy.settingsNotRestored(error.localizedDescription) }
    }
}
