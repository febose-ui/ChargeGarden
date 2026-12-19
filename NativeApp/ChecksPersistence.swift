#if SELF_TEST
import Foundation
import AppKit
import SwiftUI

extension NativeCheckContext {
    func runPersistenceAndHardwareChecks() async throws {
        // A failed history write must stay dirty so a later save retries instead of losing data.
        let saveBlocker = temp.appendingPathComponent("telemetry-not-a-directory")
        try Data().write(to: saveBlocker)
        let failingHistory = TelemetryHistory(file: saveBlocker.appendingPathComponent("telemetry.json"))
        var savedSnap = BatterySnapshot(); savedSnap.available = true; savedSnap.percent = 70
        failingHistory.append(savedSnap); failingHistory.flush()
        check(failingHistory.dirty, "A failed telemetry write keeps its data dirty for a retry")
        let workingHistory = TelemetryHistory(file: temp.appendingPathComponent("telemetry.json"))
        workingHistory.append(savedSnap); workingHistory.flush()
        check(!workingHistory.dirty, "A successful telemetry write clears the dirty flag")
        let milestonesURL = temp.appendingPathComponent("milestones.json")
        let milestones = BatteryMilestones(url: milestonesURL)
        var fullBattery = BatterySnapshot(); fullBattery.available = true; fullBattery.percent = 100; fullBattery.charging = true; fullBattery.full = false
        let fullTime = date("2026-11-04T09:00:00Z")
        milestones.observe(fullBattery, now: fullTime)
        check(milestones.lastFullCharge == nil, "Rounded 100% while charging is not saturation")
        fullBattery.charging = false; fullBattery.full = true
        milestones.observe(fullBattery, now: fullTime)
        check(milestones.lastFullCharge == fullTime, "Observed saturation records its real observation time")
        milestones.observe(fullBattery, now: fullTime.addingTimeInterval(60))
        check(milestones.lastFullCharge == fullTime, "Holding full must not move the reached-full timestamp")
        let reloadedMilestones = BatteryMilestones(url: milestonesURL)
        reloadedMilestones.observe(fullBattery, now: fullTime.addingTimeInterval(120))
        check(reloadedMilestones.lastFullCharge == fullTime, "Full-charge latch survives app restarts")
        fullBattery.percent = 90; reloadedMilestones.observe(fullBattery, now: fullTime.addingTimeInterval(180))
        fullBattery.percent = 100; reloadedMilestones.observe(fullBattery, now: fullTime.addingTimeInterval(240))
        check(reloadedMilestones.lastFullCharge == fullTime.addingTimeInterval(240), "A later full-charge event updates the milestone")
        // A Mac holding 100 % often draws a small trickle; that is still real saturation.
        fullBattery.percent = 90; fullBattery.watts = 0; reloadedMilestones.observe(fullBattery, now: fullTime.addingTimeInterval(300))
        fullBattery.percent = 100; fullBattery.watts = 1.2; reloadedMilestones.observe(fullBattery, now: fullTime.addingTimeInterval(360))
        check(reloadedMilestones.lastFullCharge == fullTime.addingTimeInterval(360), "A small trickle at 100 % still records saturation")
        // A real discharge at a rounded 100 % is not saturation.
        fullBattery.percent = 90; fullBattery.watts = 0; reloadedMilestones.observe(fullBattery, now: fullTime.addingTimeInterval(420))
        fullBattery.percent = 100; fullBattery.watts = -2; reloadedMilestones.observe(fullBattery, now: fullTime.addingTimeInterval(480))
        check(reloadedMilestones.lastFullCharge == fullTime.addingTimeInterval(360), "A discharging cell at a rounded 100 % is not saturation")
        let profileFake = FakeBackend()
        let profileModel = BatteryModel(backend: profileFake, store: StateStore(url: temp.appendingPathComponent("profile.json")), startPolling: false)
        await profileModel.refresh(); try await profileModel.applyLongevityProfile()
        check(profileModel.longevityProfileActive && profileFake.upper == 50 && profileFake.lowerDelta == 5, "Longevity profile verifies its target, sailing and care policies")
        check(profileFake.sleepSettings["preventIdleSleep"] == false && profileFake.sleepSettings["preventSystemSleep"] == false, "Longevity profile preserves normal sleep")
        check(profileModel.state.preferences.target == 50 && profileModel.state.preferences.widgetOrder.first == "charge", "Longevity preferences persist after hardware verification")
        check(!profileFake.calls.contains(where: { $0.contains("\"discharge\":true") }), "Longevity profile never forces a discharge")
        profileFake.upper = 80; profileFake.lowerDelta = 2; profileFake.heatEnabled = false
        profileFake.powerModes = ["battery": "automatic", "adapter": "automatic"]
        profileFake.failPowerOnce = true
        do { try await profileModel.applyLongevityProfile(); preconditionFailure("profile failure swallowed") } catch { count += 1 }
        check(profileFake.upper == 80 && profileFake.lowerDelta == 2 && !profileFake.heatEnabled && profileFake.powerModes["adapter"] == "automatic" && !profileModel.busy, "Failed profile restores hardware policies and releases busy state")
        let blocker = temp.appendingPathComponent("not-a-directory"); try Data().write(to: blocker)
        let blockedModel = BatteryModel(backend: profileFake, store: StateStore(url: blocker.appendingPathComponent("state.json")), startPolling: false)
        await blockedModel.refresh()
        do { try await blockedModel.applyLongevityProfile(); preconditionFailure("profile persistence failure swallowed") } catch { count += 1 }
        check(profileFake.upper == 80 && blockedModel.state.preferences.target == 80, "Failed settings save rolls hardware back and preserves preferences")
        // macOS charging policy (Charge Limit / Optimized Charging) detection.
        func policyFile(_ records: [ChargePolicyRecord], boot: String) throws -> Data {
            let archiver = NSKeyedArchiver(requiringSecureCoding: false)
            archiver.setClassName("ChargeCtrlPolicy", for: ChargePolicyRecord.self)
            archiver.encode(records as NSArray, forKey: NSKeyedArchiveRootObjectKey); archiver.finishEncoding()
            return try PropertyListSerialization.data(fromPropertyList: ["bootSessionUUID": boot, "policies": archiver.encodedData], format: .binary, options: 0)
        }
        let policyData = try policyFile([.init(limit: 100, reason: "other", terminated: false), .init(limit: 80, reason: "manualChargeLimit", terminated: false), .init(limit: 60, reason: "old", terminated: true)], boot: "boot-a")
        let parsedPolicy = MacOSChargePolicy.parse(policyData, bootSession: "boot-a")
        check(parsedPolicy?.limit == 80 && parsedPolicy?.isManualLimit == true, "macOS charge cap is read from powerd's active policies, ignoring ended ones")
        let uncappedData = try policyFile([.init(limit: 100, reason: "x", terminated: false)], boot: "boot-a")
        check(MacOSChargePolicy.parse(policyData, bootSession: "boot-b") == nil && MacOSChargePolicy.parse(uncappedData, bootSession: "boot-a") == nil, "Policies from an earlier boot or at 100% do not count as a cap")
        let livePolicy = MacOSChargePolicy.read()
        check(livePolicy.map { (20...99).contains($0.limit) } ?? true, "Live macOS charging policy reads as a plausible cap or none")
        check(migrated.preferences.onboardingCompleted && !SavedState().preferences.onboardingCompleted, "Existing users skip onboarding; new users see it")
        check(PopoverPreset.all.allSatisfy { $0.widgets.allSatisfy { id in WidgetDefinition.all.contains { $0.id == id } } }, "Popover presets only use real widgets")
        check(WidgetDefinition.all.contains { $0.id == "healthGauge" } && PopoverCatalog.widgets.contains { $0.id == "healthGauge" }, "Health gauge is available on the dashboard and in the popover")
        check(BatteryHealth.grade(maximumCapacity: 96, cycles: 120) == .excellent && BatteryHealth.grade(maximumCapacity: 85, cycles: 700) == .good && BatteryHealth.grade(maximumCapacity: 74, cycles: 900) == .fair && BatteryHealth.grade(maximumCapacity: 60, cycles: 1200) == .poor, "Health gauge grades capacity with cycle count")
        check(!BatteryHealth.hasReading(maximumCapacity: 0, available: true) && !BatteryHealth.hasReading(maximumCapacity: 82, available: false) && BatteryHealth.hasReading(maximumCapacity: 82, available: true), "Health gauge hides a missing 0% reading instead of grading it Poor")
        check(ChargePreset.allCases.map(\.target) == [50, 80, 100], "Charge presets offer storage, everyday and full limits")
        let baseModes = ActiveModes.keys(calibrating: false, heatHeld: false, topUp: false, discharging: false, sailing: false, paused: false, lowPower: false)
        let allModes = ActiveModes.keys(calibrating: true, heatHeld: true, topUp: true, discharging: true, sailing: true, paused: true, lowPower: true)
        check(baseModes.isEmpty && allModes == ["calibration", "heat", "topUp", "discharge", "sailing", "paused", "lowPower"], "Active-mode chips prioritise calibration and only appear when a mode is on")
        check(BatteryModel.chargedOverLimit(percent: 85, limit: 80, topUp: false, calibrating: false, systemOverride: false) && !BatteryModel.chargedOverLimit(percent: 81, limit: 80, topUp: false, calibrating: false, systemOverride: false) && !BatteryModel.chargedOverLimit(percent: 100, limit: 80, topUp: true, calibrating: false, systemOverride: false) && !BatteryModel.chargedOverLimit(percent: 100, limit: 100, topUp: false, calibrating: false, systemOverride: false), "Over-limit notice ignores holding wobble, Top Up and a 100% limit")
        let guideFake = FakeBackend()
        let guideURL = temp.appendingPathComponent("guide.json")
        let guide = BatteryModel(backend: guideFake, store: StateStore(url: guideURL), startPolling: false)
        await guide.refresh()
        var unplugged = BatterySnapshot(); unplugged.available = true; unplugged.percent = 70
        guide.battery = unplugged
        for action in [CareAction.topUp, .discharge, .calibration] {
            do { try await guide.perform(.init(action: action, target: 50)); preconditionFailure("\(action) accepted while unplugged") } catch { count += 1 }
        }
        guide.battery = BatterySnapshot.parse(["CurrentCapacity": 70, "ExternalConnected": true, "AppleRawExternalConnected": true, "AdapterDetails": ["Watts": 30]])
        check(guide.battery.physicalAdapter, "Fixture battery is on adapter power")
        try await guide.perform(.init(action: .discharge, target: 75))
        check(guideFake.upper == 75 && !(guideFake.calls.last ?? "").contains("\"discharge\":true"), "Discharge to a level above the current charge sets the limit instead (spec: Schedule → Discharge to)")
        guide.macOSPolicy = .init(limit: 80, reason: "manualChargeLimit")
        check(guide.macOSLimitConflict == nil && guide.notices.isEmpty, "macOS cap at or above the limit is not flagged")
        guide.care?.topUp = true
        check(guide.macOSLimitConflict?.limit == 80 && guide.notices.contains { $0.kind == .macOSLimit }, "macOS cap below Top Up is flagged")
        guide.care?.topUp = false; guide.macOSPolicy = nil
        guide.careValues["systemOverride"] = true; guide.battery.charging = true; guide.battery.percent = 85
        check(guide.needsCableReconnect && guide.notices.first?.kind == .reconnectCable, "macOS calibration charging past the limit asks to reconnect the cable")
        guide.careValues["systemOverride"] = false
        let plan = SetupPlan.recommend(usage: "home", popoverPreset: "health")
        check(plan.target == 60 && plan.sailing == 5 && SetupPlan.recommend(usage: "go", popoverPreset: "power").target == 90, "Quick Setup recommends limits by usage")
        let setupResults = await guide.applySetup(plan)
        check(guideFake.upper == 60 && guideFake.lowerDelta == 5 && guideFake.heatEnabled && guide.state.preferences.popoverWidgets == PopoverPreset.find("health").widgets && guide.state.preferences.onboardingCompleted && setupResults.count == 3, "Quick Setup applies limit, sailing, heat protection and popover style")
        guide.log("Test", "entry", success: true)
        guide.state.preferences.reduceTransparency = true; guide.state.preferences.showDockIcon = false; guide.persist()
        guide.resetSettings()
        check(guide.state.preferences.target == 60 && !guide.state.preferences.reduceTransparency && guide.state.preferences.showDockIcon && !guide.state.history.isEmpty, "Reset Settings restores defaults but keeps the limit and history")
        check(!guide.state.preferences.onboardingCompleted && FileManager.default.fileExists(atPath: guideURL.path + ".before-reset"), "Reset Settings backs up the old file and shows onboarding again")
        guide.clearTaskHistory()
        let clearedHistory = try StateStore(url: guideURL).load().history
        check(guide.state.history.isEmpty && clearedHistory.isEmpty, "Clear Task History empties the saved history")
        var mapped = SoCPower()
        for (name, watts) in [("CPU Energy", 1.0), ("ECPU", 0.7), ("PCPU0", 0.3), ("ECPU0_SRAM", 0.1), ("GPU", 2.0), ("GPU Energy", 2.0), ("DISP", 0.2), ("DISPEXT", 0.1), ("DRAM", 0.5), ("AVE", 0.05)] { SoCPowerSampler.add(name: name, watts: watts, to: &mapped) }
        check(abs(mapped.total - 3.85) < 1e-9 && mapped.cpu == 1 && mapped.gpu == 2 && abs(mapped.display - 0.3) < 1e-9, "Chip power counts top-level IOReport blocks once")
        let loss = BatterySnapshot.parse(["ExternalConnected": true, "PowerTelemetryData": ["SystemPowerIn": 30000, "SystemLoad": 11000, "AdapterEfficiencyLoss": 765]])
        check(loss.adapterLossWatts == 0.765 && BatterySnapshot.parse(["PowerTelemetryData": ["AdapterEfficiencyLoss": 765]]).adapterLossWatts == nil, "Charger conversion loss only reported while adapter power flows")
        let chip = SoCPowerSampler()
        if chip.available {
            _ = chip.sample(); try await Task.sleep(nanoseconds: 600_000_000)
            let reading = chip.sample()
            check(reading.map { $0.total > 0 && $0.total < 200 && $0.cpu > 0 } ?? false, "Live chip power is measured and physically plausible")
        }
        count += try await ParityChecks.run(temp: temp)
        precondition(failures == 0, "\(failures) failed native checks")
        print("Passed \(count) native checks covering live telemetry, units, scheduling, persistence, automation, backend failures and conflict handling.")
        print("Live telemetry: \(live.percent)%, \(live.cycles) cycles, \(String(format: "%.2f", live.temperature ?? 0)) °C")
    }
}
#endif
