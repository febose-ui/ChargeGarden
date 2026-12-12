// SW08 state-format compatibility regressions. The harness compiles this file with SELF_TEST;
// production builds see no check code.
#if SELF_TEST
import Foundation

@MainActor func swarmStateFormatCompatibilityChecks() throws {
    let directory = FileManager.default.temporaryDirectory.appendingPathComponent("cg-swarm-state-compat-\(UUID().uuidString)")
    try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
    defer { try? FileManager.default.removeItem(at: directory) }

    func object<T: Encodable>(_ value: T) throws -> [String: Any] {
        guard let object = (try JSONSerialization.jsonObject(with: JSONEncoder().encode(value))) as? [String: Any] else {
            throw AutomationError.command("state compatibility fixture did not encode as an object")
        }
        return object
    }

    // A newer/foreign document: known content is editable now, but everything this build does
    // not understand must survive a later save instead of being silently erased.
    let futureFile = directory.appendingPathComponent("future-state.json")
    var task = ScheduledTask()
    task.name = "Known schedule"; task.target = 73
    var visibleTask = try object(task)
    visibleTask["futureScheduleField"] = ["nested": "schedule-data"]
    var futureActionTask = try object(task)
    futureActionTask["id"] = UUID().uuidString
    futureActionTask["action"] = "futurePowerNap"
    var futureRepeatTask = try object(task)
    futureRepeatTask["id"] = UUID().uuidString
    futureRepeatTask["repeatRule"] = "hourly"

    let history = TaskHistory(title: "Known history", result: "Done", success: true, titleOrigin: .application)
    var visibleHistory = try object(history)
    visibleHistory["futureHistoryField"] = ["nested": "history-data"]
    var futureOriginHistory = try object(history)
    futureOriginHistory["id"] = UUID().uuidString
    futureOriginHistory["titleOrigin"] = "futureOrigin"

    let futureRoot: [String: Any] = [
        "schemaVersion": 99,
        "futureRoot": ["shape": "root-data", "nested": [1, 2, 3]],
        "preferences": [
            "target": 72,
            "futureNestedPreference": ["shape": "preference-data"],
            "menuItems": ["percentage", "hardware"]
        ],
        "schedules": [visibleTask, futureActionTask, futureRepeatTask],
        "history": [visibleHistory, futureOriginHistory]
    ]
    try JSONSerialization.data(withJSONObject: futureRoot).write(to: futureFile)
    let futureStore = StateStore(url: futureFile)
    let loaded = try futureStore.load()
    expect(loaded.preferences.target == 72, "state compatibility: known preference in a newer schema remains readable")
    expect(loaded.schedules.count == 1 && loaded.history.count == 2,
           "state compatibility: future enum rows are hidden without sacrificing readable neighbours (\(loaded.schedules.count)/\(loaded.history.count))")
    try futureStore.save(loaded)

    let savedFuture = try JSONSerialization.jsonObject(with: Data(contentsOf: futureFile)) as? [String: Any] ?? [:]
    expect(savedFuture["schemaVersion"] as? Int == 99, "state compatibility: a newer schema version is not downgraded or erased")
    expect((savedFuture["futureRoot"] as? [String: Any])?["shape"] as? String == "root-data",
           "state compatibility: unknown root keys survive re-encoding")
    let savedPreferences = savedFuture["preferences"] as? [String: Any] ?? [:]
    expect((savedPreferences["futureNestedPreference"] as? [String: Any])?["shape"] as? String == "preference-data",
           "state compatibility: unknown preference keys survive re-encoding")
    let savedSchedules = savedFuture["schedules"] as? [Any] ?? []
    expect(savedSchedules.count == 3, "state compatibility: future schedule rows survive re-encoding (\(savedSchedules.count))")
    let firstSchedule = savedSchedules.first as? [String: Any] ?? [:]
    expect((firstSchedule["futureScheduleField"] as? [String: Any])?["nested"] as? String == "schedule-data",
           "state compatibility: unknown fields inside readable schedule rows survive re-encoding")
    expect(savedSchedules.contains { ($0 as? [String: Any])?["action"] as? String == "futurePowerNap" },
           "state compatibility: an unknown future schedule action survives re-encoding")
    expect(savedSchedules.contains { ($0 as? [String: Any])?["repeatRule"] as? String == "hourly" },
           "state compatibility: an unknown future repeat rule survives re-encoding")
    let savedHistory = savedFuture["history"] as? [Any] ?? []
    expect(savedHistory.count == 2, "state compatibility: history rows survive re-encoding")
    expect(((savedHistory.first as? [String: Any])?["futureHistoryField"] as? [String: Any])?["nested"] as? String == "history-data",
           "state compatibility: unknown fields inside readable history rows survive re-encoding")
    expect(savedHistory.contains { ($0 as? [String: Any])?["titleOrigin"] as? String == "futureOrigin" },
           "state compatibility: an unknown future history enum value survives re-encoding")

    // Current documents gain an explicit schema marker once written, while reading a legacy
    // document without one remains the migration path.
    let currentFile = directory.appendingPathComponent("current-state.json")
    var current = SavedState()
    current.preferences.target = 81
    try StateStore(url: currentFile).save(current)
    let writtenCurrent = try JSONSerialization.jsonObject(with: Data(contentsOf: currentFile)) as? [String: Any] ?? [:]
    expect(writtenCurrent["schemaVersion"] as? Int == 1, "state compatibility: current writes declare schema version 1")

    // A truncated or otherwise unreadable live document must not be overwritten without a
    // byte-exact keep-aside copy. After that copy exists, saving valid current state may proceed.
    let corruptFile = directory.appendingPathComponent("state.json")
    let corruptBytes = Data(#"{"preferences":{"target":75"#.utf8)
    try corruptBytes.write(to: corruptFile)
    let corruptStore = StateStore(url: corruptFile)
    expect((try? corruptStore.load()) == nil, "state compatibility: truncated input is rejected as a readable document")
    var recovered = SavedState()
    recovered.preferences.target = 76
    try corruptStore.save(recovered)
    let sidecars = try FileManager.default.contentsOfDirectory(at: directory, includingPropertiesForKeys: nil)
        .filter { $0.lastPathComponent.hasPrefix("state.json.corrupt-") }
    expect(sidecars.count == 1, "state compatibility: unreadable state is kept aside exactly once (\(sidecars.count))")
    expect(sidecars.first.map { (try? Data(contentsOf: $0)) == corruptBytes } == true,
           "state compatibility: keep-aside bytes exactly match the unreadable original")
    expect((try? corruptStore.load().preferences.target) == 76,
           "state compatibility: valid state saves after unreadable bytes are kept aside")
    try corruptStore.save(try corruptStore.load())
    let laterSidecars = try FileManager.default.contentsOfDirectory(at: directory, includingPropertiesForKeys: nil)
        .filter { $0.lastPathComponent.hasPrefix("state.json.corrupt-") }
    expect(laterSidecars.count == 1, "state compatibility: a readable replacement is not quarantined again")
    let names = try FileManager.default.contentsOfDirectory(atPath: directory.path)
    expect(!names.contains { $0.contains(".tmp-") }, "state compatibility: durable writes leave no temporary files")
}
#endif
