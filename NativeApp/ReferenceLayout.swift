import SwiftUI
import AppKit

struct ReferenceAppView: View {
    @ObservedObject var model: BatteryModel
    var menu = false
    var body: some View {
        Group {
            if menu {
                VStack(spacing: 0) {
                    HStack { Label("ChargeGarden", systemImage: "leaf").font(.headline); Spacer(); Button { showMain() } label: { Image(systemName: "gearshape") } }.padding(16)
                    ScrollView { WidgetDashboard(model: model, menu: true).padding(16) }
                    statusFooter
                }.frame(width: 440, height: 720)
            } else {
                HStack(spacing: 0) {
                    sidebar.frame(width: 200)
                    Divider()
                    VStack(spacing: 0) {
                        ScrollView { page.padding(24).frame(maxWidth: .infinity, alignment: .topLeading) }
                        statusFooter
                    }
                }.frame(minWidth: 920, idealWidth: 1000, minHeight: 730, idealHeight: 810)
                    .background(WindowLayoutProbe(restore: model.state.preferences.restoreWindowLayout))
                    .sheet(isPresented: Binding(get: { !model.state.preferences.onboardingCompleted }, set: { shown in if !shown && !model.state.preferences.onboardingCompleted { model.customize { $0.onboardingCompleted = true } } })) { OnboardingView(model: model) }
            }
        }
        .background(model.state.preferences.theme == "dark" ? Color(white: 0.12) : Color(nsColor: .windowBackgroundColor))
        .preferredColorScheme(model.state.preferences.theme == "system" ? nil : model.state.preferences.theme == "light" ? .light : .dark)
        .tint(model.accentColor)
    }
    var sidebar: some View {
        VStack(alignment: .leading, spacing: 6) {
            nav("Dashboard", "square.grid.2x2", "dashboard").padding(.bottom, 12)
            heading("Battery Care")
            nav("Charge Control", "battery.100percent.bolt", "charge")
            nav("All Features", "list.bullet.rectangle", "features")
            nav("Sleep Behavior", "moon", "sleep")
            nav("Energy Use", "leaf", "energy")
            heading("Automations")
            nav("Schedule", "calendar.badge.clock", "schedule")
            nav("Shortcuts", "square.stack.3d.up", "shortcuts")
            heading("Appearance")
            nav("Popover", "rectangle.3.group", "popover")
            nav("Menu Bar", "menubar.rectangle", "menubar")
            nav("Other", "cube", "other")
            Spacer()
            Text("ChargeGarden 3").font(.caption2).foregroundStyle(.secondary).padding(.horizontal, 12)
            HStack {
                Button { NSApplication.shared.terminate(nil) } label: { Image(systemName: "power") }
                Spacer()
                Button { model.selectedTab = "help" } label: { Image(systemName: "questionmark.circle") }
                Button { model.selectedTab = "general" } label: { Image(systemName: "gearshape") }
            }.buttonStyle(.bordered).padding(.top, 10)
        }.padding(16).padding(.top, 16).background(model.state.preferences.reduceTransparency ? Color(nsColor: .windowBackgroundColor) : Color.primary.opacity(0.035))
    }
    func heading(_ title: String) -> some View { Text(title).font(.caption).foregroundStyle(.secondary).padding(.top, 16).padding(.leading, 12) }
    func nav(_ title: String, _ symbol: String, _ id: String) -> some View {
        Button { model.selectedTab = id } label: { Label(title, systemImage: symbol).font(.system(size: 14, weight: model.selectedTab == id ? .semibold : .regular)).frame(maxWidth: .infinity, alignment: .leading).padding(.vertical, 10).padding(.horizontal, 12).background(model.selectedTab == id ? Color.primary.opacity(0.09) : .clear, in: RoundedRectangle(cornerRadius: 10)) }.buttonStyle(.plain).foregroundStyle(model.selectedTab == id ? model.accentColor : .primary)
    }
    @ViewBuilder var page: some View {
        VStack(alignment: .leading, spacing: 20) {
            switch model.selectedTab {
            case "dashboard": WidgetDashboard(model: model)
            case "features": FeatureDirectory(model: model)
            case "charge", "care": ChargeReferenceSettings(model: model)
            case "sleep": AdvancedSleepSettings(model: model)
            case "energy": VStack(spacing: 20) { PowerModeWidget(model: model, forceExpanded: true); EnergyWidget(model: model); EnergyOptions(model: model) }
            case "schedule", "automation": AutomationSettings(model: model, section: "schedule")
            case "shortcuts": AutomationSettings(model: model, section: "shortcuts")
            case "menubar": MenuBarSettings(model: model)
            case "popover": WidgetSettings(model: model)
            case "other", "appearance": OtherAppearanceSettings(model: model)
            case "general": GeneralSettings(model: model)
            default: SupportSettings(model: model)
            }
        }
    }
    var statusFooter: some View {
        VStack(alignment: .leading, spacing: 8) {
            Divider()
            if model.competingController {
                Label("AlDente is also running. Quit it so ChargeGarden can control charging reliably.", systemImage: "exclamationmark.triangle.fill")
                    .font(.caption).foregroundStyle(.orange).padding(.horizontal, 16)
            }
            HStack(alignment: .top) {
                Image(systemName: model.ready ? "checkmark.circle" : "info.circle").foregroundStyle(model.ready ? model.accentColor : .secondary)
                Text(model.message).font(.caption).lineLimit(3).textSelection(.enabled)
                Spacer()
                if !model.gardenReady { Button(model.ready ? "Update helper…" : "Install helper…") { Task { await model.install() } }.disabled(model.busy || !model.battery.available) }
                if model.busy { ProgressView().controlSize(.small) }
            }.padding(.horizontal, 16).padding(.bottom, 12)
        }
    }
    func showMain() { NSApplication.shared.activate(ignoringOtherApps: true); NSApplication.shared.windows.first(where: { $0.title == "ChargeGarden" })?.makeKeyAndOrderFront(nil) }
}
struct WindowLayoutProbe: NSViewRepresentable {
    var restore: Bool
    func makeNSView(context: Context) -> NSView { NSView() }
    func updateNSView(_ view: NSView, context: Context) {
        // updateNSView runs on every model change; only touch the autosave name (which writes the
        // window frame to user defaults) when it actually differs.
        let name = restore ? "ChargeGarden.Main" : ""
        DispatchQueue.main.async { guard let window = view.window, window.frameAutosaveName != name else { return }; window.setFrameAutosaveName(name) }
    }
}
struct ChargeReferenceSettings: View {
    @ObservedObject var model: BatteryModel
    @State private var maxTemperature = 35.0
    @State private var sailing = 5
    var body: some View {
        ChargeWidget(model: model)
        CareCard(title: "Battery Longevity", symbol: "heart.fill") {
            Label(model.longevityProfileActive ? "Longevity profile active" : "Prioritize battery longevity", systemImage: model.longevityProfileActive ? "checkmark.circle.fill" : "leaf")
            Text("50% charge limit · 45–50% sailing · 35 °C heat protection · Low Power Mode on battery and adapter. Normal sleep stays available. The battery reaches the lower range through normal use; forced discharge stays off.").font(.caption).foregroundStyle(.secondary)
            Text("This trades portable runtime and peak performance for lower charge exposure and energy use. It cannot repair existing battery wear or guarantee a specific health percentage. Use Top Up before a trip; calibration is for gauge accuracy, not restoring capacity.").font(.caption).foregroundStyle(.secondary)
            Button("Apply Longevity Profile") { Task { await model.enableLongevityProfile() } }.disabled(!model.gardenReady || !model.directControl || model.busy || model.calibrationActive)
        }
        CareCard(title: "Charge Control", symbol: "bolt.badge.a") {
            MacOSPolicyStatus(model: model)
            Toggle("Allow Charge Limits Below 80%", isOn: model.preference(\.allowBelow80))
            Toggle("Automatic Discharge", isOn: Binding(get: { model.care?.automaticDischarge ?? false }, set: { value in Task { await model.changeCare(["automaticDischarge": value]) } })).disabled(!model.gardenReady || !model.capabilities.adapterControl || model.busy)
            Toggle("Sailing Mode", isOn: Binding(get: { (model.config["lowerLimitDelta"] as? Int ?? 0) > 0 }, set: { value in Task { await model.setSailing(value ? sailing : 0) } })).disabled(!model.ready || model.busy)
            HStack { Stepper("Sailing Level: \(sailing)%", value: $sailing, in: 1...min(30, max(1, model.state.preferences.target - 20))); Button("Apply") { Task { await model.setSailing(sailing) } }.disabled(!model.ready || model.busy) }
            Text("Sailing pauses micro-charging until the lower boundary is reached. Top Up and Calibration temporarily bypass it.").font(.caption).foregroundStyle(.secondary)
            Toggle("Heat Protection", isOn: Binding(get: { model.care?.heatEnabled ?? false }, set: { value in Task { await model.changeCare(["heatEnabled": value, "maxTemperature": maxTemperature]) } })).disabled(!model.gardenReady || !model.directControl || model.busy)
            HStack { Stepper("Maximum Temperature: \(Int(maxTemperature)) °C", value: $maxTemperature, in: 25...45); Button("Save") { Task { await model.changeCare(["maxTemperature": maxTemperature]) } }.disabled(!model.gardenReady || model.busy) }
        }
        CalibrationWidget(model: model)
        CareCard(title: "After macOS Calibration", symbol: "apple.logo") {
            Picker("When macOS finishes charging to full", selection: Binding(get: { model.careValues["afterMacOSCalibration"] as? String ?? "discharge" }, set: { mode in Task { await model.changeCare(["afterMacOSCalibration": mode]) } })) {
                Text("Discharge to Charge Limit").tag("discharge"); Text("Continue Calibration").tag("continue")
            }.disabled(!model.gardenReady || model.busy)
            Text("macOS automatic calibration owns charging until its override ends. Charge changes are locked while that system override is active.").font(.caption).foregroundStyle(.secondary)
        }
        .task { maxTemperature = model.care?.maxTemperature ?? 35; sailing = max(1, model.config["lowerLimitDelta"] as? Int ?? 5) }
        .onChange(of: model.care?.maxTemperature) { _, value in if let value { maxTemperature = value } }
        .onChange(of: model.config["lowerLimitDelta"] as? Int) { _, value in if let value { sailing = max(1, value) } }
    }
}
struct AdvancedSleepSettings: View {
    @ObservedObject var model: BatteryModel
    var body: some View {
        CareCard(title: "Prevent Overcharging During Sleep", symbol: "moon.zzz") {
            Picker("Sleep behavior", selection: Binding(get: { model.config["preventSystemSleep"] as? Bool == true ? "prevent" : model.config["disableChargingPreSleep"] as? Bool == true ? "pause" : "continue" }, set: { option in Task {
                await model.backendSetting(["prevent-system-sleep", "disable"])
                await model.backendSetting(["prevent-idle-sleep", "disable"])
                await model.backendSetting(["disable-charging-pre-sleep", option == "pause" ? "enable" : "disable"])
                if option == "prevent" { await model.backendSetting(["prevent-system-sleep", "enable"]) }
            } })) { Text("Continue as Before").tag("continue"); Text("Stop Charging when Sleeping").tag("pause"); Text("Disable Sleep until Charge Limit").tag("prevent") }.disabled(!model.ready || !model.capabilities.sleepHooks || model.busy)
            Text("Firmware-managed targets can persist during sleep without these hooks.").font(.caption).foregroundStyle(.secondary)
        }
        ManualSleepWidget(model: model)
        CareCard(title: "Manual Sleep Control", symbol: "moon") {
            Stepper("Re-enable Sleep at \(model.state.preferences.sleepBatteryThreshold)%", value: model.preference(\.sleepBatteryThreshold), in: 5...95)
            Toggle("Re-enable Sleep when Unplugged", isOn: model.preference(\.sleepOnUnplug))
            Stepper("Custom duration: \(model.state.preferences.manualSleepDurationMinutes) minutes (0 = until stopped)", value: model.preference(\.manualSleepDurationMinutes), in: 0...1440, step: 15)
        }
        CareCard(title: "Advanced Settings", symbol: "slider.horizontal.3") {
            Toggle("Allow Discharge with Lid Closed", isOn: Binding(get: { model.care?.keepAwakeDuringDischarge ?? false }, set: { value in Task { await model.changeCare(["keepAwakeDuringDischarge": value]) } })).disabled(!model.gardenReady || !model.capabilities.adapterControl || model.busy)
            Toggle("Stop Charging when App Closed", isOn: model.preference(\.stopOnQuit)).disabled(!model.directControl || !model.gardenReady)
            Toggle("Lock Screen when Lid Closed while Sleep Disabled", isOn: model.preference(\.lockWhenLidClosed))
            Toggle("Keep Display Awake while Sleep Disabled", isOn: model.preference(\.keepDisplayAwake))
            Toggle("Mute when Display is off and Sleep is Disabled", isOn: model.preference(\.muteDuringDisplaySleep))
            Text("Sleep sessions preserve and restore the previous system policy. Audio and lock options run while ChargeGarden is open. Manual Sleep and physical hardware behavior still depend on macOS.").font(.caption).foregroundStyle(.secondary)
        }
    }
}
struct EnergyOptions: View {
    @ObservedObject var model: BatteryModel
    var body: some View {
        CareCard(title: "Energy Use", symbol: "waveform.path.ecg") {
            Picker("Show Apps Above", selection: model.preference(\.energyUsageThreshold)) { Text("Low Usage").tag("low"); Text("Medium Usage").tag("medium"); Text("High Usage").tag("high") }
            Toggle("Include Background Processes", isOn: model.preference(\.includeBackground))
            Toggle("Compact Power Mode Widget", isOn: model.preference(\.compactPowerMode))
        }
    }
}
struct MenuBarSettings: View {
    @ObservedObject var model: BatteryModel
    var body: some View {
        CareCard(title: "Main Icon Style", symbol: "menubar.rectangle") {
            Picker("Style", selection: model.preference(\.iconStyle)) {
                Text("Don't Show").tag("none"); Text("Leaf").tag("leaf"); Text("Live Status").tag("status"); Text("Battery").tag("battery"); Text("Battery Colored").tag("colored"); Text("Compact Battery").tag("ios")
            }
            Toggle("Low Power Mode Tint", isOn: model.preference(\.lowPowerTint))
            Slider(value: model.preference(\.menuSpacing), in: 0...20, step: 1) { Text("Item Spacing") }
            Text("Item spacing: \(Int(model.state.preferences.menuSpacing))").font(.caption)
            Slider(value: model.preference(\.updateInterval), in: 2...20, step: 1) { Text("Update Interval") }
            Text("Update every \(Int(model.state.preferences.updateInterval)) seconds").font(.caption)
            Picker("Right-Click", selection: model.preference(\.rightClickAction)) { Text("Like Left Click").tag("popover"); Text("Quick Actions").tag("context"); Text("Top Up").tag("topUp"); Text("Pause Charging").tag("pause"); Text("Open Dashboard").tag("dashboard") }
        }
        CareCard(title: "Selected Menu Bar Items", symbol: "line.3.horizontal") {
            Text("Drag to reorder. Toggle the icon beside any value.").font(.caption).foregroundStyle(.secondary)
            ForEach(model.state.preferences.menuItems, id: \.self) { id in
                HStack {
                    Image(systemName: "line.3.horizontal")
                    Text(MenuMetric.catalog.first(where: { $0.id == id })?.title ?? id)
                    Spacer()
                    Toggle("Icon", isOn: Binding(get: { model.state.preferences.menuItemIcons.contains(id) }, set: { value in model.customize { if value { $0.menuItemIcons.append(id) } else { $0.menuItemIcons.removeAll { $0 == id } } } })).toggleStyle(.checkbox)
                    Button { model.customize { $0.menuItems.removeAll { $0 == id } } } label: { Image(systemName: "minus.circle") }.buttonStyle(.borderless)
                }.font(.caption).padding(.vertical, 4).draggable(id).dropDestination(for: String.self) { items, _ in
                    guard let source = items.first, source != id, let from = model.state.preferences.menuItems.firstIndex(of: source) else { return false }
                    model.customize { $0.menuItems.remove(at: from); $0.menuItems.insert(source, at: $0.menuItems.firstIndex(of: id) ?? 0) }; return true
                }
            }
            Menu("Add Item") { ForEach(MenuMetric.catalog) { item in if !model.state.preferences.menuItems.contains(item.id) { Button(item.title) { model.customize { $0.menuItems.append(item.id) } } } } }
            Button("Reset Menu Bar") { model.customize { $0.menuItems = ["percentage"]; $0.menuItemIcons = []; $0.iconStyle = "status" } }
        }
    }
}
struct WidgetSettings: View {
    @ObservedObject var model: BatteryModel
    var body: some View {
        CareCard(title: "Popover", symbol: "rectangle.3.group") {
            Toggle("Show on Startup", isOn: model.preference(\.showOnStartup))
            Toggle("Popup Animation", isOn: model.preference(\.popupAnimation))
            Toggle("Compact Spacing", isOn: model.preference(\.compact))
            Picker("Graph History", selection: model.preference(\.graphMinutes)) { Text("15 minutes").tag(15); Text("1 hour").tag(60); Text("6 hours").tag(360); Text("24 hours").tag(1440) }
        }
        CareCard(title: "Popover Style", symbol: "rectangle.on.rectangle") {
            Picker("Style", selection: model.preference(\.popoverPreset)) { ForEach(PopoverPreset.all) { Text($0.title).tag($0.id) } }
            Text(PopoverPreset.find(model.state.preferences.popoverPreset).detail).font(.caption).foregroundStyle(.secondary)
            Text("Presets change only the menu bar popover. Choose Same as Dashboard to use the widget list below.").font(.caption).foregroundStyle(.secondary)
        }
        CareCard(title: "Widgets", symbol: "square.grid.2x2") {
            Text("Enable widgets here; use Edit Layout in the dashboard to drag them into order.").font(.caption).foregroundStyle(.secondary)
            ForEach(WidgetDefinition.all) { item in
                Toggle(item.title, isOn: Binding(get: { !model.state.preferences.hiddenWidgets.contains(item.id) }, set: { value in model.customize { if !$0.widgetOrder.contains(item.id) { $0.widgetOrder.append(item.id) }; if value { $0.hiddenWidgets.removeAll { $0 == item.id } } else { $0.hiddenWidgets.append(item.id) } } }))
            }
        }
        CareCard(title: "Specifications Fields", symbol: "list.bullet") {
            ForEach(MenuMetric.catalog.filter { !["topUp", "heat", "sailing", "calibration"].contains($0.id) }) { item in
                Toggle(item.title, isOn: Binding(get: { model.state.preferences.specificationFields.contains(item.id) }, set: { value in model.customize { if value { $0.specificationFields.append(item.id) } else { $0.specificationFields.removeAll { $0 == item.id } } } }))
            }
        }
    }
}
struct OtherAppearanceSettings: View {
    @ObservedObject var model: BatteryModel
    var body: some View {
        CareCard(title: "Other", symbol: "cube") {
            Toggle("Show Dock Icon", isOn: model.preference(\.showDockIcon))
            Toggle("Reduce Transparency", isOn: model.preference(\.reduceTransparency))
            Toggle("Restore Window Layout on Relaunch", isOn: model.preference(\.restoreWindowLayout))
            Picker("Appearance Mode", selection: model.preference(\.theme)) { Text("System").tag("system"); Text("Light").tag("light"); Text("Dark").tag("dark") }
            Picker("Accent Color", selection: model.preference(\.accent)) { Text("Blue").tag("blue"); Text("Green").tag("green"); Text("Orange").tag("orange"); Text("Purple").tag("purple") }
            Toggle("Fahrenheit", isOn: model.preference(\.temperatureFahrenheit))
        }
        CareCard(title: "MagSafe LED", symbol: "lightbulb") {
            Picker("LED Setting", selection: Binding(get: { model.config["controlMagSafeLED"] as? String ?? "disabled" }, set: { mode in Task { await model.backendSetting(["magsafe-led", mode == "enabled" ? "enable" : mode == "disabled" ? "disable" : "always-off"]) } })) { Text("System").tag("disabled"); Text("Indicate Charge Limit").tag("enabled"); Text("Always Off").tag("always-off") }.disabled(!model.capabilities.magSafeLED || model.busy)
            Toggle("Blink Orange during Discharge", isOn: Binding(get: { model.care?.blinkDuringDischarge ?? false }, set: { value in Task { await model.changeCare(["blinkDuringDischarge": value]) } })).disabled(!model.gardenReady || !model.capabilities.magSafeLED || model.busy)
            Toggle("Off During Sleep", isOn: Binding(get: { model.care?.magSafeOffDuringSleep ?? false }, set: { value in Task { await model.changeCare(["magSafeOffDuringSleep": value]) } })).disabled(!model.gardenReady || !model.capabilities.magSafeLED || model.busy)
        }
    }
}
struct GeneralSettings: View {
    @ObservedObject var model: BatteryModel
    @State private var confirmingReset = false
    var body: some View {
        CareCard(title: "General", symbol: "gearshape") {
            Toggle("Launch at Login", isOn: Binding(get: { model.loginEnabled }, set: { model.toggleLogin($0) }))
            Toggle("Apply My Limit on User Switching", isOn: model.preference(\.perUserLimits))
            Toggle("Background Dashboard Updates", isOn: model.preference(\.backgroundDashboardUpdates))
            Toggle("macOS Notifications", isOn: model.preference(\.systemNotifications))
            Text("Tells you when an action isn't possible (for example Top Up while unplugged), when the Mac charged above your limit and when macOS calibration needs the cable reconnected.").font(.caption).foregroundStyle(.secondary)
            Button("Back Up Settings…") { model.backupSettings() }
            Button("Restore Settings…") { model.restoreSettings() }
            Button("Install / Update Helper…") { Task { await model.install() } }.disabled(model.busy)
            Button("Export Debug File…") { model.exportDiagnostics() }
        }
        CareCard(title: "Setup", symbol: "sparkles") {
            Button("Onboarding and Quick Setup Survey…") { model.customize { $0.onboardingCompleted = false }; model.selectedTab = "dashboard" }
            Toggle("Show Onboarding After Reset", isOn: model.preference(\.showOnboardingAfterReset))
            Button("Reset Settings…", role: .destructive) { confirmingReset = true }
        }
        .alert("Reset Settings?", isPresented: $confirmingReset) {
            Button("Cancel", role: .cancel) {}
            Button("Reset", role: .destructive) { model.resetSettings() }
        } message: { Text("All ChargeGarden settings go back to their defaults. Your charge limit, schedules and task history are kept, and the helper's battery-care settings don't change. A copy of the current settings is saved next to them as state.json.before-reset.") }
    }
}
struct SupportSettings: View {
    @ObservedObject var model: BatteryModel
    var body: some View {
        CareCard(title: "Help & Resources", symbol: "questionmark.circle") {
            Text("ChargeGarden is an independent battery-care app. Full source is included in the app's Resources folder.")
            Text("Hardware backend: " + model.capabilities.chargeControlMode).font(.caption)
            Button("Export Debug File…") { model.exportDiagnostics() }
            DisclosureGroup("Diagnostics") { Text(model.details).font(.system(size: 10, design: .monospaced)).textSelection(.enabled) }
            Link("Battery backend community", destination: URL(string: "https://github.com/charlie0129/batt")!)
        }
    }
}
extension BatteryModel {
    func preference<T>(_ key: WritableKeyPath<Preferences, T>) -> Binding<T> { Binding(get: { self.state.preferences[keyPath: key] }, set: { value in self.customize { $0[keyPath: key] = value } }) }
}
