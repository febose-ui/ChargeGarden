import SwiftUI
import AppKit
import ServiceManagement

// Automation, schedule and installer actions for BatteryModel. The model's stored state and
// refresh loop stay in Model.swift; these commands use that state but do not own it.

extension BatteryModel {
    func perform(_ request: AutomationRequest) async throws {
        guard !busy else { throw AutomationError.command("Another charging operation is running. Try again shortly.") }
        guard ready else { throw AutomationError.helperUnavailable }
        guard !request.action.needsTarget || (20...100).contains(request.target) else { throw AutomationError.invalidTarget }
        if request.action.needsTarget && !chargeLimitRange.contains(request.target) { throw AutomationError.unsupported("Enable Allow Charge Limits Below 80% in Charge Control first.") }
        let power = polling ? await refreshBatteryReadout(background: false) : battery
        guard !busy else { throw AutomationError.command("Another charging operation is running. Try again shortly.") }
        guard ready else { throw AutomationError.helperUnavailable }
        switch request.action {
        case .topUp:
            if calibrationActive { throw blocked("Top Up Not Possible", "Top Up isn't possible while Calibration Mode is running. Stop Calibration Mode before starting Top Up.") }
            if !power.physicalAdapter { throw blocked("Top Up Not Possible", "Top Up is only possible when the power adapter is connected.") }
        case .discharge:
            // "Discharge to" a level at or above the current one just sets the limit (the Mac charges toward it).
            if case .setLimit(let target) = ChargePolicy.dischargePlan(target: request.target, percent: power.percent) {
                return try await perform(.init(action: .setLimit, target: target))
            }
            if !power.physicalAdapter { throw blocked("Discharge Not Possible", "Discharge is only possible when the power adapter is connected.") }
        case .pause:
            // Spec: Pause Charging sets the charge limit to the current battery percentage.
            return try await perform(.init(action: .setLimit, target: ChargePolicy.pauseTarget(percent: power.percent)))
        case .calibration:
            if !power.physicalAdapter { throw blocked("Calibration Not Possible", "Calibration Mode is only available when the power adapter is connected.") }
        default: break
        }
        if (request.action == .highPowerOn || request.action == .highPowerOff) && powerModes["highSupported"] as? Bool == false { throw AutomationError.unsupported("High Power Mode isn't available on this Mac.") }
        if request.action == .lowPowerOn || request.action == .lowPowerOff, !lowPowerSupported { throw AutomationError.unsupported("Low Power Mode isn't available on this Mac.") }
        if careValues["systemOverride"] as? Bool == true && !request.action.leavesChargingAlone { throw AutomationError.unsupported("macOS automatic calibration currently owns charging.") }
        if calibrationActive && !request.action.leavesChargingAlone { throw AutomationError.unsupported("Finish or cancel calibration before changing charge modes.") }
        busy = true; defer { busy = false }
        switch request.action {
        case .setLimit:
            guard capabilities.chargingControl else { throw AutomationError.unsupported("This firmware does not expose charge control.") }
            try requireGarden()
            _ = try await backend.request("/garden", payload: ["action": "target", "target": request.target])
            state.preferences.target = request.target; persist()
        case .topUp:
            try requireGarden(); _ = try await backend.request("/garden", payload: ["action": "topup"])
        case .pause: break // handled above as a limit change
        case .stopCharging:
            try requireGarden(); guard directControl else { throw AutomationError.unsupported("Stopping charging directly is unavailable on this firmware.") }
            _ = try await backend.request("/garden", payload: ["action": "pause"])
        case .resume:
            try requireGarden(); _ = try await backend.request("/garden", payload: ["action": "cancel"])
        case .discharge:
            try requireGarden(); guard capabilities.adapterControl else { throw AutomationError.unsupported("This firmware does not support adapter control.") }
            _ = try await backend.request("/garden", payload: ["action": "target", "target": request.target, "discharge": true])
            state.preferences.target = request.target; persist()
        case .calibration:
            guard capabilities.calibration else { throw AutomationError.unsupported("Calibration is unavailable on this hardware.") }
            if gardenReady { _ = try await backend.request("/garden", payload: ["action": "cancel"]) }
            _ = try await backend.cli(["calibration", "start"])
        case .lowPowerOn, .lowPowerOff, .highPowerOn, .highPowerOff:
            try requireGarden()
            let mode = request.action == .highPowerOn ? "high" : request.action == .lowPowerOn ? "low" : "automatic"
            _ = try await backend.request("/garden/power", payload: ["source": "both", "mode": mode])
        case .ledGreen, .ledOrange, .ledBlink, .ledOff, .ledAutomatic:
            try requireHelper(version: 4)
            guard capabilities.magSafeLED else { throw AutomationError.unsupported("This Mac has no MagSafe LED ChargeGarden can control.") }
            _ = try await backend.request("/garden", payload: ["ledOverride": request.action.ledColor ?? ""])
        }
    }
    func requireGarden() throws { if !gardenReady { throw AutomationError.helperUnavailable } }
    func requireHelper(version: Int) throws {
        guard ready, (care?.version ?? 0) >= version else { throw AutomationError.unsupported("This needs the updated charging helper. Use Update helper… in the dashboard first.") }
    }
    @discardableResult
    func run(_ request: AutomationRequest) async -> String? {
        let failure: String?
        do {
            try await perform(request)
            failure = nil
            message = request.action.title + " requested."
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
        guard !busy else { return "Another charging operation is running. Try again shortly." }
        busy = true
        let failure: String?
        do {
            try requireGarden()
            _ = try await backend.request("/garden", payload: values)
            failure = nil
            message = "Battery-care settings saved."
        } catch {
            failure = error.localizedDescription
            message = error.localizedDescription
        }
        busy = false
        await refresh()
        return failure
    }
    func backendSetting(_ arguments: [String]) async {
        guard ready && !busy else { return }; busy = true
        do { _ = try await backend.cli(arguments); message = "Setting applied." }
        catch { message = error.localizedDescription }
        busy = false; await refresh()
    }
    func setSailing(_ delta: Int) async {
        guard canSetChargeLimit, care?.topUp != true else { return }
        await backendSetting(["lower-limit-delta", String(min(max(0, delta), max(0, chargeLimitTarget - 20)))])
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
            if missed && !task.catchUp { log(task.name, "Missed occurrence skipped. Enable catch-up to run missed tasks after waking.", success: false); continue }
            do { try await perform(.init(action: task.action, target: task.target)); log(task.name, "Completed", success: true) }
            catch { log(task.name, error.localizedDescription, success: false) }
        }
    }
    func toggleLogin(_ enabled: Bool) {
        do { if enabled { try SMAppService.mainApp.register() } else { try SMAppService.mainApp.unregister() }; loginEnabled = SMAppService.mainApp.status == .enabled }
        catch { message = "Login item: " + error.localizedDescription }
    }
    func install() async {
        guard !busy else { return }
        let competing = NSWorkspace.shared.runningApplications.first { $0.bundleURL?.lastPathComponent == "AlDente.app" }
        if competing != nil { message = "Quit AlDente before installing ChargeGarden's charging helper so the two apps do not compete over charging."; return }
        let installed = LiveBackend.installed
        let plist = "/Library/LaunchDaemons/cc.chlc.batt.plist"
        if FileManager.default.fileExists(atPath: plist) {
            let data = (try? Data(contentsOf: URL(fileURLWithPath: plist))) ?? Data()
            let object = (try? PropertyListSerialization.propertyList(from: data, format: nil)) as? [String: Any]
            let arguments = object?["ProgramArguments"] as? [String] ?? []
            guard arguments.first == installed else { message = "An existing batt installation belongs to another app. It was left untouched; remove or configure that installation before setting up ChargeGarden."; return }
        }
        guard let source = Bundle.main.path(forResource: "batt", ofType: nil) else { message = "The bundled helper is missing. Rebuild the app."; return }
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
            if !helperCurrent { message = "Setup ran, but the expected helper did not connect. Check the diagnostic report." }
            else if freshInstall { await run(.init(action: .setLimit, target: state.preferences.target)); Notifier.post("Helper Installed", "The charging helper was installed and ChargeGarden now manages your \(state.preferences.target)% limit.") }
            else { message = "Charging helper updated and connected." }
        } else { message = "Setup did not complete: " + String(result.output.suffix(900)) }
    }
}
