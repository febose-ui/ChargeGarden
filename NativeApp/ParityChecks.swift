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

        check(Date.goJSON("2026-11-14T21:30:00.123456789Z") != nil && Date.goJSON("2026-11-14T21:30:00Z") != nil && (Date.goJSON("0001-01-01T00:00:00Z")?.timeIntervalSince1970 ?? 0) < 0, "Sleep Control end time parses Go timestamps; zero means indefinitely")
        check(SleepPolicy.shouldLock(lidJustClosed: true, enabled: true, sleepPrevented: true, pluggedIn: true, externalDisplay: false), "Lock on lid close: plugged in, sleep disabled, no external display")
        check(!SleepPolicy.shouldLock(lidJustClosed: true, enabled: true, sleepPrevented: true, pluggedIn: true, externalDisplay: true), "No lock in clamshell mode with an external display")
        check(!SleepPolicy.shouldLock(lidJustClosed: true, enabled: true, sleepPrevented: true, pluggedIn: false, externalDisplay: false), "No lock when unplugged")
        check(!SleepPolicy.shouldLock(lidJustClosed: true, enabled: true, sleepPrevented: false, pluggedIn: true, externalDisplay: false), "No lock when ChargeGarden isn't keeping the Mac awake")
        check(SleepPolicy.holdDisplay(neverSleepDisplay: true, sleepPrevented: true) && !SleepPolicy.holdDisplay(neverSleepDisplay: false, sleepPrevented: true) && !SleepPolicy.holdDisplay(neverSleepDisplay: true, sleepPrevented: false), "Display sleep: Never holds the display only while sleep is prevented")
        // Apps Using Significant Energy: helpers count toward their app; thresholds; background filter.
        let samples = [EnergyProcess(pid: 10, name: "Browser", impact: 15), EnergyProcess(pid: 11, name: "Browser Helper (Renderer)", impact: 30), EnergyProcess(pid: 20, name: "mediaanalysisd", impact: 40), EnergyProcess(pid: 30, name: "Notes", impact: 6)]
        let grouped = EnergyUsage.group(samples, previous: [], responsible: { $0 == 11 ? 10 : $0 }, apps: [10: ("Browser", true), 30: ("Notes", true)])
        check(grouped.first { $0.pid == 10 }?.impact == 45 && grouped.count == 3, "Helper processes count toward the app that owns them")
        check(EnergyUsage.rows(grouped, threshold: "medium", includeBackground: false).map(\.pid) == [10], "Medium shows regular apps at or above 20")
        check(EnergyUsage.rows(grouped, threshold: "low", includeBackground: false).map(\.pid) == [10, 30], "Low also shows light apps")
        check(EnergyUsage.rows(grouped, threshold: "medium", includeBackground: true).map(\.pid) == [10, 20], "Include Background Processes adds services like mediaanalysisd")
        check(EnergyUsage.rows(grouped, threshold: "high", includeBackground: true).isEmpty, "High only shows the most power-hungry apps")
        check(EnergyUsage.rows(grouped, threshold: "medium", includeBackground: true).first { $0.pid == 20 }?.canQuit == false, "Background processes can't be quit from the list")
        let smoothedApps = EnergyUsage.group([EnergyProcess(pid: 10, name: "Browser", impact: 5)], previous: grouped, responsible: { $0 }, apps: [10: ("Browser", true)])
        check(smoothedApps.first?.impact == 25, "Readings are averaged with the previous sample")
        // Power Flow: the four cases from the spec.
        let atLimit = PowerFlowModel.make(adapter: 9.6, battery: 0, system: 9.6, externalPower: true, soc: 1.2)
        check(atLimit.flowCase == .atLimit && atLimit.adapterToMac == 9.6 && atLimit.adapterToBattery == 0, "Power Flow 1: at the limit the charger powers the Mac")
        let charging = PowerFlowModel.make(adapter: 30, battery: 18, system: 12, externalPower: true, soc: 3)
        check(charging.flowCase == .charging && charging.adapterToBattery == 18 && charging.adapterToMac == 12, "Power Flow 2: charging splits the charger's power")
        let unplugged = PowerFlowModel.make(adapter: nil, battery: -7, system: 7, externalPower: false, soc: 2)
        check(unplugged.flowCase == .onBattery && unplugged.batteryToMac == 7 && unplugged.adapterToMac == 0, "Power Flow 3: on battery / Discharge")
        let weak = PowerFlowModel.make(adapter: 20, battery: -10, system: 30, externalPower: true, soc: 25)
        check(weak.flowCase == .chargerTooWeak && weak.adapterToMac == 20 && weak.batteryToMac == 10, "Power Flow 4: charger too weak, battery covers the rest")
        check(atLimit.breakdown.map(\.id) == ["soc", "other"] && abs(atLimit.breakdown[1].watts - 8.4) < 1e-9, "Breakdown: SoC + Other = system load")
        let tiny = PowerFlowModel.make(adapter: 9, battery: 0, system: 9, externalPower: true, soc: 0.6)
        check(tiny.visibleBreakdown.map(\.id) == ["other"], "Streams under 1 W are hidden")
        let withDisplay = PowerFlowModel.make(adapter: 20, battery: 0, system: 20, externalPower: true, soc: 5, display: 3, usb: 2.5)
        check(withDisplay.breakdown.map(\.id) == ["soc", "display", "usb", "other"] && withDisplay.breakdown[3].watts == 9.5, "Display and USB streams appear when reported")
        // Popover: presets and auto calibration widget.
        check(PopoverPreset.find("minimalist").widgets == ["status", "flow", "specs"], "Minimalist preset matches the spec")
        check(PopoverPreset.find("health").widgets == ["status", "flow", "activity", "healthGraph", "specs"], "Health Focused preset matches the spec")
        check(PopoverPreset.find("power").widgets == ["status", "flow", "activity", "powerMode", "levelGraph", "specs", "powerGraph"], "Power User preset matches the spec")
        check(PopoverCatalog.visible(["status"], calibrating: true) == ["calibration", "status"] && PopoverCatalog.visible(["status"], calibrating: false) == ["status"], "Calibration widget appears only while calibrating")
        check((PopoverCatalog.widgets + PopoverCatalog.graphs).allSatisfy { item in WidgetDefinition.all.contains { $0.id == item.id } }, "Every popover catalog entry renders a real widget")
        // Menu bar preference migration from 3.1.1 settings.
        let oldMenu = temp.appendingPathComponent("menu-old.json")
        try Data(#"{"preferences":{"menuItems":["percentage","temperature","power"],"menuItemIcons":["power"],"iconStyle":"ios","rightClickAction":"pause","popoverPreset":"dashboard","widgetOrder":["charge","specs","flow","calibration"],"hiddenWidgets":["flow"]}}"#.utf8).write(to: oldMenu)
        let migratedMenu = try StateStore(url: oldMenu).load().preferences
        check(migratedMenu.hiddenItemIcons == ["percentage", "temperature"], "Menu icons that were off stay hidden after migration")
        check(migratedMenu.iconStyle == "battery" && migratedMenu.rightClickAction == "toggleCharging", "Removed menu options migrate to their nearest real equivalent")
        check(migratedMenu.popoverWidgets == ["status", "specs"], "Popover that mirrored the dashboard keeps the same widgets")
        check(Preferences().iconStyle == "status" && Preferences().perUserLimits && !Preferences().sleepOnUnplug, "Spec defaults: Live Status icon, user switching on, unplug option off")
        // Menu Bar Customization: each value as its own menu bar item (opt-in).
        check(!Preferences().separateMenuItems && !migratedMenu.separateMenuItems, "Separate menu bar items are off by default and for older settings")
        let menuList = ["temperature", "percentage", "power", "heat"]
        let shared = MenuBarLayout.split(menuList, separate: false)
        check(shared.main == menuList && shared.own.isEmpty, "Shared item keeps every value in list order")
        let split = MenuBarLayout.split(menuList, separate: true)
        check(split.main == ["percentage"] && split.own == ["temperature", "power", "heat"], "Separate items: percentage stays with the icon, the rest get their own items in list order")
        check(!MenuBarLayout.forgetsPositions(previous: nil, next: ["power", "temperature"]), "Relaunch keeps ⌘-dragged positions")
        check(!MenuBarLayout.forgetsPositions(previous: ["power", "temperature"], next: ["power", "temperature"]), "A redraw keeps ⌘-dragged positions")
        check(MenuBarLayout.forgetsPositions(previous: ["power", "temperature"], next: ["temperature", "power"]) && MenuBarLayout.forgetsPositions(previous: [], next: ["power"]), "Changing the list in Settings lines items up in list order again")
        // ⌘-dragging an item out of the menu bar is the standard removal gesture and macOS never
        // tells the app, so steady ticks must not resurrect a removed item; only content that went
        // away and comes back (or a settings change) re-shows it.
        check(StatusItemVisibility.change(isVisible: true, previouslyPresent: true, present: false) == .hide, "An item hides when its value empties")
        check(StatusItemVisibility.change(isVisible: false, previouslyPresent: false, present: true) == .show, "An item returns when its value comes back")
        check(StatusItemVisibility.change(isVisible: false, previouslyPresent: true, present: true) == .none, "A ⌘-dragged-out item is not resurrected by steady ticks")
        check(StatusItemVisibility.change(isVisible: false, previouslyPresent: nil, present: true) == .none, "A removal persisted across relaunch is respected")
        check(StatusItemVisibility.change(isVisible: true, previouslyPresent: nil, present: true) == .none, "A first observation never forces visibility")
        check(Set(menuList.map(MenuBarLayout.autosaveName)).count == menuList.count && MenuBarLayout.positionDefaultsKeys("power").allSatisfy { $0.hasSuffix("ChargeGarden.value.power") }, "Each value item has its own saved position")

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
        // Menu bar values.
        var hw = BatterySnapshot(); hw.hardwarePercent = 87.6
        check(model.metric("hardware", battery: hw) == "87%" && model.metric("hardware", battery: BatterySnapshot()) == "--", "Hardware percentage: whole percent, -- when unreadable")
        model.care = nil
        model.config = ["limit": 80, "lowerLimitDelta": 5]
        var sailingSnap = BatterySnapshot(); sailingSnap.percent = 77; sailingSnap.physicalAdapter = true; sailingSnap.plugged = true
        check(model.metric("sailing", battery: sailingSnap) == "Sailing", "Sailing status item shows while sailing")
        sailingSnap.percent = 80
        check(model.metric("sailing", battery: sailingSnap).isEmpty, "Sailing status item hides at the limit")
        // Adapter rows: live-looking zeros while unplugged must become hidden ("—"-class honesty).
        var adapterOff = BatterySnapshot(); adapterOff.adapterVoltage = 0; adapterOff.adapterCurrent = 0
        var adapterOn = BatterySnapshot(); adapterOn.physicalAdapter = true; adapterOn.adapterVoltage = 19.98; adapterOn.adapterCurrent = 1.75
        check(model.metric("adapterVoltage", battery: adapterOff).isEmpty && model.metric("adapterCurrent", battery: adapterOff).isEmpty, "Adapter voltage/current hide while unplugged")
        check(model.metric("adapterVoltage", battery: adapterOn) == "19.98 V" && model.metric("adapterCurrent", battery: adapterOn) == "1.75 A", "Adapter voltage/current format while attached")
        // Sailing band geometry: never empty, never inverted.
        check(SailingBand.range(upper: 80, delta: 5) == 75...80 && SailingBand.range(upper: 100, delta: 5) == nil && SailingBand.range(upper: 80, delta: 0) == nil, "Sailing band exists only for a real range below 100")
        check(SailingBand.range(upper: 15, delta: 5) == nil, "A limit below the 20% floor has no inverted sailing band")
        // Longevity profile detection covers every setting the profile applies, so CLI drift on
        // any of them (here: prevent-idle-sleep) drops the "profile active" claim.
        model.config = ["limit": 50, "lowerLimitDelta": 5, "preventSystemSleep": false, "disableChargingPreSleep": true, "preventIdleSleep": false]
        model.care = try JSONDecoder().decode(GardenStatus.self, from: Data(#"{"version":3,"heatEnabled":true,"maxTemperature":35,"automaticDischarge":false}"#.utf8))
        model.powerModes = ["battery": "low", "adapter": "low"]
        check(model.longevityProfileActive, "Longevity profile is detected from the settings it applies")
        model.config["preventIdleSleep"] = true
        check(!model.longevityProfileActive, "Longevity profile drops when a sleep flag drifts via the CLI")

        // Battery Insights: exposure, sessions, trends, planner, CSV, and the daily record.
        let insightsNow = Date()
        func point(_ minutesAgo: Double, percent: Double, watts: Double, plugged: Bool?) -> TelemetryPoint {
            TelemetryPoint(time: insightsNow.addingTimeInterval(-minutesAgo * 60), percent: percent, temperature: 30, batteryWatts: watts, systemWatts: nil, health: 90, cycles: 669, plugged: plugged)
        }
        let exposure = InsightsMath.exposure([point(40, percent: 85, watts: 20, plugged: true), point(30, percent: 85, watts: 0, plugged: true), point(20, percent: 60, watts: -8, plugged: false), point(10, percent: 60, watts: -8, plugged: false), point(0, percent: 60, watts: -8, plugged: false)], limit: 80, now: insightsNow)
        check(exposure != nil && abs(exposure!.hoursPlugged - 1.0 / 3) < 0.01 && abs(exposure!.hoursOnBattery - 1.0 / 3) < 0.01 && abs(exposure!.hoursAtOrAboveLimit - 1.0 / 3) < 0.01, "Exposure splits plugged/battery time and high-charge time (step-sampled)")
        check(InsightsMath.exposure([point(120, percent: 80, watts: 20, plugged: true), point(16, percent: 80, watts: 20, plugged: true), point(1, percent: 80, watts: 20, plugged: true), point(0, percent: 80, watts: 20, plugged: true)], limit: 80, now: insightsNow).map { abs($0.hoursPlugged - 16.0 / 60) < 0.01 } == true, "A recording gap is not counted as plugged time")
        check(InsightsMath.exposure([point(10, percent: 80, watts: 20, plugged: true)], limit: 80, now: insightsNow) == nil, "Exposure needs more than one sample")
        let found = InsightsMath.sessions([point(100, percent: 40, watts: -5, plugged: false), point(90, percent: 40, watts: 30, plugged: true), point(80, percent: 55, watts: 28, plugged: true), point(70, percent: 60, watts: 0, plugged: true), point(60, percent: 55, watts: -6, plugged: false), point(10, percent: 50, watts: 25, plugged: true), point(0.5, percent: 62, watts: 26, plugged: true)])
        check(found.count == 2 && found[0].end == nil && found[0].startPercent == 50 && (found[0].gainedPercent ?? 0) == 12 && abs((found[0].averageChargeWatts ?? 0) - 25.5) < 0.01, "Sessions: newest first, in-progress stays open, gain and average watts are real")
        check(found[1].end != nil && (found[1].gainedPercent ?? 0) == 20 && abs((found[1].averageChargeWatts ?? 0) - 29) < 0.01, "Sessions: a closed session keeps its end time, gain and charging average")
        let gapSplit = InsightsMath.sessions([point(120, percent: 40, watts: 30, plugged: true), point(50, percent: 80, watts: 30, plugged: true), point(40, percent: 80, watts: 0, plugged: false)])
        check(gapSplit.count == 2 && gapSplit[1].end != nil && gapSplit[1].startPercent == 40 && gapSplit[0].startPercent == 80, "A long gap splits one plug event into two honest sessions")
        check(InsightsMath.plugState(point(5, percent: 50, watts: 0, plugged: nil)) == nil && InsightsMath.plugState(point(5, percent: 50, watts: -8, plugged: nil)) == false && InsightsMath.plugState(point(5, percent: 50, watts: 12, plugged: nil)) == true, "Legacy samples infer plug state from power, never from silence")

        var rows: [DailyStat] = []
        for day in 1...21 { rows.append(DailyStat(day: String(format: "2026-10-%02d", day), health: 90, capacity: 3700 - (day - 1) * 4, cycles: 600, designCapacity: 4000)) }
        let trend = InsightsMath.capacityTrend(rows, now: insightsNow)
        check(trend.reason == nil && abs(trend.mAhPerDay - 4) < 0.01 && trend.dateAt80Percent != nil, "Capacity trend projects from three weeks of decline")
        check(InsightsMath.capacityTrend(Array(rows.dropLast(5)), now: insightsNow).reason?.hasPrefix("Collecting") == true, "Capacity trend refuses to project on a short record")
        var flat = rows
        for index in flat.indices { flat[index].capacity = 3700 }
        check(InsightsMath.capacityTrend(flat, now: insightsNow).mAhPerDay == 0 && InsightsMath.capacityTrend(flat, now: insightsNow).reason != nil, "A flat record is not extrapolated to an invented date")
        var cycleRows: [DailyStat] = []
        for day in 1...14 { cycleRows.append(DailyStat(day: String(format: "2026-10-%02d", day), health: 90, capacity: 3700, cycles: 600 + day, designCapacity: 4000)) }
        let cycles = InsightsMath.cycleTrend(cycleRows, now: insightsNow)
        check(cycles.reason == nil && abs(cycles.cyclesPerDay - 1) < 0.001 && cycles.dateNextHundred != nil, "Cycle trend projects the next milestone from two weeks of use")
        check(InsightsMath.cycleTrend(Array(cycleRows.dropLast(4)), now: insightsNow).reason != nil, "Cycle trend needs at least 14 days")

        var ratePoints: [TelemetryPoint] = []
        for index in 0..<8 { ratePoints.append(TelemetryPoint(time: insightsNow.addingTimeInterval(-Double(50 - index * 5) * 60), percent: 50, temperature: 30, batteryWatts: 44.4, systemWatts: nil, health: 90, cycles: 669, plugged: true)) }
        let rate = InsightsMath.measuredChargeRate(ratePoints, capacity: 3700, voltage: 12, window: 3600, now: insightsNow)
        check(rate != nil && abs(rate! - 100) < 0.5, "Measured charge rate converts watts into %/hour")
        let plan = InsightsMath.chargePlan(currentPercent: 40, target: 100, by: insightsNow.addingTimeInterval(3 * 3600), ratePercentPerHour: 100, safety: 1200, now: insightsNow)
        check(plan != nil && plan!.meetsDeadline && abs(plan!.start.timeIntervalSince(insightsNow) - (3 * 3600 - 1200 - 2160)) < 1, "A feasible plan starts at deadline minus charge time minus safety")
        let late = InsightsMath.chargePlan(currentPercent: 40, target: 100, by: insightsNow.addingTimeInterval(1800), ratePercentPerHour: 100, safety: 1200, now: insightsNow)
        check(late != nil && !late!.meetsDeadline && abs(late!.start.timeIntervalSince(insightsNow)) < 1, "A deadline too soon starts immediately and says so")
        check(InsightsMath.chargePlan(currentPercent: 40, target: 100, by: insightsNow.addingTimeInterval(7200), ratePercentPerHour: nil, safety: 1200, now: insightsNow) == nil, "No measured rate means no plan")
        check(InsightsMath.chargePlan(currentPercent: 100, target: 100, by: insightsNow.addingTimeInterval(7200), ratePercentPerHour: 100, safety: 1200, now: insightsNow) == nil, "An already-full battery needs no plan")

        let csv = InsightsMath.telemetryCSV([TelemetryPoint(time: insightsNow, percent: 50, temperature: 30.5, batteryWatts: 44.4, systemWatts: 10, health: 90, cycles: 669, plugged: true)])
        check(csv.hasPrefix("time,percent,") && csv.contains(",1,90,669\n") && csv.contains("50.0,30.5"), "Telemetry CSV rows are plain and complete")
        let daily = InsightsMath.dailyCSV([DailyStat(day: "2026-11-19", health: 90, capacity: 3700, cycles: 669, designCapacity: 4629)])
        check(daily.hasPrefix("day,health_percent,") && daily.contains("2026-11-19,90,3700,669,4629"), "Daily CSV rows are plain and complete")

        let dailyFile = temp.appendingPathComponent("daily-stats-check.json")
        let dailyStore = DailyStatsStore(url: dailyFile)
        var recorded = BatterySnapshot(); recorded.available = true; recorded.design = 4629; recorded.rawMaximumCapacity = 3700; recorded.capacity = 3700; recorded.cycles = 669
        dailyStore.record(recorded)
        dailyStore.record(recorded)
        check(dailyStore.entries.count == 1 && dailyStore.entries.first?.capacity == 3700 && dailyStore.entries.first?.health == 80, "The daily record keeps one row per day with the latest reading")
        dailyStore.record(recorded, now: insightsNow.addingTimeInterval(86400))
        check(dailyStore.entries.count == 2 && dailyStore.entries.last!.day != dailyStore.entries.first!.day, "A new day appends a new row")
        check(DailyStatsStore(url: dailyFile).entries.count == 2, "Daily rows persist across restarts")
        let obstruction = temp.appendingPathComponent("daily-stats-obstruction")
        try Data().write(to: obstruction)
        let retryFile = obstruction.appendingPathComponent("daily-stats.json")
        let retryStore = DailyStatsStore(url: retryFile)
        let recordTime = Calendar.current.startOfDay(for: insightsNow).addingTimeInterval(3600)
        retryStore.record(recorded, now: recordTime)
        try FileManager.default.removeItem(at: obstruction)
        retryStore.record(recorded, now: recordTime.addingTimeInterval(61))
        check(DailyStatsStore(url: retryFile).entries == retryStore.entries && retryStore.entries.count == 1,
              "An unchanged daily row is retried after the disk becomes writable")
        // A day that already has a row is updated in place even when it is not the newest
        // (clock moved backwards), and a genuinely new older day inserts in calendar order.
        let clockFile = temp.appendingPathComponent("daily-stats-clock.json")
        let clockStore = DailyStatsStore(url: clockFile)
        clockStore.record(recorded, now: insightsNow)
        clockStore.record(recorded, now: insightsNow.addingTimeInterval(86400))
        var dayAgain = recorded; dayAgain.cycles = 700
        clockStore.record(dayAgain, now: insightsNow) // today again, after a newer row exists
        check(clockStore.entries.count == 2 && clockStore.entries.first!.cycles == 700 && clockStore.entries.last!.day == DailyStatsStore.dayKey(insightsNow.addingTimeInterval(86400)), "The daily record updates an older day in place without duplicating it")
        clockStore.record(dayAgain, now: insightsNow.addingTimeInterval(-86400)) // a new, older day
        check(clockStore.entries.count == 3 && clockStore.entries.first!.day == DailyStatsStore.dayKey(insightsNow.addingTimeInterval(-86400)) && clockStore.entries.last!.day == DailyStatsStore.dayKey(insightsNow.addingTimeInterval(86400)), "The daily record stays calendar-ordered when the clock moves backwards")
        let retentionFile = temp.appendingPathComponent("daily-stats-retention.json")
        let retentionDate = Calendar.current.startOfDay(for: insightsNow).addingTimeInterval(43200)
        let newestRows = (0..<730).reversed().map { days in
            DailyStat(day: DailyStatsStore.dayKey(retentionDate.addingTimeInterval(-Double(days) * 86400)),
                      health: 80, capacity: 3700, cycles: 669, designCapacity: 4629)
        }
        try JSONEncoder().encode(newestRows).write(to: retentionFile)
        let retentionStore = DailyStatsStore(url: retentionFile)
        retentionStore.record(recorded, now: retentionDate.addingTimeInterval(-731 * 86400))
        check(retentionStore.entries == newestRows, "A day outside the retention window cannot evict an in-window row")
        model.state.preferences.iconStyle = "none"; model.state.preferences.menuItems = []; model.state.preferences.showDockIcon = false; model.state.preferences.showOnStartup = false
        model.customize { _ in }
        check(model.state.preferences.showDockIcon && model.state.preferences.showOnStartup, "Don't Show without percentage turns on the Dock icon and Show on Startup")
        // Control MagSafe LED settings page: two controls map onto the helper's mode + sleep flag.
        check(MagSafeSettings.helperMode(indicate: true, setting: .normal) == "enable" && MagSafeSettings.helperMode(indicate: false, setting: .offDuringSleep) == "disable" && MagSafeSettings.helperMode(indicate: true, setting: .alwaysOff) == "always-off", "MagSafe controls map to helper modes")
        check(MagSafeSettings.setting(mode: "always-off", offDuringSleep: true) == .alwaysOff && MagSafeSettings.setting(mode: "enabled", offDuringSleep: true) == .offDuringSleep && MagSafeSettings.setting(mode: "disabled", offDuringSleep: false) == .normal, "LED Setting is read back from the helper")
        check(MagSafeSettings.indicate(mode: "enabled", remembered: false) && MagSafeSettings.indicate(mode: "always-off", remembered: true) && !MagSafeSettings.indicate(mode: "disabled", remembered: true), "Indicate Charge Limit survives Always Off")
        // Shortcuts: Set MagSafe LED colours (URL actions too), Low/High Power Mode, never scheduled.
        for action in [CareAction.ledGreen, .ledOrange, .ledBlink, .ledOff, .ledAutomatic] {
            let parsed = try AutomationRequest(url: AutomationRequest(action: action).url)
            check(parsed.action == action && !CareAction.scheduleActions(highPower: true).contains(action), "LED action \(action.rawValue) is a URL action and not a schedule action")
        }
        model.care = try JSONDecoder().decode(GardenStatus.self, from: Data(#"{"version":3}"#.utf8))
        do { try await model.perform(.init(action: .ledGreen)); check(false, "LED colour needs helper v4") } catch { check(true, "") }
        model.care = try JSONDecoder().decode(GardenStatus.self, from: Data(#"{"version":4}"#.utf8))
        try await model.perform(.init(action: .ledBlink))
        check(fake.calls.last!.contains("\"ledOverride\":\"blink\""), "Orange (blinking) asks the helper to blink")
        try await model.perform(.init(action: .ledAutomatic))
        check(fake.calls.last!.contains("\"ledOverride\":\"\""), "Automatic clears the override")
        model.powerModes = ["highSupported": false, "lowSupported": true]
        do { try await model.perform(.init(action: .highPowerOn)); check(false, "High Power Mode on a Mac without it") } catch { check(error.localizedDescription.contains("isn't available"), "High Power Mode is refused where macOS lacks it") }
        try await model.perform(.init(action: .lowPowerOn))
        check(fake.calls.last!.contains("\"mode\":\"low\""), "Enable Low Power Mode reaches the helper")
        // Low Power Mode on Macs without High Power Mode: four choices read back from macOS.
        check(LowPowerPolicy.from(battery: "low", adapter: "low") == .always && LowPowerPolicy.from(battery: "low", adapter: "automatic") == .battery && LowPowerPolicy.from(battery: "automatic", adapter: "low") == .adapter && LowPowerPolicy.from(battery: nil, adapter: nil) == .never, "Low Power Mode policy round trip")
        model.care = try JSONDecoder().decode(GardenStatus.self, from: Data(#"{"version":4}"#.utf8))
        await model.setLowPowerPolicy(.battery)
        let powerCalls = fake.calls.filter { $0.hasPrefix("/garden/power{") }.suffix(2).joined()
        check(powerCalls.contains("\"source\":\"battery\"") && powerCalls.contains("\"mode\":\"low\"") && powerCalls.contains("\"source\":\"adapter\""), "Only on Battery sets low on battery, automatic on adapter")
        model.care = nil
        return count
    }
}
#endif
