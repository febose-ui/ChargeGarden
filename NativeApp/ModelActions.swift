import SwiftUI
import AppKit
import ServiceManagement

// Automation, schedule and installer actions for BatteryModel. The model's stored state and
// refresh loop stay in Model.swift; these commands use that state but do not own it.

extension BatteryModel {
    func perform(_ request: AutomationRequest) async throws {
        guard !busy else { throw AutomationError.command(AppText.ActionCopy.anotherChargingOperation) }
        guard ready else { throw AutomationError.helperUnavailable }
        guard !request.action.needsTarget || (20...100).contains(request.target) else { throw AutomationError.invalidTarget }
        if request.action.needsTarget && !chargeLimitRange.contains(request.target) { throw AutomationError.unsupported(AppText.ActionCopy.enableChargeLimitsBelow80First) }
        let power = polling ? await refreshBatteryReadout(background: false) : battery
        if !request.action.leavesChargingAlone && (batteryHardwareMissing || power.hardwareMissing) {
            throw AutomationError.unsupported(AppText.ActionCopy.noBatteryFound)
        }
        guard !busy else { throw AutomationError.command(AppText.ActionCopy.anotherChargingOperation) }
        guard ready else { throw AutomationError.helperUnavailable }
        switch request.action {
        case .topUp:
            if calibrationActive { throw blocked(AppText.ActionCopy.topUpNotPossible, AppText.ActionCopy.topUpDuringCalibration) }
            if !power.physicalAdapter { throw blocked(AppText.ActionCopy.topUpNotPossible, AppText.ActionCopy.topUpNeedsAdapter) }
        case .discharge:
            // "Discharge to" a level at or above the current one just sets the limit (the Mac charges toward it).
            if case .setLimit(let target) = ChargePolicy.dischargePlan(target: request.target, percent: power.percent) {
                return try await perform(.init(action: .setLimit, target: target))
            }
            if !power.physicalAdapter { throw blocked(AppText.ActionCopy.dischargeNotPossible, AppText.ActionCopy.dischargeNeedsAdapter) }
        case .pause:
            // Spec: Pause Charging sets the charge limit to the current battery percentage.
            return try await perform(.init(action: .setLimit, target: ChargePolicy.pauseTarget(percent: power.percent)))
        case .calibration:
            if !power.physicalAdapter { throw blocked(AppText.ActionCopy.calibrationNotPossible, AppText.ActionCopy.calibrationNeedsAdapter) }
        default: break
        }
        if (request.action == .highPowerOn || request.action == .highPowerOff) && powerModes["highSupported"] as? Bool == false { throw AutomationError.unsupported(AppText.ActionCopy.highPowerUnavailable) }
        if request.action == .lowPowerOn || request.action == .lowPowerOff {
            guard lowPowerSupportKnown else { throw AutomationError.unsupported(AppText.ActionCopy.lowPowerSupportUnknown) }
            guard lowPowerSupported else { throw AutomationError.unsupported(AppText.ActionCopy.lowPowerUnavailable) }
        }
        if careValues["systemOverride"] as? Bool == true && !request.action.leavesChargingAlone { throw AutomationError.unsupported(AppText.ActionCopy.macOSCalibrationOwnsCharging) }
        if calibrationActive && !request.action.leavesChargingAlone { throw AutomationError.unsupported(AppText.ActionCopy.finishCalibrationBeforeModes) }
        busy = true; defer { busy = false }
        switch request.action {
        case .setLimit:
            guard capabilities.chargingControl else { throw AutomationError.unsupported(AppText.ActionCopy.firmwareNoChargeControl) }
            try requireGarden()
            _ = try await backend.request("/garden", payload: ["action": "target", "target": request.target])
            state.preferences.target = request.target; persist()
        case .topUp:
            try requireGarden(); _ = try await backend.request("/garden", payload: ["action": "topup"])
        case .pause: break // handled above as a limit change
        case .stopCharging:
            try requireGarden(); guard directControl else { throw AutomationError.unsupported(AppText.ActionCopy.firmwareNoDirectStop) }
            _ = try await backend.request("/garden", payload: ["action": "pause"])
        case .resume:
            try requireGarden(); _ = try await backend.request("/garden", payload: ["action": "cancel"])
        case .discharge:
            try requireGarden(); guard capabilities.adapterControl else { throw AutomationError.unsupported(AppText.ActionCopy.firmwareNoAdapterControl) }
            _ = try await backend.request("/garden", payload: ["action": "target", "target": request.target, "discharge": true])
            state.preferences.target = request.target; persist()
        case .calibration:
            guard capabilities.calibration else { throw AutomationError.unsupported(AppText.ActionCopy.calibrationUnavailableHardware) }
            if gardenReady { _ = try await backend.request("/garden", payload: ["action": "cancel"]) }
            _ = try await backend.rawRequest("/calibration/start", method: DaemonHTTPMethod.post, body: nil)
        case .lowPowerOn, .lowPowerOff, .highPowerOn, .highPowerOff:
            try requireGarden()
            let mode = request.action == .highPowerOn ? "high" : request.action == .lowPowerOn ? "low" : "automatic"
            _ = try await backend.request("/garden/power", payload: ["source": "both", "mode": mode])
        case .ledGreen, .ledOrange, .ledBlink, .ledOff, .ledAutomatic:
            try requireHelper(version: 4)
            guard capabilities.magSafeLED else { throw AutomationError.unsupported(AppText.ActionCopy.noControllableMagSafeLED) }
            _ = try await backend.request("/garden", payload: ["ledOverride": request.action.ledColor ?? ""])
        }
    }
    func requireGarden() throws { if !gardenReady { throw AutomationError.helperUnavailable } }
    func requireHelper(version: Int) throws {
        guard ready, (care?.version ?? 0) >= version else { throw AutomationError.unsupported(AppText.ActionCopy.updatedHelperNeeded) }
    }
    @discardableResult
    func run(_ request: AutomationRequest) async -> String? {
        let failure: String?
        do {
            try await perform(request)
            failure = nil
            message = AppText.ActionCopy.requested(action: request.action.title)
        } catch {
            failure = error.localizedDescription
            message = error.localizedDescription
        }
        log(request.action.title, message, success: failure == nil)
        await refresh()
        return failure
    }
    @discardableResult
    func changeCare(_ values: [String: Any]) async -> String? {
        guard !busy else { return AppText.ActionCopy.anotherChargingOperation }
        busy = true
        let failure: String?
        do {
            try requireGarden()
            _ = try await backend.request("/garden", payload: values)
            failure = nil
            message = AppText.ActionCopy.batteryCareSettingsSaved
        } catch {
            failure = error.localizedDescription
            message = error.localizedDescription
        }
        busy = false
        await refresh()
        return failure
    }
    func backendDaemonSetting(_ endpoint: String, method: String = DaemonHTTPMethod.put, body: Data?) async {
        guard ready && !busy else { return }; busy = true
        do { _ = try await backend.rawRequest(endpoint, method: method, body: body); message = AppText.ActionCopy.settingApplied }
        catch { message = error.localizedDescription }
        busy = false; await refresh()
    }
    func setSailing(_ delta: Int) async {
        guard canSetChargeLimit, care?.topUp != true else { return }
        let applied = min(max(0, delta), max(0, chargeLimitTarget - 20))
        await backendDaemonSetting("/lower-limit-delta", body: Data(String(applied).utf8))
    }
    func saveSchedule(_ task: ScheduledTask) {
        var task = task; task.nextRun = task.firstRun(now: Date())
        if let i = state.schedules.firstIndex(where: { $0.id == task.id }) { state.schedules[i] = task } else { state.schedules.append(task) }
        persist()
    }
    func schedule(id: UUID) -> ScheduledTask? { state.schedules.first { $0.id == id } }
    /// Toggles a row without a write when the value did not change; returns whether the row existed.
    @discardableResult
    func setScheduleEnabled(_ enabled: Bool, id: UUID) -> Bool {
        guard let index = state.schedules.firstIndex(where: { $0.id == id }) else { return false }
        guard state.schedules[index].enabled != enabled else { return true }
        state.schedules[index].enabled = enabled
        persist()
        return true
    }
    func deleteSchedule(_ id: UUID) { state.schedules.removeAll { $0.id == id }; persist() }
    func runDueSchedules(now: Date) async {
        // Another user's session is on screen: their ChargeGarden owns charging (Fast User Switching).
        guard ready && !busy && SessionPolicy.automationsAllowed(sessionActive: sessionActive) else { return }
        let dueIDs = state.schedules.filter { $0.enabled && $0.nextRun <= now }.map(\.id)
        for id in dueIDs {
            // An earlier helper call may have suspended while this task was edited or disabled.
            guard ready && !busy && SessionPolicy.automationsAllowed(sessionActive: sessionActive) else { return }
            guard let index = state.schedules.firstIndex(where: { $0.id == id }) else { continue }
            let task = state.schedules[index]
            guard task.enabled, task.nextRun <= now else { continue }
            let missed = now.timeIntervalSince(task.nextRun) > 120
            if let next = task.next(after: now) { state.schedules[index].nextRun = next }
            else { state.schedules[index].enabled = false }
            // Advance before execution, so reentrant ticks and restarts cannot run the same occurrence twice.
            persist()
            if missed && !task.catchUp { log(task.name, AppText.ActionCopy.missedOccurrenceSkipped, success: false, titleOrigin: .user); continue }
            do { try await perform(.init(action: task.action, target: task.target)); log(task.name, AppText.ActionCopy.completed, success: true, titleOrigin: .user) }
            catch { log(task.name, error.localizedDescription, success: false, titleOrigin: .user) }
        }
    }
    func toggleLogin(_ enabled: Bool) {
        do { if enabled { try SMAppService.mainApp.register() } else { try SMAppService.mainApp.unregister() }; loginEnabled = SMAppService.mainApp.status == .enabled }
        catch { message = AppText.ActionCopy.loginItem(error.localizedDescription) }
    }
    func install() async {
        guard !busy else { return }
        let competing = NSWorkspace.shared.runningApplications.first { $0.bundleURL?.lastPathComponent == "AlDente.app" }
        if competing != nil { message = AppText.ActionCopy.quitAlDenteBeforeInstall; return }
        let installed = LiveBackend.installed
        let plist = "/Library/LaunchDaemons/cc.chlc.batt.plist"
        if FileManager.default.fileExists(atPath: plist) {
            let data = (try? Data(contentsOf: URL(fileURLWithPath: plist))) ?? Data()
            let object = (try? PropertyListSerialization.propertyList(from: data, format: nil)) as? [String: Any]
            let arguments = object?["ProgramArguments"] as? [String] ?? []
            guard arguments.first == installed else { message = AppText.ActionCopy.foreignBattInstallation; return }
        }
        guard let source = Bundle.main.path(forResource: "batt", ofType: nil) else { message = AppText.ActionCopy.bundledHelperMissing; return }
        let freshInstall = !FileManager.default.fileExists(atPath: installed)
        busy = true
        func quote(_ s: String) -> String { "'" + s.replacingOccurrences(of: "'", with: "'\\''") + "'" }
        let script = """
        set -e
        /usr/bin/install -d -o root -g wheel -m 755 '/Library/Application Support/ChargeGarden'
        if [ -f \(quote(installed)) ]; then /bin/cp \(quote(installed)) \(quote(installed + ".previous")); fi
        /bin/launchctl bootout system \(quote(plist)) 2>/dev/null || true
        /usr/bin/install -o root -g wheel -m 755 \(quote(source)) \(quote(installed + ".new"))
        /bin/mv \(quote(installed + ".new")) \(quote(installed))
        if ! \(quote(installed)) install --allow-non-root-access; then
          if [ -f \(quote(installed + ".previous")) ]; then /bin/mv \(quote(installed + ".previous")) \(quote(installed)); \(quote(installed)) install --allow-non-root-access; fi
          exit 1
        fi
        """
        let escaped = script.replacingOccurrences(of: "\\", with: "\\\\").replacingOccurrences(of: "\"", with: "\\\"").replacingOccurrences(of: "\n", with: "\\n")
        let result = await execute("/usr/bin/osascript", ["-e", "do shell script \"\(escaped)\" with administrator privileges"], timeout: 180)
        busy = false
        if result.code == 0 {
            for _ in 0..<20 {
                await refresh()
                if helperCurrent { break }
                try? await Task.sleep(nanoseconds: 250_000_000)
            }
            if !helperCurrent { message = AppText.ActionCopy.expectedHelperDidNotConnect }
            else if freshInstall { await run(.init(action: .setLimit, target: state.preferences.target)); Notifier.post(AppText.ActionCopy.helperInstalledTitle, AppText.ActionCopy.helperInstalledBody(target: state.preferences.target)) }
            else { message = AppText.ActionCopy.helperUpdatedConnected }
        } else { message = AppText.ActionCopy.setupDidNotComplete(String(result.output.suffix(900))) }
    }
}
