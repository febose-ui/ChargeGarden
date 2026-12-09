import SwiftUI
import AppKit

struct AutomationSettings: View {
    @Environment(\.accessibilityReduceMotion) private var reduce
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
        CareCard(title: AppText.SettingsViews.schedules, symbol: "calendar.badge.clock") {
            HStack {
                Text(AppText.SettingsViews.runBatteryActionsAtATimeThat).font(.caption).foregroundStyle(.secondary)
                Spacer()
                Button(AppText.SettingsViews.addTask) { editing = ScheduledTask() }
                    .settingsSearchAnchor("schedules")
            }
            if model.state.schedules.isEmpty { EmptyState(symbol: "calendar.badge.clock", message: AppText.SettingsViews.noTasksYet, hint: AppText.SettingsViews.tryAWeekdayChargeTargetOrA) }
            VStack(spacing: DS.Space.none) {
                ForEach(Array(model.state.schedules.enumerated()), id: \.element.id) { index, task in
                    VStack(alignment: .leading, spacing: 6) {
                        HStack {
                            Toggle(task.name, isOn: Binding(get: { model.schedule(id: task.id)?.enabled ?? false }, set: { model.setScheduleEnabled($0, id: task.id) }))
                            Spacer()
                            Button(AppText.SettingsViews.edit) { editing = task }
                            Button(role: .destructive) { model.deleteSchedule(task.id) } label: { Image(systemName: "trash") }
                                .accessibilityLabel(AppText.SettingsViews.deleteTask(task.name))
                        }
                        Text(task.actionSummary).font(.caption).foregroundStyle(.secondary)
                        HStack(spacing: 10) {
                            Label(task.repeatSummary, systemImage: "repeat")
                            Label(task.catchUpSummary, systemImage: task.catchUp ? "clock.arrow.circlepath" : "clock")
                        }.font(.caption2).foregroundStyle(.secondary)
                        if task.enabled { Text(AppText.SettingsViews.next + DisplayFormat.abbreviatedDateTime(task.nextRun)).font(.caption2).foregroundStyle(model.accentColor) }
                    }.padding(.vertical, DS.Inset.rowVertical)
                    if index < model.state.schedules.count - 1 {
                        Rectangle().fill(DS.hairline(dark: colorScheme == .dark)).frame(height: 1)
                    }
                }
            }
            Divider()
            Button(AppText.SettingsViews.addMonthlyCalibrationTemplate) {
                var task = ScheduledTask(); task.name = AppText.SettingsViews.monthlyCalibration; task.action = .calibration; task.repeatRule = .monthly
                editing = task
            }
            Button(AppText.SettingsViews.addBiweeklyCalibrationTemplate) {
                var task = ScheduledTask(); task.name = AppText.SettingsViews.biweeklyCalibration; task.action = .calibration; task.repeatRule = .fortnightly
                editing = task
            }
            Text(AppText.SettingsViews.tasksRunWhileTheAppIsOpen).font(.caption).foregroundStyle(.secondary)
        }
        }
        if section == "all" || section == "shortcuts" {
        CareCard(title: AppText.SettingsViews.appleShortcutsAndUrlActions, symbol: "command") {
            Text(AppText.SettingsViews.chargegardenIncludesIndividualBatteryActionsPauseTop).font(.caption).foregroundStyle(.secondary)
            Picker(AppText.SettingsViews.action, selection: $shortcutAction) { ForEach(CareAction.allCases) { Text($0.title).tag($0) } }
                .settingsSearchAnchor("shortcuts")
            if shortcutAction.needsTarget { Stepper(AppText.SettingsViews.targetPercent(shortcutTarget), value: $shortcutTarget, in: 20...100) }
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
                Label(copiedLink ? AppText.SettingsViews.copied : AppText.SettingsViews.copyAutomationUrl, systemImage: copiedLink ? "checkmark.circle.fill" : "doc.on.doc")
                    .contentTransition(.numericTextUnlessReduced(reduce))
            }
            .animation(Motion.gentle, value: copiedLink)
        }
        }
        if section == "all" || section == "schedule" {
        CareCard(title: AppText.SettingsViews.taskHistory, symbol: "clock.arrow.circlepath") {
            if model.state.history.isEmpty { EmptyState(symbol: "clock.arrow.circlepath", message: AppText.SettingsViews.completedActionsAndErrorsWillAppearHere) }
            ForEach(Array(model.state.history.prefix(showAllHistory ? 100 : 8))) { item in
                HStack(alignment: .top) {
                    Image(systemName: item.success ? "checkmark.circle" : "exclamationmark.circle").foregroundStyle(item.success ? model.accentColor : .orange).accessibilityHidden(true)
                    VStack(alignment: .leading, spacing: 3) { Text(item.title).font(.caption.bold()); Text(item.result).font(.caption).foregroundStyle(.secondary); Text(DisplayFormat.abbreviatedDateTime(item.date)).font(.caption2).foregroundStyle(.secondary) }
                }
            }
            HStack {
                if model.state.history.count > 8 { Button(showAllHistory ? AppText.SettingsViews.showRecent : AppText.SettingsViews.showAllHistory) { showAllHistory.toggle() } }
                Spacer()
                if !model.state.history.isEmpty { Button(AppText.SettingsViews.clearTaskHistory, role: .destructive) { confirmingClear = true } }
            }
        }
        .alert(AppText.SettingsViews.clearTaskHistoryConfirmation, isPresented: $confirmingClear) {
            Button(AppText.Common.cancel, role: .cancel) {}
            Button(AppText.Common.clear, role: .destructive) { model.clearTaskHistory() }
        } message: { Text(AppText.SettingsViews.thisPermanentlyDeletesTheTaskHistoryIt) }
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
            Text(AppText.SettingsViews.scheduledBatteryAction).font(.title2.bold())
            Form {
                TextField(AppText.SettingsViews.name, text: $task.name)
                Picker(AppText.SettingsViews.action, selection: $task.action) { ForEach(CareAction.scheduleActions(highPower: highPower) + (CareAction.scheduleActions(highPower: highPower).contains(task.action) ? [] : [task.action]), id: \.self) { Text($0.title).tag($0) } }
                if task.action.needsTarget { Stepper(AppText.SettingsViews.targetPercent(task.target), value: $task.target, in: 20...100) }
                DatePicker(AppText.SettingsViews.start, selection: $task.start)
                Picker(AppText.SettingsViews.repeatCopy, selection: $task.repeatRule) { ForEach(RepeatRule.allCases) { Text($0.title).tag($0) } }
                if task.repeatRule == .weekly {
                    HStack {
                        ForEach(1...7, id: \.self) { day in
                            Toggle(Calendar.current.shortWeekdaySymbols[day - 1], isOn: Binding(get: { task.weekdays.contains(day) }, set: { value in if value { task.weekdays.insert(day) } else { task.weekdays.remove(day) } })).toggleStyle(.button)
                        }
                    }
                }
                Toggle(AppText.SettingsViews.automaticallyCatchUpIfMissed, isOn: $task.catchUp)
                Text(AppText.SettingsViews.chargegardenCanTActWhileTheMac).font(.caption).foregroundStyle(.secondary)
                Toggle(AppText.SettingsViews.enabled, isOn: $task.enabled)
            }.formStyle(.grouped)
            HStack { Spacer(); Button(AppText.Common.cancel) { dismiss() }; Button(AppText.SettingsViews.saveTask) { if task.name.trimmingCharacters(in: .whitespaces).isEmpty { task.name = task.action.title }; save(task); dismiss() }.buttonStyle(.borderedProminent) }
        }.padding(DS.Layout.sheetPadding).frame(width: 520)
    }
}
