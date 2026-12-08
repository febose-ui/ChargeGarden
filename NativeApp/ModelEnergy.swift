import SwiftUI
import AppKit
import ServiceManagement

extension BatteryModel {
    func applyEnergyMode(_ mode: String, source: String) async throws {
        guard gardenReady else { throw AutomationError.helperUnavailable }
        guard !busy else { throw AutomationError.command("Another operation is running.") }
        busy = true; defer { busy = false }
        _ = try await backend.request("/garden/power", payload: ["source": source, "mode": mode])
    }
    func applyEnergyPolicy(_ policy: String, high: Bool) async throws {
        let enabledMode = high ? "high" : "low"
        guard policy == "battery" || policy == "adapter" else {
            return try await applyEnergyMode(policy == "always" ? enabledMode : "automatic", source: "both")
        }

        guard gardenReady else { throw AutomationError.helperUnavailable }
        guard !busy else { throw AutomationError.command("Another operation is running.") }
        busy = true
        defer { busy = false }

        let snapshot = try await backend.request("/garden/power", payload: nil)
        guard let modes = try JSONSerialization.jsonObject(with: snapshot) as? [String: Any],
              let batteryMode = modes["battery"] as? String,
              let adapterMode = modes["adapter"] as? String else {
            throw AutomationError.command("The helper did not report both power modes.")
        }
        let changes = [
            (source: "battery", original: batteryMode, mode: policy == "battery" ? enabledMode : "automatic"),
            (source: "adapter", original: adapterMode, mode: policy == "adapter" ? enabledMode : "automatic"),
        ]
        do {
            for change in changes {
                _ = try await backend.request("/garden/power", payload: ["source": change.source, "mode": change.mode])
            }
        } catch let writeError {
            var failedSources: [String] = []
            for change in changes {
                do {
                    _ = try await backend.request("/garden/power", payload: ["source": change.source, "mode": change.original])
                } catch { failedSources.append(change.source) }
            }
            if !failedSources.isEmpty {
                throw AutomationError.command(writeError.localizedDescription + " Could not restore the original power mode for " + failedSources.joined(separator: " and ") + ".")
            }
            throw writeError
        }
    }
    /// Applies both MagSafe controls; Off During Sleep needs the garden helper, the mode only batt.
    func applyMagSafeSettings(indicate: Bool, setting: MagSafeSettings.LEDSetting) async {
        state.preferences.magSafeIndicate = indicate; persist()
        await backendSetting(["magsafe-led", MagSafeSettings.helperMode(indicate: indicate, setting: setting)])
        if setting != .alwaysOff, (care?.magSafeOffDuringSleep ?? false) != (setting == .offDuringSleep) {
            await changeCare(["magSafeOffDuringSleep": setting == .offDuringSleep])
        }
    }
}
