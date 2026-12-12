import SwiftUI
import AppKit
import ServiceManagement

extension BatteryModel {
    func applyEnergyMode(_ mode: String, source: String) async throws {
        guard gardenReady else { throw AutomationError.helperUnavailable }
        guard !busy else { throw AutomationError.command(AppText.ActionCopy.anotherOperation) }
        busy = true; defer { busy = false }
        _ = try await backend.request("/garden/power", payload: ["source": source, "mode": mode])
    }
    func applyEnergyPolicy(_ policy: String, high: Bool) async throws {
        // Policy shortcuts are externally callable write paths, so they need the same support
        // validation as the individual Low/High Power actions before any helper write. Low Power
        // distinguishes "older helper has not told us yet" from affirmative unsupported hardware;
        // High Power keeps the older-helper-compatible explicit-false rule used by `perform`.
        if high {
            guard powerModes["highSupported"] as? Bool != false else { throw AutomationError.unsupported(AppText.ActionCopy.highPowerUnavailable) }
        } else {
            guard lowPowerSupportKnown else { throw AutomationError.unsupported(AppText.ActionCopy.lowPowerSupportUnknown) }
            guard lowPowerSupported else { throw AutomationError.unsupported(AppText.ActionCopy.lowPowerUnavailable) }
        }
        let enabledMode = high ? "high" : "low"
        guard policy == "battery" || policy == "adapter" else {
            return try await applyEnergyMode(policy == "always" ? enabledMode : "automatic", source: "both")
        }

        guard gardenReady else { throw AutomationError.helperUnavailable }
        guard !busy else { throw AutomationError.command(AppText.ActionCopy.anotherOperation) }
        busy = true
        defer { busy = false }

        let snapshot = try await backend.request("/garden/power", payload: nil)
        guard let modes = try JSONSerialization.jsonObject(with: snapshot) as? [String: Any],
              let batteryMode = modes["battery"] as? String,
              let adapterMode = modes["adapter"] as? String else {
            throw AutomationError.command(AppText.ActionCopy.helperDidNotReportPowerModes)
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
                } catch { failedSources.append(change.source == "battery" ? AppText.ActionCopy.powerSourceBattery : AppText.ActionCopy.powerSourceAdapter) }
            }
            if !failedSources.isEmpty {
                let joiner = ListFormatter(); joiner.locale = CopyText.locale
                let sources = joiner.string(from: failedSources) ?? failedSources.joined(separator: ", ")
                throw AutomationError.command(writeError.localizedDescription + AppText.ActionCopy.couldNotRestorePowerMode(sources))
            }
            throw writeError
        }
    }
    /// Applies both MagSafe controls; Off During Sleep needs the garden helper, the mode only batt.
    func applyMagSafeSettings(indicate: Bool, setting: MagSafeSettings.LEDSetting) async {
        state.preferences.magSafeIndicate = indicate; persist()
        await backendDaemonSetting("/magsafe-led", body: Data(("\"" + MagSafeSettings.helperMode(indicate: indicate, setting: setting) + "\"").utf8))
        if setting != .alwaysOff, (care?.magSafeOffDuringSleep ?? false) != (setting == .offDuringSleep) {
            await changeCare(["magSafeOffDuringSleep": setting == .offDuringSleep])
        }
    }
}
