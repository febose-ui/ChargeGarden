import SwiftUI
import Charts
import AppKit

struct ManualSleepWidget: View, Equatable {
    /// Not observed: ordinary battery movement cannot alter sleep control. Immutable inputs cover
    /// the manual-sleep state/deadline, helper availability, restore preferences and copy language.
    /// The active countdown uses `Text(_, style: .timer)`, which keeps itself live inside a
    /// skipped parent body rather than relying on model republishes.
    let model: BatteryModel
    private let manualActive: Bool
    private let manualUntilText: String?
    private let helperReady: Bool
    private let busy: Bool
    private let restorePercent: Int
    private let restoreOnUnplug: Bool
    private let copyLanguage: String
    @State private var customMinutes = 90

    init(model: BatteryModel) {
        self.model = model
        manualActive = model.careValues["manualSleep"] as? Bool ?? false
        manualUntilText = model.careValues["manualUntil"] as? String
        helperReady = model.gardenReady
        busy = model.busy
        restorePercent = model.state.preferences.sleepBatteryThreshold
        restoreOnUnplug = model.state.preferences.sleepOnUnplug
        copyLanguage = model.state.preferences.copyLanguage
    }

    static func == (lhs: Self, rhs: Self) -> Bool {
        lhs.manualActive == rhs.manualActive && lhs.manualUntilText == rhs.manualUntilText &&
        lhs.helperReady == rhs.helperReady && lhs.busy == rhs.busy &&
        lhs.restorePercent == rhs.restorePercent && lhs.restoreOnUnplug == rhs.restoreOnUnplug &&
        lhs.copyLanguage == rhs.copyLanguage
    }
    @State private var choosingCustom = false
    var until: Date? {
        guard let manualUntilText, let date = Date.goJSON(manualUntilText), date.timeIntervalSince1970 > 0 else { return nil }
        return date
    }
    var body: some View {
        CareCard(title: AppText.WidgetManualSleep.sleepControl, symbol: manualActive ? "cup.and.saucer.fill" : "moon") {
            HStack(alignment: .firstTextBaseline) {
                VStack(alignment: .leading, spacing: DS.Space.xxs) {
                    Text(manualActive ? AppText.WidgetManualSleep.preventingSleep : AppText.WidgetManualSleep.sleep).dsFont(style: .title3, weight: .semibold)
                    if manualActive {
                        if let until { AppText.WidgetManualSleep.timeLeft(until: until).dsFont(style: .caption).monospacedDigit().foregroundStyle(.secondary) }
                        else { Text(AppText.WidgetManualSleep.untilYouStopIt).dsFont(style: .caption).foregroundStyle(.secondary) }
                    } else { Text(AppText.WidgetManualSleep.yourMacSleepsNormally).dsFont(style: .caption).foregroundStyle(.secondary) }
                }
                Spacer()
                if manualActive { Button(AppText.Common.stop) { Task { await model.manualSleep(false) } }.disabled(!helperReady || busy) }
                else {
                    ScaledMenuButton(title: AppText.WidgetManualSleep.prevent) {
                        ForEach([30, 60, 180], id: \.self) { minutes in Button(DisplayFormat.spokenDuration(minutes: minutes)) { start(minutes) } }
                        Button(AppText.WidgetManualSleep.indefinitely) { start(0) }
                        Divider(); Button(AppText.WidgetManualSleep.custom) { choosingCustom = true }
                    }.disabled(!helperReady || busy)
                }
            }
            Text(AppText.WidgetManualSleep.sleepReturns(at: restorePercent, unplug: restoreOnUnplug)).dsFont(style: .caption2).foregroundStyle(.secondary)
        }
        .popover(isPresented: $choosingCustom) {
            VStack(alignment: .leading, spacing: DS.Space.m) {
                Text(AppText.WidgetManualSleep.preventSleepFor).dsFont(style: .headline)
                ScaledStepper(title: AppText.WidgetManualSleep.customDuration(minutes: customMinutes), value: $customMinutes, range: 5...1440, step: 5)
                HStack { Spacer(); Button(AppText.Common.cancel) { choosingCustom = false }; Button(AppText.WidgetManualSleep.start) { choosingCustom = false; start(customMinutes) }.buttonStyle(.borderedProminent) }
            }.padding(DS.Space.l).frame(width: 260)
        }
    }
    func start(_ minutes: Int) { Task { await model.manualSleep(true, minutes: minutes) } }
}
