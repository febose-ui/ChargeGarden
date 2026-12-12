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
    @State private var deletingTask: ScheduledTask?
    @State private var copiedLink = false
    var body: some View {
        VStack(alignment: .leading, spacing: 20) {
        if section == "all" || section == "schedule" {
        CareCard(title: AppText.SettingsViews.schedules, symbol: "calendar.badge.clock") {
            HStack {
                Text(AppText.SettingsViews.runBatteryActionsAtATimeThat).dsFont(style: .caption).foregroundStyle(.secondary)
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
                                .accessibilityLabel(AppText.SettingsViews.editTask(task.name))
                            Button(role: .destructive) { deletingTask = task } label: { Image(systemName: "trash") }
                                .accessibilityLabel(AppText.SettingsViews.deleteTask(task.name))
                        }
                        Text(task.actionSummary).dsFont(style: .caption).foregroundStyle(.secondary)
                        HStack(spacing: 10) {
                            Label(task.repeatSummary, systemImage: "repeat")
                            Label(task.catchUpSummary, systemImage: task.catchUp ? "clock.arrow.circlepath" : "clock")
                        }.dsFont(style: .caption2).foregroundStyle(.secondary)
                        if task.enabled { Text(AppText.SettingsViews.next + DisplayFormat.abbreviatedDateTime(task.nextRun)).dsFont(style: .caption2).readableForeground(model.accentColor) }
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
            Text(AppText.SettingsViews.tasksRunWhileTheAppIsOpen).dsFont(style: .caption).foregroundStyle(.secondary)
        }
        }
        if section == "all" || section == "shortcuts" {
        CareCard(title: AppText.SettingsViews.appleShortcutsAndUrlActions, symbol: "command") {
            Text(AppText.SettingsViews.chargegardenIncludesIndividualBatteryActionsPauseTop).dsFont(style: .caption).foregroundStyle(.secondary)
            ScaledMenuPicker(title: AppText.SettingsViews.action, selection: $shortcutAction, options: CareAction.allCases.map { (title: $0.title, value: $0) })
                .settingsSearchAnchor("shortcuts")
            if shortcutAction.needsTarget { ScaledStepper(title: AppText.SettingsViews.targetPercent(shortcutTarget), value: $shortcutTarget, range: 20...100) }
            let link = AutomationRequest(action: shortcutAction, target: shortcutTarget).url.absoluteString
            Text(link)
                .dsFont(style: .caption, design: .monospaced)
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
                    Image(systemName: item.success ? "checkmark.circle" : "exclamationmark.circle").readableForeground(item.success ? model.accentColor : .orange).accessibilityHidden(true)
                    VStack(alignment: .leading, spacing: 3) { Text(item.displayTitle).dsFont(style: .caption, weight: .bold); Text(item.displayResult).dsFont(style: .caption).foregroundStyle(.secondary); Text(DisplayFormat.abbreviatedDateTime(item.date)).dsFont(style: .caption2).foregroundStyle(.secondary) }
                }
                .accessibilityElement(children: .combine)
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
        .alert(AppText.SettingsViews.deleteTaskConfirmation, isPresented: Binding(get: { deletingTask != nil }, set: { if !$0 { deletingTask = nil } }), presenting: deletingTask) { task in
            Button(AppText.Common.cancel, role: .cancel) {}
            Button(AppText.Common.delete, role: .destructive) { model.deleteSchedule(task.id) }
        } message: { _ in Text(AppText.SettingsViews.thisPermanentlyDeletesTheScheduledTask) }
        }
        }
        .sheet(item: $editing) { task in ScheduleEditor(task: task, highPower: model.powerModes["highSupported"] as? Bool == true) { model.saveSchedule($0) }.copyLanguageEnvironment() }
    }
}
/// One weekday in the repeat-rule picker. `.toggleStyle(.button)` rendered selected and
/// unselected days as the same flat gray — invisible which days were on, worse under Increase
/// Contrast or colour-blindness — so the selected state is an explicit solid accent fill with
/// contrast-safe ink (the same engine as the preset badges) and the unselected state a quiet
/// inset well. Button-based, so keyboard focus and VoiceOver selection work natively.
struct WeekdayToggle: View {
    var day: Int
    @Binding var weekdays: Set<Int>
    @Environment(\.colorScheme) private var colorScheme
    var body: some View {
        let on = weekdays.contains(day)
        let dark = colorScheme == .dark
        let accent = Hue.settings
        let solid = Contrast.solid(Contrast.RGB(accent), minimum: Contrast.graphic)
        Button {
            if on { weekdays.remove(day) } else { weekdays.insert(day) }
        } label: {
            Text(CopyCalendar.current.shortWeekdaySymbols[day - 1])
                .dsFont(style: .caption, weight: on ? .semibold : .regular)
                .foregroundStyle(on ? solid.ink.color : .primary)
                .padding(.horizontal, DS.Space.s)
                .padding(.vertical, DS.Inset.badge)
                .frame(minWidth: 34)
                .background {
                    if on {
                        RoundedRectangle(cornerRadius: DS.Radius.inset, style: .continuous)
                            .fill(LinearGradient(colors: [solid.fill.color, Hue.deep(solid.fill.color)], startPoint: .top, endPoint: .bottom))
                    } else {
                        RoundedRectangle(cornerRadius: DS.Radius.inset, style: .continuous)
                            .fill(DS.insetFill(dark: dark))
                    }
                }
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(on ? .isSelected : [])
        .accessibilityLabel(CopyCalendar.current.weekdaySymbols[day - 1])
    }
}

struct ScheduleEditor: View {
    @Environment(\.dismiss) private var dismiss
    @State var task: ScheduledTask
    var highPower = false
    var save: (ScheduledTask) -> Void
    var body: some View {
        VStack(alignment: .leading, spacing: 18) {
            Text(AppText.SettingsViews.scheduledBatteryAction).dsFont(style: .title2, weight: .bold)
            Form {
                TextField(AppText.SettingsViews.name, text: $task.name)
                ScaledMenuPicker(title: AppText.SettingsViews.action, selection: $task.action, options: (CareAction.scheduleActions(highPower: highPower) + (CareAction.scheduleActions(highPower: highPower).contains(task.action) ? [] : [task.action])).map { (title: $0.title, value: $0) })
                if task.action.needsTarget { ScaledStepper(title: AppText.SettingsViews.targetPercent(task.target), value: $task.target, range: 20...100) }
                ScaledDatePicker(title: AppText.SettingsViews.start, selection: $task.start)
                ScaledMenuPicker(title: AppText.SettingsViews.repeatCopy, selection: $task.repeatRule, options: RepeatRule.allCases.map { (title: $0.title, value: $0) })
                if task.repeatRule == .weekly {
                    HStack {
                        ForEach(1...7, id: \.self) { day in
                            WeekdayToggle(day: day, weekdays: $task.weekdays)
                        }
                    }
                }
                Toggle(AppText.SettingsViews.automaticallyCatchUpIfMissed, isOn: $task.catchUp)
                Text(AppText.SettingsViews.chargegardenCanTActWhileTheMac).dsFont(style: .caption).foregroundStyle(.secondary)
                Toggle(AppText.SettingsViews.enabled, isOn: $task.enabled)
            }.formStyle(.grouped)
                .dsFont(style: .body)
            HStack {
                Spacer()
                Button { dismiss() } label: { Text(AppText.Common.cancel).dsFont(style: .body) }
                Button {
                    if task.name.trimmingCharacters(in: .whitespaces).isEmpty { task.name = task.action.title }
                    save(task); dismiss()
                } label: { Text(AppText.SettingsViews.saveTask).dsFont(style: .body) }
                    .buttonStyle(.borderedProminent)
            }
        }.padding(DS.Layout.sheetPadding).frame(width: 520)
    }
}
