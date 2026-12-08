#if SELF_TEST
import Foundation
import AppKit
import SwiftUI

/// Checks for the AlDente-parity rules (docs/ALDENTE_FEATURES_PARITY.md). Each check names the spec
/// section it covers. Hardware is never touched: helper calls go to FakeBackend.
@MainActor enum ParityChecks {
    static func run(temp: URL) async throws -> Int {
        var count = 0
        func check(_ predicate: @autoclosure () -> Bool, _ message: String) { precondition(predicate(), "Parity check failed: " + message); count += 1 }
        func inputs(_ percent: Int, charging: Bool = false, adapter: Bool = true, external: Bool = true, watts: Double = 0, limit: Int = 80, delta: Int = 0,
                    available: Bool = true, sourceKnown: Bool = true, chargingKnown: Bool = true,
                    systemWatts: Double? = nil, capacity: Double? = nil) -> ChargePolicy.Inputs {
            .init(percent: percent, charging: charging, physicalAdapter: adapter, externalPower: external, batteryWatts: watts, limit: limit, sailingDelta: delta,
                  available: available, sourceKnown: sourceKnown, chargingKnown: chargingKnown, systemWatts: systemWatts, adapterCapacityWatts: capacity)
        }
        // Live Status Icons: the four states.
        check(ChargePolicy.liveState(inputs(60, charging: true, watts: 20)) == .charging, "Live status: plugged in and charging")
        check(ChargePolicy.liveState(inputs(80)) == .holding, "Live status: plugged in, charging paused")
        var discharging = inputs(90, external: false, watts: -8); discharging.discharging = true
        check(ChargePolicy.liveState(discharging) == .pluggedDischarging, "Live status: plugged in and discharging (Discharge)")
        check(ChargePolicy.liveState(inputs(70, watts: -6)) == .pluggedDischarging, "Live status: charger too weak counts as plugged-in discharging")
        check(ChargePolicy.liveState(inputs(70, adapter: false, external: false, watts: -6)) == .onBattery, "Live status: unplugged")
        // Status card/tooltip sentence: observed plugged/not-charging is separate from the configured
        // limit, "at the limit" needs measured level plus known source/charging, and a supplement is
        // only called a weak charger with measured capacity evidence.
        let belowLimit = ChargePolicy.explanation(inputs(76))
        check(belowLimit.contains("Plugged in, not charging") && belowLimit.contains("80%") && belowLimit.contains("configured setting") && !belowLimit.contains("At your 80% limit") && !belowLimit.contains("Running on battery"),
              "Status copy: 76% holding is not called at the 80% limit")
        let atLimitCopy = ChargePolicy.explanation(inputs(80))
        check(atLimitCopy.contains("At your 80% limit") && atLimitCopy.contains("battery rests"), "Status copy: exactly at the limit is supported by the reading")
        let aboveLimit = ChargePolicy.explanation(inputs(81))
        check(aboveLimit.contains("Above your 80% limit") && !aboveLimit.contains("At your 80% limit"), "Status copy: above the limit is distinct from at the limit")
        let unknownSource = ChargePolicy.explanation(inputs(76, sourceKnown: false))
        check(unknownSource.contains("didn't report whether the charger is connected") && !unknownSource.contains("Running on battery") && !unknownSource.contains("At your 80% limit"),
              "Status copy: an unreported source is never turned into On battery")
        let contradictorySource = ChargePolicy.explanation(inputs(76, charging: true, adapter: false, external: false))
        check(contradictorySource.contains("unplugged but also charging") && !contradictorySource.contains("Running on battery") && !contradictorySource.contains("Charging to"),
              "Status copy: contradictory source and charging readings stay neutral")
        let unknownCharging = ChargePolicy.explanation(inputs(76, chargingKnown: false))
        check(unknownCharging.contains("didn't report whether the battery is charging") && !unknownCharging.contains("At your 80% limit"),
              "Status copy: an unreported charging status never confirms the limit")
        let unknownChargingSupplement = ChargePolicy.explanation(inputs(70, watts: -5, chargingKnown: false, systemWatts: 35, capacity: 96))
        check(unknownChargingSupplement.contains("supplying some of the power") && !unknownChargingSupplement.contains("didn't report whether the battery is charging"),
              "Status copy: measured drain with an unreported charging flag stays a neutral supplement")
        var helperOff = inputs(80); helperOff.helperAvailable = false
        check(ChargePolicy.explanation(helperOff).contains("helper isn't connected") && !ChargePolicy.explanation(helperOff).contains("At your 80% limit"),
              "Status copy: helper-off never claims the limit")
        var paused = inputs(76); paused.paused = true
        check(ChargePolicy.explanation(paused).contains("Charging is stopped") && !ChargePolicy.explanation(paused).contains("At your 80% limit"),
              "Status copy: an explicit helper pause is reported without inventing a limit reason")
        let sailing = ChargePolicy.explanation(inputs(77, delta: 10))
        check(sailing.contains("Sailing") && sailing.contains("70% and 80%") && !sailing.contains("At your 80% limit"), "Status copy: configured sailing keeps its explicit range")
        let neutralSupplement = ChargePolicy.explanation(inputs(70, watts: -5, systemWatts: 35, capacity: 96))
        check(neutralSupplement.contains("supplying some of the power") && !neutralSupplement.contains("can't keep up"), "Status copy: supplemental drain without capacity evidence stays neutral")
        let weakCharger = ChargePolicy.explanation(inputs(70, watts: -5, systemWatts: 35, capacity: 30))
        check(weakCharger.contains("can't keep up") && !weakCharger.contains("supplying some of the power"), "Status copy: a measured load above the adapter capacity supports the weak-charger sentence")
        let noReading = ChargePolicy.explanation(inputs(0, available: false))
        check(noReading.contains("has not been read yet") && !noReading.contains("Running on battery") && !noReading.contains("At your 80% limit"), "Status copy: no successful sample stays unread, not On battery")
        let observedBattery = ChargePolicy.explanation(inputs(64, adapter: false, external: false, watts: -6))
        check(observedBattery.contains("Running on battery"), "Status copy: a known unplugged source is still explained as running on battery")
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
        // Power Flow: measured cases from the spec. "At your limit" and "Charger too weak" are
        // only asserted with distinct evidence; the same flow without it stays neutral.
        let atLimit = PowerFlowModel.make(adapter: 9.6, battery: 0, system: 9.6, externalPower: true, sourceKnown: true, soc: 1.2)
        check(atLimit.flowCase == .pluggedIdle && atLimit.adapterToMac == 9.6 && atLimit.adapterToBattery == 0 && !atLimit.displayCaption.contains("At your limit"),
              "Power Flow 1: a plugged, resting battery is not asserted to be at the limit without limit evidence")
        let atLimitEvidence = PowerFlowModel.make(adapter: 9.6, battery: 0, system: 9.6, externalPower: true, sourceKnown: true, soc: 1.2, limitReached: true)
        check(atLimitEvidence.flowCase == .atLimit && atLimitEvidence.adapterToMac == 9.6 && atLimitEvidence.adapterToBattery == 0 && atLimitEvidence.displayCaption.contains("At your limit"),
              "Power Flow 1b: explicit limit evidence labels the resting battery at the limit")
        let charging = PowerFlowModel.make(adapter: 30, battery: 18, system: 12, externalPower: true, sourceKnown: true, soc: 3)
        check(charging.flowCase == .charging && charging.adapterToBattery == 18 && charging.adapterToMac == 12, "Power Flow 2: charging splits the charger's power")
        let unplugged = PowerFlowModel.make(adapter: nil, battery: -7, system: 7, externalPower: false, sourceKnown: true, soc: 2)
        check(unplugged.flowCase == .onBattery && unplugged.batteryToMac == 7 && unplugged.adapterToMac == 0, "Power Flow 3: on battery / Discharge")
        let weak = PowerFlowModel.make(adapter: 20, battery: -10, system: 30, externalPower: true, sourceKnown: true, soc: 25)
        check(weak.flowCase == .batterySupplement && weak.adapterToMac == 20 && weak.batteryToMac == 10 && !weak.displayCaption.contains("Charger too weak"),
              "Power Flow 4: supplemental battery power is neutral without adapter-capacity evidence")
        let weakEvidence = PowerFlowModel.make(adapter: 20, battery: -10, system: 30, externalPower: true, sourceKnown: true, soc: 25, adapterCapacity: 20)
        check(weakEvidence.flowCase == .chargerTooWeak && weakEvidence.adapterToMac == 20 && weakEvidence.batteryToMac == 10 && weakEvidence.displayCaption.contains("Charger too weak"),
              "Power Flow 4b: a measured load above the adapter's reported capacity is distinct evidence for a weak charger")
        check(atLimit.breakdown.map(\.id) == ["soc", "other"] && abs(atLimit.breakdown[1].watts - 8.4) < 1e-9, "Breakdown: SoC + Other = system load")
        let tiny = PowerFlowModel.make(adapter: 9, battery: 0, system: 9, externalPower: true, sourceKnown: true, soc: 0.6)
        check(tiny.visibleBreakdown.map(\.id) == ["other"], "Streams under 1 W are hidden")
        let withDisplay = PowerFlowModel.make(adapter: 20, battery: 0, system: 20, externalPower: true, sourceKnown: true, soc: 5, display: 3, usb: 2.5)
        check(withDisplay.breakdown.map(\.id) == ["soc", "display", "usb", "other"] && withDisplay.breakdown[3].watts == 9.5, "Display and USB streams appear when reported")
        // Popover: presets and auto calibration widget.
        let compactPopover = PopoverLayout.size(on: CGSize(width: 1440, height: 900))
        check(compactPopover == CGSize(width: 344, height: 320), "Menu bar popover opens at its compact size")
        let shortScreenPopover = PopoverLayout.size(on: CGSize(width: 640, height: 500))
        check(shortScreenPopover.height < 250 && shortScreenPopover.width <= 344, "Popover leaves room below the menu bar on short displays")
        check(PopoverLayout.preferredEdge(isFlipped: true) == .maxY && PopoverLayout.preferredEdge(isFlipped: false) == .minY, "The popover prefers the physical bottom edge of either kind of status bar view")
        check(PopoverClickPolicy.shouldIgnoreClick(eventType: .leftMouseDown, modifiers: .command) && !PopoverClickPolicy.shouldIgnoreClick(eventType: .leftMouseDown, modifiers: []), "Command-clicks on status items stay reserved for menu bar dragging")
        check(PopoverClickPolicy.isSecondaryClick(eventType: .rightMouseDown, modifiers: []) && PopoverClickPolicy.isSecondaryClick(eventType: .leftMouseDown, modifiers: .control) && !PopoverClickPolicy.isSecondaryClick(eventType: .leftMouseDown, modifiers: []), "Right-clicks and Control-clicks count as secondary status item clicks")
        check(PopoverClickPolicy.toggleDecision(isShown: false) == .open && PopoverClickPolicy.toggleDecision(isShown: true) == .close, "Clicking a status item toggles cleanly between open and close")
        check(BatteryVisualMode.resolve(state: .charging, topUp: false, calibrating: false) == .charging
            && BatteryVisualMode.resolve(state: .holding, topUp: true, calibrating: false) == .charging
            && BatteryVisualMode.resolve(state: .holding, topUp: false, calibrating: false) == .holding
            && BatteryVisualMode.resolve(state: .onBattery, topUp: false, calibrating: false) == .discharging,
            "Battery visual animation mode matches live state and overrides")
        check(BatteryAnimationPacing.interval(mode: .charging, lowPower: false, active: false) == nil
            && BatteryAnimationPacing.interval(mode: .holding, lowPower: true, active: true) == nil
            && BatteryAnimationPacing.interval(mode: .charging, lowPower: true, active: true) == (1.0 / 12.0)
            && BatteryAnimationPacing.interval(mode: .charging, lowPower: false, active: true) == (1.0 / 24.0)
            && BatteryAnimationPacing.flowInterval(lowPower: false, active: true, anyFlow: false) == nil,
            "Battery and flow animation pacing pause when hidden, idle, or low-power")
        check(CalibrationPhaseProgress.activeStep(for: "InitialChargeToFull") == 0
            && CalibrationPhaseProgress.activeStep(for: "DischargeToThreshold") == 1
            && CalibrationPhaseProgress.activeStep(for: "ChargeToFull") == 2
            && CalibrationPhaseProgress.activeStep(for: "DischargeAfterHold") == 3
            && CalibrationPhaseProgress.activeStep(for: "Idle") == nil,
            "Calibration phase progress maps the 4-stage sequence")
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
        let straddled = InsightsMath.exposure([point(20, percent: 80, watts: 20, plugged: true), point(10, percent: 80, watts: 20, plugged: true), point(0, percent: 80, watts: 20, plugged: true), point(-10, percent: 80, watts: 20, plugged: true)], limit: 80, now: insightsNow)
        check(straddled.map { abs($0.hoursPlugged - 20.0 / 60) < 0.01 && abs($0.recordedHours - 20.0 / 60) < 0.01 } == true, "Exposure counts only the elapsed part of an interval that reaches past now")
        check(InsightsMath.exposure([point(-5, percent: 80, watts: 20, plugged: true), point(-10, percent: 80, watts: 20, plugged: true)], limit: 80, now: insightsNow) == nil, "Future rows earn no exposure")
        let found = InsightsMath.sessions([point(100, percent: 40, watts: -5, plugged: false), point(90, percent: 40, watts: 30, plugged: true), point(80, percent: 55, watts: 28, plugged: true), point(70, percent: 60, watts: 0, plugged: true), point(60, percent: 55, watts: -6, plugged: false), point(10, percent: 50, watts: 25, plugged: true), point(0.5, percent: 62, watts: 26, plugged: true)])
        check(found.count == 2 && found[0].end == nil && found[0].startPercent == 50 && (found[0].gainedPercent ?? 0) == 12 && abs((found[0].averageChargeWatts ?? 0) - 25.5) < 0.01, "Sessions: newest first, in-progress stays open, gain and average watts are real")
        check(found[1].end != nil && (found[1].gainedPercent ?? 0) == 20 && abs((found[1].averageChargeWatts ?? 0) - 29) < 0.01, "Sessions: a closed session keeps its end time, gain and charging average")
        let gapSplit = InsightsMath.sessions([point(120, percent: 40, watts: 30, plugged: true), point(50, percent: 80, watts: 30, plugged: true), point(40, percent: 80, watts: 0, plugged: false)])
        check(gapSplit.count == 2 && gapSplit[1].end != nil && gapSplit[1].startPercent == 40 && gapSplit[0].startPercent == 80, "A long gap splits one plug event into two honest sessions")
        let futureSession = InsightsMath.sessions([point(10, percent: 50, watts: 25, plugged: true), point(5, percent: 55, watts: 25, plugged: true), point(-5, percent: 90, watts: 25, plugged: true)], now: insightsNow)
        check(futureSession.count == 1 && futureSession[0].end == nil && futureSession[0].endPercent == 55, "Sessions ignore samples after now and stay open at the clock")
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
        var futureRatePoints = ratePoints
        futureRatePoints.append(TelemetryPoint(time: insightsNow.addingTimeInterval(600), percent: 50, temperature: 30, batteryWatts: 400, systemWatts: nil, health: 90, cycles: 669, plugged: true))
        let futureRate = InsightsMath.measuredChargeRate(futureRatePoints, capacity: 3700, voltage: 12, window: 3600, now: insightsNow)
        check(futureRate != nil && rate != nil && abs(futureRate! - rate!) < 0.01, "A future sample cannot raise the measured charge rate")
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
        var recorded = BatterySnapshot(); recorded.available = true; recorded.design = 4629; recorded.rawMaximumCapacity = 3700; recorded.capacity = 3700; recorded.cycles = 669; recorded.cycleCountAvailable = true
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

        // Daily history availability: a level-only read must not create fake zeros or replace a
        // measured value. A fake-clock day runs partial -> measured -> partial, the next day is
        // partial-only, and the disposable file is restarted. The actual Insights page and CSV
        // must show only the measured values, with no helper or battery-provider calls.
        let fakeCalendar = Calendar(identifier: .gregorian)
        var fakeComponents = DateComponents()
        fakeComponents.year = 2026; fakeComponents.month = 12; fakeComponents.day = 1; fakeComponents.hour = 12
        let fakeDayOne = fakeCalendar.date(from: fakeComponents)!
        let fakeDayTwo = fakeCalendar.date(byAdding: .day, value: 1, to: fakeDayOne)!
        let fakeDayThree = fakeCalendar.date(byAdding: .day, value: 2, to: fakeDayOne)!
        let dayOneKey = DailyStatsStore.dayKey(fakeDayOne)
        let dayTwoKey = DailyStatsStore.dayKey(fakeDayTwo)

        let levelOnly = BatterySnapshot.parse(["CurrentCapacity": 64, "ExternalConnected": true, "IsCharging": false, "Amperage": 0, "Voltage": 12000])
        let measuredZero = BatterySnapshot.parse(["CurrentCapacity": 64, "ExternalConnected": true, "IsCharging": false, "CycleCount": 0,
                                                  "NominalChargeCapacity": 4600, "DesignCapacity": 5000, "AppleRawMaxCapacity": 4700, "BatteryHealth": "Good",
                                                  "Amperage": 0, "Voltage": 12000])
        let measuredLater = BatterySnapshot.parse(["CurrentCapacity": 63, "ExternalConnected": true, "IsCharging": false, "CycleCount": 1,
                                                   "NominalChargeCapacity": 4550, "DesignCapacity": 5000, "AppleRawMaxCapacity": 4650, "BatteryHealth": "Good",
                                                   "Amperage": 0, "Voltage": 12000])
        let partialNoCycles = BatterySnapshot.parse(["CurrentCapacity": 63, "ExternalConnected": true, "IsCharging": false,
                                                     "NominalChargeCapacity": 4600, "DesignCapacity": 5000, "AppleRawMaxCapacity": 4700, "BatteryHealth": "Good",
                                                     "Amperage": 0, "Voltage": 12000])
        let cyclesOnly = BatterySnapshot.parse(["CurrentCapacity": 63, "ExternalConnected": true, "IsCharging": false, "CycleCount": 5,
                                                "Amperage": 0, "Voltage": 12000])
        check(levelOnly.available && !levelOnly.healthAvailable && !levelOnly.cycleCountReported && !levelOnly.maximumCapacityAvailable && !levelOnly.nominalCapacityAvailable && !levelOnly.designCapacityAvailable,
              "The level-only fixture is available but reports no daily-history field")
        check(measuredZero.healthAvailable && measuredZero.cycleCountReported && measuredZero.maximumCapacityAvailable && measuredZero.designCapacityAvailable && measuredZero.cycles == 0,
              "The measured fixture reports health, capacity, design and a real zero CycleCount")

        let freshnessFile = temp.appendingPathComponent("daily-stats-freshness.json")
        let freshness = DailyStatsStore(url: freshnessFile)
        freshness.record(levelOnly, now: fakeDayOne)
        check(freshness.entries.isEmpty, "A level-only first read writes no daily row")
        freshness.record(measuredZero, now: fakeDayOne)
        check(freshness.entries.count == 1 && freshness.entries[0].measured == DailyStat.Measurement.allCases
              && freshness.entries[0].measuredHealth == 94 && freshness.entries[0].measuredCapacity == 4700
              && freshness.entries[0].measuredCycles == 0 && freshness.entries[0].measuredDesignCapacity == 5000,
              "A measured read records every reported field, including a real zero cycles")
        freshness.record(levelOnly, now: fakeDayOne)
        check(freshness.entries.count == 1 && freshness.entries[0].measuredCapacity == 4700 && freshness.entries[0].measuredHealth == 94 && freshness.entries[0].measuredCycles == 0,
              "A later level-only read cannot overwrite the day's measured values")
        freshness.record(levelOnly, now: fakeDayTwo)
        check(freshness.entries.count == 2 && freshness.entries.last?.day == dayTwoKey
              && freshness.entries.last?.measured.isEmpty == true
              && freshness.entries.last?.capacity == 4700 && freshness.entries.last?.health == 94
              && freshness.entries.last?.cycles == 0 && freshness.entries.last?.designCapacity == 5000,
              "A next-day level-only read is recorded as a partial day with carried values, not fake zeros")

        let restartedDaily = DailyStatsStore(url: freshnessFile)
        check(restartedDaily.entries == freshness.entries, "The partial day and measured zero survive a restart unchanged")
        check(restartedDaily.entries.count == 2 && restartedDaily.entries[0].measuredCycles == 0 && restartedDaily.entries[1].measured.isEmpty,
              "Restart preserves both the measured zero and the partial day's empty measured list")
        let persisted = try JSONSerialization.jsonObject(with: Data(contentsOf: freshnessFile)) as? [[String: Any]]
        let persistedPartial = persisted?.first { $0["day"] as? String == dayTwoKey }
        check((persistedPartial?["health"] as? NSNumber)?.doubleValue == 94
              && (persistedPartial?["capacity"] as? NSNumber)?.intValue == 4700
              && (persistedPartial?["cycles"] as? NSNumber)?.intValue == 0
              && (persistedPartial?["designCapacity"] as? NSNumber)?.intValue == 5000
              && (persistedPartial?["measured"] as? [Any])?.isEmpty == true,
              "The persisted partial day carries real values and an explicit empty measured list, never zeros")

        let dailyCSV = InsightsMath.dailyCSV(restartedDaily.entries)
        check(dailyCSV.hasPrefix("day,health_percent,max_capacity_mah,cycles,design_capacity_mah,measured_fields"),
              "The daily CSV names the measured-fields column")
        check(dailyCSV.contains("\(dayOneKey),94,4700,0,5000,health+capacity+cycles+design_capacity"),
              "The measured day exports its real values and names every measured field")
        check(dailyCSV.contains("\(dayTwoKey),,,,,none"),
              "The partial-only day exports blanks and `none`, never zeros")
        check(!dailyCSV.contains("\(dayTwoKey),0,0,0,0"),
              "The daily CSV has no fake zero row for the partial day")
        let segments = InsightsMath.dailyCapacitySegments(restartedDaily.entries)
        check(segments.count == 1 && segments[0].map(\.value) == [4700],
              "The daily capacity chart plots only the measured day and does not dip to zero")
        let capacityTrend = InsightsMath.capacityTrend(restartedDaily.entries, now: fakeDayTwo)
        check(capacityTrend.reason?.hasPrefix("Collecting") == true && capacityTrend.reason?.contains("1 of 21 measured days") == true,
              "The capacity trend counts measured days, not partial rows")

        let betweenFile = temp.appendingPathComponent("daily-stats-between.json")
        let between = DailyStatsStore(url: betweenFile)
        between.record(measuredZero, now: fakeDayOne)
        between.record(levelOnly, now: fakeDayTwo)
        between.record(measuredLater, now: fakeDayThree)
        let betweenSegments = InsightsMath.dailyCapacitySegments(between.entries)
        check(betweenSegments.count == 2 && betweenSegments[0].map(\.value) == [4700] && betweenSegments[1].map(\.value) == [4650],
              "A partial day between measured days splits the daily chart instead of drawing across it")

        let partialFieldsFile = temp.appendingPathComponent("daily-stats-partial-fields.json")
        let partialFields = DailyStatsStore(url: partialFieldsFile)
        partialFields.record(measuredZero, now: fakeDayOne)
        partialFields.record(partialNoCycles, now: fakeDayTwo)
        let partialRow = partialFields.entries.last!
        check(partialRow.isPartial && partialRow.measured == [.health, .capacity, .designCapacity]
              && partialRow.measuredCycles == nil && partialRow.cycles == 0,
              "A read missing CycleCount records health/capacity/design and carries the last cycle count without claiming it")
        check(InsightsMath.dailyCSV(partialFields.entries).contains("\(dayTwoKey),94,4700,,5000,health+capacity+design_capacity"),
              "A partial day's CSV leaves the missing field blank and names the measured fields")

        let cyclesOnlyFile = temp.appendingPathComponent("daily-stats-cycles-only.json")
        let cyclesOnlyStore = DailyStatsStore(url: cyclesOnlyFile)
        cyclesOnlyStore.record(measuredZero, now: fakeDayOne)
        cyclesOnlyStore.record(cyclesOnly, now: fakeDayTwo)
        let cyclesOnlyRow = cyclesOnlyStore.entries.last!
        check(cyclesOnlyRow.measured == [.cycles] && cyclesOnlyRow.measuredCycles == 5
              && cyclesOnlyRow.measuredCapacity == nil && cyclesOnlyRow.health == 94 && cyclesOnlyRow.capacity == 4700,
              "A cycles-only read records only cycles and carries the other fields for legacy decoding")
        check(InsightsMath.dailyCapacitySegments(cyclesOnlyStore.entries).count == 1
              && InsightsMath.dailyCapacitySegments(cyclesOnlyStore.entries)[0].map(\.value) == [4700],
              "A cycles-only day is not plotted on the capacity chart")

        let cycleFile = temp.appendingPathComponent("daily-stats-cycle-trend.json")
        let cycleStore = DailyStatsStore(url: cycleFile)
        for offset in 0..<14 {
            var sample = measuredZero
            sample.cycles = offset
            cycleStore.record(sample, now: fakeCalendar.date(byAdding: .day, value: offset, to: fakeDayOne)!)
        }
        let cycleTrend = InsightsMath.cycleTrend(cycleStore.entries, now: fakeDayTwo)
        check(cycleTrend.reason == nil && abs(cycleTrend.cyclesPerDay - 1) < 0.001 && cycleTrend.dateNextHundred != nil && cycleTrend.dateAtThousand != nil,
              "A cycle trend starts from a real zero-cycle day and counts every measured day")
        cycleStore.record(levelOnly, now: fakeCalendar.date(byAdding: .day, value: 14, to: fakeDayOne)!)
        let cycleTrendAfterPartial = InsightsMath.cycleTrend(cycleStore.entries, now: fakeDayTwo)
        check(cycleTrendAfterPartial.cyclesPerDay == cycleTrend.cyclesPerDay,
              "A partial day with no CycleCount does not change the cycle rate")

        let legacyFile = temp.appendingPathComponent("daily-stats-legacy.json")
        let legacyJSON = """
        [{"day":"2026-11-28","health":90,"capacity":3700,"cycles":669,"designCapacity":4629},
         {"day":"2026-11-29","health":0,"capacity":0,"cycles":0,"designCapacity":0}]
        """
        try Data(legacyJSON.utf8).write(to: legacyFile)
        let legacy = DailyStatsStore(url: legacyFile)
        check(legacy.entries.count == 2, "Every legacy daily row is kept")
        check(legacy.entries[0].measured == DailyStat.Measurement.allCases && legacy.entries[0].health == 90 && legacy.entries[0].capacity == 3700
              && legacy.entries[0].cycles == 669 && legacy.entries[0].designCapacity == 4629,
              "A plausible legacy row stays fully measured with every value unchanged")
        check(legacy.entries[1].measured == [.cycles] && legacy.entries[1].cycles == 0 && legacy.entries[1].health == 0
              && legacy.entries[1].capacity == 0 && legacy.entries[1].designCapacity == 0,
              "Legacy fake-zero health/capacity/design are absence; a legacy zero cycles stays a measured zero")
        legacy.record(measuredZero, now: fakeDayOne)
        struct LegacyDailyStat: Codable { var day: String; var health: Double; var capacity: Int; var cycles: Int; var designCapacity: Int }
        let downgraded = try JSONDecoder().decode([LegacyDailyStat].self, from: Data(contentsOf: legacyFile))
        check(downgraded.count == 3 && downgraded[0].health == 90 && downgraded[1].cycles == 0 && downgraded[2].capacity == 4700,
              "An older build still decodes every row after the availability metadata is added")
        check(legacy.entries[0].health == 90 && legacy.entries[0].capacity == 3700 && legacy.entries[0].cycles == 669,
              "Saving a new day does not migrate or alter the legacy measured values")

        let insightsFake = FakeBackend()
        let insightsReader = FixtureBatteryReader([measuredZero])
        let insightsModel = BatteryModel(backend: insightsFake,
                                         store: StateStore(url: temp.appendingPathComponent("daily-insights-model.json")),
                                         startPolling: false,
                                         batteryReader: { await insightsReader.next() },
                                         now: { fakeDayTwo },
                                         dailyStats: restartedDaily)
        insightsModel.battery = measuredZero
        let insightsView = InsightsPage(model: insightsModel).frame(width: 440, height: 1000)
        let (insightsWindow, insightsHosting) = hostedWindow(insightsView, size: NSSize(width: 440, height: 1000))
        insightsHosting.layoutSubtreeIfNeeded()
        let insightsRenderer = ImageRenderer(content: insightsView)
        insightsRenderer.scale = 1
        let insightsImage = insightsRenderer.nsImage
        let insightsHosted: NSImage? = {
            guard let rep = insightsHosting.bitmapImageRepForCachingDisplay(in: insightsHosting.bounds) else { return nil }
            insightsHosting.cacheDisplay(in: insightsHosting.bounds, to: rep)
            let image = NSImage(size: insightsHosting.bounds.size)
            image.addRepresentation(rep)
            return image
        }()
        insightsWindow.orderOut(nil)
        check(insightsImage != nil && insightsHosted != nil,
              "The real Insights page hosts and renders with a measured day plus a partial-only day")
        let insightsCalls = await insightsReader.callCount()
        check(insightsCalls == 0 && insightsFake.calls.isEmpty,
              "Rendering the Insights page performs no battery-provider or helper calls")
        print("Daily history: measured=\(measuredZero.maximumHealth)%/\(measuredZero.rawMaximumCapacity)mAh/\(measuredZero.cycles)cycles partialSegments=\(segments.map(\.count)) csvRows=\(dailyCSV.split(separator: "\n").count)")

        // Timed telemetry export: one captured clock per selection, both edges included, future
        // and outside samples excluded, raw rows rather than chart samples. The write path uses a
        // disposable temp file; the card is hosted at normal and narrow widths.
        let exportNow = ISO8601DateFormatter().date(from: "2026-12-02T12:00:00Z")!
        func exportPoint(_ time: Date, percent: Double = 60, temperature: Double? = 30, batteryWatts: Double = 0,
                         systemWatts: Double? = 5, health: Double? = 90, cycles: Int? = 669, plugged: Bool? = true) -> TelemetryPoint {
            TelemetryPoint(time: time, percent: percent, temperature: temperature, batteryWatts: batteryWatts, systemWatts: systemWatts,
                           health: health, cycles: cycles, healthAvailable: health != nil, cyclesAvailable: cycles != nil, plugged: plugged)
        }
        let dayBefore = exportPoint(exportNow.addingTimeInterval(-86401), percent: 10)
        let dayStart = exportPoint(exportNow.addingTimeInterval(-86400), percent: 20)
        let hourBefore = exportPoint(exportNow.addingTimeInterval(-3601), percent: 30)
        let hourStart = exportPoint(exportNow.addingTimeInterval(-3600), percent: 40)
        let halfHour = exportPoint(exportNow.addingTimeInterval(-1800), percent: 50)
        let quarter = exportPoint(exportNow.addingTimeInterval(-900), percent: 55)
        let endEdge = exportPoint(exportNow, percent: 60)
        let future = exportPoint(exportNow.addingTimeInterval(1), percent: 70)
        let exportPoints = [dayBefore, dayStart, hourBefore, hourStart, halfHour, quarter, endEdge, future]

        let hourSelection = InsightsMath.telemetryExportSelection(exportPoints, range: .oneHour, now: exportNow)
        check(hourSelection.start == exportNow.addingTimeInterval(-3600) && hourSelection.end == exportNow
              && hourSelection.points.map(\.time) == [hourStart.time, halfHour.time, quarter.time, endEdge.time],
              "A 1-hour export includes both edges and excludes the sample before the start and the future sample")
        let quarterSelection = InsightsMath.telemetryExportSelection(exportPoints, range: .fifteenMinutes, now: exportNow)
        check(quarterSelection.points.map(\.time) == [quarter.time, endEdge.time], "A 15-minute export uses the same captured end")
        let daySelection = InsightsMath.telemetryExportSelection(exportPoints, range: .day, now: exportNow)
        check(daySelection.points.map(\.time) == [dayStart.time, hourBefore.time, hourStart.time, halfHour.time, quarter.time, endEdge.time],
              "A 24-hour export includes its start edge but excludes the second before it and the future sample")

        let staleSelection = InsightsMath.telemetryExportSelection([dayBefore, exportPoint(exportNow.addingTimeInterval(-90000))], range: .day, now: exportNow)
        let futureSelection = InsightsMath.telemetryExportSelection([future, exportPoint(exportNow.addingTimeInterval(3600))], range: .oneHour, now: exportNow)
        check(staleSelection.isEmpty && futureSelection.isEmpty, "Stale-only and future-only history produce an empty export instead of a guessed row")
        check(InsightsMath.telemetryExportMessage(.empty(.oneHour)) == "No recorded samples in the last 1 hour. Nothing was exported.",
              "An empty export click explains that nothing was exported")
        var exportMessage = InsightsMath.telemetryExportMessage(.saved("old.csv"))
        exportMessage = InsightsMath.telemetryExportMessage(.cancelled)
        check(exportMessage.isEmpty, "A cancelled Save panel clears the previous success instead of leaving a stale file name")
        check(InsightsMath.telemetryExportMessage(.failed("disk full")) == "Could not save: disk full", "A failed write keeps its reason")
        check(TelemetryExportCopy.preview(count: 1, range: .oneHour) == "1 raw sample in the last 1 hour — no chart thinning."
              && TelemetryExportCopy.preview(count: 1440, range: .day) == "1440 raw samples in the last 24 hours — no chart thinning."
              && TelemetryExportCopy.empty(range: .fifteenMinutes) == "No recorded samples in the last 15 minutes. Nothing will be exported."
              && TelemetryExportCopy.pickerLabel == "Telemetry export range" && TelemetryExportCopy.exportHint.contains("raw sample") && TelemetryExportCopy.exportHint.contains("Save panel"),
              "The card preview, empty state and accessibility labels describe the raw export honestly")

        let missingPoint = exportPoint(exportNow.addingTimeInterval(-60), percent: 0, temperature: nil, batteryWatts: 0, systemWatts: nil, health: nil, cycles: nil, plugged: nil)
        let zeroPoint = exportPoint(exportNow, percent: 0, temperature: 0, batteryWatts: 0, systemWatts: 0, health: 0, cycles: 0, plugged: false)
        let missingRows = InsightsMath.telemetryCSV([missingPoint, zeroPoint]).split(separator: "\n").map(String.init)
        check(missingRows.count == 3
              && missingRows[0] == "time,percent,temperature_c,charge_watts,system_watts,plugged,health_percent,cycles"
              && missingRows[1] == "2026-12-02T11:59:00Z,0.0,,0.00,,,,",
              "Telemetry CSV leaves every unreported field blank while keeping a true zero percent and charge power")
        check(missingRows[2] == "2026-12-02T12:00:00Z,0.0,0.0,0.00,0.00,0,0,0",
              "Telemetry CSV keeps true zeros for temperature, system watts, plugged, health and cycles")

        let dense = (0..<1440).map { index in
            exportPoint(exportNow.addingTimeInterval(Double(index - 1439) * 60), percent: Double(index % 100),
                        temperature: nil, batteryWatts: 0, systemWatts: nil, health: nil, cycles: nil, plugged: true)
        }
        let denseHistory = TelemetryHistory(file: temp.appendingPathComponent("export-dense-history.json"))
        denseHistory.points = dense
        let denseSelection = InsightsMath.telemetryExportSelection(denseHistory.points, range: .day, now: exportNow)
        let denseCSV = InsightsMath.telemetryCSV(denseSelection.points)
        insightsModel.state.preferences.graphMinutes = 1440
        let denseGraph = TelemetryGraph(model: insightsModel, history: denseHistory, kind: "levelGraph", endTime: exportNow)
        check(denseSelection.points.count == 1440 && denseCSV.split(separator: "\n").count == 1441,
              "A dense 24-hour history exports every raw row, not the chart's point budget")
        check(denseGraph.points.count <= TelemetryGraph.chartPointBudget + 1 && denseGraph.points.count < denseSelection.points.count,
              "The chart sampler still thins the same dense window, proving the export did not use it")
        check(denseHistory.points.count == 1440 && denseHistory.points.map(\.time) == dense.map(\.time),
              "Export selection and CSV rendering leave the in-memory history unchanged")

        let exportFakeCalls = insightsFake.calls.count
        let exportProviderCalls = await insightsReader.callCount()
        let exportURL = temp.appendingPathComponent("chargegarden-telemetry-1h.csv")
        try Data(InsightsMath.telemetryCSV(hourSelection.points).utf8).write(to: exportURL)
        let exported = try String(contentsOf: exportURL, encoding: .utf8)
        let afterExportCalls = await insightsReader.callCount()
        let exportedRows = exported.split(separator: "\n").map(String.init)
        check(exported == InsightsMath.telemetryCSV(hourSelection.points)
              && exportedRows == ["time,percent,temperature_c,charge_watts,system_watts,plugged,health_percent,cycles",
                                  "2026-12-02T11:00:00Z,40.0,30.0,0.00,5.00,1,90,669",
                                  "2026-12-02T11:30:00Z,50.0,30.0,0.00,5.00,1,90,669",
                                  "2026-12-02T11:45:00Z,55.0,30.0,0.00,5.00,1,90,669",
                                  "2026-12-02T12:00:00Z,60.0,30.0,0.00,5.00,1,90,669"],
              "The export writes exactly the four raw rows in the 1-hour mixed-window fixture to a disposable destination")
        check(insightsFake.calls.count == exportFakeCalls && afterExportCalls == exportProviderCalls,
              "The export path performs no helper or battery-provider calls")
        let dailyRow = DailyStat(day: "2026-12-02", health: 90, capacity: 3700, cycles: 669, designCapacity: 4629)
        check(InsightsMath.dailyCSV([dailyRow]) == "day,health_percent,max_capacity_mah,cycles,design_capacity_mah,measured_fields\n2026-12-02,90,3700,669,4629,health+capacity+cycles+design_capacity\n"
              && TelemetryExportCopy.dailyCount([dailyRow]) == "1 daily row recorded.",
              "Daily history stays a separate one-row-per-day export, independent of the telemetry range")

        @MainActor func exportCardLayout(width: CGFloat, range: TelemetryExportRange, message: String) -> (size: NSSize, image: NSImage?, hosted: NSImage?) {
            let view = TelemetryExportCard(points: exportPoints, dailyEntries: [dailyRow], range: .constant(range),
                                           previewNow: exportNow, message: message,
                                           onExportTelemetry: { _ in }, onExportDaily: {})
                .frame(width: width)
            let (window, hosting) = hostedWindow(view, size: NSSize(width: width, height: 700))
            hosting.layoutSubtreeIfNeeded()
            let size = hosting.fittingSize
            let renderer = ImageRenderer(content: view)
            renderer.scale = 1
            let image = renderer.nsImage
            let hosted: NSImage? = {
                guard let rep = hosting.bitmapImageRepForCachingDisplay(in: hosting.bounds) else { return nil }
                hosting.cacheDisplay(in: hosting.bounds, to: rep)
                let image = NSImage(size: hosting.bounds.size)
                image.addRepresentation(rep)
                return image
            }()
            window.orderOut(nil)
            return (size, image, hosted)
        }
        let exportCardNormal = exportCardLayout(width: 440, range: .day, message: "")
        let exportCardNarrow = exportCardLayout(width: 328, range: .oneHour, message: "")
        let exportCardEmpty = exportCardLayout(width: 328, range: .fifteenMinutes, message: InsightsMath.telemetryExportMessage(.empty(.fifteenMinutes)))
        check(exportCardNormal.image != nil && exportCardNormal.hosted != nil && exportCardNormal.size.width <= 440 && exportCardNormal.size.height > 120,
              "The real Export card hosts and renders at normal width with a range selector and raw-sample preview")
        check(exportCardNarrow.image != nil && exportCardNarrow.hosted != nil && exportCardNarrow.size.width <= 328 && exportCardNarrow.size.height > 120,
              "The real Export card hosts and renders at narrow width without overflowing")
        check(exportCardEmpty.image != nil && exportCardEmpty.hosted != nil && exportCardEmpty.size.width <= 328,
              "The real Export card renders its empty state and result message at narrow width")
        print("Timed telemetry export: 1hRows=\(hourSelection.points.count) 15mRows=\(quarterSelection.points.count) 24hRows=\(daySelection.points.count) denseRows=\(denseSelection.points.count) chartSamples=\(denseGraph.points.count) csvRows=\(denseCSV.split(separator: "\n").count) staleEmpty=\(staleSelection.isEmpty) futureEmpty=\(futureSelection.isEmpty) card=\(exportCardNormal.size.width)x\(exportCardNormal.size.height)/\(exportCardNarrow.size.width)x\(exportCardNarrow.size.height)/\(exportCardEmpty.size.width)x\(exportCardEmpty.size.height)")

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
