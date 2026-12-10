import SwiftUI
import AppKit

struct AutomationSettings: View {
    @ObservedObject var model: BatteryModel
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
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
                    HStack(alignment: .center, spacing: DS.Space.m) {
                        Text("Run battery actions at a time that suits you.")
                            .font(.caption).foregroundStyle(.secondary)
                            .fixedSize(horizontal: false, vertical: true)
                        Spacer(minLength: DS.Space.s)
                        Button("Add task") { editing = ScheduledTask() }
                            .buttonStyle(PillButtonStyle(color: Hue.automation, prominent: true))
                    }
                    if model.state.schedules.isEmpty {
                        EmptyState(symbol: "calendar.badge.clock", message: "No tasks yet.", hint: "Try a weekday charge target or a monthly calibration.")
                    } else {
                        SettingsGroup {
                            ForEach(Array(model.state.schedules.enumerated()), id: \.element.id) { index, task in
                                AutomationScheduleRow(
                                    task: task,
                                    first: index == 0,
                                    isOn: Binding(get: { model.state.schedules.first(where: { $0.id == task.id })?.enabled ?? false }, set: { value in if let i = model.state.schedules.firstIndex(where: { $0.id == task.id }) { model.state.schedules[i].enabled = value; model.persist() } }),
                                    edit: { editing = task },
                                    delete: { model.deleteSchedule(task.id) })
                            }
                        }
                    }
                    HStack(spacing: DS.Space.s) {
                        Button("Add monthly calibration template") {
                            var task = ScheduledTask(); task.name = "Monthly calibration"; task.action = .calibration; task.repeatRule = .monthly
                            editing = task
                        }
                        .controlSize(.small)
                        Button("Add biweekly calibration template") {
                            var task = ScheduledTask(); task.name = "Biweekly calibration"; task.action = .calibration; task.repeatRule = .fortnightly
                            editing = task
                        }
                        .controlSize(.small)
                        Spacer(minLength: 0)
                    }
                    Text("Tasks run while the app is open and the Mac is awake. Enable Open at login for regular use. Each task can catch up once after a missed run; old occurrences are not replayed in a burst.").font(.caption).foregroundStyle(.secondary)
                }
            }
            if section == "all" || section == "shortcuts" {
                CareCard(title: "Apple Shortcuts and URL actions", symbol: "command") {
                    Text("ChargeGarden includes individual battery actions: Pause, Top Up, Set Charge Limit, Calibration, Discharge, Get State, Get Percentage, Get Temperature, Get Charge Limit, Set MagSafe LED, and Low/High Power Mode policies. Use Shortcuts to add these actions or copy a URL below.").font(.caption).foregroundStyle(.secondary)
                    SettingsGroup {
                        SettingsRow(title: "Action", first: true) {
                            Picker("Action", selection: $shortcutAction) { ForEach(CareAction.allCases) { Text($0.title).tag($0) } }
                                .labelsHidden()
                                .fixedSize()
                                .accessibilityLabel("Action")
                        }
                        if shortcutAction.needsTarget {
                            SettingsRow(title: "Target") {
                                Stepper("\(shortcutTarget)%", value: $shortcutTarget, in: 20...100)
                                    .fixedSize()
                                    .accessibilityLabel("Target")
                                    .accessibilityValue("\(shortcutTarget) percent")
                            }
                        }
                    }
                    let link = AutomationRequest(action: shortcutAction, target: shortcutTarget).url.absoluteString
                    HStack(spacing: DS.Space.s) {
                        Text(link)
                            .font(.system(size: 11, design: .monospaced))
                            .textSelection(.enabled)
                            .lineLimit(1)
                            .truncationMode(.middle)
                            .frame(maxWidth: .infinity, alignment: .leading)
                        Button {
                            NSPasteboard.general.clearContents()
                            NSPasteboard.general.setString(link, forType: .string)
                            copiedLink = true
                            DispatchQueue.main.asyncAfter(deadline: .now() + 1.5) { copiedLink = false }
                        } label: {
                            Label(copiedLink ? "Copied!" : "Copy automation URL", systemImage: copiedLink ? "checkmark.circle.fill" : "doc.on.doc")
                                .contentTransition(reduceMotion ? .identity : .numericText())
                        }
                        .buttonStyle(PillButtonStyle(color: Hue.automation, prominent: true))
                        .fixedSize()
                        .animation(reduceMotion ? nil : Motion.gentle, value: copiedLink)
                    }
                    .padding(DS.Space.s)
                    .padding(.leading, DS.Space.xs)
                    .background(DS.insetFill(dark: colorScheme == .dark), in: RoundedRectangle(cornerRadius: DS.Radius.control, style: .continuous))
                    .overlay(RoundedRectangle(cornerRadius: DS.Radius.control, style: .continuous)
                        .strokeBorder(DS.hairline(dark: colorScheme == .dark), lineWidth: 1))
                }
            }
            if section == "all" || section == "schedule" {
                CareCard(title: "Task history", symbol: "clock.arrow.circlepath") {
                    if model.state.history.isEmpty {
                        EmptyState(symbol: "clock.arrow.circlepath", message: "Completed actions and errors will appear here.")
                    } else {
                        SettingsGroup {
                            ForEach(Array(model.state.history.prefix(showAllHistory ? 100 : 8).enumerated()), id: \.element.id) { index, item in
                                AutomationHistoryRow(item: item, first: index == 0)
                            }
                        }
                        HStack(spacing: DS.Space.s) {
                            if model.state.history.count > 8 { Button(showAllHistory ? "Show recent" : "Show all history") { showAllHistory.toggle() } }
                            Spacer(minLength: 0)
                            Button("Clear Task History…", role: .destructive) { confirmingClear = true }
                        }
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

/// One schedule in the Schedules list: the name leads, the action and repeat sit under it, and the
/// next run keeps a steady place while the switch, Edit and delete sit together on the right.
private struct AutomationScheduleRow: View {
    var task: ScheduledTask
    var first: Bool
    var isOn: Binding<Bool>
    var edit: () -> Void
    var delete: () -> Void
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.cardHue) private var cardHue
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var hovered = false
    var body: some View {
        let dark = colorScheme == .dark
        let tint = cardHue ?? Hue.automation
        VStack(spacing: 0) {
            if !first { Rectangle().fill(DS.hairline(dark: dark)).frame(height: 1) }
            HStack(alignment: .center, spacing: DS.Space.m) {
                VStack(alignment: .leading, spacing: 2) {
                    Text(task.name)
                        .font(.system(size: 12.5, weight: .medium))
                        .foregroundStyle(task.enabled ? Color.primary : Color.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                    Text(summary)
                        .font(.caption).foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                    if task.enabled {
                        Text("Next: " + task.nextRun.formatted(date: .abbreviated, time: .shortened))
                            .font(.system(size: 11).monospacedDigit())
                            .foregroundStyle(Contrast.ink(tint, on: Contrast.cardBackground(hue: tint, dark: dark), dark: dark).color)
                    }
                }
                Spacer(minLength: DS.Space.s)
                Toggle("Enable \(task.name)", isOn: isOn)
                    .labelsHidden()
                    .toggleStyle(.switch)
                    .controlSize(.small)
                    .tint(tint)
                Button("Edit") { edit() }
                    .controlSize(.small)
                    .accessibilityLabel("Edit \(task.name)")
                Button(role: .destructive) { delete() } label: {
                    Image(systemName: "trash").font(.system(size: 11, weight: .medium))
                }
                .buttonStyle(.plain)
                .foregroundStyle(.secondary)
                .help("Delete \(task.name)")
                .accessibilityLabel("Delete \(task.name)")
            }
            .padding(.horizontal, DS.Space.m)
            .padding(.vertical, 9)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(hovered ? Color.primary.opacity(dark ? 0.035 : 0.022) : Color.clear)
            .contentShape(Rectangle())
            .onHover { hovered = $0 }
            .animation(reduceMotion ? nil : Motion.gentle, value: hovered)
        }
    }
    private var summary: String {
        task.action.title + (task.action.needsTarget ? " · \(task.target)%" : "") + " · " + task.repeatRule.title
    }
}

/// One task in the history list: a status disc, the task and its result, and the date on the
/// trailing edge so a column of runs can be scanned by outcome and by when.
private struct AutomationHistoryRow: View {
    var item: TaskHistory
    var first: Bool
    @Environment(\.colorScheme) private var colorScheme
    var body: some View {
        let dark = colorScheme == .dark
        let hue = item.success ? Hue.charge : Hue.heat
        let badge = Contrast.tinted(hue, alpha: Contrast.tileAlpha, context: Hue.automation, dark: dark)
        let ink = Contrast.ink(hue, on: badge, dark: dark)
        VStack(spacing: 0) {
            if !first { Rectangle().fill(DS.hairline(dark: dark)).frame(height: 1) }
            HStack(alignment: .top, spacing: DS.Space.m) {
                Image(systemName: item.success ? "checkmark" : "exclamationmark")
                    .font(.system(size: 10, weight: .bold))
                    .foregroundStyle(ink.color)
                    .frame(width: 22, height: 22)
                    .background(badge.color, in: Circle())
                VStack(alignment: .leading, spacing: 2) {
                    HStack(alignment: .firstTextBaseline, spacing: DS.Space.s) {
                        Text(item.title)
                            .font(.system(size: 12.5, weight: .medium))
                            .lineLimit(1)
                        Spacer(minLength: DS.Space.s)
                        Text(item.date.formatted(date: .abbreviated, time: .shortened))
                            .font(.system(size: 11).monospacedDigit())
                            .foregroundStyle(.secondary)
                            .lineLimit(1)
                            .fixedSize()
                    }
                    Text(item.result)
                        .font(.caption).foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
            .padding(.horizontal, DS.Space.m)
            .padding(.vertical, 9)
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("\(item.title), \(item.success ? "succeeded" : "failed")")
        .accessibilityValue("\(item.result). \(item.date.formatted(date: .abbreviated, time: .shortened))")
    }
}

struct ScheduleEditor: View {
    @Environment(\.dismiss) private var dismiss
    @Environment(\.colorScheme) private var colorScheme
    @State var task: ScheduledTask
    var highPower = false
    var save: (ScheduledTask) -> Void
    var body: some View {
        let dark = colorScheme == .dark
        VStack(alignment: .leading, spacing: DS.Space.l) {
            HStack(spacing: DS.Space.m) {
                SymbolTile(symbol: "calendar.badge.clock", size: 28, color: Hue.automation)
                Text("Scheduled battery action")
                    .font(.system(size: 16, weight: .semibold))
                    .accessibilityAddTraits(.isHeader)
            }
            SettingsGroup {
                SettingsRow(title: "Name", first: true) {
                    TextField("Name", text: $task.name)
                        .labelsHidden()
                        .textFieldStyle(.roundedBorder)
                        .frame(width: 250)
                        .accessibilityLabel("Name")
                }
                SettingsRow(title: "Action") {
                    Picker("Action", selection: $task.action) { ForEach(CareAction.scheduleActions(highPower: highPower) + (CareAction.scheduleActions(highPower: highPower).contains(task.action) ? [] : [task.action]), id: \.self) { Text($0.title).tag($0) } }
                        .labelsHidden()
                        .fixedSize()
                        .accessibilityLabel("Action")
                }
                if task.action.needsTarget {
                    SettingsRow(title: "Target") {
                        Stepper("\(task.target)%", value: $task.target, in: 20...100)
                            .fixedSize()
                            .accessibilityLabel("Target")
                            .accessibilityValue("\(task.target) percent")
                    }
                }
                SettingsRow(title: "Start") {
                    DatePicker("Start", selection: $task.start)
                        .labelsHidden()
                        .fixedSize()
                        .accessibilityLabel("Start")
                }
                SettingsRow(title: "Repeat") {
                    Picker("Repeat", selection: $task.repeatRule) { ForEach(RepeatRule.allCases) { Text($0.title).tag($0) } }
                        .labelsHidden()
                        .fixedSize()
                        .accessibilityLabel("Repeat")
                }
                if task.repeatRule == .weekly {
                    VStack(spacing: 0) {
                        Rectangle().fill(DS.hairline(dark: dark)).frame(height: 1)
                        HStack(spacing: DS.Space.xs) {
                            ForEach(1...7, id: \.self) { day in
                                Toggle(Calendar.current.shortWeekdaySymbols[day - 1], isOn: Binding(get: { task.weekdays.contains(day) }, set: { value in if value { task.weekdays.insert(day) } else { task.weekdays.remove(day) } }))
                                    .toggleStyle(.button)
                                    .controlSize(.small)
                            }
                            Spacer(minLength: 0)
                        }
                        .padding(.horizontal, DS.Space.m)
                        .padding(.vertical, 9)
                    }
                }
                SettingsToggleRow(title: "Automatically Catch Up if Missed",
                                  detail: "ChargeGarden can't act while the Mac sleeps or is off. With this on, a missed run happens once at the next wake or launch. Use it only if you open the Mac most days.",
                                  isOn: $task.catchUp)
                SettingsToggleRow(title: "Enabled", isOn: $task.enabled)
            }
            HStack(spacing: DS.Space.s) {
                Spacer()
                Button("Cancel") { dismiss() }
                    .buttonStyle(PillButtonStyle())
                Button("Save task") { if task.name.trimmingCharacters(in: .whitespaces).isEmpty { task.name = task.action.title }; save(task); dismiss() }
                    .buttonStyle(PillButtonStyle(color: Hue.automation, prominent: true))
            }
        }.padding(24).frame(width: 520)
    }
}
