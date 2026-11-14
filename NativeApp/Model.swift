import SwiftUI
import AppKit
import ServiceManagement

@MainActor final class BatteryModel: ObservableObject {
    static let shared = BatteryModel()
    @Published var battery = BatterySnapshot.read()
    @Published var state = SavedState()
    @Published var limit = 80.0
    @Published var ready = false
    @Published var gardenReady = false
    @Published var competingController = false
    @Published var busy = false
    @Published var message = "Connecting to charging helper…"
    @Published var capabilities = Capabilities()
    @Published var care: GardenStatus?
    @Published var config: [String: Any] = [:]
    @Published var calibration: [String: Any] = [:]
    @Published var careValues: [String: Any] = [:]
    @Published var energyProcesses: [EnergyProcess] = []
    @Published var energyError = "Install the helper for measured energy usage."
    @Published var powerModes: [String: Any] = [:]
    let telemetry = TelemetryHistory()
    let milestones = BatteryMilestones()
    private let sleepExtras = SleepExtras()
    @Published var details = ""
    @Published var lowPowerBattery = false
    @Published var lowPowerAdapter = false
    @Published var loginEnabled = false
    @Published var selectedTab = "dashboard"
    /// False while another user's session is on screen (Fast User Switching).
    @Published var sessionActive = true
    private var appClosedResumeChecked = false
    private var timer: Timer?
    private var refreshing = false
    let backend: ChargingBackend
    let store: StateStore
    let awake = AwakeController()
    private var observers: [NSObjectProtocol] = []
    private var lastActivityRead = Date.distantPast
    // Power-efficiency state: the app polls quickly only while a window or the popover is on
    // screen, re-reads static data rarely and only republishes values that actually changed, so
    // SwiftUI and the menu bar do not redraw on every tick.
    private var polling = false
    private var visibleUI = false
    private var lastCompatibilityRead = Date.distantPast
    private var lastConfigData: Data?
    private var lastCareData: Data?
    private var lastCalibrationData: Data?
    private var lastPowerData: Data?
    private var pendingRefresh: Task<Void, Never>?
    private var powerSourceMonitor: PowerSourceMonitor?
    /// Chip power breakdown for Power Flow; sampled only while that widget can be seen.
    @Published var socPower: SoCPower?
    let socSampler = SoCPowerSampler()
    private var socSampling = false
    private var screenObservers: [NSObjectProtocol] = []
    /// The cap macOS itself enforces (Charge Limit / Optimized Battery Charging), if any.
    @Published var macOSPolicy: MacOSChargePolicy?
    /// "Charged above the limit" notice, evaluated once shortly after launch.
    @Published var launchNotice: AppNotice?
    private let launchDate = Date()
    private var launchCheckDone = false
    private var reconnectNotified = false
    private var lastPolicyRead = Date.distantPast
    /// Display sleep/wake observers cost ~90 ms to register (a WindowServer connection), so they
    /// exist only while "Mute when display is off" is enabled.
    private func updateScreenObservers() {
        let wanted = polling && state.preferences.muteDuringDisplaySleep
        if wanted && screenObservers.isEmpty {
            let workspace = NSWorkspace.shared.notificationCenter
            for name in [NSWorkspace.screensDidSleepNotification, NSWorkspace.screensDidWakeNotification] {
                screenObservers.append(workspace.addObserver(forName: name, object: nil, queue: .main) { [weak self] _ in Task { @MainActor in guard let self else { return }; self.sleepExtras.synchronize(model: self) } })
            }
        } else if !wanted && !screenObservers.isEmpty {
            screenObservers.forEach(NSWorkspace.shared.notificationCenter.removeObserver); screenObservers = []
        }
    }
    var popoverShown = false { didSet { if popoverShown != oldValue { visibilityChanged() } } }
    var uiVisible: Bool {
        popoverShown || NSApplication.shared.windows.contains { $0.title == "ChargeGarden" && $0.isVisible && !$0.isMiniaturized && $0.occlusionState.contains(.visible) }
    }
    /// Menu bar metrics that change between battery notifications and so need periodic reads.
    private var menuShowsLiveMetric: Bool {
        let live: Set<String> = ["temperature", "power", "voltage", "current", "system", "adapterPower", "adapterVoltage", "adapterCurrent", "remaining", "hardware"]
        return state.preferences.menuItems.contains(where: live.contains) || state.preferences.menuTemperature || state.preferences.menuWatts || state.preferences.menuHardware
    }
    private var pollInterval: Double {
        let foreground = max(2, min(20, state.preferences.updateInterval))
        if visibleUI { return foreground }
        // Lid-close locking needs prompt clamshell detection; live menu metrics need regular reads.
        if state.preferences.lockWhenLidClosed || menuShowsLiveMetric { return max(foreground, 15) }
        // Percentage and plug changes arrive instantly through IOPS notifications.
        return 60
    }
    private func update<T: Equatable>(_ keyPath: ReferenceWritableKeyPath<BatteryModel, T>, _ value: T) {
        if self[keyPath: keyPath] != value { self[keyPath: keyPath] = value }
    }
    var calibrationActive: Bool { let phase = calibration["phase"] as? String ?? "Idle"; return phase != "Idle" }
    var calibrationPhaseTitle: String {
        switch calibration["phase"] as? String ?? "Idle" {
        case "InitialChargeToFull": return "Charging until full"
        case "DischargeToThreshold": return "Discharging to threshold"
        case "ChargeToFull": return "Recharging until full"
        case "HoldAfterFull": return "Holding full charge"
        case "DischargeAfterHold": return "Returning to charge limit"
        case "RestoreAndFinish": return "Restoring your settings"
        case "Error": return "Needs attention"
        default: return "Idle"
        }
    }
    var directControl: Bool { ready && capabilities.chargeControlMode == "legacy" }
    /// Inputs for the shared rules in Policy.swift, from the latest battery and helper readings.
    var policyInputs: ChargePolicy.Inputs {
        ChargePolicy.Inputs(percent: battery.percent, charging: battery.charging, physicalAdapter: battery.physicalAdapter, externalPower: battery.plugged, batteryWatts: battery.watts,
                            limit: config["limit"] as? Int ?? state.preferences.target, sailingDelta: config["lowerLimitDelta"] as? Int ?? 0,
                            topUp: care?.topUp == true, heatHeld: care?.heatHeld == true, paused: care?.paused == true,
                            discharging: care?.ownsAdapter == true, calibrating: calibrationActive, helperAvailable: ready)
    }
    var liveState: ChargePolicy.LiveState { ChargePolicy.liveState(policyInputs) }
    var shortcutState: String { ChargePolicy.shortcutState(policyInputs) }
    var statusExplanation: String { ChargePolicy.explanation(policyInputs) }
    var statusTitle: String {
        if calibrationActive { return "Calibration · " + calibrationPhaseTitle }
        if let care, !care.status.isEmpty, (care.topUp || care.paused || care.heatHeld || care.ownsAdapter) { return care.status }
        return battery.charging ? "Charging" : battery.plugged ? "Holding charge" : "On battery"
    }
    var temperatureText: String {
        guard let c = battery.temperature else { return "—" }
        return String(format: state.preferences.temperatureFahrenheit ? "%.1f °F" : "%.1f °C", state.preferences.temperatureFahrenheit ? c * 1.8 + 32 : c)
    }
    var menuSymbol: String {
        if state.preferences.iconStyle == "leaf" { return "leaf.fill" }
        if state.preferences.iconStyle == "status" { return care?.heatHeld == true ? "thermometer.sun.fill" : care?.topUp == true ? "bolt.circle.fill" : care?.ownsAdapter == true ? "arrow.down.circle.fill" : battery.charging ? "bolt.fill" : "pause.circle" }
        return battery.charging ? "battery.100percent.bolt" : battery.percent < 15 ? "battery.0percent" : battery.percent < 40 ? "battery.25percent" : battery.percent < 65 ? "battery.50percent" : battery.percent < 90 ? "battery.75percent" : "battery.100percent"
    }
    var menuText: String {
        var parts: [String] = []
        if state.preferences.menuPercentage { parts.append("\(battery.percent)%") }
        if state.preferences.menuHardware, let raw = battery.hardwarePercent { parts.append(String(format: "H %.0f%%", raw)) }
        if state.preferences.menuTemperature { parts.append(temperatureText) }
        if state.preferences.menuWatts { parts.append(String(format: "%.1f W", battery.watts)) }
        return parts.joined(separator: " · ")
    }
    init(backend: ChargingBackend = LiveBackend(), store: StateStore = .standard, startPolling: Bool = true) {
        self.backend = backend; self.store = store
        do { state = try store.load(); limit = Double(state.preferences.target) }
        catch { message = "Saved settings could not be read: \(error.localizedDescription). The original file has been preserved." }
        guard startPolling else { return }
        polling = true
        // SMAppService.status is an XPC round trip (~25 ms); keep it off the launch path.
        Task { [weak self] in
            let enabled = await Task.detached(priority: .utility) { SMAppService.mainApp.status == .enabled }.value
            self?.update(\.loginEnabled, enabled)
        }
        awake.update(system: state.preferences.keepAwake, display: state.preferences.keepDisplayAwake)
        Task { await refresh() }
        restartTimer()
        // Battery percentage, plug and charge-state changes are pushed by IOKit instead of polled.
        powerSourceMonitor = PowerSourceMonitor { [weak self] in Task { @MainActor in self?.scheduleRefresh() } }
        let workspace = NSWorkspace.shared.notificationCenter
        updateScreenObservers()
        observers.append(workspace.addObserver(forName: NSWorkspace.willSleepNotification, object: nil, queue: .main) { [weak self] _ in Task { @MainActor in self?.telemetry.save() } })
        observers.append(NotificationCenter.default.addObserver(forName: Notification.Name.NSProcessInfoPowerStateDidChange, object: nil, queue: .main) { [weak self] _ in
            Task { @MainActor in self?.lastActivityRead = .distantPast; self?.scheduleRefresh() }
        })
        for name in [NSWindow.didChangeOcclusionStateNotification, NSWindow.didMiniaturizeNotification, NSWindow.didDeminiaturizeNotification, NSWindow.willCloseNotification, NSWindow.didBecomeKeyNotification] {
            observers.append(NotificationCenter.default.addObserver(forName: name, object: nil, queue: .main) { [weak self] _ in
                // willClose fires before the window leaves the screen; evaluate on the next turn.
                DispatchQueue.main.async { Task { @MainActor in self?.visibilityChanged() } }
            })
        }
        observers.append(NSWorkspace.shared.notificationCenter.addObserver(forName: NSWorkspace.didWakeNotification, object: nil, queue: .main) { [weak self] _ in Task { @MainActor in await self?.refresh() } })
        observers.append(NSWorkspace.shared.notificationCenter.addObserver(forName: NSWorkspace.sessionDidResignActiveNotification, object: nil, queue: .main) { [weak self] _ in
            Task { @MainActor in self?.sessionActive = false }
        })
        observers.append(NSWorkspace.shared.notificationCenter.addObserver(forName: NSWorkspace.sessionDidBecomeActiveNotification, object: nil, queue: .main) { [weak self] _ in
            Task { @MainActor in await self?.sessionBecameActive() }
        })
    }
    /// Fast User Switching: this user is back on screen, so their own limit applies again.
    func sessionBecameActive() async {
        sessionActive = true
        await refresh()
        if ready && SessionPolicy.reapplyLimit(enabled: state.preferences.perUserLimits, sessionActive: sessionActive, calibrating: calibrationActive, ownLimit: state.preferences.target, helperLimit: config["limit"] as? Int, topUp: care?.topUp == true) {
            await run(.init(action: .setLimit, target: state.preferences.target))
        }
    }
    /// "Stop Charging when App Closed": undo the pause this app made when it last quit.
    func resumeAfterAppClosedIfNeeded() async {
        guard gardenReady, !appClosedResumeChecked else { return }
        appClosedResumeChecked = true
        guard state.preferences.pausedForQuit else { return }
        if AppClosedPolicy.shouldResumeOnLaunch(pausedForQuit: true, helperPaused: care?.paused == true) {
            do { _ = try await backend.request("/garden", payload: ["action": "cancel"]); log("Stop Charging when App Closed", "Charging control resumed after relaunch.", success: true) }
            catch { log("Stop Charging when App Closed", "Could not resume charging: " + error.localizedDescription, success: false); appClosedResumeChecked = false; return }
        }
        state.preferences.pausedForQuit = false; persist()
    }
    func persist() {
        do { try store.save(state) } catch { message = "Settings were not saved: " + error.localizedDescription }
    }
    func customize(_ change: (inout Preferences) -> Void) {
        change(&state.preferences)
        if state.preferences.iconStyle == "none" && state.preferences.menuItems.isEmpty { state.preferences.showDockIcon = true }
        persist()
        awake.update(system: state.preferences.keepAwake, display: state.preferences.keepAwake && state.preferences.keepDisplayAwake)
        restartTimer()
        updateScreenObservers()
        let policy: NSApplication.ActivationPolicy = state.preferences.showDockIcon ? .regular : .accessory
        if NSApplication.shared.activationPolicy() != policy { NSApplication.shared.setActivationPolicy(policy) }
    }
    private func restartTimer() {
        guard polling else { return }
        let interval = pollInterval
        if let timer, timer.isValid, timer.timeInterval == interval { return }
        timer?.invalidate()
        let next = Timer(timeInterval: interval, repeats: true) { [weak self] _ in Task { @MainActor in await self?.refresh(background: true) } }
        // Generous tolerance lets macOS coalesce wakeups with other work.
        next.tolerance = visibleUI ? min(1, interval * 0.1) : interval * 0.3
        RunLoop.main.add(next, forMode: .common)
        timer = next
    }
    /// Kernel process-table lookup (~4 ms, off the main thread). App launch/quit observers or
    /// NSWorkspace KVO would subscribe the app to every LaunchServices change in the system,
    /// which measured as the largest remaining background cost.
    nonisolated static func aldenteRunning() -> Bool { processRunning(executableContaining: "/AlDente.app/Contents/MacOS/") }
    private var lastCompetingCheck = Date.distantPast
    private func checkCompetingController() {
        guard Date().timeIntervalSince(lastCompetingCheck) >= 30 else { return }
        lastCompetingCheck = Date()
        Task { [weak self] in
            let running = await Task.detached(priority: .utility) { BatteryModel.aldenteRunning() }.value
            self?.update(\.competingController, running)
        }
    }
    private func sampleSoCPower() {
        guard !socSampling else { return }
        socSampling = true
        let sampler = socSampler
        Task { [weak self] in
            let reading = await Task.detached(priority: .utility) { sampler.sample() }.value
            guard let self else { return }
            self.socSampling = false
            // nil means "first sample" or a gap; keep showing the last reading meanwhile.
            if let reading { self.update(\.socPower, reading) }
        }
    }
    /// Called when the popover or main window appears or disappears.
    func visibilityChanged() {
        let visible = uiVisible
        guard visible != visibleUI else { return }
        visibleUI = visible
        telemetry.publishesChanges = visible
        restartTimer()
        if visible { lastActivityRead = .distantPast; scheduleRefresh(after: 0) }
    }
    /// Coalesces bursts of notifications into one refresh.
    func scheduleRefresh(after delay: Double = 0.4) {
        guard pendingRefresh == nil else { return }
        pendingRefresh = Task { @MainActor [weak self] in
            if delay > 0 { try? await Task.sleep(nanoseconds: UInt64(delay * 1_000_000_000)) }
            self?.pendingRefresh = nil
            await self?.refresh(background: true)
        }
    }
    func log(_ title: String, _ result: String, success: Bool) {
        state.history.insert(TaskHistory(title: title, result: result, success: success), at: 0)
        state.history = Array(state.history.prefix(100)); persist()
    }
    /// `background` marks timer- and notification-driven refreshes. While no ChargeGarden UI is on
    /// screen these publish only battery changes the menu bar can show, because every published
    /// change re-lays out the (hidden but alive) dashboard window and its charts.
    func refresh(background: Bool = false) async {
        let visible = uiVisible
        if visible != visibleUI { visibleUI = visible; telemetry.publishesChanges = visible; restartTimer() }
        let snapshot = BatterySnapshot.read()
        if snapshot != battery && (!background || visible || menuShowsLiveMetric || snapshot.menuFingerprint != battery.menuFingerprint) { battery = snapshot }
        milestones.observe(snapshot)
        if polling { checkCompetingController() }
        if visible && !state.preferences.hiddenWidgets.contains("flow") { sampleSoCPower() }
        // Graphs sample at the update interval while on screen and every 30 s in the background.
        if state.preferences.backgroundDashboardUpdates || visible { telemetry.append(snapshot, minimumSpacing: visible ? max(4, pollInterval * 0.9) : 30) }
        if state.preferences.keepAwake && (battery.percent <= state.preferences.sleepBatteryThreshold || state.preferences.sleepOnUnplug && !battery.physicalAdapter) { state.preferences.keepAwake = false; awake.update(system: false, display: false); persist() }
        sleepExtras.synchronize(model: self)
        guard !busy && !refreshing else { return }
        refreshing = true
        defer { refreshing = false }
        do {
            let data = try await backend.request("/config", payload: nil)
            if data != lastConfigData { config = (try JSONSerialization.jsonObject(with: data)) as? [String: Any] ?? [:]; lastConfigData = data }
            // Hardware capabilities do not change while the helper runs; re-read them rarely.
            if !ready || Date().timeIntervalSince(lastCompatibilityRead) >= 600 {
                update(\.capabilities, try JSONDecoder().decode(Capabilities.self, from: await backend.request("/compatibility", payload: nil)))
                lastCompatibilityRead = Date()
            }
            update(\.ready, true)
            var careData: Data?
            do {
                let fetched = try await backend.request("/garden", payload: nil); careData = fetched
                if fetched != lastCareData {
                    careValues = (try JSONSerialization.jsonObject(with: fetched)) as? [String: Any] ?? [:]
                    care = try JSONDecoder().decode(GardenStatus.self, from: fetched)
                    lastCareData = fetched
                }
                update(\.gardenReady, (care?.version ?? 0) >= 3)
            } catch { if care != nil { care = nil }; update(\.gardenReady, false); lastCareData = nil }
            if let data = try? await backend.request("/telemetry?power=0", payload: nil), data != lastCalibrationData, let object = try? JSONSerialization.jsonObject(with: data) as? [String: Any] {
                calibration = object["calibration"] as? [String: Any] ?? [:]; lastCalibrationData = data
            }
            if let error = care?.lastError, !error.isEmpty { update(\.message, "Helper: " + error) }
            else if message == "Connecting to charging helper…" || message.hasPrefix("Install") { message = gardenReady ? "Charging helper connected" : "Update the helper to enable the new battery-care features." }
            let preventing = (careValues["manualSleep"] as? Bool ?? false) || care?.ownsAdapter == true || calibrationActive || (config["preventSystemSleep"] as? Bool == true && battery.charging)
            awake.update(system: state.preferences.keepAwake, display: preventing && state.preferences.keepDisplayAwake)
            sleepExtras.synchronize(model: self)
            update(\.details, String(decoding: data, as: UTF8.self) + (careData.map { "\n\nCare policy:\n" + String(decoding: $0, as: UTF8.self) } ?? ""))
            if polling { evaluateNotices(); await resumeAfterAppClosedIfNeeded() }
            await runDueSchedules(now: Date())
        } catch {
            update(\.ready, false); update(\.gardenReady, false); update(\.capabilities, Capabilities())
            lastConfigData = nil; lastCareData = nil; lastCalibrationData = nil; lastCompatibilityRead = .distantPast
            if message == "Connecting to charging helper…" || message == "Charging helper connected" { message = "Install or reconnect the charging helper to enable controls." }
            update(\.details, error.localizedDescription)
        }
        // Energy modes and Low Power state change rarely (and NSProcessInfoPowerStateDidChange forces
        // an early read); the root powermetrics sampler only runs while someone can see its results.
        if Date().timeIntervalSince(lastPolicyRead) >= (visible ? 20 : 300) {
            lastPolicyRead = Date()
            update(\.macOSPolicy, MacOSChargePolicy.read())
        }
        if Date().timeIntervalSince(lastActivityRead) >= (visible ? 20 : 300) {
            lastActivityRead = Date()
            if gardenReady {
                if let powerData = try? await backend.request("/garden/power", payload: nil), powerData != lastPowerData {
                    powerModes = (try? JSONSerialization.jsonObject(with: powerData)) as? [String: Any] ?? [:]; lastPowerData = powerData
                }
                if state.preferences.showActivity && visible {
                    do {
                        let energy = try await backend.request("/garden/energy", payload: nil)
                        let object = try JSONSerialization.jsonObject(with: energy) as? [String: Any] ?? [:]
                        let rows = try JSONSerialization.data(withJSONObject: object["processes"] ?? [])
                        update(\.energyProcesses, try JSONDecoder().decode([EnergyProcess].self, from: rows)); update(\.energyError, "")
                    } catch { update(\.energyProcesses, []); update(\.energyError, "Energy sampler unavailable: " + error.localizedDescription) }
                }
            }
            let power = await execute("/usr/bin/pmset", ["-g", "custom"])
            let sections = power.output.components(separatedBy: "AC Power:")
            update(\.lowPowerBattery, sections.first?.range(of: #"lowpowermode\s+1"#, options: .regularExpression) != nil)
            update(\.lowPowerAdapter, sections.count > 1 && sections[1].range(of: #"lowpowermode\s+1"#, options: .regularExpression) != nil)
        }
    }
    func perform(_ request: AutomationRequest) async throws {
        guard !busy else { throw AutomationError.command("Another charging operation is running. Try again shortly.") }
        guard ready else { throw AutomationError.helperUnavailable }
        guard !request.action.needsTarget || (20...100).contains(request.target) else { throw AutomationError.invalidTarget }
        if request.action.needsTarget && request.target < 80 && !state.preferences.allowBelow80 { throw AutomationError.unsupported("Enable Allow Charge Limits Below 80% in Charge Control first.") }
        let power = polling ? BatterySnapshot.read() : battery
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
        if careValues["systemOverride"] as? Bool == true && !request.action.changesPowerModeOnly { throw AutomationError.unsupported("macOS automatic calibration currently owns charging.") }
        if calibrationActive && !request.action.changesPowerModeOnly { throw AutomationError.unsupported("Finish or cancel calibration before changing charge modes.") }
        busy = true; defer { busy = false }
        switch request.action {
        case .setLimit:
            guard capabilities.chargingControl else { throw AutomationError.unsupported("This firmware does not expose charge control.") }
            try requireGarden()
            _ = try await backend.request("/garden", payload: ["action": "target", "target": request.target])
            state.preferences.target = request.target; limit = Double(request.target); persist()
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
            state.preferences.target = request.target; limit = Double(request.target); persist()
        case .calibration:
            guard capabilities.calibration else { throw AutomationError.unsupported("Calibration is unavailable on this hardware.") }
            if gardenReady { _ = try await backend.request("/garden", payload: ["action": "cancel"]) }
            _ = try await backend.cli(["calibration", "start"])
        case .lowPowerOn, .lowPowerOff, .highPowerOn, .highPowerOff:
            try requireGarden()
            let mode = request.action == .highPowerOn ? "high" : request.action == .lowPowerOn ? "low" : "automatic"
            _ = try await backend.request("/garden/power", payload: ["source": "both", "mode": mode])
        }
    }
    /// Launch-time over-limit check and once-per-episode macOS calibration reconnect prompt.
    private func evaluateNotices() {
        if !launchCheckDone && gardenReady {
            launchCheckDone = true
            let limit = currentLimit
            if Date().timeIntervalSince(launchDate) < 180, Self.chargedOverLimit(percent: battery.percent, limit: limit, topUp: care?.topUp == true, calibrating: calibrationActive, systemOverride: careValues["systemOverride"] as? Bool == true) {
                let notice = overLimitNotice(percent: battery.percent, limit: limit)
                launchNotice = notice
                Notifier.post(notice.title, "The battery is at \(battery.percent)%, above your \(limit)% limit. Open ChargeGarden for details.", id: notice.id)
            }
        }
        let reconnect = needsCableReconnect
        if reconnect && !reconnectNotified { Notifier.post("Reconnect your charging cable", "macOS calibration is charging past your limit. Unplug and reconnect the cable to restore charge control.", id: "reconnect") }
        reconnectNotified = reconnect
    }
    func requireGarden() throws { if !gardenReady { throw AutomationError.helperUnavailable } }
    func run(_ request: AutomationRequest) async {
        do { try await perform(request); message = request.action.title + " requested."; log(request.action.title, message, success: true) }
        catch { message = error.localizedDescription; log(request.action.title, message, success: false) }
        await refresh()
    }
    func changeCare(_ values: [String: Any]) async {
        guard !busy else { return }; busy = true
        do { try requireGarden(); _ = try await backend.request("/garden", payload: values); message = "Battery-care settings saved." }
        catch { message = error.localizedDescription }
        busy = false; await refresh()
    }
    func backendSetting(_ arguments: [String]) async {
        guard ready && !busy else { return }; busy = true
        do { _ = try await backend.cli(arguments); message = "Setting applied." }
        catch { message = error.localizedDescription }
        busy = false; await refresh()
    }
    func setSailing(_ delta: Int) async {
        await backendSetting(["lower-limit-delta", String(min(max(0, delta), max(0, state.preferences.target - 20)))])
    }
    func setLowPower(source: String, enabled: Bool) async {
        guard gardenReady && !busy else { return }; busy = true
        do { _ = try await backend.request("/garden/power", payload: ["source": source, "enabled": enabled]); message = "Low Power Mode updated."; lastActivityRead = .distantPast }
        catch { message = error.localizedDescription }
        busy = false; await refresh()
    }
    func saveSchedule(_ task: ScheduledTask) {
        var task = task; task.nextRun = task.firstRun(now: Date())
        if let i = state.schedules.firstIndex(where: { $0.id == task.id }) { state.schedules[i] = task } else { state.schedules.append(task) }
        persist()
    }
    func deleteSchedule(_ id: UUID) { state.schedules.removeAll { $0.id == id }; persist() }
    func runDueSchedules(now: Date) async {
        // Another user's session is on screen: their ChargeGarden owns charging (Fast User Switching).
        guard ready && !busy && SessionPolicy.automationsAllowed(sessionActive: sessionActive) else { return }
        let due = state.schedules.filter { $0.enabled && $0.nextRun <= now }
        for task in due {
            guard let index = state.schedules.firstIndex(where: { $0.id == task.id }) else { continue }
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
                if gardenReady { break }
                try? await Task.sleep(nanoseconds: 250_000_000)
            }
            if !gardenReady { message = "Setup installed the helper, but it did not become ready. Check the diagnostic report." }
            else if freshInstall { await run(.init(action: .setLimit, target: state.preferences.target)); Notifier.post("Helper Installed", "The charging helper was installed and ChargeGarden now manages your \(state.preferences.target)% limit.") }
            else { message = "Charging helper updated and connected." }
        } else { message = "Setup did not complete: " + String(result.output.suffix(900)) }
    }
}

extension BatteryModel {
    func setPowerMode(_ mode: String, source: String) async {
        guard gardenReady && !busy else { return }; busy = true
        do { _ = try await backend.request("/garden/power", payload: ["source": source, "mode": mode]); message = "Energy mode updated."; lastActivityRead = .distantPast }
        catch { message = error.localizedDescription }
        busy = false; await refresh()
    }
    func manualSleep(_ enabled: Bool) async {
        guard gardenReady && !busy else { return }
        if enabled && state.preferences.sleepOnUnplug && !BatterySnapshot.read().physicalAdapter {
            message = blocked("Prevent Sleep isn't available while unplugged", "\"Re-enable Sleep when Unplugged\" is turned on, so sleep can't be prevented manually while the charger is disconnected.").localizedDescription
            return
        }
        busy = true
        do {
            _ = try await backend.request("/garden/sleep", payload: ["enabled": enabled, "threshold": state.preferences.sleepBatteryThreshold, "onUnplug": state.preferences.sleepOnUnplug, "minutes": state.preferences.manualSleepDurationMinutes])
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
    }
    func metric(_ key: String) -> String {
        switch key {
        case "lastFull": return milestones.lastFullCharge?.formatted(date: .abbreviated, time: .shortened) ?? "Not observed yet"
        case "percentage": return "\(battery.percent)%"
        case "hardware": return battery.hardwarePercent.map { String(format: "%.1f%%", $0) } ?? "—"
        case "temperature": return temperatureText
        case "power": return String(format: "%+.1f W", battery.watts)
        case "voltage": return String(format: "%.2f V", battery.voltage)
        case "current": return String(format: "%+.2f A", battery.voltage > 0 ? battery.watts / battery.voltage : 0)
        case "cycles": return String(battery.cycles)
        case "health": return "\(battery.maximumHealth)%"
        case "capacity": return "\(battery.capacity) mAh"
        case "condition": return battery.condition
        case "system": return battery.systemWatts.map { String(format: "%.1f W", $0) } ?? "—"
        case "adapterPower": return battery.adapterWatts.map { String(format: "%.1f W", $0) } ?? "—"
        case "adapterVoltage": return String(format: "%.2f V", battery.adapterVoltage)
        case "adapterCurrent": return String(format: "%.2f A", battery.adapterCurrent)
        case "remaining": return battery.minutesRemaining.map { "\($0 / 60)h \($0 % 60)m" } ?? "—"
        case "calibration": return calibrationActive ? "Calibration" : ""
        case "heat": return care?.heatHeld == true ? "Heat protection" : ""
        case "sailing": return (config["lowerLimitDelta"] as? Int ?? 0) > 0 ? "Sailing" : ""
        case "topUp": return care?.topUp == true ? "Top Up" : ""
        default: return "—"
        }
    }
    func moveWidget(_ source: String, before target: String) {
        guard source != target, let from = state.preferences.widgetOrder.firstIndex(of: source) else { return }
        state.preferences.widgetOrder.remove(at: from)
        let to = state.preferences.widgetOrder.firstIndex(of: target) ?? state.preferences.widgetOrder.endIndex
        state.preferences.widgetOrder.insert(source, at: to); persist()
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
        do { try StateStore(url: url).save(state); message = "Settings backup saved." } catch { message = error.localizedDescription }
    }
    func restoreSettings() {
        let panel = NSOpenPanel(); panel.canChooseDirectories = false
        guard panel.runModal() == .OK, let url = panel.url else { return }
        do { state = try StateStore(url: url).load(); limit = Double(state.preferences.target); customize { _ in }; message = "Settings restored. Hardware controls are unchanged until applied." } catch { message = error.localizedDescription }
    }
}

extension BatteryModel {
    func applyEnergyMode(_ mode: String, source: String) async throws {
        guard gardenReady else { throw AutomationError.helperUnavailable }
        guard !busy else { throw AutomationError.command("Another operation is running.") }
        busy = true; defer { busy = false }
        _ = try await backend.request("/garden/power", payload: ["source": source, "mode": mode])
    }
    func applyEnergyPolicy(_ policy: String, high: Bool) async throws {
        let enabledMode = high ? "high" : "low"
        switch policy {
        case "always": try await applyEnergyMode(enabledMode, source: "both")
        case "battery": try await applyEnergyMode(enabledMode, source: "battery"); try await applyEnergyMode("automatic", source: "adapter")
        case "adapter": try await applyEnergyMode("automatic", source: "battery"); try await applyEnergyMode(enabledMode, source: "adapter")
        default: try await applyEnergyMode("automatic", source: "both")
        }
    }
    func applyMagSafe(_ mode: String) async throws {
        guard ready else { throw AutomationError.helperUnavailable }
        guard capabilities.magSafeLED else { throw AutomationError.unsupported("MagSafe control is unavailable on this hardware.") }
        _ = try await backend.cli(["magsafe-led", mode])
    }
}
