#if SELF_TEST
import Foundation
import AppKit
import SwiftUI

extension NativeCheckContext {
    func runPolicyAndGuidanceChecks() async throws {
        // Stale generation through the model: a pre-transition failure cannot mark a newer
        // post-transition success as failed, and a late pre-transition failure cannot reappear
        // after that success. Both surfaces must stay on the newer sample and outcome.
        let staleClock = FakeClock(readoutStart)
        let staleReader = HeldBatteryReader([BatterySnapshot(), unpluggedReading])
        let staleFake = FakeBackend()
        let staleModel = BatteryModel(backend: staleFake, store: StateStore(url: temp.appendingPathComponent("readout-stale-generation.json")), startPolling: false, batteryReader: { await staleReader.next() }, now: { staleClock.now }, monotonicNow: { staleClock.now.timeIntervalSinceReferenceDate })
        staleModel.showReadoutForChecks()
        staleModel.recordBatterySnapshot(pluggedReading, at: readoutStart)
        let staleBar = StatusBarController(model: staleModel)
        staleModel.noteReadoutEvent(.wake, at: readoutStart.addingTimeInterval(1))
        staleClock.advance(2)
        let staleFailureTask = Task { await staleModel.retryBatteryRead() }
        var staleFailureWaits = 0
        while await staleReader.callCount() < 1 && staleFailureWaits < 200 { staleFailureWaits += 1; try? await Task.sleep(nanoseconds: 5_000_000) }
        await staleReader.release()
        _ = await staleFailureTask.value
        let staleFailureCalls = await staleReader.callCount()
        check(staleModel.readoutAttemptFailed && staleModel.readoutStatus(now: staleClock.now) == .delayed && staleModel.readout.snapshot == pluggedReading && staleModel.readout.lastSuccessfulAt == readoutStart,
              "A post-wake failure is explicit while the pre-event sample stays delayed")
        let staleModelAttemptTime = staleModel.readout.lastAttemptAt
        staleModel.recordBatterySnapshot(unpluggedReading, at: readoutStart.addingTimeInterval(0.5), generation: 0)
        check(staleModel.readoutAttemptFailed && staleModel.readout.lastAttemptAt == staleModelAttemptTime && staleModel.readout.snapshot == pluggedReading && staleModel.readout.lastSuccessfulAt == readoutStart,
              "A late pre-transition success cannot clear the newer post-wake failure")
        staleBar.update()
        check((staleBar.menuBarToolTip ?? "").contains("Battery reading delayed after wake") && (staleBar.menuBarToolTip ?? "").contains("latest refresh failed") && staleModel.readoutLine(now: staleClock.now).contains("latest refresh failed") && ImageRenderer(content: BatteryReadoutLine(model: staleModel).frame(width: 360)).nsImage != nil,
              "Both surfaces show the delayed sample and failed latest refresh after the stale success")
        staleClock.advance(1)
        let staleSuccessTask = Task { await staleModel.retryBatteryRead() }
        var staleSuccessWaits = 0
        while await staleReader.callCount() < 2 && staleSuccessWaits < 200 { staleSuccessWaits += 1; try? await Task.sleep(nanoseconds: 5_000_000) }
        await staleReader.release()
        _ = await staleSuccessTask.value
        let staleSuccessCalls = await staleReader.callCount()
        check(staleSuccessCalls == 2 && !staleModel.readoutAttemptFailed && staleModel.readoutStatus(now: staleClock.now) == .current && staleModel.readout.snapshot == unpluggedReading && staleModel.readout.lastSuccessfulAt == readoutStart.addingTimeInterval(3) && staleModel.readout.eventAwaitingRefresh == nil,
              "The post-wake success clears the failure, event and retained pre-event sample")
        staleModel.recordBatterySnapshot(BatterySnapshot(), at: readoutStart.addingTimeInterval(4), generation: 0)
        check(!staleModel.readoutAttemptFailed && staleModel.readout.snapshot == unpluggedReading && staleModel.readout.lastSuccessfulAt == readoutStart.addingTimeInterval(3) && !staleModel.readoutLine(now: staleClock.now).contains("latest refresh failed"),
              "A late pre-transition failure cannot clobber the newer post-transition success")
        staleBar.update()
        check((staleBar.menuBarToolTip ?? "").contains("Battery reading current") && !(staleBar.menuBarToolTip ?? "").contains("latest refresh failed") && !staleBar.makeContextMenu().items.contains { $0.action == #selector(StatusBarController.retryBatteryReading) },
              "The menu bar stays on the newer success and does not offer Retry")
        check(staleFake.calls.isEmpty, "The stale-generation checks perform no helper or CLI calls")
        print("Stale generation provider calls: failure=\(staleFailureCalls) success=\(staleSuccessCalls) total=\(staleSuccessCalls)")
        let visibleReader = FixtureBatteryReader([pluggedReading])
        let visibleModel = BatteryModel(backend: FakeBackend(), store: StateStore(url: temp.appendingPathComponent("readout-visible.json")), startPolling: false, batteryReader: { await visibleReader.next() })
        visibleModel.popoverShown = true
        let revisionBeforeRead = visibleModel.readoutRevision
        let visibleReading = await visibleModel.refreshBatteryReadout()
        check(visibleReading == pluggedReading && visibleModel.readoutRevision > revisionBeforeRead
              && visibleModel.readoutStatus() == .current, "A visible popover is invalidated when a read lands")
        visibleModel.popoverShown = false
        var state = SavedState(); state.preferences.target = 65; state.schedules = [task]
        try store.save(state); let restored = try store.load()
        check(restored.preferences.target == 65 && restored.schedules == [task], "Atomic settings and schedule persistence")
        let damagedSettingsURL = temp.appendingPathComponent("damaged-state.json")
        let damagedSettings = Data(#"{"preferences":"repairs pending""#.utf8)
        try damagedSettings.write(to: damagedSettingsURL)
        let compromisedModel = BatteryModel(backend: FakeBackend(), store: StateStore(url: damagedSettingsURL), startPolling: false)
        compromisedModel.state.preferences.target = 90
        compromisedModel.persist()
        let stateSidecar = try FileManager.default.contentsOfDirectory(at: temp, includingPropertiesForKeys: nil)
            .first { $0.lastPathComponent.hasPrefix("damaged-state.json.corrupt-") }
        let sidecarContents = try stateSidecar.map { try Data(contentsOf: $0) }
        check(sidecarContents == damagedSettings && (try? StateStore(url: damagedSettingsURL).load().preferences.target) == 90,
              "An ordinary save keeps unreadable settings aside before writing valid state")
        let earlierBackup = damagedSettingsURL.appendingPathExtension("before-reset")
        let earlierContents = Data("prior backup".utf8)
        try earlierContents.write(to: earlierBackup)
        compromisedModel.resetSettings()
        let recoveredSettings = try StateStore(url: damagedSettingsURL).load()
        let currentBackup = try FileManager.default.contentsOfDirectory(at: temp, includingPropertiesForKeys: nil)
            .first { $0.lastPathComponent.hasPrefix("damaged-state.json.before-reset-") }
        let previousBackupContents = try Data(contentsOf: earlierBackup)
        let currentBackupContents = try currentBackup.map { try Data(contentsOf: $0) }
        check(recoveredSettings.preferences.target == 90 && sidecarContents == damagedSettings && currentBackupContents != nil && previousBackupContents == earlierContents,
              "An explicit reset recovers unreadable settings and keeps every backup")
        let allowURL = temp.appendingPathComponent("url-allowlist.json")
        let allowStore = StateStore(url: allowURL)
        let legacyGrant = #"{"preferences":{"target":72,"urlActionAllowlist":{"alwaysAllowedActions":["discharge"]}}}"#
        try Data(legacyGrant.utf8).write(to: allowURL)
        let migratedGrant = try allowStore.load()
        check(migratedGrant.preferences.target == 72, "Settings containing an old URL grant still load")
        let persisted = try JSONEncoder().encode(migratedGrant)
        check(!String(decoding: persisted, as: UTF8.self).contains("urlActionAllowlist"), "Saving migrated settings removes obsolete URL grants")
        if case .confirm(let request) = URLActionGate.decide(URL(string: "chargegarden://action?name=discharge&target=72")!), request.action == .discharge { count += 1 }
        else { preconditionFailure("a previously allowed charging link still needs confirmation") }
        let versionFake = FakeBackend()
        versionFake.gardenVersion = 4
        versionFake.release = "0.8.0-chargegarden.4.4"
        let versionModel = BatteryModel(backend: versionFake, store: store, startPolling: false, expectedHelperRelease: "0.8.0-chargegarden.4.5")
        await versionModel.refresh()
        check(versionModel.gardenReady && !versionModel.helperCurrent, "An older release of protocol v4 must still offer an update")
        versionFake.gardenVersion = 5
        versionFake.release = "0.8.0-chargegarden.4.5"
        await versionModel.refresh()
        check(versionModel.helperCurrent, "The bundled release is current")
        versionFake.release = "0.8.0-chargegarden.4.10"
        await versionModel.refresh()
        check(versionModel.helperCurrent, "Newer compatible helper releases stay current")
        versionModel.careValues["systemOverride"] = true
        versionFake.failGardenRead = true
        await versionModel.refresh()
        check(versionModel.ready && !versionModel.gardenReady && versionModel.careValues.isEmpty,
              "Loss of care state clears stale overrides while keeping basic helper connectivity")
        versionFake.failGardenRead = false
        versionFake.requestFailure = true
        await versionModel.refresh()
        check(!versionModel.ready && !versionModel.gardenReady && !versionModel.helperCurrent, "Socket loss clears all helper readiness")
        versionFake.requestFailure = false
        await versionModel.refresh()
        versionFake.requestFailure = true
        await versionModel.reportExternalDisplayIfNeeded()
        versionFake.requestFailure = false
        await versionModel.reportExternalDisplayIfNeeded()
        await versionModel.reportExternalDisplayIfNeeded()
        check(versionFake.calls.filter { $0.hasPrefix("/garden{") && $0.contains("externalDisplay") }.count == 2,
              "A failed external-display update must retry before being cached")
        let fake = FakeBackend(); let model = BatteryModel(backend: fake, store: store, startPolling: false)
        check(ChargePolicy.typedTarget(" 75 ", in: 20...100) == 75
                && ["", "79.5", "nan", "∞", "99999999999999999999", "19", "101"]
                    .allSatisfy { ChargePolicy.typedTarget($0, in: 20...100) == nil },
              "Charge limit input accepts whole percentages and rejects malformed or unsafe values")
        check(ChargePolicy.typedTarget("79", in: 80...100) == nil && ChargePolicy.typedTarget("80", in: 80...100) == 80,
              "Charge limit input respects the below-80 preference")
        fake.upper = 72
        await model.refresh()
        check(model.chargeLimitTarget == 72 && model.state.preferences.target == 65,
              "Charge controls show a helper-side limit change without modifying per-user preferences")
        await model.setSailing(50)
        check(fake.lowerDelta == 50 && model.activeSailingBand == 22...72, "Sailing uses the active helper limit")
        model.config = ["limit": 100, "lowerLimitDelta": 50]
        model.care?.topUp = true
        model.care?.restoreLimit = 72
        let beforeTopUpSailing = fake.calls.count
        await model.setSailing(10)
        check(model.currentLimit == 100 && model.chargeLimitTarget == 72 && model.activeSailingBand == nil
                && fake.calls.count == beforeTopUpSailing,
              "Top Up preserves the editable limit and suspends sailing")
        await model.refresh()
        model.care?.topUp = false
        model.ready = true; model.gardenReady = true
        model.capabilities = try JSONDecoder().decode(Capabilities.self, from: await fake.request("/compatibility", payload: nil))
        model.config = ["lowerLimitDelta": 20]
        try await model.perform(.init(action: .setLimit, target: 20))
        check(fake.calls.last?.contains("\"action\":\"target\"") == true && fake.upper == 20, "Target uses one atomic helper transaction")
        check(model.state.preferences.target == 20, "Persist successful target")
        await model.setSailing(10)
        check(fake.calls.contains("lower-limit-delta 0"), "Sailing never sets a lower boundary below 20%")
        fake.failTarget = true
        let targetError = await model.run(.init(action: .setLimit, target: 90))
        check(targetError == "Injected target failure", "Charge action failures are returned to the calling control")
        check(model.state.preferences.target == 20 && !model.busy, "Failed command must preserve target and release busy state")
        fake.failTarget = false
        model.calibration = ["phase": "ChargeToFull"]
        do { try await model.perform(.init(action: .topUp)); preconditionFailure("calibration conflict accepted") } catch { count += 1 }
        model.calibration = [:]; model.capabilities.adapterControl = false
        model.battery.percent = 95; model.battery.physicalAdapter = true
        do { try await model.perform(.init(action: .discharge, target: 80)); preconditionFailure("unsupported adapter accepted") } catch { count += 1 }
        var due = ScheduledTask(); due.name = "Once"; due.action = .setLimit; due.target = 70; due.repeatRule = .once; due.nextRun = Date().addingTimeInterval(-2)
        model.state.schedules = [due]
        await model.runDueSchedules(now: Date())
        let first = fake.calls.filter { $0.contains("\"target\":70") }.count
        await model.runDueSchedules(now: Date())
        check(first == 1 && fake.calls.filter { $0.contains("\"target\":70") }.count == 1, "Scheduled occurrence executes once across repeated ticks")
        due.id = UUID(); due.nextRun = Date().addingTimeInterval(-3600); due.catchUp = false; due.target = 75
        model.state.schedules = [due]; await model.runDueSchedules(now: Date())
        check(!fake.calls.contains(where: { $0.contains("\"target\":75") }), "Missed tasks skip when catch-up is disabled")
        due.id = UUID(); due.catchUp = true; model.state.schedules = [due]; await model.runDueSchedules(now: Date())
        check(fake.calls.filter { $0.contains("\"target\":75") }.count == 1, "Catch-up executes one missed occurrence")
        check(!model.state.history.isEmpty, "Task outcomes are recorded")
        var firstDue = due; firstDue.id = UUID(); firstDue.target = 81
        var secondDue = due; secondDue.id = UUID(); secondDue.target = 82
        let secondID = secondDue.id
        fake.onTarget = { target in
            guard target == 81, let index = model.state.schedules.firstIndex(where: { $0.id == secondID }) else { return }
            model.state.schedules[index].enabled = false
        }
        model.state.schedules = [firstDue, secondDue]
        await model.runDueSchedules(now: Date())
        fake.onTarget = nil
        check(fake.upper == 81, "A task disabled while an earlier action is in flight must not execute")
        var previewTask = firstDue
        previewTask.target = 83
        model.state.schedules = [previewTask]
        await model.refresh()
        check(fake.upper == 81 && model.state.schedules[0].enabled, "A non-polling refresh must leave scheduled charging actions untouched")
        // Version 2 settings must survive added preferences without a reset.
        let legacyURL = temp.appendingPathComponent("legacy.json")
        let legacy = #"{"preferences":{"target":65,"menuPercentage":false,"menuHardware":true,"showFlow":false},"schedules":[],"history":[]}"#
        try Data(legacy.utf8).write(to: legacyURL)
        migrated = try StateStore(url: legacyURL).load()
        check(migrated.preferences.target == 65, "Migration preserves saved target")
        check(migrated.preferences.menuItems == ["hardware"], "Migration preserves previous menu selections")
        check(migrated.preferences.hiddenWidgets.contains("flow"), "Migration preserves hidden widgets")
        check(migrated.preferences.sleepBatteryThreshold == 20 && !migrated.preferences.sleepOnUnplug, "New sleep controls get the spec defaults (re-enable at 20%, unplug option off)")
        check(migrated.preferences.widgetOrder.contains("powerGraph"), "New graph widgets are available after migration")
        check(migrated.preferences.widgetOrder.contains("healthGauge"), "The Health Gauge appears once after migration")
        let customOrder = temp.appendingPathComponent("custom-order.json")
        try Data(#"{"preferences":{"widgetOrder":["specs","adapter","flow"],"hiddenWidgets":[]},"schedules":[],"history":[]}"#.utf8).write(to: customOrder)
        let customMigrated = try StateStore(url: customOrder).load().preferences
        check(customMigrated.widgetOrder == ["specs", "adapter", "flow", "healthGauge"], "A saved widget order gets the gauge without losing its arrangement")
        let high = AutomationRequest(action: .highPowerOn)
        let highRoundTrip = try AutomationRequest(url: high.url)
        check(highRoundTrip == high, "High Power Mode URL action round-trip")
        model.ready = true; model.gardenReady = true; model.calibration = [:]
        try await model.perform(.init(action: .highPowerOn))
        check(fake.calls.contains(where: { $0.contains("/garden/power") && $0.contains("high") }), "High Power action sends a validated energy-mode request")
        // A two-source policy must not be left half-applied if the second helper call fails.
        let rollbackFake = FakeBackend()
        rollbackFake.powerModes = ["battery": "automatic", "adapter": "low"]
        let rollbackModel = BatteryModel(backend: rollbackFake, store: store, startPolling: false)
        await rollbackModel.refresh()
        rollbackModel.powerModes["lowSupported"] = true
        rollbackFake.failPowerAfter = 1
        do { try await rollbackModel.applyEnergyPolicy("battery", high: false); preconditionFailure("second power failure swallowed") } catch { count += 1 }
        check(rollbackFake.calls.filter { $0.hasPrefix("/garden/power{") }.count == 4, "Test exercised both writes and both rollbacks")
        check(rollbackFake.powerModes["battery"] == "automatic" && rollbackFake.powerModes["adapter"] == "low", "A failed per-source power policy restores both sources")
        let callStart = rollbackFake.calls.count
        rollbackFake.failPowerReadOnce = true
        do {
            try await rollbackModel.applyEnergyPolicy("battery", high: false)
            preconditionFailure("A two-source power policy must abort when it cannot read the original modes")
        } catch { count += 1 }
        check(rollbackFake.calls.dropFirst(callStart).allSatisfy { !$0.hasPrefix("/garden/power{") },
              "The helper receives no power writes on snapshot failure")
        model.careValues = ["systemOverride": true]
        do { try await model.perform(.init(action: .setLimit, target: 80)); preconditionFailure("system override bypassed") } catch { count += 1 }
        model.careValues = [:]; model.state.preferences.allowBelow80 = false
        do { try await model.perform(.init(action: .setLimit, target: 50)); preconditionFailure("below-80 gate bypassed") } catch { count += 1 }
        model.state.preferences.widgetOrder = ["specs", "health", "adapter"]
        model.moveWidget("adapter", relativeTo: "specs")
        check(model.state.preferences.widgetOrder == ["adapter", "specs", "health"], "Widget reordering persists actual order")
        model.state.preferences.popoverWidgets = ["status", "specs", "flow"]
        check(!model.movePopoverWidget("external text", relativeTo: "specs")
                && !model.movePopoverWidget("flow", relativeTo: "calibration")
                && model.state.preferences.popoverWidgets == ["status", "specs", "flow"],
              "Popover reordering refuses external items and temporary widget destinations")
        check(model.movePopoverWidget("flow", relativeTo: "specs")
                && model.state.preferences.popoverWidgets == ["status", "flow", "specs"],
              "Popover reordering moves a configured widget")
        check(model.movePopoverWidget("status", relativeTo: "specs", placement: .atDestinationIndex)
                && model.state.preferences.popoverWidgets == ["flow", "specs", "status"],
              "Dragging onto a later widget can move a card into the final slot")
        check(WidgetOrder.visible(["status", "typo", "flow", "status"], allowed: PopoverCatalog.availableIDs) == ["status", "flow"],
              "Legacy widget layouts skip invalid and duplicate entries")
        model.care = GardenStatus(); model.care?.topUp = true
        check(model.shortcutState == "Topup", "Shortcut exposes Topup state")
        model.care?.heatHeld = true
        check(model.shortcutState == "HeatProtect", "Heat protection state takes priority over top-up")
        model.calibration = ["phase": "ChargeToFull"]
        check(model.shortcutState == "Calibration", "Calibration takes priority over care modes")
    }
}
#endif
