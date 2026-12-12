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
    expect(savedPreferences["futureNestedPreference"] == nil, "settings forward compatibility: unknown preference keys are not written back")
    expect((try? store.load().schedules.count) == 1 && (try? store.load().history.count) == 2,
           "settings forward compatibility: sanitized state re-saves and reloads stably")
}

#endif
