import AppIntents

@available(macOS 14.0, *)
enum BatteryShortcutAction: String, AppEnum {
    case setLimit, topUp, pause, resume, discharge, calibration, lowPowerOn, lowPowerOff, highPowerOn, highPowerOff
    static var typeDisplayRepresentation = TypeDisplayRepresentation(name: "Battery action")
    static var caseDisplayRepresentations: [Self: DisplayRepresentation] = [
        .setLimit: "Set charge limit", .topUp: "Top up to 100%", .pause: "Pause charging", .resume: "Resume charging", .discharge: "Discharge to target", .calibration: "Start calibration", .lowPowerOn: "Enable Low Power Mode", .lowPowerOff: "Disable Low Power Mode", .highPowerOn: "Enable High Power Mode", .highPowerOff: "Disable High Power Mode"
    ]
}
@available(macOS 14.0, *)
struct BatteryCareIntent: AppIntent {
    static var title: LocalizedStringResource = "Control Battery"
    static var description = IntentDescription("Change a charge target, top up, discharge, calibrate, or control Low Power Mode with ChargeGarden.")
    static var openAppWhenRun = true
    @Parameter(title: "Action") var action: BatteryShortcutAction
    @Parameter(title: "Target percentage", default: 80, inclusiveRange: (20, 100)) var target: Int
    @MainActor func perform() async throws -> some IntentResult {
        let model = BatteryModel.shared
        await model.refresh()
        try await model.perform(.init(action: CareAction(rawValue: action.rawValue)!, target: target))
        model.log(AppText.ActionCopy.shortcutHistoryTitle(CareAction(rawValue: action.rawValue)!.title), AppText.ActionCopy.completed, success: true)
        await model.refresh()
        return .result()
    }
}
@available(macOS 14.0, *)
struct TopUpIntent: AppIntent {
    static var title: LocalizedStringResource = "Top Up Battery"
    static var description = IntentDescription("Charge to 100%, keep it there until unplugged, then restore the saved limit.")
    static var openAppWhenRun = true
    @MainActor func perform() async throws -> some IntentResult {
        let model = BatteryModel.shared; await model.refresh()
        try await model.perform(.init(action: .topUp)); await model.refresh()
        return .result()
    }
}
@available(macOS 14.0, *)
struct ChargeGardenShortcuts: AppShortcutsProvider {
    static var appShortcuts: [AppShortcut] {
        AppShortcut(intent: TopUpIntent(), phrases: ["Top up my battery with \(.applicationName)"], shortTitle: "Top Up Battery", systemImageName: "bolt.fill")
        AppShortcut(intent: BatteryCareIntent(), phrases: ["Control my battery with \(.applicationName)"], shortTitle: "Control Battery", systemImageName: "battery.75percent")
    }
}

@MainActor private func runBatteryShortcut(_ action: CareAction, target: Int = 80) async throws {
    let model = BatteryModel.shared
    await model.refresh(); try await model.perform(.init(action: action, target: target))
    model.log(AppText.ActionCopy.shortcutHistoryTitle(action.title), AppText.ActionCopy.completed, success: true); await model.refresh()
}
struct PauseChargingIntent: AppIntent {
    static var title: LocalizedStringResource = "Pause Charging"
    static var openAppWhenRun = true
    @MainActor func perform() async throws -> some IntentResult { try await runBatteryShortcut(.pause); return .result() }
}
struct SetChargeLimitIntent: AppIntent {
    static var title: LocalizedStringResource = "Set Charge Limit"
    static var openAppWhenRun = true
    @Parameter(title: "Percentage", default: 80, inclusiveRange: (20, 100)) var percentage: Int
    @MainActor func perform() async throws -> some IntentResult { try await runBatteryShortcut(.setLimit, target: percentage); return .result() }
}
struct StartCalibrationIntent: AppIntent {
    static var title: LocalizedStringResource = "Start Calibration Mode"
    static var openAppWhenRun = true
    @MainActor func perform() async throws -> some IntentResult { try await runBatteryShortcut(.calibration); return .result() }
}
struct StartDischargeIntent: AppIntent {
    static var title: LocalizedStringResource = "Start Discharge"
    static var openAppWhenRun = true
    @MainActor func perform() async throws -> some IntentResult {
        let model = BatteryModel.shared; await model.refresh()
        guard model.ready, let target = model.config["limit"] as? Int else { throw AutomationError.helperUnavailable }
        guard model.battery.physicalAdapter && target < model.battery.percent else { throw AutomationError.command(CopyText.tr("Discharge requires a connected adapter and a charge limit below the current battery level.")) }
        try await model.perform(.init(action: .discharge, target: target)); await model.refresh(); return .result()
    }
}
struct GetBatteryStateIntent: AppIntent {
    static var title: LocalizedStringResource = "Get State"
    @MainActor func perform() async throws -> some IntentResult & ReturnsValue<String> {
        // "Exit" when the helper isn't running, as the spec's state list allows.
        let model = BatteryModel.shared; await model.refresh()
        return .result(value: model.shortcutState)
    }
}
struct GetBatteryPercentageIntent: AppIntent {
    static var title: LocalizedStringResource = "Get Battery Percentage"
    @MainActor func perform() async throws -> some IntentResult & ReturnsValue<Int> {
        let battery = BatterySnapshot.read(); guard battery.available else { throw AutomationError.command(AppText.ActionCopy.noBatteryFound) }
        return .result(value: battery.percent)
    }
}
struct GetBatteryTemperatureIntent: AppIntent {
    static var title: LocalizedStringResource = "Get Temperature"
    @MainActor func perform() async throws -> some IntentResult & ReturnsValue<Double> {
        guard let temperature = BatterySnapshot.read().temperature else { throw AutomationError.command(CopyText.tr("Battery temperature is unavailable.")) }
        return .result(value: temperature)
    }
}
struct GetChargeLimitIntent: AppIntent {
    static var title: LocalizedStringResource = "Get Charge Limit"
    static var openAppWhenRun = true
    @MainActor func perform() async throws -> some IntentResult & ReturnsValue<Int> {
        let model = BatteryModel.shared; await model.refresh()
        guard model.ready, let target = model.config["limit"] as? Int else { throw AutomationError.helperUnavailable }
        return .result(value: target)
    }
}
enum MagSafeShortcutMode: String, AppEnum {
    case green, orange, orangeBlinking, off, automatic
    static var typeDisplayRepresentation = TypeDisplayRepresentation(name: "MagSafe LED")
    static var caseDisplayRepresentations: [Self: DisplayRepresentation] = [.green: "Green", .orange: "Orange", .orangeBlinking: "Orange (blinking)", .off: "Off", .automatic: "Automatic (follow ChargeGarden)"]
    var action: CareAction { [.green: .ledGreen, .orange: .ledOrange, .orangeBlinking: .ledBlink, .off: .ledOff, .automatic: .ledAutomatic][self]! }
}
/// Sets the LED colour until ChargeGarden's own colour would change (e.g. the limit is reached).
struct SetMagSafeLEDIntent: AppIntent {
    static var title: LocalizedStringResource = "Set MagSafe LED"
    static var description = IntentDescription("Show a colour on the MagSafe LED. It stays until the charging state changes, then the LED follows ChargeGarden again.")
    static var openAppWhenRun = true
    @Parameter(title: "Colour") var mode: MagSafeShortcutMode
    @MainActor func perform() async throws -> some IntentResult { try await runBatteryShortcut(mode.action); return .result() }
}
struct EnableLowPowerModeIntent: AppIntent {
    static var title: LocalizedStringResource = "Enable Low Power Mode"
    static var openAppWhenRun = true
    @MainActor func perform() async throws -> some IntentResult { try await runBatteryShortcut(.lowPowerOn); return .result() }
}
struct DisableLowPowerModeIntent: AppIntent {
    static var title: LocalizedStringResource = "Disable Low Power Mode"
    static var openAppWhenRun = true
    @MainActor func perform() async throws -> some IntentResult { try await runBatteryShortcut(.lowPowerOff); return .result() }
}
struct EnableHighPowerModeIntent: AppIntent {
    static var title: LocalizedStringResource = "Enable High Power Mode"
    static var openAppWhenRun = true
    @MainActor func perform() async throws -> some IntentResult { try await runBatteryShortcut(.highPowerOn); return .result() }
}
struct DisableHighPowerModeIntent: AppIntent {
    static var title: LocalizedStringResource = "Disable High Power Mode"
    static var openAppWhenRun = true
    @MainActor func perform() async throws -> some IntentResult { try await runBatteryShortcut(.highPowerOff); return .result() }
}
enum PowerShortcutPolicy: String, AppEnum {
    case never, always, battery, adapter
    static var typeDisplayRepresentation = TypeDisplayRepresentation(name: "Power Mode Policy")
    static var caseDisplayRepresentations: [Self: DisplayRepresentation] = [.never: "Never", .always: "Always", .battery: "Only on Battery", .adapter: "Only on Power Adapter"]
}
struct SetLowPowerModeIntent: AppIntent {
    static var title: LocalizedStringResource = "Set Low Power Mode"
    static var openAppWhenRun = true
    @Parameter(title: "When") var policy: PowerShortcutPolicy
    @MainActor func perform() async throws -> some IntentResult {
        let model = BatteryModel.shared; await model.refresh(); try await model.applyEnergyPolicy(policy.rawValue, high: false); await model.refresh(); return .result()
    }
}
struct SetHighPowerModeIntent: AppIntent {
    static var title: LocalizedStringResource = "Set High Power Mode"
    static var openAppWhenRun = true
    @Parameter(title: "When") var policy: PowerShortcutPolicy
    @MainActor func perform() async throws -> some IntentResult {
        let model = BatteryModel.shared; await model.refresh(); try await model.applyEnergyPolicy(policy.rawValue, high: true); await model.refresh(); return .result()
    }
}
