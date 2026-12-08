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
        CareCard(title: "Sleep Control", symbol: active ? "cup.and.saucer.fill" : "moon") {
            HStack(alignment: .firstTextBaseline) {
                VStack(alignment: .leading, spacing: 2) {
                    Text(active ? "Preventing Sleep" : "Sleep").font(.title3.weight(.semibold))
                    if active {
                        if let until { Text("\(Text(until, style: .timer)) left").font(.caption.monospacedDigit()).foregroundStyle(.secondary) }
                        else { Text("Until you stop it (∞)").font(.caption).foregroundStyle(.secondary) }
                    } else { Text("Your Mac sleeps normally.").font(.caption).foregroundStyle(.secondary) }
                }
                Spacer()
                if active { Button("Stop") { Task { await model.manualSleep(false) } }.disabled(!model.gardenReady || model.busy) }
                else {
                    Menu("Prevent") {
                        Button("30 minutes") { start(30) }; Button("1 hour") { start(60) }; Button("3 hours") { start(180) }
                        Button("Indefinitely (∞)") { start(0) }
                        Divider(); Button("Custom…") { choosingCustom = true }
                    }.fixedSize().disabled(!model.gardenReady || model.busy)
                }
            }
            Text("Sleep comes back at \(model.state.preferences.sleepBatteryThreshold)%" + (model.state.preferences.sleepOnUnplug ? " or when you unplug." : ".")).font(.caption2).foregroundStyle(.secondary)
        }
        .popover(isPresented: $choosingCustom) {
            VStack(alignment: .leading, spacing: 12) {
                Text("Prevent sleep for").font(.headline)
                Stepper("\(customMinutes / 60) h \(customMinutes % 60) min", value: $customMinutes, in: 5...1440, step: 5)
                HStack { Spacer(); Button("Cancel") { choosingCustom = false }; Button("Start") { choosingCustom = false; start(customMinutes) }.buttonStyle(.borderedProminent) }
            }.padding(DS.Space.l).frame(width: 260)
        }
    }
    func start(_ minutes: Int) { Task { await model.manualSleep(true, minutes: minutes) } }
}
