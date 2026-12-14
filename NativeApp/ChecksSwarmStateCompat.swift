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

    // Wrongly typed future values are tolerated field by field, but the original value must
    // remain on disk while the user has not replaced that setting. The same rule applies when a
    // future schema changes an entire section container away from the shape this build knows.
    let incompatibleFile = directory.appendingPathComponent("incompatible-values.json")
    let futureTarget: [String: Any] = ["minimum": 70, "maximum": 90]
    let futureScheduleContainer: [String: Any] = ["format": 2, "items": [["future": "schedule"]]]
    try JSONSerialization.data(withJSONObject: [
        "schemaVersion": 100,
        "preferences": ["target": futureTarget, "iconStyle": "status"],
        "schedules": futureScheduleContainer,
        "history": "future-history-container"
    ]).write(to: incompatibleFile)
    let incompatibleStore = StateStore(url: incompatibleFile)
    let incompatibleLoaded = try incompatibleStore.load()
    expect(incompatibleLoaded.preferences.target == Preferences().target && incompatibleLoaded.schedules.isEmpty && incompatibleLoaded.history.isEmpty,
           "state compatibility: wrongly typed values fall back locally instead of rejecting the document")
    try incompatibleStore.save(incompatibleLoaded)
    let incompatibleSaved = try JSONSerialization.jsonObject(with: Data(contentsOf: incompatibleFile)) as? [String: Any] ?? [:]
    expect(stateCompatJSONEqual((incompatibleSaved["preferences"] as? [String: Any])?["target"], futureTarget),
           "state compatibility: an unchanged incompatible preference value survives re-encoding")
    expect(stateCompatJSONEqual(incompatibleSaved["schedules"], futureScheduleContainer),
           "state compatibility: an unchanged future schedule container survives re-encoding")
    expect(incompatibleSaved["history"] as? String == "future-history-container",
           "state compatibility: an unchanged future history container survives re-encoding")

    let incompatiblePreferencesFile = directory.appendingPathComponent("incompatible-preferences.json")
    let futurePreferencesContainer: [Any] = [["target": 71]]
    try JSONSerialization.data(withJSONObject: ["preferences": futurePreferencesContainer, "schedules": [], "history": []]).write(to: incompatiblePreferencesFile)
    let incompatiblePreferencesStore = StateStore(url: incompatiblePreferencesFile)
    try incompatiblePreferencesStore.save(try incompatiblePreferencesStore.load())
    let savedPreferenceContainer = (try JSONSerialization.jsonObject(with: Data(contentsOf: incompatiblePreferencesFile)) as? [String: Any])?["preferences"]
    expect(stateCompatJSONEqual(savedPreferenceContainer, futurePreferencesContainer),
           "state compatibility: an unchanged incompatible preferences container survives re-encoding")

    // Editing the readable part of a future section must not silently discard the incompatible
    // original container. It moves aside as explicit preservation metadata while the current edit
    // becomes the live section.
    var editedIncompatible = incompatibleLoaded
    editedIncompatible.schedules = [task]
    try incompatibleStore.save(editedIncompatible)
    let editedRoot = try JSONSerialization.jsonObject(with: Data(contentsOf: incompatibleFile)) as? [String: Any] ?? [:]
    let movedAside = editedRoot["chargegardenPreservedContainers"] as? [String: Any] ?? [:]
    expect((editedRoot["schedules"] as? [Any])?.count == 1 && stateCompatJSONEqual(movedAside["schedules"], futureScheduleContainer),
           "state compatibility: editing schedules moves the incompatible original container aside instead of dropping it")

    var editedPreferences = try incompatiblePreferencesStore.load()
    editedPreferences.preferences.target = 73
    try incompatiblePreferencesStore.save(editedPreferences)
    let editedPreferencesRoot = try JSONSerialization.jsonObject(with: Data(contentsOf: incompatiblePreferencesFile)) as? [String: Any] ?? [:]
    let movedPreferences = editedPreferencesRoot["chargegardenPreservedContainers"] as? [String: Any] ?? [:]
    expect((editedPreferencesRoot["preferences"] as? [String: Any])?["target"] as? Int == 73 && stateCompatJSONEqual(movedPreferences["preferences"], futurePreferencesContainer),
           "state compatibility: editing preferences moves the incompatible original container aside instead of dropping it")

    // Reset Settings is deliberately destructive for preference data. The byte backup keeps the
    // future/legacy keys, but they must not resurrect in the replacement settings file.
    let resetFile = directory.appendingPathComponent("reset-preservation.json")
    try JSONSerialization.data(withJSONObject: [
        "preferences": ["target": 70, "keepAwake": true, "futureNestedPreference": ["shape": "reset-me"]],
        "schedules": [], "history": []
    ]).write(to: resetFile)
    let resetModel = BatteryModel(backend: SwarmIntentBackend(), store: StateStore(url: resetFile), startPolling: false,
                                  expectedHelperRelease: nil, batteryReader: { BatterySnapshot() }, now: { Date() },
                                  dailyStats: DailyStatsStore(url: directory.appendingPathComponent("reset-daily.json")))
    resetModel.resetSettings()
    let resetRoot = try JSONSerialization.jsonObject(with: Data(contentsOf: resetFile)) as? [String: Any] ?? [:]
    let resetPreferences = resetRoot["preferences"] as? [String: Any] ?? [:]
    let resetBackup = try Data(contentsOf: resetFile.appendingPathExtension("before-reset"))
    let resetBackupRoot = try JSONSerialization.jsonObject(with: resetBackup) as? [String: Any] ?? [:]
    let resetBackupPreferences = resetBackupRoot["preferences"] as? [String: Any] ?? [:]
    expect(resetPreferences["keepAwake"] == nil && resetPreferences["futureNestedPreference"] == nil
           && resetBackupPreferences["keepAwake"] as? Bool == true,
           "state compatibility: Reset Settings clears preserved preference data while the backup retains it")

    // Permissions survive atomic replacement, and quarantined damage inherits the damaged file's
    // permissions rather than becoming more readable than the original.
    let permissionFile = directory.appendingPathComponent("permission-state.json")
    try JSONSerialization.data(withJSONObject: ["preferences": ["target": 71], "schedules": [], "history": []]).write(to: permissionFile)
    try FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: permissionFile.path)
    let permissionStore = StateStore(url: permissionFile)
    try permissionStore.save(try permissionStore.load())
    let liveMode = (try FileManager.default.attributesOfItem(atPath: permissionFile.path)[.posixPermissions] as? NSNumber)?.intValue
    expect(liveMode == 0o600, "state compatibility: atomic replacement preserves the live file permissions")
    let protectedCorrupt = directory.appendingPathComponent("protected-corrupt.json")
    try Data(#"{"preferences":"#.utf8).write(to: protectedCorrupt)
    try FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: protectedCorrupt.path)
    try StateStore(url: protectedCorrupt).save(SavedState())
    let protectedSidecar = try FileManager.default.contentsOfDirectory(at: directory, includingPropertiesForKeys: nil)
        .first { $0.lastPathComponent.hasPrefix("protected-corrupt.json.corrupt-") }
    var sidecarMode: Int?
    if let protectedSidecar {
        sidecarMode = (try FileManager.default.attributesOfItem(atPath: protectedSidecar.path)[.posixPermissions] as? NSNumber)?.intValue
    }
    expect(sidecarMode == 0o600, "state compatibility: a keep-aside copy preserves the damaged file permissions")

    // Duplicate row identifiers are invalid but possible in a foreign file. Occurrence order must
    // not merge or overwrite their different unknown fields.
    let duplicateFile = directory.appendingPathComponent("duplicate-row-ids.json")
    let duplicateID = UUID().uuidString
    var duplicateA = try object(task)
    duplicateA["id"] = duplicateID; duplicateA["name"] = "Duplicate A"; duplicateA["futureConflict"] = "A"
    var duplicateB = try object(task)
    duplicateB["id"] = duplicateID; duplicateB["name"] = "Duplicate B"; duplicateB["futureConflict"] = "B"
    try JSONSerialization.data(withJSONObject: ["preferences": [:], "schedules": [duplicateA, duplicateB], "history": []]).write(to: duplicateFile)
    let duplicateStore = StateStore(url: duplicateFile)
    try duplicateStore.save(try duplicateStore.load())
    let duplicateRows = ((try JSONSerialization.jsonObject(with: Data(contentsOf: duplicateFile)) as? [String: Any])?["schedules"] as? [[String: Any]]) ?? []
    expect(duplicateRows.count == 2 && duplicateRows.first?["futureConflict"] as? String == "A" && duplicateRows.dropFirst().first?["futureConflict"] as? String == "B",
           "state compatibility: duplicate row identities keep occurrence-specific unknown fields")

    // Malformed or old schema markers are normalized to the current marker rather than making the
    // document unreadable; only a newer integer marker is preserved as future data.
    for (index, marker) in ([-1, 0, 1, 1.5, "2"] as [Any]).enumerated() {
        let file = directory.appendingPathComponent("schema-\(index).json")
        try JSONSerialization.data(withJSONObject: ["schemaVersion": marker, "preferences": [:], "schedules": [], "history": []]).write(to: file)
        let store = StateStore(url: file)
        try store.save(try store.load())
        let root = try JSONSerialization.jsonObject(with: Data(contentsOf: file)) as? [String: Any] ?? [:]
        expect(root["schemaVersion"] as? Int == StateStore.currentSchemaVersion,
               "state compatibility: schema marker \(marker) is normalized on rewrite")
    }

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

    let emptyFile = directory.appendingPathComponent("empty-state.json")
    try Data().write(to: emptyFile)
    let emptyStore = StateStore(url: emptyFile)
    var emptyRecovered = SavedState()
    emptyRecovered.preferences.target = 78
    do {
        try emptyStore.save(emptyRecovered)
        expect((try? emptyStore.load().preferences.target) == 78,
               "state compatibility: an empty damaged file is recoverable after keep-aside")
    } catch {
        expect(false, "state compatibility: an empty damaged file is recoverable after keep-aside — \(error)")
    }
    let emptySidecars = try FileManager.default.contentsOfDirectory(at: directory, includingPropertiesForKeys: nil)
        .filter { $0.lastPathComponent.hasPrefix("empty-state.json.corrupt-") }
    expect(emptySidecars.count == 1 && emptySidecars.first.map { (try? Data(contentsOf: $0)) == Data() } == true,
           "state compatibility: even zero damaged bytes get exactly one keep-aside copy")
    let names = try FileManager.default.contentsOfDirectory(atPath: directory.path)
    expect(!names.contains { $0.contains(".tmp-") }, "state compatibility: durable writes leave no temporary files")
}

private func stateCompatJSONObject<T: Encodable>(_ value: T) throws -> [String: Any] {
    guard let object = (try JSONSerialization.jsonObject(with: JSONEncoder().encode(value))) as? [String: Any] else {
        throw AutomationError.command("state compatibility fixture did not encode as an object")
    }
    return object
}

private func stateCompatJSONEqual(_ lhs: Any?, _ rhs: Any?) -> Bool {
    if lhs == nil && rhs == nil { return true }
    if lhs is NSNull && rhs is NSNull { return true }
    guard let lhs, let rhs else { return false }
    if let left = lhs as? String { return left == rhs as? String }
    if let left = lhs as? [String: Any], let right = rhs as? [String: Any] {
        return left.count == right.count && left.allSatisfy { key, value in stateCompatJSONEqual(value, right[key]) }
    }
    if let left = lhs as? [Any], let right = rhs as? [Any] {
        return left.count == right.count && zip(left, right).allSatisfy { stateCompatJSONEqual($0, $1) }
    }
    if let left = lhs as? NSNumber, let right = rhs as? NSNumber {
        return CFGetTypeID(left) == CFGetTypeID(right) && left == right
    }
    return false
}

@MainActor func swarmStateHistoricalMigrationChecks() throws {
    let directory = FileManager.default.temporaryDirectory.appendingPathComponent("cg-swarm-state-history-\(UUID().uuidString)")
    try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
    defer { try? FileManager.default.removeItem(at: directory) }

    let formats: [(name: String, commit: String, keys: String)] = [
        ("format-1", "3ee91cd", "target,iconStyle,menuPercentage,menuHardware,menuTemperature,menuWatts,showFlow,showSpecs,showActivity,compact,theme,accent,temperatureFahrenheit,stopOnQuit,perUserLimits,keepAwake,keepDisplayAwake,activityThreshold,includeBackground,widgetOrder,hiddenWidgets,menuItems,menuItemIcons,menuSpacing,updateInterval,rightClickAction,lowPowerTint,showDockIcon,restoreWindowLayout,showOnStartup,reduceTransparency,popupAnimation,allowBelow80,muteDuringDisplaySleep,lockWhenLidClosed,sleepBatteryThreshold,sleepOnUnplug,manualSleepDurationMinutes,graphMinutes,remainingAverageMinutes,backgroundDashboardUpdates,energyUsageThreshold,compactPowerMode,specificationFields,onboardingCompleted,showOnboardingAfterReset,popoverPreset,systemNotifications"),
        ("format-2", "f7578df", "target,iconStyle,menuPercentage,menuHardware,menuTemperature,menuWatts,showFlow,showSpecs,showActivity,compact,theme,accent,temperatureFahrenheit,stopOnQuit,perUserLimits,pausedForQuit,keepAwake,keepDisplayAwake,activityThreshold,includeBackground,widgetOrder,hiddenWidgets,menuItems,menuItemIcons,menuSpacing,updateInterval,rightClickAction,lowPowerTint,showDockIcon,restoreWindowLayout,showOnStartup,reduceTransparency,popupAnimation,allowBelow80,muteDuringDisplaySleep,lockWhenLidClosed,sleepBatteryThreshold,sleepOnUnplug,manualSleepDurationMinutes,graphMinutes,remainingAverageMinutes,backgroundDashboardUpdates,energyUsageThreshold,compactPowerMode,specificationFields,onboardingCompleted,showOnboardingAfterReset,popoverPreset,systemNotifications"),
        ("format-3", "4d2246f", "target,iconStyle,menuPercentage,menuHardware,menuTemperature,menuWatts,showFlow,showSpecs,showActivity,compact,theme,accent,temperatureFahrenheit,stopOnQuit,perUserLimits,pausedForQuit,keepAwake,keepDisplayAwake,activityThreshold,includeBackground,widgetOrder,hiddenWidgets,menuItems,menuItemIcons,hiddenItemIcons,menuSpacing,updateInterval,rightClickAction,lowPowerTint,showDockIcon,restoreWindowLayout,showOnStartup,reduceTransparency,popupAnimation,allowBelow80,muteDuringDisplaySleep,lockWhenLidClosed,sleepBatteryThreshold,sleepOnUnplug,manualSleepDurationMinutes,graphMinutes,remainingAverageMinutes,backgroundDashboardUpdates,energyUsageThreshold,compactPowerMode,specificationFields,onboardingCompleted,showOnboardingAfterReset,popoverPreset,popoverWidgets,popoverShowPercentage,systemNotifications"),
        ("format-4", "af2fd1f", "target,iconStyle,menuPercentage,menuHardware,menuTemperature,menuWatts,showFlow,showSpecs,showActivity,compact,theme,accent,temperatureFahrenheit,stopOnQuit,perUserLimits,pausedForQuit,keepDisplayAwake,activityThreshold,includeBackground,widgetOrder,hiddenWidgets,menuItems,menuItemIcons,hiddenItemIcons,menuSpacing,updateInterval,rightClickAction,lowPowerTint,showDockIcon,restoreWindowLayout,showOnStartup,reduceTransparency,popupAnimation,allowBelow80,muteDuringDisplaySleep,lockWhenLidClosed,sleepBatteryThreshold,sleepOnUnplug,manualSleepDurationMinutes,graphMinutes,remainingAverageMinutes,backgroundDashboardUpdates,energyUsageThreshold,compactPowerMode,specificationFields,onboardingCompleted,showOnboardingAfterReset,popoverPreset,popoverWidgets,popoverShowPercentage,systemNotifications"),
        ("format-5", "e3f087e", "target,iconStyle,menuPercentage,menuHardware,menuTemperature,menuWatts,showFlow,showSpecs,showActivity,compact,theme,accent,temperatureFahrenheit,stopOnQuit,perUserLimits,pausedForQuit,keepDisplayAwake,activityThreshold,includeBackground,widgetOrder,hiddenWidgets,menuItems,menuItemIcons,hiddenItemIcons,menuSpacing,updateInterval,rightClickAction,lowPowerTint,showDockIcon,restoreWindowLayout,showOnStartup,reduceTransparency,popupAnimation,allowBelow80,muteDuringDisplaySleep,lockWhenLidClosed,sleepBatteryThreshold,sleepOnUnplug,magSafeIndicate,manualSleepDurationMinutes,graphMinutes,remainingAverageMinutes,backgroundDashboardUpdates,energyUsageThreshold,compactPowerMode,specificationFields,onboardingCompleted,showOnboardingAfterReset,popoverPreset,popoverWidgets,popoverShowPercentage,systemNotifications"),
        ("format-6", "b2d7d1f", "target,iconStyle,menuPercentage,menuHardware,menuTemperature,menuWatts,showFlow,showSpecs,showActivity,compact,theme,accent,temperatureFahrenheit,stopOnQuit,perUserLimits,pausedForQuit,keepDisplayAwake,activityThreshold,includeBackground,widgetOrder,hiddenWidgets,menuItems,menuItemIcons,hiddenItemIcons,menuSpacing,updateInterval,rightClickAction,lowPowerTint,showDockIcon,restoreWindowLayout,showOnStartup,reduceTransparency,popupAnimation,allowBelow80,muteDuringDisplaySleep,lockWhenLidClosed,sleepBatteryThreshold,sleepOnUnplug,magSafeIndicate,manualSleepDurationMinutes,graphMinutes,remainingAverageMinutes,backgroundDashboardUpdates,energyUsageThreshold,compactPowerMode,specificationFields,onboardingCompleted,showOnboardingAfterReset,popoverPreset,popoverWidgets,popoverShowPercentage,systemNotifications,urlActionAllowlist"),
        ("format-7", "14c1b32", "target,iconStyle,menuPercentage,menuHardware,menuTemperature,menuWatts,showFlow,showSpecs,showActivity,compact,theme,accent,temperatureFahrenheit,stopOnQuit,perUserLimits,pausedForQuit,keepDisplayAwake,activityThreshold,includeBackground,widgetOrder,hiddenWidgets,menuItems,menuItemIcons,hiddenItemIcons,menuSpacing,separateMenuItems,updateInterval,rightClickAction,lowPowerTint,showDockIcon,restoreWindowLayout,showOnStartup,reduceTransparency,popupAnimation,allowBelow80,muteDuringDisplaySleep,lockWhenLidClosed,sleepBatteryThreshold,sleepOnUnplug,magSafeIndicate,manualSleepDurationMinutes,graphMinutes,remainingAverageMinutes,backgroundDashboardUpdates,energyUsageThreshold,compactPowerMode,specificationFields,onboardingCompleted,showOnboardingAfterReset,popoverPreset,popoverWidgets,popoverShowPercentage,systemNotifications,urlActionAllowlist"),
        ("format-8", "db1eba1", "target,iconStyle,menuPercentage,menuHardware,menuTemperature,menuWatts,showFlow,showSpecs,showActivity,compact,theme,accent,temperatureFahrenheit,stopOnQuit,perUserLimits,pausedForQuit,keepDisplayAwake,activityThreshold,includeBackground,widgetOrder,hiddenWidgets,menuItems,menuItemIcons,hiddenItemIcons,menuSpacing,separateMenuItems,updateInterval,rightClickAction,lowPowerTint,showDockIcon,restoreWindowLayout,showOnStartup,reduceTransparency,popupAnimation,allowBelow80,muteDuringDisplaySleep,lockWhenLidClosed,sleepBatteryThreshold,sleepOnUnplug,magSafeIndicate,manualSleepDurationMinutes,graphMinutes,remainingAverageMinutes,backgroundDashboardUpdates,energyUsageThreshold,compactPowerMode,specificationFields,onboardingCompleted,showOnboardingAfterReset,popoverPreset,popoverWidgets,popoverShowPercentage,systemNotifications"),
        ("format-9", "29b62da", "target,iconStyle,compact,theme,accent,temperatureFahrenheit,stopOnQuit,perUserLimits,pausedForQuit,keepDisplayAwake,includeBackground,widgetOrder,hiddenWidgets,menuItems,menuItemIcons,hiddenItemIcons,menuSpacing,separateMenuItems,updateInterval,rightClickAction,lowPowerTint,showDockIcon,restoreWindowLayout,showOnStartup,reduceTransparency,popupAnimation,allowBelow80,muteDuringDisplaySleep,lockWhenLidClosed,sleepBatteryThreshold,sleepOnUnplug,magSafeIndicate,manualSleepDurationMinutes,graphMinutes,remainingAverageMinutes,backgroundDashboardUpdates,energyUsageThreshold,compactPowerMode,specificationFields,onboardingCompleted,showOnboardingAfterReset,popoverPreset,popoverWidgets,popoverShowPercentage,systemNotifications"),
        ("format-10", "115509e", "target,iconStyle,compact,theme,accent,temperatureFahrenheit,stopOnQuit,perUserLimits,pausedForQuit,keepDisplayAwake,includeBackground,widgetOrder,hiddenWidgets,menuItems,hiddenItemIcons,menuSpacing,separateMenuItems,updateInterval,rightClickAction,lowPowerTint,showDockIcon,restoreWindowLayout,showOnStartup,reduceTransparency,popupAnimation,allowBelow80,muteDuringDisplaySleep,lockWhenLidClosed,sleepBatteryThreshold,sleepOnUnplug,magSafeIndicate,manualSleepDurationMinutes,graphMinutes,remainingAverageMinutes,backgroundDashboardUpdates,energyUsageThreshold,compactPowerMode,specificationFields,onboardingCompleted,showOnboardingAfterReset,popoverPreset,popoverWidgets,popoverShowPercentage,systemNotifications"),
        ("format-11", "59d9c50", "target,iconStyle,theme,accent,temperatureFahrenheit,stopOnQuit,perUserLimits,pausedForQuit,keepDisplayAwake,includeBackground,widgetOrder,hiddenWidgets,menuItems,hiddenItemIcons,menuSpacing,separateMenuItems,updateInterval,rightClickAction,lowPowerTint,showDockIcon,restoreWindowLayout,showOnStartup,reduceTransparency,popupAnimation,allowBelow80,muteDuringDisplaySleep,lockWhenLidClosed,sleepBatteryThreshold,sleepOnUnplug,magSafeIndicate,manualSleepDurationMinutes,graphMinutes,remainingAverageMinutes,backgroundDashboardUpdates,energyUsageThreshold,compactPowerMode,specificationFields,onboardingCompleted,showOnboardingAfterReset,popoverWidgets,popoverShowPercentage,systemNotifications"),
        ("format-12", "eae0ccc", "target,iconStyle,theme,accent,temperatureFahrenheit,copyLanguage,stopOnQuit,perUserLimits,pausedForQuit,keepDisplayAwake,includeBackground,widgetOrder,hiddenWidgets,menuItems,hiddenItemIcons,menuSpacing,separateMenuItems,updateInterval,rightClickAction,lowPowerTint,showDockIcon,restoreWindowLayout,showOnStartup,reduceTransparency,popupAnimation,allowBelow80,muteDuringDisplaySleep,lockWhenLidClosed,sleepBatteryThreshold,sleepOnUnplug,magSafeIndicate,manualSleepDurationMinutes,graphMinutes,remainingAverageMinutes,backgroundDashboardUpdates,energyUsageThreshold,compactPowerMode,specificationFields,onboardingCompleted,showOnboardingAfterReset,popoverWidgets,popoverShowPercentage,systemNotifications"),
    ]
    expect(formats.count == 12, "state migration history: all 12 unique first-parent preference formats are represented")

    let sentinel: [String: Any] = [
        "target": 67, "iconStyle": "status", "menuPercentage": false, "menuHardware": true,
        "menuTemperature": true, "menuWatts": false, "showFlow": false, "showSpecs": true,
        "showActivity": false, "compact": true, "theme": "light", "accent": "purple",
        "temperatureFahrenheit": true, "copyLanguage": "portuguese", "stopOnQuit": true,
        "perUserLimits": false, "pausedForQuit": true, "keepAwake": true, "keepDisplayAwake": true,
        "activityThreshold": 12.0, "includeBackground": true,
        "widgetOrder": ["specs", "health", "adapter", "flow"], "hiddenWidgets": ["activity"],
        "menuItems": ["percentage", "temperature"], "menuItemIcons": ["percentage"],
        "hiddenItemIcons": ["temperature"], "menuSpacing": 7.5, "separateMenuItems": true,
        "updateInterval": 12.5, "rightClickAction": "context", "lowPowerTint": false,
        "showDockIcon": false, "restoreWindowLayout": false, "showOnStartup": false,
        "reduceTransparency": true, "popupAnimation": false, "allowBelow80": false,
        "muteDuringDisplaySleep": true, "lockWhenLidClosed": true, "sleepBatteryThreshold": 33,
        "sleepOnUnplug": true, "magSafeIndicate": true, "manualSleepDurationMinutes": 45,
        "graphMinutes": 120, "remainingAverageMinutes": 30, "backgroundDashboardUpdates": false,
        "energyUsageThreshold": "high", "compactPowerMode": true,
        "specificationFields": ["cycles", "health"], "onboardingCompleted": true,
        "showOnboardingAfterReset": false, "popoverPreset": "health",
        "popoverWidgets": ["status", "specs"], "popoverShowPercentage": false,
        "systemNotifications": false,
        "urlActionAllowlist": ["alwaysAllowedActions": ["topUp"]]
    ]
    let actionsByFormat: [[String]] = [
        ["setLimit", "topUp", "pause", "resume", "discharge", "calibration", "lowPowerOn", "lowPowerOff", "highPowerOn", "highPowerOff"],
        ["setLimit", "topUp", "pause", "resume", "discharge", "calibration", "lowPowerOn", "lowPowerOff", "highPowerOn", "highPowerOff", "stopCharging"],
        ["setLimit", "topUp", "pause", "resume", "discharge", "calibration", "lowPowerOn", "lowPowerOff", "highPowerOn", "highPowerOff", "stopCharging"],
        ["setLimit", "topUp", "pause", "resume", "discharge", "calibration", "lowPowerOn", "lowPowerOff", "highPowerOn", "highPowerOff", "stopCharging"],
        ["setLimit", "topUp", "pause", "resume", "discharge", "calibration", "lowPowerOn", "lowPowerOff", "highPowerOn", "highPowerOff", "stopCharging", "ledGreen", "ledOrange", "ledBlink", "ledOff", "ledAutomatic"],
        ["setLimit", "topUp", "pause", "resume", "discharge", "calibration", "lowPowerOn", "lowPowerOff", "highPowerOn", "highPowerOff", "stopCharging", "ledGreen", "ledOrange", "ledBlink", "ledOff", "ledAutomatic"],
        ["setLimit", "topUp", "pause", "resume", "discharge", "calibration", "lowPowerOn", "lowPowerOff", "highPowerOn", "highPowerOff", "stopCharging", "ledGreen", "ledOrange", "ledBlink", "ledOff", "ledAutomatic"],
        ["setLimit", "topUp", "pause", "resume", "discharge", "calibration", "lowPowerOn", "lowPowerOff", "highPowerOn", "highPowerOff", "stopCharging", "ledGreen", "ledOrange", "ledBlink", "ledOff", "ledAutomatic"],
        ["setLimit", "topUp", "pause", "resume", "discharge", "calibration", "lowPowerOn", "lowPowerOff", "highPowerOn", "highPowerOff", "stopCharging", "ledGreen", "ledOrange", "ledBlink", "ledOff", "ledAutomatic"],
        ["setLimit", "topUp", "pause", "resume", "discharge", "calibration", "lowPowerOn", "lowPowerOff", "highPowerOn", "highPowerOff", "stopCharging", "ledGreen", "ledOrange", "ledBlink", "ledOff", "ledAutomatic"],
        ["setLimit", "topUp", "pause", "resume", "discharge", "calibration", "lowPowerOn", "lowPowerOff", "highPowerOn", "highPowerOff", "stopCharging", "ledGreen", "ledOrange", "ledBlink", "ledOff", "ledAutomatic"],
        ["setLimit", "topUp", "pause", "resume", "discharge", "calibration", "lowPowerOn", "lowPowerOff", "highPowerOn", "highPowerOff", "stopCharging", "ledGreen", "ledOrange", "ledBlink", "ledOff", "ledAutomatic"]
    ]
    guard let currentDefaults = (try JSONSerialization.jsonObject(with: JSONEncoder().encode(Preferences()))) as? [String: Any] else {
        expect(false, "state migration history: current defaults encode"); return
    }

    for (formatIndex, format) in formats.enumerated() {
        let names = format.keys.split(separator: ",").map(String.init)
        var preferences: [String: Any] = [:]
        for name in names {
            guard let value = sentinel[name] else {
                expect(false, "state migration history: sentinel covers \(name) in \(format.name)"); continue
            }
            preferences[name] = value
        }
        var scheduleRows: [Any] = []
        for action in actionsByFormat[formatIndex] {
            var task = ScheduledTask()
            task.name = "Historical " + action
            task.action = CareAction(rawValue: action) ?? .setLimit
            task.target = 68
            var row = try stateCompatJSONObject(task)
            row["action"] = action
            scheduleRows.append(row)
        }
        let legacyHistory: [String: Any] = [
            "id": UUID().uuidString, "date": 790_000_000.0,
            "title": "Historical action", "result": "Done", "success": true
        ]
        let document: [String: Any] = ["preferences": preferences, "schedules": scheduleRows, "history": [legacyHistory]]
        let file = directory.appendingPathComponent(format.name + ".json")
        try JSONSerialization.data(withJSONObject: document).write(to: file)
        let store = StateStore(url: file)
        let migrated: SavedState
        do { migrated = try store.load() } catch {
            expect(false, "state migration history: \(format.name) (\(format.commit)) remains readable — \(error)"); continue
        }
        let migratedObject = try stateCompatJSONObject(migrated.preferences)
        for name in names where currentDefaults[name] != nil {
            var expected = sentinel[name]
            if name == "widgetOrder" { expected = ["specs", "health", "healthGauge", "adapter", "flow"] }
            expect(stateCompatJSONEqual(migratedObject[name], expected),
                   "state migration history: \(format.name) preserves current setting \(name) (got \(String(describing: migratedObject[name])))")
        }
        expect(migrated.schedules.count == scheduleRows.count && Set(migrated.schedules.map(\.action.rawValue)) == Set(actionsByFormat[formatIndex]),
               "state migration history: \(format.name) preserves every historical schedule action")
        expect(migrated.history.count == 1 && migrated.history.first?.title == "Historical action" && migrated.history.first?.titleOrigin == nil,
               "state migration history: \(format.name) preserves legacy history without inventing provenance")

        try store.save(migrated)
        let raw = (try JSONSerialization.jsonObject(with: Data(contentsOf: file))) as? [String: Any] ?? [:]
        let rawPreferences = raw["preferences"] as? [String: Any] ?? [:]
        for name in names where name != "urlActionAllowlist" {
            expect(rawPreferences[name] != nil, "state migration history: \(format.name) does not lose setting bytes for \(name)")
        }
        if names.contains("urlActionAllowlist") {
            expect(rawPreferences["urlActionAllowlist"] == nil,
                   "state migration history: \(format.name) retires persisted URL grants instead of preserving a confirmation bypass")
        }
    }

    // Legacy rows predate provenance; rows written after provenance keep it. Both forms migrate losslessly.
    var currentHistory = TaskHistory(title: "Provenance action", result: "Done", success: true, titleOrigin: .user)
    currentHistory.id = UUID(uuidString: "00000000-0000-0000-0000-000000000001") ?? currentHistory.id
    let provenanceFile = directory.appendingPathComponent("provenance.json")
    try JSONSerialization.data(withJSONObject: ["preferences": [:], "schedules": [], "history": [try stateCompatJSONObject(currentHistory)]]).write(to: provenanceFile)
    let provenanceState = try StateStore(url: provenanceFile).load()
    expect(provenanceState.history.first?.titleOrigin == .user, "state migration history: current history provenance survives")
}

#endif
