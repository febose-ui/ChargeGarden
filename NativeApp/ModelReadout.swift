import SwiftUI
import AppKit
import ServiceManagement

extension BatteryModel {
    func setPowerMode(_ mode: String, source: String) async {
        guard gardenReady && !busy else { return }; busy = true
        do { _ = try await backend.request("/garden/power", payload: ["source": source, "mode": mode]); message = "Energy mode updated."; lastActivityRead = .distantPast }
        catch { message = error.localizedDescription }
        busy = false; await refresh()
    }
    func setLowPowerPolicy(_ policy: LowPowerPolicy) async {
        do { try await applyEnergyPolicy(policy.rawValue, high: false); message = "Low Power Mode: " + policy.title + "."; lastActivityRead = .distantPast }
        catch { message = error.localizedDescription }
        await refresh()
    }
    func manualSleep(_ enabled: Bool, minutes: Int? = nil) async {
        guard gardenReady && !busy else { return }
        if enabled && state.preferences.sleepOnUnplug {
            let reading = await refreshBatteryReadout(background: false)
            if !reading.physicalAdapter {
                message = blocked("Prevent Sleep isn't available while unplugged", "\"Re-enable Sleep when Unplugged\" is turned on, so sleep can't be prevented manually while the charger is disconnected.").localizedDescription
                return
            }
        }
        busy = true
        do {
            _ = try await backend.request("/garden/sleep", payload: ["enabled": enabled, "threshold": state.preferences.sleepBatteryThreshold, "onUnplug": state.preferences.sleepOnUnplug, "minutes": enabled ? (minutes ?? state.preferences.manualSleepDurationMinutes) : 0])
            message = enabled ? "Manual sleep prevention enabled." : "Normal sleep restored."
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
        case "lastFull": return milestones.lastFullCharge?.formatted(date: .abbreviated, time: .shortened) ?? "Not observed yet"
        // The OS time estimate is directional and only valid for the condition it describes.
        // A retained value is withheld here (the graph names it last known) so the menu bar
        // cannot present a pre-wake, pre-unplug or failed-refresh estimate as live.
        case "remaining": return systemTimeEstimateReadout().menuText
        // Status items appear only while the feature is actually doing something.
        case "calibration": return calibrationActive ? "Calibrating" : ""
        case "heat": return care?.heatHeld == true ? "Cooling" : ""
        case "sailing":
            // The only metric that needs the policy inputs; build them here instead of on
            // every menu-bar update for every item.
            var inputs = policyInputs; inputs.percent = battery.percent; inputs.charging = battery.charging
            inputs.physicalAdapter = battery.physicalAdapter; inputs.externalPower = battery.plugged; inputs.batteryWatts = battery.watts
            return ChargePolicy.sailingActive(inputs) ? "Sailing" : ""
        case "topUp": return care?.topUp == true ? "Top Up" : ""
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
        let report = "ChargeGarden 3\n" + ProcessInfo.processInfo.operatingSystemVersionString + "\nBattery: \(battery.percent)% · \(temperatureText)\n\n" + details
        do { try report.write(to: url, atomically: true, encoding: .utf8); message = "Diagnostics saved." } catch { message = error.localizedDescription }
    }
    func backupSettings() {
        let panel = NSSavePanel(); panel.nameFieldStringValue = "ChargeGarden-Settings.json"
        guard panel.runModal() == .OK, let url = panel.url else { return }
        do { try StateStore(url: url).save(state, explicitlyReplacing: true); message = "Settings backup saved." } catch { message = error.localizedDescription }
    }
    func restoreSettings() {
        let panel = NSOpenPanel(); panel.canChooseDirectories = false
        guard panel.runModal() == .OK, let url = panel.url else { return }
        do {
            try replaceSettings(StateStore(url: url).load(), backupExtension: "before-restore")
            message = "Settings restored. Hardware controls are unchanged until applied."
        } catch { message = "Settings were not restored: " + error.localizedDescription }
    }
}
