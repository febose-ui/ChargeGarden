import SwiftUI
import AppKit

struct AutomationSettings: View {
    @ObservedObject var model: BatteryModel
    @Environment(\.colorScheme) private var colorScheme
    var section = "all"
    @State private var editing: ScheduledTask?
    @State private var shortcutAction = CareAction.setLimit
    @State private var shortcutTarget = 80
    @State private var showAllHistory = false
    @State private var confirmingClear = false
    @State private var copiedLink = false
    var body: some View {
        VStack(alignment: .leading, spacing: 20) {
        if section == "all" || section == "schedule" {
        CareCard(title: "Schedules", symbol: "calendar.badge.clock") {
            HStack {
                Text("Run battery actions at a time that suits you.").font(.caption).foregroundStyle(.secondary)
                Spacer()
                Button("Add task") { editing = ScheduledTask() }
            }
            if model.state.schedules.isEmpty { EmptyState(symbol: "calendar.badge.clock", message: "No tasks yet.", hint: "Try a weekday charge target or a monthly calibration.") }
            VStack(spacing: 0) {
                ForEach(Array(model.state.schedules.enumerated()), id: \.element.id) { index, task in
                    VStack(alignment: .leading, spacing: 6) {
                        HStack {
                            Toggle(task.name, isOn: Binding(get: { model.schedule(id: task.id)?.enabled ?? false }, set: { model.setScheduleEnabled($0, id: task.id) }))
                            Spacer()
                            Button("Edit") { editing = task }
                            Button(role: .destructive) { model.deleteSchedule(task.id) } label: { Image(systemName: "trash") }
                                .accessibilityLabel("Delete \(task.name)")
                        }
                        Text(task.actionSummary).font(.caption).foregroundStyle(.secondary)
                        HStack(spacing: 10) {
                            Label(task.repeatSummary, systemImage: "repeat")
                            Label(task.catchUpSummary, systemImage: task.catchUp ? "clock.arrow.circlepath" : "clock")
                        }.font(.caption2).foregroundStyle(.secondary)
                        if task.enabled { Text("Next: " + task.nextRun.formatted(date: .abbreviated, time: .shortened)).font(.caption2).foregroundStyle(model.accentColor) }
                    }.padding(.vertical, DS.Inset.rowVertical)
                    if index < model.state.schedules.count - 1 {
                        Rectangle().fill(DS.hairline(dark: colorScheme == .dark)).frame(height: 1)
                    }
                }
            }
            Divider()
            Button("Add monthly calibration template") {
                var task = ScheduledTask(); task.name = "Monthly calibration"; task.action = .calibration; task.repeatRule = .monthly
                editing = task
            }
            Button("Add biweekly calibration template") {
                var task = ScheduledTask(); task.name = "Biweekly calibration"; task.action = .calibration; task.repeatRule = .fortnightly
                editing = task
            }
            Text("Tasks run while the app is open and the Mac is awake. Enable Open at login for regular use. Each task can catch up once after a missed run; old occurrences are not replayed in a burst.").font(.caption).foregroundStyle(.secondary)
        }
        }
        if section == "all" || section == "shortcuts" {
        CareCard(title: "Apple Shortcuts and URL actions", symbol: "command") {
            Text("ChargeGarden includes individual battery actions: Pause, Top Up, Set Charge Limit, Calibration, Discharge, Get State, Get Percentage, Get Temperature, Get Charge Limit, Set MagSafe LED, and Low/High Power Mode policies. Use Shortcuts to add these actions or copy a URL below.").font(.caption).foregroundStyle(.secondary)
            Picker("Action", selection: $shortcutAction) { ForEach(CareAction.allCases) { Text($0.title).tag($0) } }
            if shortcutAction.needsTarget { Stepper("Target: \(shortcutTarget)%", value: $shortcutTarget, in: 20...100) }
            let link = AutomationRequest(action: shortcutAction, target: shortcutTarget).url.absoluteString
            Text(link)
                .font(DS.Font.codeCaption)
                .textSelection(.enabled)
                .padding(.horizontal, DS.Inset.chipHorizontal)
                .padding(.vertical, DS.Inset.rowVertical)
                .background(Color.primary.opacity(0.06), in: RoundedRectangle(cornerRadius: DS.Radius.control))
            Button {
                NSPasteboard.general.clearContents()
                NSPasteboard.general.setString(link, forType: .string)
                copiedLink = true
                DispatchQueue.main.asyncAfter(deadline: .now() + 1.5) { copiedLink = false }
            } label: {
                Label(copiedLink ? "Copied!" : "Copy automation URL", systemImage: copiedLink ? "checkmark.circle.fill" : "doc.on.doc")
                    .contentTransition(.numericText())
            }
            .animation(Motion.gentle, value: copiedLink)
        }
        }
        if section == "all" || section == "schedule" {
        CareCard(title: "Task history", symbol: "clock.arrow.circlepath") {
            if model.state.history.isEmpty { EmptyState(symbol: "clock.arrow.circlepath", message: "Completed actions and errors will appear here.") }
            ForEach(Array(model.state.history.prefix(showAllHistory ? 100 : 8))) { item in
                HStack(alignment: .top) {
                    Image(systemName: item.success ? "checkmark.circle" : "exclamationmark.circle").foregroundStyle(item.success ? model.accentColor : .orange).accessibilityHidden(true)
                    VStack(alignment: .leading, spacing: 3) { Text(item.title).font(.caption.bold()); Text(item.result).font(.caption).foregroundStyle(.secondary); Text(item.date.formatted()).font(.caption2).foregroundStyle(.secondary) }
                }
            }
            HStack {
                if model.state.history.count > 8 { Button(showAllHistory ? "Show recent" : "Show all history") { showAllHistory.toggle() } }
                Spacer()
                if !model.state.history.isEmpty { Button("Clear Task History…", role: .destructive) { confirmingClear = true } }
            }
        }
        .alert("Clear Task History?", isPresented: $confirmingClear) {
            Button("Cancel", role: .cancel) {}
            Button("Clear", role: .destructive) { model.clearTaskHistory() }
        } message: { Text("This permanently deletes the task history. It can't be undone.") }
        }
        }
        .sheet(item: $editing) { task in ScheduleEditor(task: task, highPower: model.powerModes["highSupported"] as? Bool == true) { model.saveSchedule($0) } }
    }
}
struct ScheduleEditor: View {
    @Environment(\.dismiss) private var dismiss
    @State var task: ScheduledTask
    var highPower = false
    var save: (ScheduledTask) -> Void
    var body: some View {
        VStack(alignment: .leading, spacing: 18) {
            Text("Scheduled battery action").font(.title2.bold())
            Form {
                TextField("Name", text: $task.name)
                Picker("Action", selection: $task.action) { ForEach(CareAction.scheduleActions(highPower: highPower) + (CareAction.scheduleActions(highPower: highPower).contains(task.action) ? [] : [task.action]), id: \.self) { Text($0.title).tag($0) } }
                if task.action.needsTarget { Stepper("Target: \(task.target)%", value: $task.target, in: 20...100) }
                DatePicker("Start", selection: $task.start)
                Picker("Repeat", selection: $task.repeatRule) { ForEach(RepeatRule.allCases) { Text($0.title).tag($0) } }
                if task.repeatRule == .weekly {
                    HStack {
                        ForEach(1...7, id: \.self) { day in
                            Toggle(Calendar.current.shortWeekdaySymbols[day - 1], isOn: Binding(get: { task.weekdays.contains(day) }, set: { value in if value { task.weekdays.insert(day) } else { task.weekdays.remove(day) } })).toggleStyle(.button)
                        }
                    }
                }
                Toggle("Automatically Catch Up if Missed", isOn: $task.catchUp)
                Text("ChargeGarden can't act while the Mac sleeps or is off. With this on, a missed run happens once at the next wake or launch. Use it only if you open the Mac most days.").font(.caption).foregroundStyle(.secondary)
                Toggle("Enabled", isOn: $task.enabled)
            }.formStyle(.grouped)
            HStack { Spacer(); Button("Cancel") { dismiss() }; Button("Save task") { if task.name.trimmingCharacters(in: .whitespaces).isEmpty { task.name = task.action.title }; save(task); dismiss() }.buttonStyle(.borderedProminent) }
        }.padding(DS.Layout.sheetPadding).frame(width: 520)
    }
}
