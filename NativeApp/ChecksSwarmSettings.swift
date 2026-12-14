// SW07 hostile-input and settings regressions. The harness compiles this file with SELF_TEST;
// production builds see no check code.
#if SELF_TEST
import Foundation

@MainActor func swarmURLActionHostileInputChecks() {
    func rejected(_ raw: String) -> Bool {
        guard let url = URL(string: raw) else { return true }
        guard (try? AutomationRequest(url: url)) == nil else { return false }
        if case .invalid = URLActionGate.decide(url) { return true }
        return false
    }

    // Query-item order is not semantic, and generated URLs for every action remain accepted.
    for action in CareAction.allCases {
        let target = action.needsTarget ? 20 : 80
        let request = AutomationRequest(action: action, target: target)
        expect((try? AutomationRequest(url: request.url)) == request, "URL hostile-input contract: generated \(action.rawValue) URL stays valid")
        if case .confirm = URLActionGate.decide(request.url) { expect(true, "URL hostile-input contract: \(action.rawValue) remains confirmation-gated") }
        else { expect(false, "URL hostile-input contract: \(action.rawValue) remains confirmation-gated") }
    }
    if let reordered = URL(string: "chargegarden://action?target=100&name=setLimit"),
       let decoded = try? AutomationRequest(url: reordered) {
        expect(decoded == AutomationRequest(action: .setLimit, target: 100), "URL hostile-input contract: query order is not semantic")
    } else { expect(false, "URL hostile-input contract: query order is not semantic") }

    let hostile = [
        "chargegarden://action/name?name=topUp",
        "chargegarden://action/?name=topUp",
        "chargegarden://user@action?name=topUp",
        "chargegarden://user:pass@action?name=topUp",
        "chargegarden://action:443?name=topUp",
        "chargegarden://action?name=topUp#fragment",
        "chargegarden://action?name=topUp&target=80",
        "chargegarden://action?name=pause&target=20",
        "chargegarden://action?name=setLimit",
        "chargegarden://action?name=setLimit&target=",
        "chargegarden://action?name=setLimit&target=abc",
        "chargegarden://action?name=setLimit&target=19",
        "chargegarden://action?name=setLimit&target=101",
        "chargegarden://action?name=setLimit&target=-80",
        "chargegarden://action?name=setLimit&target=80.0",
        "chargegarden://action?name=setLimit&target=80&target=81",
        "chargegarden://action?name=topUp&name=pause",
        "chargegarden://action?name=topUp&admin=1",
        "chargegarden://action?name=topUp&confirm=yes",
        "chargegarden://action?name=%74opUp",
        "chargegarden://action?name=topUp%00",
        "chargegarden://action?name=setLimit&target=%38%30&admin=1",
        "chargegarden://action?name=setLimit&target=80;admin=1",
        "https://action?name=setLimit&target=80",
        "chargegarden://evil?name=setLimit&target=80"
    ]
    for raw in hostile {
        expect(rejected(raw), "URL hostile-input contract: rejects \(raw)")
    }

    // Hostile popover links must not become actions merely because they carry action-like query keys.
    if let popover = URL(string: "chargegarden://popover?state=open&name=setLimit&target=20") {
        if case .popover(let state) = URLActionGate.decide(popover) {
            expect(state == "open", "URL hostile-input contract: popover host ignores action-shaped extra keys")
        } else { expect(false, "URL hostile-input contract: popover host ignores action-shaped extra keys") }
    }
}
@MainActor func swarmSettingsForwardCompatibilityChecks() throws {
    let directory = FileManager.default.temporaryDirectory.appendingPathComponent("cg-swarm-settings-future-\(UUID().uuidString)")
    try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
    defer { try? FileManager.default.removeItem(at: directory) }
    let file = directory.appendingPathComponent("state.json")

    var task = ScheduledTask()
    task.name = "Keep this schedule"; task.action = .setLimit; task.target = 74
    let taskData = try JSONEncoder().encode(task)
    guard let taskObject = (try JSONSerialization.jsonObject(with: taskData)) as? [String: Any] else {
        expect(false, "settings forward compatibility: fixture task is a JSON object"); return
    }
    var futureActionTask = taskObject
    futureActionTask["id"] = UUID().uuidString; futureActionTask["action"] = "futurePowerNap"
    var wrongTypeTask = taskObject
    wrongTypeTask["id"] = UUID().uuidString; wrongTypeTask["target"] = "soon"
    var futureRepeatTask = taskObject
    futureRepeatTask["id"] = UUID().uuidString; futureRepeatTask["repeatRule"] = "hourly"

    let history = TaskHistory(title: "Keep this history", result: "Done", success: true, titleOrigin: .application)
    let historyData = try JSONEncoder().encode(history)
    guard let historyObject = (try JSONSerialization.jsonObject(with: historyData)) as? [String: Any] else {
        expect(false, "settings forward compatibility: fixture history is a JSON object"); return
    }
    var futureOriginHistory = historyObject
    futureOriginHistory["id"] = UUID().uuidString; futureOriginHistory["titleOrigin"] = "futureOrigin"
    var wrongTypeHistory = historyObject
    wrongTypeHistory["id"] = UUID().uuidString; wrongTypeHistory["success"] = "yes"

    let root: [String: Any] = [
        "preferences": [
            "target": 72,
            "iconStyle": ["future": "battery"],
            "menuItems": ["percentage", 3],
            "futureNestedPreference": ["shape": "unknown"]
        ],
        "schedules": [taskObject, futureActionTask, wrongTypeTask, futureRepeatTask, "bogus"],
        "history": [historyObject, futureOriginHistory, wrongTypeHistory, 7]
    ]
    try JSONSerialization.data(withJSONObject: root).write(to: file)

    let store = StateStore(url: file)
    let loaded: SavedState
    do { loaded = try store.load() } catch {
        expect(false, "settings forward compatibility: future/damaged rows must not make the whole settings file unreadable — \(error)")
        return
    }
    expect(loaded.preferences.target == 72, "settings forward compatibility: compatible preference survives incompatible neighbours")
    expect(loaded.preferences.iconStyle == Preferences().iconStyle, "settings forward compatibility: wrongly typed icon style falls back instead of failing the file")
    expect(loaded.preferences.menuItems == Preferences().menuItems, "settings forward compatibility: wrongly typed menu item list falls back instead of failing the file")
    expect(loaded.schedules.count == 1 && loaded.schedules.first?.name == "Keep this schedule",
           "settings forward compatibility: unknown future actions/repeats and malformed rows drop individually (\(loaded.schedules.count))")
    expect(loaded.history.count == 2, "settings forward compatibility: valid history survives and unknown provenance is dropped (\(loaded.history.count))")
    expect(loaded.history.contains { $0.title == "Keep this history" }, "settings forward compatibility: history text is preserved")

    try store.save(loaded)
    let savedObject = (try JSONSerialization.jsonObject(with: Data(contentsOf: file))) as? [String: Any] ?? [:]
    let savedPreferences = savedObject["preferences"] as? [String: Any] ?? [:]
    expect((savedPreferences["futureNestedPreference"] as? [String: Any])?["shape"] as? String == "unknown", "settings forward compatibility: unknown preference keys are preserved on re-save")
    expect((try? store.load().schedules.count) == 1 && (try? store.load().history.count) == 2,
           "settings forward compatibility: sanitized state re-saves and reloads stably")
}

final class SwarmIntentBackend: ChargingBackend {
    var calls: [String] = []
    var limit = 70
    var lowSupported = false
    var highSupported = false
    var modes: [String: String] = ["battery": "automatic", "adapter": "automatic"]
    var failTelemetryReadOnce = false
    var malformedTelemetryOnce = false
    var failPowerReadOnce = false
    var malformedPowerOnce = false
    var emptyPowerOnce = false
    func request(_ endpoint: String, payload: [String: Any]?) async throws -> Data {
        if let payload { calls.append(endpoint + " " + (String(data: (try? JSONSerialization.data(withJSONObject: payload, options: .sortedKeys)) ?? Data(), encoding: .utf8) ?? "")) }
        else { calls.append(endpoint) }
        switch endpoint {
        case "/config": return Data("{\"limit\":\(limit)}".utf8)
        case "/compatibility": return Data(#"{"chargingControl":true,"chargeControlMode":"legacy","sleepHooks":true,"magSafeLED":true,"adapterControl":true,"calibration":true}"#.utf8)
        case "/version": return try JSONEncoder().encode("0.8.0-chargegarden.99.99")
        case "/garden":
            if payload != nil { return Data("{}".utf8) }
            return Data(#"{"version":5,"heatEnabled":false,"maxTemperature":35,"automaticDischarge":false,"dischargeTarget":0,"topUp":false,"restoreLimit":80,"paused":false,"heatHeld":false,"ownsAdapter":false,"keepAwakeDuringDischarge":false,"blinkDuringDischarge":false,"magSafeOffDuringSleep":false,"status":"Maintaining charge limit","lastError":""}"#.utf8)
        case "/garden/power":
            if payload == nil && failPowerReadOnce {
                failPowerReadOnce = false
                throw AutomationError.command("Injected power policy read failure")
            }
            if payload == nil && malformedPowerOnce {
                malformedPowerOnce = false
                return Data("not json".utf8)
            }
            if payload == nil && emptyPowerOnce {
                emptyPowerOnce = false
                return Data("{}".utf8)
            }
            if let payload, let source = payload["source"] as? String, let mode = payload["mode"] as? String { modes[source] = mode }
            var object: [String: Any] = modes
            object["lowSupported"] = lowSupported; object["highSupported"] = highSupported
            return try JSONSerialization.data(withJSONObject: object)
        case "/telemetry?power=0":
            if failTelemetryReadOnce {
                failTelemetryReadOnce = false
                throw AutomationError.command("Injected calibration telemetry read failure")
            }
            if malformedTelemetryOnce {
                malformedTelemetryOnce = false
                return Data("not json".utf8)
            }
            return Data(#"{"calibration":{"phase":"Idle"}}"#.utf8)
        default: return Data("{}".utf8)
        }
    }
    func rawRequest(_ endpoint: String, method: String, body: Data?) async throws -> Data {
        calls.append(endpoint + " raw")
        return Data(#"{"ok":true}"#.utf8)
    }
}

@MainActor func swarmIntentFixtureModel(_ backend: ChargingBackend, batteryMissing: Bool = false) -> BatteryModel {
    var reading = BatterySnapshot()
    reading.available = !batteryMissing; reading.hardwareMissing = batteryMissing; reading.percent = 77
    reading.plugged = true; reading.sourceKnown = true; reading.physicalAdapter = true
    reading.charging = false; reading.chargingKnown = true; reading.temperature = 29.5
    let fixed = reading
    let directory = FileManager.default.temporaryDirectory.appendingPathComponent("cg-swarm-intents-\(UUID().uuidString)")
    try? FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
    return BatteryModel(backend: backend, store: StateStore(url: directory.appendingPathComponent("state.json")), startPolling: false,
                        expectedHelperRelease: nil, batteryReader: { fixed }, now: { Date(timeIntervalSinceReferenceDate: 790_000_000) },
                        dailyStats: DailyStatsStore(url: directory.appendingPathComponent("daily.json")))
}

@MainActor func swarmAppIntentBehaviourChecks() async {
    func withModel<T>(_ model: BatteryModel, _ body: () async throws -> T) async rethrows -> T {
        let old = BatteryModel.sharedOverride
        BatteryModel.sharedOverride = model
        defer { BatteryModel.sharedOverride = old }
        return try await body()
    }

    // The success path uses the real intent object, not a duplicate of its body: a Set Charge
    // Limit shortcut must reach the helper with exactly the requested target and then refresh.
    let backend = SwarmIntentBackend()
    backend.lowSupported = true; backend.highSupported = true
    let model = swarmIntentFixtureModel(backend)
    do {
        try await withModel(model) {
            var setLimit = SetChargeLimitIntent()
            setLimit.percentage = 65
            _ = try await setLimit.perform()
        }
        expect(true, "app intents: Set Charge Limit succeeds with a ready helper")
    } catch { expect(false, "app intents: Set Charge Limit succeeds with a ready helper — \(error)") }
    expect(backend.calls.contains { $0.contains("/garden") && $0.contains("\"action\":\"target\"") && $0.contains("\"target\":65") },
           "app intents: Set Charge Limit sends the requested target to the helper")

    // Helper missing must be a thrown localized error, never a claimed success. Exercise the
    // shared runner through two independently declared intents.
    let missingModel = swarmIntentFixtureModel(RefusingHelper())
    do {
        try await withModel(missingModel) { _ = try await TopUpIntent().perform() }
        expect(false, "app intents: Top Up throws when the helper is missing")
    } catch { expect(error.localizedDescription == AutomationError.helperUnavailable.localizedDescription, "app intents: Top Up surfaces the localized helper-missing error") }
    do {
        try await withModel(missingModel) {
            var led = SetMagSafeLEDIntent()
            led.mode = .green
            _ = try await led.perform()
        }
        expect(false, "app intents: MagSafe LED throws when the helper is missing")
    } catch { expect(error.localizedDescription == AutomationError.helperUnavailable.localizedDescription, "app intents: MagSafe LED surfaces the localized helper-missing error") }

    // Affirmative no-battery hardware must block a charging mutation before any helper write.
    let noBatteryBackend = SwarmIntentBackend()
    let noBatteryModel = swarmIntentFixtureModel(noBatteryBackend, batteryMissing: true)
    do {
        try await withModel(noBatteryModel) {
            var care = BatteryCareIntent()
            care.action = .topUp
            care.target = 80
            _ = try await care.perform()
        }
        expect(false, "app intents: battery mutation throws on no-battery hardware")
    } catch { expect(error.localizedDescription == AppText.ActionCopy.noBatteryFound, "app intents: battery mutation surfaces the localized no-battery error") }
    expect(!noBatteryBackend.calls.contains { $0.contains("\"action\"") }, "app intents: no-battery rejection happens before a charging write")

    // Unsupported hardware must reject policy shortcuts before writing a power mode. This is the
    // regression for the policy path bypassing the feature-availability checks used by individual
    // Low/High Power actions.
    let unsupportedBackend = SwarmIntentBackend()
    let unsupportedModel = swarmIntentFixtureModel(unsupportedBackend)
    await unsupportedModel.refresh()
    do {
        try await withModel(unsupportedModel) {
            var low = SetLowPowerModeIntent()
            low.policy = .always
            _ = try await low.perform()
        }
        expect(false, "app intents: Low Power policy rejects unsupported hardware")
    } catch { expect(error.localizedDescription == AppText.ActionCopy.lowPowerUnavailable, "app intents: Low Power policy surfaces the unsupported-hardware error") }
    do {
        try await withModel(unsupportedModel) {
            var high = SetHighPowerModeIntent()
            high.policy = .battery
            _ = try await high.perform()
        }
        expect(false, "app intents: High Power policy rejects unsupported hardware")
    } catch { expect(error.localizedDescription == AppText.ActionCopy.highPowerUnavailable, "app intents: High Power policy surfaces the unsupported-hardware error") }
    expect(!unsupportedBackend.calls.contains { $0.contains("/garden/power ") }, "app intents: unsupported power policies do not write power modes")
}

@MainActor func swarmSettingsDestructiveConfirmationChecks() {
    let root = URL(fileURLWithPath: FileManager.default.currentDirectoryPath)
    let views = (try? String(contentsOf: root.appendingPathComponent("NativeApp/SettingsViews.swift"), encoding: .utf8)) ?? ""
    expect(views.contains("@State private var deletingTask: ScheduledTask?"), "settings destructive actions: schedule deletion keeps a pending confirmation row")
    expect(views.contains("Button(role: .destructive) { deletingTask = task }"), "settings destructive actions: schedule trash only asks for confirmation first")
    expect(views.contains("deleteTaskConfirmation") && views.contains("thisPermanentlyDeletesTheScheduledTask"), "settings destructive actions: schedule deletion alert explains the irreversible action")
    expect(views.contains("model.deleteSchedule(task.id)"), "settings destructive actions: confirmed schedule deletion uses the confirmed row")
    let portuguese = (try? String(contentsOf: root.appendingPathComponent("NativeApp/AppTextPortuguese.swift"), encoding: .utf8)) ?? ""
    expect(portuguese.contains("\"Delete scheduled task?\"") && portuguese.contains("\"This permanently deletes the scheduled task. It can't be undone.\""),
           "settings destructive actions: schedule deletion confirmation is localized in Portuguese")
    let general = (try? String(contentsOf: root.appendingPathComponent("NativeApp/SettingsGeneral.swift"), encoding: .utf8)) ?? ""
    expect(general.contains("restoringURL = model.chooseSettingsRestoreFile()"), "settings destructive actions: restore picker only chooses a file first")
    expect(general.contains(".alert(AppText.ReferenceLayout.restoreSettingsConfirmation"), "settings destructive actions: restore replacement uses a confirmation alert")
}

@MainActor func swarmSettingsSearchCoverageChecks() {
    let required = [
        "longevity", "below80", "after-calibration",
        "magsafe-indicate", "magsafe-blink", "magsafe-led",
        "energy-threshold", "energy-background", "power-widget",
        "disable-sleep-limit", "manual-sleep", "display-sleep", "mute-display", "lock-lid", "stop-on-quit", "discharge-lid",
        "menubar-percentage", "menubar-tint", "separate-menu-items", "menu-spacing", "menu-update-interval", "menu-right-click",
        "popover-percentage", "popover-startup", "popover-animation", "graph-history",
        "reduce-transparency", "restore-layout", "theme", "accent", "dashboard-layout",
        "user-switching", "background-updates", "fahrenheit", "backup", "restore-settings", "helper-install", "helper-remove", "onboarding", "reset-settings"
    ]
    let ids = Set(SettingsSearchCatalog.entries.map(\ .id))
    for id in required { expect(ids.contains(id), "settings search coverage: catalog contains \(id)") }

    CopyText.setPreference("english")
    expect(SettingsSearchCatalog.search("Reduce Transparency").first?.id == "reduce-transparency", "settings search coverage: exact English accessibility setting")
    expect(SettingsSearchCatalog.search("Restore Settings").first?.id == "restore-settings", "settings search coverage: exact English restore setting")
    expect(SettingsSearchCatalog.search("Include Background Processes").first?.id == "energy-background", "settings search coverage: exact English energy setting")
    expect(SettingsSearchCatalog.search("Accent Color").first?.id == "accent", "settings search coverage: exact English accent setting")
    CopyText.setPreference("portuguese")
    expect(SettingsSearchCatalog.search("Reduzir a transparência").first?.id == "reduce-transparency", "settings search coverage: exact Portuguese accessibility setting")
    expect(SettingsSearchCatalog.search("Restaurar definições").first?.id == "restore-settings", "settings search coverage: exact Portuguese restore setting")
    expect(SettingsSearchCatalog.search("Indicar limite de carga").first?.id == "magsafe-indicate", "settings search coverage: exact Portuguese MagSafe setting")
    expect(SettingsSearchCatalog.search("Cor de destaque").first?.id == "accent", "settings search coverage: exact Portuguese accent setting")
    CopyText.setPreference("system")
}

#endif
