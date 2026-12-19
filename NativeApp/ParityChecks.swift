#if SELF_TEST
import Foundation
import AppKit
import SwiftUI

/// Checks for the AlDente-parity rules (docs/ALDENTE_FEATURES_PARITY.md). Each check names the spec
/// section it covers. Hardware is never touched: helper calls go to FakeBackend.
@MainActor enum ParityChecks {
    static func run(temp: URL) async throws -> Int {
        let context = ParityCheckContext()
        func check(_ predicate: @autoclosure () -> Bool, _ message: String) { context.check(predicate(), message) }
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
        check(model.metric("adapterVoltage", battery: adapterOn) == "19.98\u{00A0}V" && model.metric("adapterCurrent", battery: adapterOn) == "1.75\u{00A0}A", "Adapter voltage/current format while attached")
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

        try await runInsightsChecks(temp: temp, context: context)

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
        precondition(context.failures == 0, "\(context.failures) failed parity checks")
        return context.count
    }
}
#endif
