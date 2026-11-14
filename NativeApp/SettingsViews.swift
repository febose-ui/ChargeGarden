import SwiftUI
import AppKit

struct CareSettings: View {
    @ObservedObject var model: BatteryModel
    @State private var maxTemperature = 35.0
    @State private var sailingDelta = 5
    @State private var dischargeThreshold = 10
    @State private var holdMinutes = 60
    @State private var showDiagnostics = false
    var body: some View {
        CareCard(title: "Charge control", symbol: "heart.text.clipboard") {
            Toggle("Automatic discharge to the charge limit", isOn: Binding(get: { model.care?.automaticDischarge ?? false }, set: { value in Task { await model.changeCare(["automaticDischarge": value]) } })).disabled(!model.gardenReady || !model.capabilities.adapterControl || model.busy)
            Toggle("Allow discharge with the lid closed", isOn: Binding(get: { model.care?.keepAwakeDuringDischarge ?? false }, set: { value in Task { await model.changeCare(["keepAwakeDuringDischarge": value]) } })).disabled(!model.gardenReady || !model.capabilities.adapterControl || model.busy)
            Text("Lid-closed discharge temporarily disables system sleep. Your previous sleep policy is restored when discharge ends, is cancelled, or the helper exits.").font(.caption).foregroundStyle(.secondary)
            Text("When charge is above your limit, use the battery until it reaches the target, then restore adapter power.").font(.caption).foregroundStyle(.secondary)
            Divider()
            Toggle("Heat protection", isOn: Binding(get: { model.care?.heatEnabled ?? false }, set: { value in Task { await model.changeCare(["heatEnabled": value, "maxTemperature": maxTemperature]) } })).disabled(!model.gardenReady || !model.directControl || model.busy)
            HStack {
                Stepper("Maximum temperature: \(Int(maxTemperature)) °C", value: $maxTemperature, in: 25...45, step: 1)
                Button("Save") { Task { await model.changeCare(["maxTemperature": maxTemperature]) } }.disabled(!model.gardenReady || model.busy)
            }
            Text("Pauses charging at the threshold and waits at least five minutes before resuming after cooling. Calibration takes priority. Requires direct charge control.").font(.caption).foregroundStyle(.secondary)
            Divider()
            HStack {
                Stepper("Sailing range: \(sailingDelta)%", value: $sailingDelta, in: 0...min(30, max(0, model.state.preferences.target - 11)))
                Button("Apply") { Task { await model.setSailing(sailingDelta) } }.disabled(!model.ready || model.busy || model.calibrationActive)
            }
            Text("Charging resumes below target minus this range. Set 0 to disable the sailing range.").font(.caption).foregroundStyle(.secondary)
        }
        CareCard(title: "Sleep behavior", symbol: "moon.zzz") {
            backendToggle("Stop charging before sleep", key: "disableChargingPreSleep", command: "disable-charging-pre-sleep")
            backendToggle("Prevent idle sleep until charge limit", key: "preventIdleSleep", command: "prevent-idle-sleep")
            backendToggle("Prevent system sleep until charge limit", key: "preventSystemSleep", command: "prevent-system-sleep")
            Text("System-sleep prevention is a backend experimental feature. Turn off the other two charging-sleep options before enabling it. Firmware-managed limits persist during sleep without these hooks.").font(.caption).foregroundStyle(.secondary)
            Divider()
            Toggle("Keep Mac awake while ChargeGarden runs", isOn: preference(\.keepAwake))
            Toggle("Also keep the display awake", isOn: preference(\.keepDisplayAwake))
            Toggle("Pause charging when quitting ChargeGarden", isOn: preference(\.stopOnQuit)).disabled(!model.gardenReady || !model.directControl)
            Text("General sleep control prevents idle sleep. Manual Sleep and closing the lid can still override it. The helper keeps your charge target when the app closes.").font(.caption).foregroundStyle(.secondary)
        }
        CareCard(title: "MagSafe LED", symbol: "lightbulb") {
            Picker("LED behavior", selection: Binding(get: { model.config["controlMagSafeLED"] as? String ?? "disabled" }, set: { mode in Task { await model.backendSetting(["magsafe-led", mode == "enabled" ? "enable" : mode == "disabled" ? "disable" : "always-off"]) } })) {
                Text("Follow macOS").tag("disabled"); Text("Indicate charge limit").tag("enabled"); Text("Always off").tag("always-off")
            }.disabled(!model.ready || !model.capabilities.magSafeLED || model.busy)
            Toggle("Blink orange during discharge", isOn: Binding(get: { model.care?.blinkDuringDischarge ?? false }, set: { value in Task { await model.changeCare(["blinkDuringDischarge": value]) } })).disabled(!model.gardenReady || !model.capabilities.magSafeLED || model.busy)
            Toggle("Turn off MagSafe LED during sleep", isOn: Binding(get: { model.care?.magSafeOffDuringSleep ?? false }, set: { value in Task { await model.changeCare(["magSafeOffDuringSleep": value]) } })).disabled(!model.gardenReady || !model.capabilities.magSafeLED || !model.capabilities.sleepHooks || model.busy)
            Text("Available when the helper detects compatible MagSafe hardware. Firmware may restrict LED control.").font(.caption).foregroundStyle(.secondary)
        }
        CareCard(title: "Energy use", symbol: "bolt.badge.clock") {
            Toggle("Low Power Mode on battery", isOn: Binding(get: { model.lowPowerBattery }, set: { value in Task { await model.setLowPower(source: "battery", enabled: value) } })).disabled(!model.gardenReady || model.busy)
            Toggle("Low Power Mode on adapter", isOn: Binding(get: { model.lowPowerAdapter }, set: { value in Task { await model.setLowPower(source: "adapter", enabled: value) } })).disabled(!model.gardenReady || model.busy)
            Slider(value: Binding(get: { model.state.preferences.activityThreshold }, set: { value in model.customize { $0.activityThreshold = value } }), in: 1...50, step: 1) { Text("Activity threshold") }
            Text("Show apps above \(Int(model.state.preferences.activityThreshold))% CPU.").font(.caption).foregroundStyle(.secondary)
            Toggle("Include background processes in activity", isOn: preference(\.includeBackground))
        }
        CareCard(title: "Calibration settings", symbol: "arrow.triangle.2.circlepath") {
            Stepper("Discharge threshold: \(dischargeThreshold)%", value: $dischargeThreshold, in: 5...30)
            Stepper("Hold at full: \(holdMinutes) minutes", value: $holdMinutes, in: 0...180, step: 15)
            Button("Save calibration settings") { Task { await model.backendSetting(["calibration", "discharge-threshold", String(dischargeThreshold)]); await model.backendSetting(["calibration", "hold-duration", String(holdMinutes)]) } }.disabled(!model.ready || !model.capabilities.calibration || model.busy || model.calibrationActive)
            Text("Cycle: discharge to the threshold → charge fully → hold → discharge back to the saved charge target. Progress can be paused, resumed, or cancelled from Dashboard.").font(.caption).foregroundStyle(.secondary)
        }
        CareCard(title: "Startup and user sessions", symbol: "person.crop.circle") {
            Toggle("Open ChargeGarden at login", isOn: Binding(get: { model.loginEnabled }, set: { model.toggleLogin($0) }))
            Toggle("Apply my saved limit when switching to this account", isOn: preference(\.perUserLimits))
            Text("The charging helper is system-wide. Per-user limits are optional; the newly active account can apply its own saved target. Schedules require ChargeGarden to be running.").font(.caption).foregroundStyle(.secondary)
        }
        CareCard(title: "Helper and diagnostics", symbol: "wrench.and.screwdriver") {
            Text("Charge control: \(model.capabilities.chargeControlMode)").font(.caption)
            HStack {
                Button("Install / update helper…") { Task { await model.install() } }.disabled(model.busy)
                Button(showDiagnostics ? "Hide diagnostics" : "Show diagnostics") { showDiagnostics.toggle() }
            }
            if showDiagnostics { Text(model.details).font(.system(size: 10, design: .monospaced)).textSelection(.enabled) }
        }
        .task {
            maxTemperature = model.care?.maxTemperature ?? 35
            sailingDelta = model.config["lowerLimitDelta"] as? Int ?? 2
            dischargeThreshold = model.config["calibrationDischargeThreshold"] as? Int ?? 10
            holdMinutes = model.config["calibrationHoldDurationMinutes"] as? Int ?? 60
        }
    }
    func preference(_ key: WritableKeyPath<Preferences, Bool>) -> Binding<Bool> { Binding(get: { model.state.preferences[keyPath: key] }, set: { value in model.customize { $0[keyPath: key] = value } }) }
    func backendToggle(_ title: String, key: String, command: String) -> some View {
        Toggle(title, isOn: Binding(get: { model.config[key] as? Bool ?? false }, set: { value in
            Task {
                if command == "prevent-system-sleep" && value {
                    await model.backendSetting(["prevent-idle-sleep", "disable"])
                    await model.backendSetting(["disable-charging-pre-sleep", "disable"])
                } else if value && (model.config["preventSystemSleep"] as? Bool ?? false) {
                    await model.backendSetting(["prevent-system-sleep", "disable"])
                }
                await model.backendSetting([command, value ? "enable" : "disable"])
            }
        })).disabled(!model.ready || !model.capabilities.sleepHooks || model.busy)
    }
}
struct AutomationSettings: View {
    @ObservedObject var model: BatteryModel
    var section = "all"
    @State private var editing: ScheduledTask?
    @State private var shortcutAction = CareAction.setLimit
    @State private var shortcutTarget = 80
    @State private var showAllHistory = false
    @State private var confirmingClear = false
    var body: some View {
        VStack(alignment: .leading, spacing: 20) {
        if section == "all" || section == "schedule" {
        CareCard(title: "Schedules", symbol: "calendar.badge.clock") {
            HStack {
                Text("Run battery actions at a time that suits you.").font(.caption).foregroundStyle(.secondary)
                Spacer()
                Button("Add task") { editing = ScheduledTask() }
            }
            if model.state.schedules.isEmpty { Text("No tasks yet. Try a weekday charge target or a monthly calibration.").font(.caption).foregroundStyle(.secondary) }
            ForEach(model.state.schedules) { task in
                VStack(alignment: .leading, spacing: 6) {
                    HStack {
                        Toggle(task.name, isOn: Binding(get: { model.state.schedules.first(where: { $0.id == task.id })?.enabled ?? false }, set: { value in if let i = model.state.schedules.firstIndex(where: { $0.id == task.id }) { model.state.schedules[i].enabled = value; model.persist() } }))
                        Spacer()
                        Button("Edit") { editing = task }
                        Button(role: .destructive) { model.deleteSchedule(task.id) } label: { Image(systemName: "trash") }
                    }
                    Text(task.action.title + (task.action.needsTarget ? " · \(task.target)%" : "") + " · " + task.repeatRule.title).font(.caption).foregroundStyle(.secondary)
                    if task.enabled { Text("Next: " + task.nextRun.formatted(date: .abbreviated, time: .shortened)).font(.caption2).foregroundStyle(model.accentColor) }
                }.padding(.vertical, 6)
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
            Text("ChargeGarden includes the individual AlDente-style actions: Pause, Top Up, Set Charge Limit, Calibration, Discharge, Get State, Get Percentage, Get Temperature, Get Charge Limit, Set MagSafe LED, and Low/High Power Mode policies. Use Shortcuts to add these actions or copy a URL below.").font(.caption).foregroundStyle(.secondary)
            Picker("Action", selection: $shortcutAction) { ForEach(CareAction.allCases) { Text($0.title).tag($0) } }
            if shortcutAction.needsTarget { Stepper("Target: \(shortcutTarget)%", value: $shortcutTarget, in: 20...100) }
            let link = AutomationRequest(action: shortcutAction, target: shortcutTarget).url.absoluteString
            Text(link).font(.system(.caption, design: .monospaced)).textSelection(.enabled)
            Button("Copy automation URL") { NSPasteboard.general.clearContents(); NSPasteboard.general.setString(link, forType: .string) }
        }
        }
        if section == "all" || section == "schedule" {
        CareCard(title: "Task history", symbol: "clock.arrow.circlepath") {
            if model.state.history.isEmpty { Text("Completed actions and errors will appear here.").font(.caption).foregroundStyle(.secondary) }
            ForEach(Array(model.state.history.prefix(showAllHistory ? 100 : 8))) { item in
                HStack(alignment: .top) {
                    Image(systemName: item.success ? "checkmark.circle" : "exclamationmark.circle").foregroundStyle(item.success ? model.accentColor : .orange)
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
        .sheet(item: $editing) { task in ScheduleEditor(task: task) { model.saveSchedule($0) } }
    }
}
struct ScheduleEditor: View {
    @Environment(\.dismiss) private var dismiss
    @State var task: ScheduledTask
    var save: (ScheduledTask) -> Void
    var body: some View {
        VStack(alignment: .leading, spacing: 18) {
            Text("Scheduled battery action").font(.title2.bold())
            Form {
                TextField("Name", text: $task.name)
                Picker("Action", selection: $task.action) { ForEach(CareAction.allCases) { Text($0.title).tag($0) } }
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
                Toggle("Catch up if missed while asleep or closed", isOn: $task.catchUp)
                Toggle("Enabled", isOn: $task.enabled)
            }.formStyle(.grouped)
            HStack { Spacer(); Button("Cancel") { dismiss() }; Button("Save task") { if task.name.trimmingCharacters(in: .whitespaces).isEmpty { task.name = task.action.title }; save(task); dismiss() }.buttonStyle(.borderedProminent) }
        }.padding(24).frame(width: 520)
    }
}
struct AppearanceSettings: View {
    @ObservedObject var model: BatteryModel
    func preference<T>(_ key: WritableKeyPath<Preferences, T>) -> Binding<T> { Binding(get: { model.state.preferences[keyPath: key] }, set: { value in model.customize { $0[keyPath: key] = value } }) }
    var body: some View {
        CareCard(title: "Menu bar", symbol: "menubar.rectangle") {
            Picker("Icon style", selection: preference(\.iconStyle)) { Text("Battery level").tag("battery"); Text("Live status").tag("status"); Text("Leaf").tag("leaf") }
            Toggle("Show macOS battery percentage", isOn: preference(\.menuPercentage))
            Toggle("Show hardware battery percentage", isOn: preference(\.menuHardware))
            Toggle("Show temperature", isOn: preference(\.menuTemperature))
            Toggle("Show battery watts", isOn: preference(\.menuWatts))
        }
        CareCard(title: "Dashboard and popover", symbol: "rectangle.3.group") {
            Toggle("Power flow", isOn: preference(\.showFlow)); Toggle("Battery specifications", isOn: preference(\.showSpecs)); Toggle("Active apps", isOn: preference(\.showActivity)); Toggle("Compact spacing", isOn: preference(\.compact))
            Picker("Theme", selection: preference(\.theme)) { Text("Dark").tag("dark"); Text("Light").tag("light") }
            Picker("Accent", selection: preference(\.accent)) { Text("Garden green").tag("green"); Text("Blue").tag("blue"); Text("Orange").tag("orange"); Text("Purple").tag("purple") }
            Toggle("Use Fahrenheit", isOn: preference(\.temperatureFahrenheit))
        }
        CareCard(title: "About ChargeGarden", symbol: "leaf") {
            Text("Version 2.0 · Independent battery care for Apple Silicon Macs").font(.caption)
            Text("Built with a modified GPL-licensed batt helper. Source code and licenses are included with this app. Hardware-dependent controls are enabled only when the helper reports support.").font(.caption).foregroundStyle(.secondary)
            Link("AlDente feature reference", destination: URL(string: "https://apphousekitchen.com/aldente-overview/features/")!)
        }
    }
}
