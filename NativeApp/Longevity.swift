import Foundation

@MainActor extension BatteryModel {
    var longevityProfileActive: Bool {
        ready && gardenReady && config["limit"] as? Int == 50 && config["lowerLimitDelta"] as? Int == 5 &&
        care?.heatEnabled == true && care?.maxTemperature == 35 && care?.automaticDischarge == false &&
        powerModes["battery"] as? String == "low" && powerModes["adapter"] as? String == "low" &&
        config["preventSystemSleep"] as? Bool == false && config["disableChargingPreSleep"] as? Bool == true &&
        config["preventIdleSleep"] as? Bool == false
    }

    func applyLongevityProfile() async throws {
        guard !busy else { throw AutomationError.command(AppText.ActionCopy.anotherOperation) }
        guard ready && gardenReady && directControl && capabilities.sleepHooks else { throw AutomationError.unsupported(AppText.ActionCopy.longevityRequiresCurrentHelper) }
        guard !calibrationActive && careValues["systemOverride"] as? Bool != true else { throw AutomationError.command(AppText.ActionCopy.finishCalibrationBeforeLongevity) }
        busy = true
        defer { busy = false }
        func object(_ endpoint: String) async throws -> [String: Any] {
            try JSONSerialization.jsonObject(with: await backend.request(endpoint, payload: nil)) as? [String: Any] ?? [:]
        }
        let oldConfig = try await object("/config"), oldCare = try await object("/garden"), oldPower = try await object("/garden/power")
        guard let oldTarget = oldConfig["limit"] as? Int, let oldDelta = oldConfig["lowerLimitDelta"] as? Int,
              let oldBatteryMode = oldPower["battery"] as? String, let oldAdapterMode = oldPower["adapter"] as? String,
              ["preventIdleSleep", "preventSystemSleep", "disableChargingPreSleep"].allSatisfy({ oldConfig[$0] is Bool }),
              ["heatEnabled", "automaticDischarge", "keepAwakeDuringDischarge"].allSatisfy({ oldCare[$0] is Bool }),
              oldCare["maxTemperature"] is NSNumber else {
            throw AutomationError.command(AppText.ActionCopy.couldNotSnapshotSettings)
        }
        guard !(oldCare["topUp"] as? Bool ?? false), !(oldCare["paused"] as? Bool ?? false),
              !(oldCare["ownsAdapter"] as? Bool ?? false), !(oldCare["manualSleep"] as? Bool ?? false),
              (oldCare["dischargeTarget"] as? Int ?? 0) == 0 else {
            throw AutomationError.command(AppText.ActionCopy.endCurrentChargingSessionFirst)
        }
        let sleepOptions = [("prevent-idle-sleep", "preventIdleSleep", false), ("prevent-system-sleep", "preventSystemSleep", false), ("disable-charging-pre-sleep", "disableChargingPreSleep", true)]
        let careKeys = ["heatEnabled", "maxTemperature", "automaticDischarge", "keepAwakeDuringDischarge"]
        do {
            // Never force a discharge merely to reach a lower storage level.
            _ = try await backend.request("/garden", payload: ["automaticDischarge": false, "keepAwakeDuringDischarge": false])
            _ = try await backend.request("/garden", payload: ["action": "target", "target": 50])
            _ = try await backend.rawRequest("/lower-limit-delta", method: DaemonHTTPMethod.put, body: Data("5".utf8))
            _ = try await backend.request("/garden", payload: ["heatEnabled": true, "maxTemperature": 35])
            for (endpoint, _, enabled) in sleepOptions { _ = try await backend.rawRequest("/" + endpoint, method: DaemonHTTPMethod.put, body: Data(enabled ? "true".utf8 : "false".utf8)) }
            _ = try await backend.request("/garden/power", payload: ["source": "both", "mode": "low"])
            let currentConfig = try await object("/config"), currentCare = try await object("/garden"), currentPower = try await object("/garden/power")
            guard currentConfig["limit"] as? Int == 50, currentConfig["lowerLimitDelta"] as? Int == 5,
                  currentCare["heatEnabled"] as? Bool == true, currentCare["maxTemperature"] as? Double == 35,
                  currentCare["automaticDischarge"] as? Bool == false,
                  currentPower["battery"] as? String == "low", currentPower["adapter"] as? String == "low",
                  sleepOptions.allSatisfy({ currentConfig[$0.1] as? Bool == $0.2 }) else {
                throw AutomationError.command(AppText.ActionCopy.helperDidNotConfirmLongevity)
            }
            let verifiedCare = try JSONDecoder().decode(GardenStatus.self, from: JSONSerialization.data(withJSONObject: currentCare))
            var updated = state
            updated.preferences.target = 50; updated.preferences.allowBelow80 = true
            updated.preferences.keepDisplayAwake = false
            updated.preferences.perUserLimits = true
            if !updated.preferences.widgetOrder.contains("charge") { updated.preferences.widgetOrder.insert("charge", at: 0) }
            updated.preferences.hiddenWidgets.removeAll { $0 == "charge" }
            try store.save(updated)
            state = updated; config = currentConfig; careValues = currentCare; powerModes = currentPower
            care = verifiedCare
            awake.update(system: false, display: false)
        } catch {
            let failure = error.localizedDescription
            var rollbackErrors: [String] = []
            func restore(_ label: String, _ work: () async throws -> Void) async {
                do { try await work() } catch { rollbackErrors.append(AppText.ActionCopy.longevityRollbackLabel(label) + ": " + error.localizedDescription) }
            }
            await restore("target") { _ = try await self.backend.request("/garden", payload: ["action": "target", "target": oldTarget]) }
            await restore("sailing") { _ = try await self.backend.rawRequest("/lower-limit-delta", method: DaemonHTTPMethod.put, body: Data(String(oldDelta).utf8)) }
            await restore("care") { _ = try await self.backend.request("/garden", payload: oldCare.filter { careKeys.contains($0.key) }) }
            for (command, key, _) in sleepOptions {
                await restore(key) { _ = try await self.backend.rawRequest("/" + command, method: DaemonHTTPMethod.put, body: Data(oldConfig[key] as? Bool == true ? "true".utf8 : "false".utf8)) }
            }
            await restore("batteryPowerMode") { _ = try await self.backend.request("/garden/power", payload: ["source": "battery", "mode": oldBatteryMode]) }
            await restore("adapterPowerMode") { _ = try await self.backend.request("/garden/power", payload: ["source": "adapter", "mode": oldAdapterMode]) }
            throw AutomationError.command(failure + (rollbackErrors.isEmpty ? AppText.ActionCopy.previousHardwareSettingsRestored : AppText.ActionCopy.someSettingsNotRestored(rollbackErrors.joined(separator: "; "))))
        }
    }

    func enableLongevityProfile() async {
        do { try await applyLongevityProfile(); message = AppText.ActionCopy.longevityProfileApplied; log(AppText.ActionCopy.longevityProfileHistoryTitle, message, success: true) }
        catch { message = error.localizedDescription; log(AppText.ActionCopy.longevityProfileHistoryTitle, message, success: false) }
        await refresh()
    }
}
