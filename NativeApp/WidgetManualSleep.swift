import SwiftUI
import Charts
import AppKit

struct ManualSleepWidget: View {
    @ObservedObject var model: BatteryModel
    @State private var customMinutes = 90
    @State private var choosingCustom = false
    var active: Bool { model.careValues["manualSleep"] as? Bool ?? false }
    var until: Date? {
        guard let text = model.careValues["manualUntil"] as? String, let date = Date.goJSON(text), date.timeIntervalSince1970 > 0 else { return nil }
        return date
    }
    var body: some View {
        CareCard(title: AppText.WidgetManualSleep.sleepControl, symbol: active ? "cup.and.saucer.fill" : "moon") {
            HStack(alignment: .firstTextBaseline) {
                VStack(alignment: .leading, spacing: DS.Space.xxs) {
                    Text(active ? AppText.WidgetManualSleep.preventingSleep : AppText.WidgetManualSleep.sleep).dsFont(style: .title3, weight: .semibold)
                    if active {
                        if let until { AppText.WidgetManualSleep.timeLeft(until: until).dsFont(style: .caption).monospacedDigit().foregroundStyle(.secondary) }
                        else { Text(AppText.WidgetManualSleep.untilYouStopIt).dsFont(style: .caption).foregroundStyle(.secondary) }
                    } else { Text(AppText.WidgetManualSleep.yourMacSleepsNormally).dsFont(style: .caption).foregroundStyle(.secondary) }
                }
                Spacer()
                if active { Button(AppText.Common.stop) { Task { await model.manualSleep(false) } }.disabled(!model.gardenReady || model.busy) }
                else {
                    ScaledMenuButton(title: AppText.WidgetManualSleep.prevent) {
                        ForEach([30, 60, 180], id: \.self) { minutes in Button(DisplayFormat.spokenDuration(minutes: minutes)) { start(minutes) } }
                        Button(AppText.WidgetManualSleep.indefinitely) { start(0) }
                        Divider(); Button(AppText.WidgetManualSleep.custom) { choosingCustom = true }
                    }.disabled(!model.gardenReady || model.busy)
                }
            }
            Text(AppText.WidgetManualSleep.sleepReturns(at: model.state.preferences.sleepBatteryThreshold, unplug: model.state.preferences.sleepOnUnplug)).dsFont(style: .caption2).foregroundStyle(.secondary)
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
