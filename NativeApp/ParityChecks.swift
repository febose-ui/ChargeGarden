#if SELF_TEST
import Foundation

/// Checks for the AlDente-parity rules (docs/ALDENTE_FEATURES_PARITY.md). Each check names the spec
/// section it covers. Hardware is never touched: helper calls go to FakeBackend.
@MainActor enum ParityChecks {
    static func run(temp: URL) async throws -> Int {
        var count = 0
        func check(_ predicate: @autoclosure () -> Bool, _ message: String) { precondition(predicate(), "Parity check failed: " + message); count += 1 }
        func inputs(_ percent: Int, charging: Bool = false, adapter: Bool = true, external: Bool = true, watts: Double = 0, limit: Int = 80, delta: Int = 0) -> ChargePolicy.Inputs {
            .init(percent: percent, charging: charging, physicalAdapter: adapter, externalPower: external, batteryWatts: watts, limit: limit, sailingDelta: delta)
        }
        // Live Status Icons: the four states.
        check(ChargePolicy.liveState(inputs(60, charging: true, watts: 20)) == .charging, "Live status: plugged in and charging")
        check(ChargePolicy.liveState(inputs(80)) == .holding, "Live status: plugged in, charging paused")
        var discharging = inputs(90, external: false, watts: -8); discharging.discharging = true
        check(ChargePolicy.liveState(discharging) == .pluggedDischarging, "Live status: plugged in and discharging (Discharge)")
        check(ChargePolicy.liveState(inputs(70, watts: -6)) == .pluggedDischarging, "Live status: charger too weak counts as plugged-in discharging")
        check(ChargePolicy.liveState(inputs(70, adapter: false, external: false, watts: -6)) == .onBattery, "Live status: unplugged")
        // Sailing Mode examples.
        check(ChargePolicy.sailingActive(inputs(77, limit: 80, delta: 10)), "Sailing example 2: 77% inside 70–80% sails")
        check(!ChargePolicy.sailingActive(inputs(80, limit: 80, delta: 5)), "At the limit is holding, not sailing")
        check(!ChargePolicy.sailingActive(inputs(62, limit: 80, delta: 10)), "Sailing example 3: 62% is below the range")
        check(!ChargePolicy.sailingActive(inputs(77, adapter: false, external: false, limit: 80, delta: 10)), "Sailing only while plugged in")
        var topUp = inputs(77, limit: 100, delta: 5); topUp.topUp = true
        check(!ChargePolicy.sailingActive(topUp), "Sailing is off during Top Up")
        // Get State values.
        check(ChargePolicy.shortcutState(inputs(60, charging: true)) == "Charging", "Get State: Charging")
        check(ChargePolicy.shortcutState(inputs(80)) == "Pause", "Get State: Pause at the limit")
        check(ChargePolicy.shortcutState(inputs(77, delta: 5)) == "Sailing", "Get State: Sailing")
        check(ChargePolicy.shortcutState(discharging) == "Discharging", "Get State: Discharging")
        check(ChargePolicy.shortcutState(topUp) == "Topup", "Get State: Topup")
        var heat = inputs(60); heat.heatHeld = true
        check(ChargePolicy.shortcutState(heat) == "HeatProtect", "Get State: HeatProtect")
        var cal = inputs(60); cal.calibrating = true; cal.heatHeld = true
        check(ChargePolicy.shortcutState(cal) == "Calibration", "Get State: Calibration wins over heat")
        var gone = inputs(60); gone.helperAvailable = false
        check(ChargePolicy.shortcutState(gone) == "Exit", "Get State: Exit when charge control isn't running")
        // Pause Charging and Discharge to.
        check(ChargePolicy.pauseTarget(percent: 67) == 67 && ChargePolicy.pauseTarget(percent: 12) == 20, "Pause Charging = current %, clamped to the helper's 20% floor")
        check(ChargePolicy.dischargePlan(target: 80, percent: 92) == .discharge(80), "Discharge to below current discharges")
        check(ChargePolicy.dischargePlan(target: 90, percent: 76) == .setLimit(90), "Discharge to above current charges toward it")
        check(ChargePolicy.dischargePlan(target: 76, percent: 76) == .setLimit(76), "Discharge to the current level only sets the limit")
        // Stop Charging when App Closed.
        check(AppClosedPolicy.shouldPauseOnQuit(enabled: true, directControl: true, calibrating: false, topUp: false), "App closed: pause on quit when enabled")
        check(!AppClosedPolicy.shouldPauseOnQuit(enabled: false, directControl: true, calibrating: false, topUp: false), "App closed: off keeps the helper's limit")
        check(!AppClosedPolicy.shouldPauseOnQuit(enabled: true, directControl: true, calibrating: true, topUp: false), "App closed: calibration keeps running")
        check(AppClosedPolicy.shouldResumeOnLaunch(pausedForQuit: true, helperPaused: true) && !AppClosedPolicy.shouldResumeOnLaunch(pausedForQuit: false, helperPaused: true), "App closed: only our own quit pause is released on launch")
        // Fast User Switching.
        check(!SessionPolicy.automationsAllowed(sessionActive: false), "Inactive session doesn't run automations")
        check(SessionPolicy.reapplyLimit(enabled: true, sessionActive: true, calibrating: false, ownLimit: 70, helperLimit: 80, topUp: false), "FUS scenario 3: user B's 70% is applied on switch")
        check(!SessionPolicy.reapplyLimit(enabled: true, sessionActive: true, calibrating: false, ownLimit: 80, helperLimit: 80, topUp: false), "FUS scenario 1: equal limits need no write")
        // Schedule first run.
        var cal2 = Calendar(identifier: .gregorian); cal2.timeZone = TimeZone(identifier: "UTC")!
        let now = ISO8601DateFormatter().date(from: "2026-11-14T21:00:00Z")!
        var task = ScheduledTask(); task.start = ISO8601DateFormatter().date(from: "2026-11-01T09:00:00Z")!; task.repeatRule = .daily
        check(task.firstRun(now: now, calendar: cal2) == ISO8601DateFormatter().date(from: "2026-11-15T09:00:00Z")!, "Saving a daily task with a past start schedules the next occurrence")
        task.repeatRule = .once
        check(task.firstRun(now: now, calendar: cal2) == now, "A one-shot task saved with a past time runs once now")
        task.start = now.addingTimeInterval(600)
        check(task.firstRun(now: now, calendar: cal2) == task.start, "A future start is kept")
        check(CareAction.scheduleActions(highPower: false).count == 7, "Schedule offers the spec's seven actions without High Power Mode")

        // Model-level behaviour with the fake helper.
        let store = StateStore(url: temp.appendingPathComponent("parity.json"))
        let fake = FakeBackend(); let model = BatteryModel(backend: fake, store: store, startPolling: false)
        model.ready = true; model.gardenReady = true
        model.capabilities = try JSONDecoder().decode(Capabilities.self, from: await fake.request("/compatibility", payload: nil))
        model.battery.percent = 67; model.battery.physicalAdapter = true; model.battery.plugged = true
        try await model.perform(.init(action: .pause))
        check(fake.upper == 67 && model.state.preferences.target == 67, "Pause Charging action sets the limit to the current battery level")
        model.battery.percent = 76
        try await model.perform(.init(action: .discharge, target: 90))
        check(fake.upper == 90 && !fake.calls.last!.contains("discharge"), "Discharge to 90% at 76% sets the limit and charges")
        try await model.perform(.init(action: .discharge, target: 72))
        check(fake.upper == 72 && fake.calls.last!.contains("\"discharge\":true"), "Discharge to 72% at 76% discharges")
        try await model.perform(.init(action: .stopCharging))
        check(fake.calls.last!.contains("\"action\":\"pause\""), "Stop charging uses the helper pause")
        // Schedules don't run while another user is on screen.
        var due = ScheduledTask(); due.action = .setLimit; due.target = 81; due.repeatRule = .once; due.nextRun = Date().addingTimeInterval(-1)
        model.state.schedules = [due]; model.sessionActive = false
        await model.runDueSchedules(now: Date())
        check(fake.upper != 81 && model.state.schedules.first?.enabled == true, "Schedules wait while the session is inactive")
        model.sessionActive = true; await model.runDueSchedules(now: Date())
        check(fake.upper == 81, "Schedules run once the session is active again")
        // Relaunch after "Stop Charging when App Closed".
        model.state.preferences.pausedForQuit = true
        model.care = try JSONDecoder().decode(GardenStatus.self, from: Data(#"{"version":3,"paused":true}"#.utf8))
        await model.resumeAfterAppClosedIfNeeded()
        check(fake.calls.last!.contains("\"action\":\"cancel\"") && !model.state.preferences.pausedForQuit, "Relaunch releases the app-closed pause")
        return count
    }
}
#endif
