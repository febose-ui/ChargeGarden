#if SELF_TEST
import Foundation

@MainActor final class FakeBackend: ChargingBackend {
    var calls: [String] = []
    var failCLI = false
    var failTarget = false
    var onTarget: ((Int) -> Void)?
    var upper = 80
    var requestFailure = false
    var gardenVersion = 3
    var release = "0.8.0-chargegarden.3.2"
    var lowerDelta = 5
    var sleepSettings: [String: Bool] = ["preventIdleSleep": true, "preventSystemSleep": false, "disableChargingPreSleep": true]
    var heatEnabled = false
    var maxTemperature = 35.0
    var automaticDischarge = false
    var keepAwakeDischarge = false
    var powerModes = ["battery": "automatic", "adapter": "automatic"]
    var failPowerOnce = false
    var failPowerReadOnce = false
    var failPowerAfter: Int?
    private var powerWrites = 0
    func request(_ endpoint: String, payload: [String: Any]?) async throws -> Data {
        calls.append(endpoint + (payload.map { String(data: try! JSONSerialization.data(withJSONObject: $0, options: .sortedKeys), encoding: .utf8)! } ?? ""))
        if requestFailure { throw AutomationError.command("Injected backend failure") }
        if payload?["action"] as? String == "target" {
            if failTarget { throw AutomationError.command("Injected target failure") }; upper = payload?["target"] as? Int ?? upper; lowerDelta = min(lowerDelta, upper - 20); onTarget?(upper)
        }
        if endpoint == "/garden", let payload {
            if let value = payload["heatEnabled"] as? Bool { heatEnabled = value }
            if let value = payload["maxTemperature"] as? Double { maxTemperature = value }
            if let value = payload["automaticDischarge"] as? Bool { automaticDischarge = value }
            if let value = payload["keepAwakeDuringDischarge"] as? Bool { keepAwakeDischarge = value }
        }
        switch endpoint {
        case "/config":
            var object: [String: Any] = sleepSettings.mapValues { $0 as Any }; object["limit"] = upper; object["lowerLimitDelta"] = lowerDelta
            return try JSONSerialization.data(withJSONObject: object)
        case "/version": return try JSONEncoder().encode(release)
        case "/compatibility": return Data(#"{"chargingControl":true,"chargeControlMode":"legacy","sleepHooks":true,"magSafeLED":true,"adapterControl":true,"calibration":true}"#.utf8)
        case "/garden":
            var object = try JSONSerialization.jsonObject(with: Data(#"{"version":3,"heatEnabled":false,"maxTemperature":35,"automaticDischarge":false,"dischargeTarget":0,"topUp":false,"restoreLimit":80,"paused":false,"heatHeld":false,"ownsAdapter":false,"keepAwakeDuringDischarge":false,"blinkDuringDischarge":false,"magSafeOffDuringSleep":false,"status":"Maintaining charge limit","lastError":""}"#.utf8)) as! [String: Any]
            object["version"] = gardenVersion
            object["heatEnabled"] = heatEnabled; object["maxTemperature"] = maxTemperature; object["automaticDischarge"] = automaticDischarge; object["keepAwakeDuringDischarge"] = keepAwakeDischarge
            return try JSONSerialization.data(withJSONObject: object)
        case "/garden/power":
            if payload == nil && failPowerReadOnce {
                failPowerReadOnce = false
                throw AutomationError.command("Injected power policy read failure")
            }
            if let mode = payload?["mode"] as? String, let source = payload?["source"] as? String {
                if failPowerOnce { failPowerOnce = false; throw AutomationError.command("Injected power policy failure") }
                if let limit = failPowerAfter, powerWrites >= limit {
                    failPowerAfter = nil
                    throw AutomationError.command("Injected later power policy failure")
                }
                powerWrites += 1
                for key in source == "both" ? ["battery", "adapter"] : [source] { powerModes[key] = mode }
            }
            return try JSONSerialization.data(withJSONObject: powerModes)
        case "/telemetry?power=0": return Data(#"{"calibration":{"phase":"Idle"}}"#.utf8)
        default: return Data("{}".utf8)
        }
    }
    func cli(_ arguments: [String]) async throws -> String {
        calls.append(arguments.joined(separator: " "))
        if failCLI { throw AutomationError.command("Injected CLI failure") }
        if arguments.first == "limit", let value = Int(arguments.last!) { upper = value }
        if arguments.first == "lower-limit-delta", let value = Int(arguments.last!) { lowerDelta = value }
        let keys = ["prevent-idle-sleep": "preventIdleSleep", "prevent-system-sleep": "preventSystemSleep", "disable-charging-pre-sleep": "disableChargingPreSleep"]
        if let key = keys[arguments.first ?? ""] { sleepSettings[key] = arguments.last == "enable" }
        return "OK"
    }
}
@main struct NativeChecks {
    @MainActor static func main() async throws {
        var count = 0
        func check(_ predicate: @autoclosure () -> Bool, _ message: String) {
            precondition(predicate(), message); count += 1
        }
        let live = BatterySnapshot.read()
        check(live.available && (0...100).contains(live.percent), "Live battery percentage")
        check(live.temperature.map { (0...60).contains($0) } ?? false, "Live temperature must be physically plausible")
        check(abs((BatterySnapshot.temperatureCelsius(raw: 3002) ?? 0) - 27.05) < 0.01, "SmartBattery decikelvin conversion")
        check(BatterySnapshot.temperatureCelsius(raw: 0) == nil, "Missing temperature must not appear as 0 °C")
        let fixture = BatterySnapshot.parse(["CurrentCapacity": 72, "AppleRawCurrentCapacity": 3500, "AppleRawMaxCapacity": 5000, "DesignCapacity": 6000, "NominalChargeCapacity": 5400, "Temperature": 3032, "Amperage": NSNumber(value: Int64(-1000)), "Voltage": 12000])
        check(fixture.hardwarePercent == 70 && fixture.percent == 72, "Hardware and macOS percent remain distinct")
        check(fixture.watts == -12 && fixture.health == 90, "Signed discharge power and health")
        let disabledAdapter = BatterySnapshot.parse(["AppleRawExternalConnected": false, "ExternalConnected": false, "AdapterDetails": ["Watts": 35]])
        check(disabledAdapter.physicalAdapter && !disabledAdapter.plugged, "Negotiated adapter remains physically attached during software discharge")
        let command = await execute("/usr/bin/printf", ["battery transport"])
        check(command.code == 0 && command.output == "battery transport", "Capture command output")
        let missing = await execute("/no/such/chargegarden-tool", [])
        check(missing.code != 0 && !missing.output.isEmpty, "Missing executable error")
        let timeout = await execute("/bin/sleep", ["3"], timeout: 0.1)
        check(timeout.code != 0, "Bounded command execution")
        var calendar = Calendar(identifier: .gregorian); calendar.timeZone = TimeZone(identifier: "UTC")!
        func date(_ string: String) -> Date { ISO8601DateFormatter().date(from: string)! }
        var task = ScheduledTask(); task.start = date("2028-01-31T09:00:00Z"); task.repeatRule = .monthly
        check(task.next(after: task.start, calendar: calendar) == date("2028-02-29T09:00:00Z"), "Monthly end-of-month clamping")
        check(task.next(after: date("2028-02-29T09:00:00Z"), calendar: calendar) == date("2028-03-31T09:00:00Z"), "Monthly anchor survives short months")
        task.repeatRule = .yearly; task.start = date("2028-02-29T09:00:00Z")
        check(task.next(after: task.start, calendar: calendar) == date("2029-02-28T09:00:00Z"), "Leap-year schedule")
        task.repeatRule = .weekdays; task.start = date("2026-11-06T09:00:00Z")
        check(task.next(after: task.start, calendar: calendar) == date("2026-11-09T09:00:00Z"), "Weekdays skip weekends")
        task.repeatRule = .weekly; task.weekdays = [2, 4]
        check(task.next(after: task.start, calendar: calendar) == date("2026-11-09T09:00:00Z"), "Multiple weekly days")
        task.repeatRule = .fortnightly; task.start = date("2026-11-01T09:00:00Z")
        check(task.next(after: date("2026-11-30T10:00:00Z"), calendar: calendar) == date("2026-12-13T09:00:00Z"), "Fortnightly schedule catches up in one step")
        task.repeatRule = .once; check(task.next(after: Date(), calendar: calendar) == nil, "One-shot schedule ends")
        let request = AutomationRequest(action: .setLimit, target: 65)
        let parsedRequest = try AutomationRequest(url: request.url)
        check(parsedRequest == request, "URL action round-trip")
        do { _ = try AutomationRequest(url: URL(string: "chargegarden://action?name=setLimit&target=999")!); preconditionFailure("invalid target accepted") } catch { count += 1 }
        do { _ = try AutomationRequest(url: URL(string: "https://action?name=topUp")!); preconditionFailure("invalid scheme accepted") } catch { count += 1 }
        // External action links always require individual approval.
        check(CareAction.allCases.allSatisfy { action in
            if case .confirm = URLActionGate.decide(AutomationRequest(action: action).url) { return true }
            return false
        }, "Every state-changing URL action requires confirmation")
        if case .popover(let wantedState) = URLActionGate.decide(URL(string: "chargegarden://popover?state=open")!), wantedState == "open" { count += 1 }
        else { preconditionFailure("popover URL must stay ungated and keep its state query") }
        if case .confirm(let request) = URLActionGate.decide(URL(string: "chargegarden://action?name=setLimit&target=80")!), request.action == .setLimit, request.target == 80 { count += 1 }
        else { preconditionFailure("confirmation must carry the requested target") }
        if case .invalid = URLActionGate.decide(URL(string: "chargegarden://action?name=setLimit&target=999")!) { count += 1 }
        else { preconditionFailure("malformed target URL must still be rejected") }
        let temp = FileManager.default.temporaryDirectory.appendingPathComponent("ChargeGardenChecks-" + UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: temp) }
        let store = StateStore(url: temp.appendingPathComponent("state.json"))
        var state = SavedState(); state.preferences.target = 65; state.schedules = [task]
        try store.save(state); let restored = try store.load()
        check(restored.preferences.target == 65 && restored.schedules == [task], "Atomic settings and schedule persistence")
        let damagedSettingsURL = temp.appendingPathComponent("damaged-state.json")
        let damagedSettings = Data(#"{"preferences":"repairs pending""#.utf8)
        try damagedSettings.write(to: damagedSettingsURL)
        let compromisedModel = BatteryModel(backend: FakeBackend(), store: StateStore(url: damagedSettingsURL), startPolling: false)
        compromisedModel.state.preferences.target = 90
        compromisedModel.persist()
        let untouchedSettings = try Data(contentsOf: damagedSettingsURL)
        check(untouchedSettings == damagedSettings, "An ordinary save must preserve an unreadable settings file")
        let earlierBackup = damagedSettingsURL.appendingPathExtension("before-reset")
        let earlierContents = Data("prior backup".utf8)
        try earlierContents.write(to: earlierBackup)
        compromisedModel.resetSettings()
        let recoveredSettings = try StateStore(url: damagedSettingsURL).load()
        let currentBackup = try FileManager.default.contentsOfDirectory(at: temp, includingPropertiesForKeys: nil)
            .first { $0.lastPathComponent.hasPrefix("damaged-state.json.before-reset-") }
        let previousBackupContents = try Data(contentsOf: earlierBackup)
        let currentBackupContents = try currentBackup.map { try Data(contentsOf: $0) }
        check(recoveredSettings.preferences.target == 90 && currentBackupContents == damagedSettings && previousBackupContents == earlierContents,
              "An explicit reset recovers unreadable settings and keeps both backups")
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
        versionFake.release = "0.8.0-chargegarden.4.3"
        let versionModel = BatteryModel(backend: versionFake, store: store, startPolling: false, expectedHelperRelease: "0.8.0-chargegarden.4.4")
        await versionModel.refresh()
        check(versionModel.gardenReady && !versionModel.helperCurrent, "An older release of protocol v4 must still offer an update")
        versionFake.release = "0.8.0-chargegarden.4.4"
        await versionModel.refresh()
        check(versionModel.helperCurrent, "The bundled release is current")
        versionFake.release = "0.8.0-chargegarden.4.10"
        await versionModel.refresh()
        check(versionModel.helperCurrent, "Newer compatible helper releases stay current")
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
        model.ready = true; model.gardenReady = true
        model.capabilities = try JSONDecoder().decode(Capabilities.self, from: await fake.request("/compatibility", payload: nil))
        model.config = ["lowerLimitDelta": 20]
        try await model.perform(.init(action: .setLimit, target: 20))
        check(fake.calls.last?.contains("\"action\":\"target\"") == true && fake.upper == 20, "Target uses one atomic helper transaction")
        check(model.state.preferences.target == 20, "Persist successful target")
        await model.setSailing(10)
        check(fake.calls.contains("lower-limit-delta 0"), "Sailing never sets a lower boundary below 20%")
        fake.failTarget = true
        do { try await model.perform(.init(action: .setLimit, target: 90)); preconditionFailure("failure swallowed") } catch { count += 1 }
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
        let migrated = try StateStore(url: legacyURL).load()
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
        model.moveWidget("adapter", before: "specs")
        check(model.state.preferences.widgetOrder == ["adapter", "specs", "health"], "Widget reordering persists actual order")
        model.care = GardenStatus(); model.care?.topUp = true
        check(model.shortcutState == "Topup", "Shortcut exposes Topup state")
        model.care?.heatHeld = true
        check(model.shortcutState == "HeatProtect", "Heat protection state takes priority over top-up")
        model.calibration = ["phase": "ChargeToFull"]
        check(model.shortcutState == "Calibration", "Calibration takes priority over care modes")
        let estimateHistory = TelemetryHistory()
        estimateHistory.points = [TelemetryPoint(percent: 80, temperature: 30, batteryWatts: 10, systemWatts: 20, health: 90, cycles: 100)]
        let estimate = estimateHistory.remainingHours(capacity: 5000, voltage: 12, currentWatts: 5, averagingMinutes: 15)
        check(abs((estimate ?? 0) - 2.4) < 0.001, "Battery-only estimate uses system consumption, not net charging power")
        let currentEstimate = estimateHistory.remainingHours(capacity: 5000, voltage: 12, currentWatts: 40, averagingMinutes: 0)
        check(abs((currentEstimate ?? 0) - 1.2) < 0.001, "Current-consumption estimate bypasses historical averaging")
        // Charge power flowing into the cell is not consumption: without SystemLoad or a
        // discharge reading the honest answer is no estimate, not a too-short one.
        let chargeOnly = TelemetryHistory()
        var chargingPoint = TelemetryPoint(percent: 80, temperature: 30, batteryWatts: 20, systemWatts: nil, health: 90, cycles: 100)
        chargingPoint.time = Date().addingTimeInterval(-60)
        chargeOnly.points = [chargingPoint]
        check(chargeOnly.remainingHours(capacity: 5000, voltage: 12, currentWatts: 0, averagingMinutes: 15) == nil, "Charging power is never counted as consumption")
        check(chargeOnly.remainingHours(capacity: 5000, voltage: 12, currentWatts: 0, averagingMinutes: 0) == nil, "No trustworthy current rate yields no estimate")
        check(TelemetryHistory().remainingHours(capacity: 5000, voltage: 12, currentWatts: 40, averagingMinutes: 15) == nil, "An empty history has no averaged rate to report")
        let dischargeOnly = TelemetryHistory()
        var dischargePoint = TelemetryPoint(percent: 80, temperature: 30, batteryWatts: -20, systemWatts: nil, health: 90, cycles: 100)
        dischargePoint.time = Date().addingTimeInterval(-60)
        dischargeOnly.points = [dischargePoint]
        check(abs((dischargeOnly.remainingHours(capacity: 5000, voltage: 12, currentWatts: 0, averagingMinutes: 15) ?? 0) - 2.4) < 0.001, "Discharge power works as consumption when macOS reports no SystemLoad")
        // The power graph and the estimate must agree on what consumption is.
        let chargeSample = TelemetryPoint(percent: 80, temperature: 30, batteryWatts: 18, systemWatts: nil, health: 90, cycles: 100)
        let dischargeSample = TelemetryPoint(percent: 80, temperature: 30, batteryWatts: -7, systemWatts: nil, health: 90, cycles: 100)
        let systemSample = TelemetryPoint(percent: 80, temperature: 30, batteryWatts: 18, systemWatts: 12, health: 90, cycles: 100)
        check(chargeSample.consumptionWatts == nil && dischargeSample.consumptionWatts == 7 && systemSample.consumptionWatts == 12, "Consumption ignores charge power, uses system load, and falls back to discharge")
        var stale = TelemetryPoint(percent: 95, temperature: 30, batteryWatts: -10, systemWatts: 10, health: 90, cycles: 100)
        stale.time = Date().addingTimeInterval(-7200)
        let staleHistory = TelemetryHistory(); staleHistory.points = [stale]
        check(staleHistory.remainingHours(capacity: 5000, voltage: 12, currentWatts: 10, averagingMinutes: 15) == nil, "An empty averaging window has no average to report, even with an old sample")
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
        check(guideFake.upper == 60 && guideFake.lowerDelta == 5 && guideFake.heatEnabled && guide.state.preferences.popoverPreset == "health" && guide.state.preferences.onboardingCompleted && setupResults.count == 3, "Quick Setup applies limit, sailing, heat protection and popover style")
        guide.log("Test", "entry", success: true)
        guide.state.preferences.compact = true; guide.state.preferences.showDockIcon = false; guide.persist()
        guide.resetSettings()
        check(guide.state.preferences.target == 60 && !guide.state.preferences.compact && guide.state.preferences.showDockIcon && guide.state.preferences.popoverPreset == "minimalist" && !guide.state.history.isEmpty, "Reset Settings restores defaults but keeps the limit and history")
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
        print("Passed \(count) native checks covering live telemetry, units, scheduling, persistence, automation, backend failures and conflict handling.")
        print("Live telemetry: \(live.percent)%, \(live.cycles) cycles, \(String(format: "%.2f", live.temperature ?? 0)) °C")
    }
}
#endif
