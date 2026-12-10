import SwiftUI
import AppKit

/// The window's navigation: seven sections, some with sub-pages. Every older tab id (deep links,
/// Feature Finder, ⌘, and saved state) still resolves, so a sub-page is reachable directly.
struct NavSection: Identifiable {
    let id: String
    let title: String
    let symbol: String
    let subtitle: String
    let tabs: [(id: String, title: String)]
    var color: Color {
        switch id {
        case "dashboard": return Hue.time
        case "insights": return Hue.insights
        case "charge": return Hue.charge
        case "energy": return Hue.sleep
        case "schedule": return Hue.automation
        case "general": return Hue.settings
        default: return Hue.help
        }
    }

    static let all: [NavSection] = [
        .init(id: "dashboard", title: "Dashboard", symbol: "square.grid.2x2", subtitle: "Your battery at a glance.", tabs: [("dashboard", "Dashboard")]),
        .init(id: "insights", title: "Insights", symbol: "chart.line.uptrend.xyaxis", subtitle: "How you charge, and how the battery is ageing.", tabs: [("insights", "Insights")]),
        .init(id: "charge", title: "Charging", symbol: "battery.100percent.bolt", subtitle: "Charge limit, longevity, heat protection and calibration.", tabs: [("charge", "Charge Control"), ("magsafe", "MagSafe LED")]),
        .init(id: "energy", title: "Power & Sleep", symbol: "leaf", subtitle: "Power modes, energy use and what happens while the Mac sleeps.", tabs: [("energy", "Energy"), ("sleep", "Sleep")]),
        .init(id: "schedule", title: "Automation", symbol: "calendar.badge.clock", subtitle: "Scheduled actions, Shortcuts and automation links.", tabs: [("schedule", "Schedules"), ("shortcuts", "Shortcuts & Links")]),
        .init(id: "general", title: "Settings", symbol: "gearshape", subtitle: "How ChargeGarden looks and behaves.", tabs: [("general", "General"), ("appearance", "Appearance"), ("menubar", "Menu Bar"), ("popover", "Popover")]),
        .init(id: "help", title: "Help", symbol: "questionmark.circle", subtitle: "Find any feature, export diagnostics and get support.", tabs: [("features", "Feature Finder"), ("help", "Diagnostics")])
    ]

    /// Older ids that now share a page with a newer one.
    static func canonical(_ tab: String) -> String {
        switch tab {
        case "care": return "charge"
        case "other": return "appearance"
        case "automation": return "schedule"
        default: return tab
        }
    }
    /// The section that owns a tab; unknown ids land on Help, as the old default page did.
    static func section(for tab: String) -> NavSection {
        let tab = canonical(tab)
        return all.first { $0.tabs.contains { $0.id == tab } } ?? all.last!
    }
    /// A sub-page's own subtitle, so Energy and Sleep describe themselves instead of repeating
    /// the section's shared sentence. nil falls back to the section subtitle.
    static func subtitle(for tab: String) -> String? {
        switch canonical(tab) {
        case "charge": return "Limit, longevity and heat protection."
        case "magsafe": return "LED charging indication."
        case "energy": return "Power modes and top energy users."
        case "sleep": return "Sleep and wake behaviour."
        case "schedule": return "Actions that run at a set time."
        case "shortcuts": return "Shortcuts actions and links."
        case "general": return "Startup, limits and the helper."
        case "appearance": return "Theme, accent and layout."
        case "menubar": return "Icon, metrics and refresh rate."
        case "popover": return "Contents and opening behaviour."
        case "features": return "Find a feature by name or keyword."
        case "help": return "Diagnostics and backend support."
        default: return nil
        }
    }
}

struct ReferenceAppView: View {
    @ObservedObject var model: BatteryModel
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.colorScheme) private var colorScheme
    @Namespace private var sidebarSelection
    @State private var confirmingHelperUpdate = false
    @State private var hoveredSection: String?
    var menu = false
    var body: some View {
        Group {
            if menu {
                PopoverView(model: model)
            } else {
                HStack(spacing: 0) {
                    sidebar.frame(width: 220)
                    Divider()
                    VStack(spacing: 0) {
                        ScrollView {
                            page.padding(.horizontal, 28).padding(.top, 24).padding(.bottom, 28)
                                .frame(maxWidth: 1120, alignment: .topLeading)
                                .frame(maxWidth: .infinity, alignment: .top)
                        }
                        .id(NavSection.canonical(model.selectedTab))
                        .transition(Motion.Transition.page)
                        .background(alignment: .top) {
                            // A soft glow of the section's colour behind the page header.
                            LinearGradient(colors: [NavSection.section(for: model.selectedTab).color.opacity(0.13), .clear], startPoint: .top, endPoint: .bottom)
                                .frame(height: 220)
                                .allowsHitTesting(false)
                                .accessibilityHidden(true)
                                .animation(reduceMotion ? nil : Motion.gentle, value: NavSection.section(for: model.selectedTab).id)
                        }
                        statusFooter
                    }
                }.frame(minWidth: 920, idealWidth: 1000, minHeight: 730, idealHeight: 810)
                    .background(WindowLayoutProbe(restore: model.state.preferences.restoreWindowLayout))
                    .sheet(isPresented: Binding(get: { !model.state.preferences.onboardingCompleted }, set: { shown in if !shown && !model.state.preferences.onboardingCompleted { model.customize { $0.onboardingCompleted = true } } })) { OnboardingView(model: model) }
            }
        }
        .background(ThemedBackdrop())
        .preferredColorScheme(model.state.preferences.theme == "system" ? nil : model.state.preferences.theme == "light" ? .light : .dark)
        .tint(model.accentColor)
        .environment(\.cardAccent, model.accentColor)
    }
    var sidebar: some View {
        VStack(alignment: .leading, spacing: 0) {
            SidebarBrand(model: model)
                .padding(.horizontal, 14).padding(.top, 16).padding(.bottom, 12)
            ScrollView {
                VStack(alignment: .leading, spacing: 2) {
                    ForEach(NavSection.all) { section in nav(section) }
                }
                .padding(.horizontal, 10)
                .padding(.vertical, 4)
            }
            Spacer(minLength: 0)
            Divider().opacity(0.6)
            Button { NSApplication.shared.terminate(nil) } label: {
                Label("Quit ChargeGarden", systemImage: "power")
                    .font(.system(size: 12))
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(.horizontal, 10).padding(.vertical, 8)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .foregroundStyle(.secondary)
            .padding(.horizontal, 10).padding(.vertical, 8)
        }
        .background(model.state.preferences.reduceTransparency ? Color(nsColor: .windowBackgroundColor) : Color.primary.opacity(0.03))
    }
    func nav(_ section: NavSection) -> some View {
        let selected = NavSection.section(for: model.selectedTab).id == section.id
        let hovered = hoveredSection == section.id
        return Button { Motion.run(reduceMotion) { model.selectedTab = section.tabs[0].id } } label: {
            HStack(spacing: 10) {
                SymbolTile(symbol: section.symbol, size: 24, color: section.color)
                Text(section.title)
                    .font(.system(size: 13, weight: selected ? .semibold : .regular))
                    .foregroundStyle(selected ? Color.primary : Color.primary.opacity(hovered ? 1 : 0.85))
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.horizontal, 8)
            .padding(.vertical, 6)
            .background {
                if selected {
                    RoundedRectangle(cornerRadius: DS.Radius.control, style: .continuous)
                        .fill(section.color.opacity(0.18))
                        .matchedGeometryEffect(id: "sidebarActive", in: sidebarSelection)
                } else if hovered {
                    RoundedRectangle(cornerRadius: DS.Radius.control, style: .continuous)
                        .fill(Color.primary.opacity(colorScheme == .dark ? 0.06 : 0.045))
                }
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(section.title)
        .accessibilityAddTraits(selected ? .isSelected : [])
        .onHover { inside in
            if inside { hoveredSection = section.id }
            else if hoveredSection == section.id { hoveredSection = nil }
        }
        .animation(reduceMotion ? nil : Motion.gentle, value: hovered)
    }
    @ViewBuilder var page: some View {
        let tab = NavSection.canonical(model.selectedTab)
        let section = NavSection.section(for: tab)
        VStack(alignment: .leading, spacing: 20) {
            if section.id != "dashboard" {
                PageHeader(title: section.title, subtitle: NavSection.subtitle(for: tab) ?? section.subtitle, symbol: section.symbol, color: section.color) {
                    if section.tabs.count > 1 {
                        Picker("Page", selection: Binding(get: { tab }, set: { value in Motion.run(reduceMotion) { model.selectedTab = value } })) {
                            ForEach(section.tabs, id: \.id) { Text($0.title).tag($0.id) }
                        }
                        .pickerStyle(.segmented)
                        .labelsHidden()
                        .controlSize(.small)
                        .fixedSize()
                    }
                }
            }
            if tab == "dashboard" {
                WidgetDashboard(model: model)
            } else {
                settingsPage(tab).toggleStyle(SettingsSwitchStyle()).buttonStyle(PillButtonStyle())
            }
        }
    }
    @ViewBuilder func settingsPage(_ tab: String) -> some View {
        VStack(alignment: .leading, spacing: 20) {
            switch tab {
            case "insights": InsightsPage(model: model)
            case "features": FeatureDirectory(model: model)
            case "charge": ChargeReferenceSettings(model: model)
            case "sleep": AdvancedSleepSettings(model: model)
            case "energy": VStack(spacing: 20) { PowerModeWidget(model: model, forceExpanded: true); EnergyWidget(model: model); EnergyOptions(model: model) }
            case "schedule": AutomationSettings(model: model, section: "schedule")
            case "shortcuts": AutomationSettings(model: model, section: "shortcuts")
            case "menubar": MenuBarSettings(model: model)
            case "popover": WidgetSettings(model: model)
            case "appearance": AppearanceSettings(model: model)
            case "magsafe": MagSafeSettingsPage(model: model)
            case "general": GeneralSettings(model: model)
            default: SupportSettings(model: model)
            }
        }
    }
    var statusFooter: some View {
        VStack(alignment: .leading, spacing: 6) {
            Divider().opacity(0.6)
            if model.competingController {
                Label("AlDente is also running. Quit it so ChargeGarden can control charging reliably.", systemImage: "exclamationmark.triangle.fill")
                    .font(.caption).foregroundStyle(.orange).padding(.horizontal, 20)
            }
            HStack(alignment: .center, spacing: 8) {
                Circle()
                    .fill(model.ready ? (model.helperCurrent ? Hue.charge : Hue.heat) : Color.secondary)
                    .frame(width: 7, height: 7)
                    .accessibilityHidden(true)
                Text(model.message).font(.caption).foregroundStyle(.secondary).lineLimit(2).textSelection(.enabled)
                Spacer()
                if model.busy { ProgressView().controlSize(.small) }
                if !model.helperCurrent { Button(model.ready ? "Update helper…" : "Install helper…") { confirmingHelperUpdate = true }.controlSize(.small).disabled(model.busy || !model.battery.available) }
            }.padding(.horizontal, 20).padding(.bottom, 10).padding(.top, 2)
            .alert("Install or Update Charging Helper?", isPresented: $confirmingHelperUpdate) {
                Button("Cancel", role: .cancel) {}
                Button("Install / Update") { Task { await model.install() } }
            } message: { Text(BatteryModel.helperV4Explanation) }
        }
    }
    func showMain() { DashboardWindowController.shared.show(model: model) }
}

/// Window background that follows the resolved colour scheme (System, Light or Dark).
struct ThemedBackdrop: View {
    @Environment(\.colorScheme) private var colorScheme
    var body: some View { DS.windowBackground(dark: colorScheme == .dark).ignoresSafeArea() }
}

/// App identity and the live state at the top of the sidebar, so every page shows the battery.
struct SidebarBrand: View {
    @ObservedObject var model: BatteryModel
    var body: some View {
        HStack(spacing: 10) {
            Image(systemName: "leaf.fill")
                .font(.system(size: 15, weight: .semibold))
                .foregroundStyle(Contrast.tile(model.stateHue).ink)
                .frame(width: 32, height: 32)
                .background(LinearGradient(colors: [Contrast.tile(model.stateHue).top, Contrast.tile(model.stateHue).bottom], startPoint: .topLeading, endPoint: .bottomTrailing),
                            in: RoundedRectangle(cornerRadius: 9, style: .continuous))
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 1) {
                Text("ChargeGarden").font(.system(size: 13, weight: .semibold))
                Text(BatteryReadoutCopy.percentageText(percent: model.battery.percent, available: model.battery.available) + " · " + model.statusTitle)
                    .font(.caption).foregroundStyle(.secondary).lineLimit(1)
                    .contentTransition(.numericText())
            }
        }
        .accessibilityElement(children: .combine)
    }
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
/// The state chip on the longevity card: applied or merely suggested.
struct LongevityStatusPill: View {
    var active: Bool
    @Environment(\.colorScheme) private var colorScheme
    var body: some View {
        let dark = colorScheme == .dark
        let hue = active ? Hue.charge : Hue.settings
        let background = Contrast.tinted(hue, alpha: Contrast.pillAlpha, context: Hue.health, dark: dark)
        Text(active ? "Active" : "Not applied")
            .font(.system(size: 10.5, weight: .semibold))
            .foregroundStyle(Contrast.ink(hue, on: background, dark: dark).color)
            .padding(.horizontal, 8).padding(.vertical, 3)
            .background(background.color, in: Capsule())
            .overlay(Capsule().strokeBorder(hue.opacity(dark ? 0.35 : 0.28), lineWidth: 1))
            .accessibilityLabel(active ? "Longevity profile active" : "Longevity profile not applied")
    }
}
struct ChargeReferenceSettings: View {
    @ObservedObject var model: BatteryModel
    @State private var maxTemperature = 35.0
    @State private var sailing = 5
    var body: some View {
        ChargeWidget(model: model)
        CareCard(title: "Battery Longevity", symbol: "heart.fill") {
            let active = model.longevityProfileActive
            HStack(alignment: .firstTextBaseline, spacing: DS.Space.s) {
                Label("Prioritize battery longevity", systemImage: "leaf")
                    .font(.system(size: 12.5, weight: .medium))
                Spacer(minLength: DS.Space.s)
                LongevityStatusPill(active: active)
            }
            SettingsGroup {
                SettingsValueRow(title: "Charge limit", value: "50%", first: true)
                SettingsValueRow(title: "Sailing", value: "45–50%")
                SettingsValueRow(title: "Heat protection", value: "35 °C")
                SettingsValueRow(title: "Low Power Mode", value: "Battery and adapter")
            }
            Text("Normal sleep stays available. The battery reaches the lower range through normal use; forced discharge stays off.").font(.caption2).foregroundStyle(.secondary)
            Text("This trades portable runtime and peak performance for lower charge exposure and energy use. It cannot repair existing battery wear or guarantee a specific health percentage. Use Top Up before a trip; calibration is for gauge accuracy, not restoring capacity.").font(.caption2).foregroundStyle(.secondary)
            if !active {
                Button("Apply Longevity Profile") { Task { await model.enableLongevityProfile() } }
                    .buttonStyle(PillButtonStyle(color: Hue.charge, prominent: true))
                    .disabled(!model.gardenReady || !model.directControl || model.busy || model.calibrationActive)
            }
        }
        CareCard(title: "Charge Control", symbol: "bolt.badge.a") {
            MacOSPolicyStatus(model: model)
            SettingsGroup {
                SettingsToggleRow(title: "Allow Charge Limits Below 80%",
                                  detail: "Let the charge limit go below macOS's 80% floor.",
                                  isOn: model.preference(\.allowBelow80), first: true)
                SettingsToggleRow(title: "Automatic Discharge",
                                  detail: "Stay plugged in and discharge whenever the battery is above the limit.",
                                  isOn: Binding(get: { model.care?.automaticDischarge ?? false }, set: { value in Task { await model.changeCare(["automaticDischarge": value]) } }),
                                  disabled: !model.gardenReady || !model.capabilities.adapterControl || model.busy)
                SettingsToggleRow(title: "Sailing Mode",
                                  detail: "Pause charging until the battery falls to the lower edge of the band.",
                                  isOn: Binding(get: { (model.config["lowerLimitDelta"] as? Int ?? 0) > 0 }, set: { value in Task { await model.setSailing(value ? sailing : 0) } }),
                                  disabled: !canEditSailing)
                SettingsRow(title: "Sailing Level", detail: "The lower edge sits this far below the charge limit.") {
                    HStack(spacing: DS.Space.s) {
                        Stepper("\(sailing)%", value: $sailing, in: 1...maximumSailing)
                            .fixedSize()
                            .accessibilityLabel("Sailing Level")
                            .accessibilityValue("\(sailing) percent")
                        Button("Apply") { Task { await model.setSailing(sailing) } }
                            .controlSize(.small)
                            .disabled(sailing == model.config["lowerLimitDelta"] as? Int)
                            .accessibilityLabel("Apply Sailing Level")
                    }
                }
                .disabled(!canEditSailing)
                SettingsToggleRow(title: "Heat Protection",
                                  detail: "Pause charging above the temperature limit.",
                                  isOn: Binding(get: { model.care?.heatEnabled ?? false }, set: { value in Task { await model.changeCare(["heatEnabled": value, "maxTemperature": maxTemperature]) } }),
                                  disabled: !model.gardenReady || !model.directControl || model.busy)
                SettingsRow(title: "Maximum Temperature") {
                    HStack(spacing: DS.Space.s) {
                        Stepper("\(Int(maxTemperature)) °C", value: $maxTemperature, in: 25...45)
                            .fixedSize()
                            .accessibilityLabel("Maximum Temperature")
                            .accessibilityValue("\(Int(maxTemperature)) degrees Celsius")
                        Button("Save") { Task { await model.changeCare(["maxTemperature": maxTemperature]) } }
                            .controlSize(.small)
                            .disabled(!model.gardenReady || model.busy)
                            .accessibilityLabel("Save Maximum Temperature")
                    }
                }
            }
            Text("Sailing pauses micro-charging until the lower boundary is reached. Top Up and Calibration temporarily bypass it.").font(.caption2).foregroundStyle(.secondary)
        }
        CalibrationWidget(model: model)
        CareCard(title: "After macOS Calibration", symbol: "apple.logo") {
            SettingsGroup {
                SettingsRow(title: "When macOS finishes charging to full", first: true) {
                    Picker("When macOS finishes charging to full", selection: Binding(get: { model.careValues["afterMacOSCalibration"] as? String ?? "discharge" }, set: { mode in Task { await model.changeCare(["afterMacOSCalibration": mode]) } })) {
                        Text("Discharge to Charge Limit").tag("discharge"); Text("Continue Calibration").tag("continue")
                    }
                    .labelsHidden()
                    .fixedSize()
                    .disabled(!model.gardenReady || model.busy)
                }
            }
            Text("macOS automatic calibration owns charging until its override ends. Charge changes are locked while that system override is active.").font(.caption2).foregroundStyle(.secondary)
        }
        .task { maxTemperature = model.care?.maxTemperature ?? 35; syncSailing() }
        .onChange(of: model.care?.maxTemperature) { _, value in if let value { maxTemperature = value } }
        .onChange(of: model.config["lowerLimitDelta"] as? Int) { _, _ in syncSailing() }
        .onChange(of: model.chargeLimitTarget) { _, _ in syncSailing() }
    }
    private var canEditSailing: Bool { model.canSetChargeLimit && model.care?.topUp != true && model.chargeLimitTarget > 20 }
    private var maximumSailing: Int { min(30, max(1, model.chargeLimitTarget - 20)) }
    private func syncSailing() {
        let current = model.config["lowerLimitDelta"] as? Int ?? 0
        sailing = min(current > 0 ? current : sailing, maximumSailing)
    }
}
struct AdvancedSleepSettings: View {
    @ObservedObject var model: BatteryModel
    @State private var showAdvanced = false
    func flag(_ key: String) -> Bool { model.config[key] as? Bool == true }
    var body: some View {
        CareCard(title: "Sleep Behavior", symbol: "moon.zzz") {
            SettingsGroup {
                SettingsToggleRow(title: "Stop Charging when Sleeping",
                                  detail: "Charging pauses right before the Mac sleeps, so it wakes at the same level instead of charging to 100%. It resumes after waking.",
                                  isOn: Binding(get: { flag("disableChargingPreSleep") }, set: { on in Task { await model.backendSetting(["disable-charging-pre-sleep", on ? "enable" : "disable"]) } }),
                                  disabled: !model.ready || !model.capabilities.sleepHooks || model.busy,
                                  first: true)
                SettingsToggleRow(title: "Disable Sleep until Charge Limit",
                                  detail: "While plugged in and charging toward your limit, the Mac stays awake (even with the lid closed). At the limit, or when you unplug, normal sleep comes back.",
                                  isOn: Binding(get: { flag("preventSystemSleep") }, set: { on in Task { await model.backendSetting(["prevent-system-sleep", on ? "enable" : "disable"]) } }),
                                  disabled: !model.ready || !model.capabilities.sleepHooks || model.busy)
            }
        }
        ManualSleepWidget(model: model)
        CareCard(title: "Manual Sleep Control", symbol: "moon") {
            SettingsGroup {
                SettingsRow(title: "Re-enable Sleep at", first: true) {
                    Stepper("\(model.state.preferences.sleepBatteryThreshold)%", value: model.preference(\.sleepBatteryThreshold), in: 5...95)
                        .fixedSize()
                        .accessibilityLabel("Re-enable Sleep at")
                        .accessibilityValue("\(model.state.preferences.sleepBatteryThreshold) percent")
                }
                SettingsToggleRow(title: "Re-enable Sleep when Unplugged",
                                  detail: "With this on, Sleep Control ends as soon as you unplug and can't be started on battery.",
                                  isOn: model.preference(\.sleepOnUnplug))
            }
        }
        CareCard(title: "Advanced", symbol: "slider.horizontal.3") {
            DisclosureGroup("Show Advanced Settings", isExpanded: $showAdvanced) {
                VStack(alignment: .leading, spacing: 12) {
                    Text("These apply whenever ChargeGarden keeps your Mac awake: Disable Sleep until Charge Limit, Sleep Control, Calibration Mode or Discharge with the lid closed.").font(.caption).foregroundStyle(.secondary)
                    SettingsGroup {
                        SettingsRow(title: "Allow Display Sleep and Screen Saver", first: true) {
                            Picker("Allow Display Sleep and Screen Saver", selection: model.preference(\.keepDisplayAwake)) { Text("Follow macOS").tag(false); Text("Never").tag(true) }
                                .labelsHidden().fixedSize()
                        }
                        SettingsToggleRow(title: "Mute when Display is off and Sleep is Disabled", isOn: model.preference(\.muteDuringDisplaySleep))
                        SettingsToggleRow(title: "Lock Screen when Lid Closed while Sleep Disabled",
                                          detail: "Locks when you close the lid while plugged in, ChargeGarden is keeping the Mac awake and no external display is connected.",
                                          isOn: model.preference(\.lockWhenLidClosed))
                        SettingsToggleRow(title: "Stop Charging when App Closed",
                                          detail: "On: quitting ChargeGarden stops charging at the current level until you open it again. Off: the helper keeps holding your charge limit while the app is closed, so the Mac never charges past it. While the Mac is shut down, no software can limit charging; Apple silicon resets the limit in firmware and ChargeGarden reapplies it at boot. Intel Macs can keep the limit in hardware while off.",
                                          isOn: model.preference(\.stopOnQuit),
                                          disabled: !model.directControl || !model.gardenReady)
                        SettingsToggleRow(title: "Discharge with Lid Closed",
                                          detail: "Keeps the Mac awake during Discharge so it continues with the lid closed. In clamshell mode (external display) ChargeGarden does this automatically.",
                                          isOn: Binding(get: { model.care?.keepAwakeDuringDischarge ?? false }, set: { value in Task { await model.changeCare(["keepAwakeDuringDischarge": value]) } }),
                                          disabled: !model.gardenReady || !model.capabilities.adapterControl || model.busy)
                    }
                }.padding(.top, 6)
            }
        }
    }
}
struct EnergyOptions: View {
    @ObservedObject var model: BatteryModel
    var body: some View {
        CareCard(title: "Energy Use", symbol: "waveform.path.ecg") {
            SettingsGroup {
                SettingsRow(title: "Show Apps Above",
                            detail: "Low lists apps with light energy use too; Medium is close to what macOS reports; High only shows the most demanding apps, such as video editors, 3D tools and games.",
                            first: true) {
                    Picker("Show Apps Above", selection: model.preference(\.energyUsageThreshold)) { Text("Low Usage").tag("low"); Text("Medium Usage (macOS default)").tag("medium"); Text("High Usage").tag("high") }
                        .labelsHidden().fixedSize()
                }
                SettingsToggleRow(title: "Include Background Processes",
                                  detail: "Also lists background processes and system services (for example mediaanalysisd). They usually can't be quit safely, so they have no Quit button.",
                                  isOn: model.preference(\.includeBackground))
                SettingsRow(title: "Power Mode widget") {
                    Picker("Power Mode widget", selection: model.preference(\.compactPowerMode)) { Text("Full").tag(false); Text("Compact (only while Low or High Power Mode is on)").tag(true) }
                        .labelsHidden().fixedSize()
                }
            }
        }
    }
}
struct MenuBarSettings: View {
    @ObservedObject var model: BatteryModel
    let groups: [(String, [String])] = [
        ("Battery Health", ["health", "capacity", "condition", "cycles"]),
        ("Battery Specs", ["hardware", "temperature", "remaining", "current", "voltage", "power", "system"]),
        ("Power Adapter Specs", ["adapterCurrent", "adapterVoltage", "adapterPower"]),
        ("ChargeGarden Status (shown only while active)", ["calibration", "heat", "sailing", "topUp"])
    ]
    var body: some View {
        CareCard(title: "Main Icon Style", symbol: "menubar.rectangle") {
            SettingsGroup {
                SettingsRow(title: "Style",
                            detail: "Live Status shows what the Mac is doing: leaf + bolt = charging, leaf + pause = holding at the limit, leaf + arrow = plugged in but running on battery, outline leaf = unplugged. Heat Protection, Top Up and Calibration add their own badge.",
                            first: true) {
                    Picker("Style", selection: model.preference(\.iconStyle)) {
                        Text("Live Status").tag("status"); Text("ChargeGarden Leaf").tag("leaf"); Text("Battery").tag("battery"); Text("Battery (coloured)").tag("colored"); Text("Don't Show").tag("none")
                    }
                    .labelsHidden().fixedSize()
                }
                SettingsToggleRow(title: "Show Percentage", isOn: Binding(get: { model.state.preferences.menuItems.contains("percentage") }, set: { on in model.customize { p in p.menuItems.removeAll { $0 == "percentage" }; if on { p.menuItems.insert("percentage", at: 0) } } }))
                SettingsToggleRow(title: "Low Power Mode Tint", isOn: model.preference(\.lowPowerTint))
            }
        }
        CareCard(title: "Menu Bar Item Catalog", symbol: "square.grid.3x3") {
            Text("Click an item to add it; click it again to remove it.").font(.caption).foregroundStyle(.secondary)
            ForEach(groups, id: \.0) { group in
                Text(group.0).font(.caption.weight(.semibold))
                LazyVGrid(columns: [GridItem(.adaptive(minimum: 150), alignment: .leading)], alignment: .leading, spacing: 6) {
                    ForEach(group.1, id: \.self) { id in
                        let on = model.state.preferences.menuItems.contains(id)
                        let metric = MenuMetric.catalog.first { $0.id == id }
                        MenuMetricChip(title: metric?.title ?? id, symbol: metric?.symbol ?? "circle", on: on) {
                            model.customize { p in if on { p.menuItems.removeAll { $0 == id } } else { p.menuItems.append(id) } }
                        }
                    }
                }
            }
        }
        CareCard(title: "Selected Menu Bar Items", symbol: "line.3.horizontal") {
            Text("Drag to reorder. Click an item to hide or show the icon next to its value.").font(.caption).foregroundStyle(.secondary)
            if model.state.preferences.menuItems.isEmpty {
                EmptyState(symbol: "line.3.horizontal", message: "No items selected.")
            } else {
                SettingsGroup {
                    ForEach(Array(model.state.preferences.menuItems.enumerated()), id: \.element) { index, id in
                        let metric = MenuMetric.catalog.first(where: { $0.id == id })
                        let iconHidden = id == "percentage" || model.state.preferences.hiddenItemIcons.contains(id)
                        SelectedMenuItemRow(id: id,
                                            title: metric?.title ?? id,
                                            symbol: metric?.symbol,
                                            value: model.metric(id),
                                            iconHidden: iconHidden,
                                            first: index == 0,
                                            toggleIcon: {
                                                guard id != "percentage" else { return }
                                                model.customize { p in if p.hiddenItemIcons.contains(id) { p.hiddenItemIcons.removeAll { $0 == id } } else { p.hiddenItemIcons.append(id) } }
                                            },
                                            remove: { model.customize { $0.menuItems.removeAll { $0 == id } } },
                                            move: { source, target in
                                                guard source != target, let from = model.state.preferences.menuItems.firstIndex(of: source) else { return false }
                                                model.customize { $0.menuItems.remove(at: from); $0.menuItems.insert(source, at: $0.menuItems.firstIndex(of: target) ?? 0) }
                                                return true
                                            })
                    }
                }
            }
            HStack(spacing: DS.Space.s) {
                Button("Reset") { model.customize { $0.iconStyle = "status"; $0.menuItems = ["percentage"]; $0.hiddenItemIcons = []; $0.lowPowerTint = true; $0.separateMenuItems = false } }
                Button("Clear All", role: .destructive) { model.customize { $0.menuItems = [] } }
                Spacer(minLength: 0)
            }
        }
        CareCard(title: "Fine-tune", symbol: "slider.horizontal.3") {
            SettingsGroup {
                SettingsToggleRow(title: "Separate Menu Bar Items",
                                  detail: model.state.preferences.separateMenuItems
                                    ? "Each value is its own menu bar item, left of the icon: ⌘-drag it anywhere and it stays there after a relaunch. Changing the list here lines them up in list order again. The percentage stays with the icon."
                                    : "All values share the icon's menu bar item, which redraws the least.",
                                  isOn: model.preference(\.separateMenuItems), first: true)
                SettingsSliderRow(title: "Menu Bar Item Spacing",
                                  valueText: "\(Int(model.state.preferences.menuSpacing)) pt",
                                  value: model.preference(\.menuSpacing), range: 0...20, step: 1,
                                  detail: model.state.preferences.separateMenuItems ? "macOS spaces separate items itself." : "Gap between items (needs at least two items).",
                                  disabled: model.state.preferences.separateMenuItems)
                SettingsSliderRow(title: "Menu Bar Update Interval",
                                  valueText: "\(Int(model.state.preferences.updateInterval)) s",
                                  value: model.preference(\.updateInterval), range: 2...20, step: 1,
                                  detail: "Values refresh every \(Int(model.state.preferences.updateInterval)) s (5–10 s recommended). State changes update the menu bar immediately.")
                SettingsRow(title: "Menu Bar Right-Click") {
                    Picker("Menu Bar Right-Click", selection: model.preference(\.rightClickAction)) {
                        Text("Do Nothing").tag("none"); Text("Start/Stop Charging").tag("toggleCharging")
                        if model.lowPowerSupported { Text("Turn Low Power Mode On/Off").tag("toggleLowPower") }
                        Text("Like Left Click").tag("popover"); Text("Open Dashboard").tag("dashboard"); Text("Quick Actions Menu").tag("context")
                    }
                    .labelsHidden().fixedSize()
                }
            }
        }
    }
}

/// A catalog item chip with a real selected state: quiet and neutral when off, tinted with a
/// checkmark when the metric is in the menu bar.
struct MenuMetricChip: View {
    var title: String
    var symbol: String
    var on: Bool
    var action: () -> Void
    @Environment(\.cardHue) private var cardHue
    @Environment(\.cardAccent) private var accent
    @Environment(\.colorScheme) private var colorScheme
    var body: some View {
        let dark = colorScheme == .dark
        let tint = cardHue ?? accent
        let fill = Contrast.tinted(tint, alpha: Contrast.pillAlpha, context: cardHue, dark: dark)
        Button(action: action) {
            HStack(spacing: 5) {
                Image(systemName: on ? "checkmark" : symbol)
                    .font(.system(size: 9, weight: .bold))
                    .frame(width: 11)
                Text(title).font(.system(size: 11.5, weight: on ? .semibold : .medium))
                    .lineLimit(1).minimumScaleFactor(0.8)
            }
            .foregroundStyle(on ? Contrast.ink(tint, on: fill, dark: dark).color : Color.secondary)
            .padding(.horizontal, 9).padding(.vertical, 5)
            .background(on ? fill.color : Color.primary.opacity(dark ? 0.06 : 0.045), in: Capsule())
            .overlay(Capsule().strokeBorder(on ? tint.opacity(dark ? 0.5 : 0.4) : DS.hairline(dark: dark), lineWidth: 1))
            .contentShape(Capsule())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(title)
        .accessibilityAddTraits(on ? .isSelected : [])
    }
}

/// One reorderable menu-bar metric: drag handle, optional icon, value and name, remove button.
struct SelectedMenuItemRow: View {
    var id: String
    var title: String
    var symbol: String?
    var value: String
    var iconHidden: Bool
    var first: Bool
    var toggleIcon: () -> Void
    var remove: () -> Void
    var move: (String, String) -> Bool
    @Environment(\.colorScheme) private var colorScheme
    var body: some View {
        VStack(spacing: 0) {
            if !first { Rectangle().fill(DS.hairline(dark: colorScheme == .dark)).frame(height: 1) }
            HStack(spacing: DS.Space.s) {
                Image(systemName: "line.3.horizontal")
                    .font(.system(size: 10, weight: .semibold))
                    .foregroundStyle(.secondary)
                    .frame(width: 12)
                    .contentShape(Rectangle())
                    .draggable(id)
                    .help("Drag to reorder")
                    .accessibilityLabel("Drag to reorder \(title)")
                if id == "percentage" {
                    metricLabel
                } else {
                    Button(action: toggleIcon) { metricLabel }
                        .buttonStyle(.plain)
                        .help(iconHidden ? "Show icon" : "Hide icon")
                        .accessibilityLabel(value.isEmpty ? title : "\(value), \(title)")
                        .accessibilityHint(iconHidden ? "Show icon" : "Hide icon")
                }
                Spacer(minLength: DS.Space.s)
                Button(action: remove) {
                    Image(systemName: "minus.circle")
                        .font(.system(size: 11))
                        .foregroundStyle(.secondary)
                }
                .buttonStyle(.plain)
                .accessibilityLabel("Remove \(title)")
                .help("Remove from menu bar")
            }
            .padding(.horizontal, DS.Space.m)
            .padding(.vertical, 8)
            .frame(maxWidth: .infinity, alignment: .leading)
            .draggable(id)
            .dropDestination(for: String.self) { items, _ in
                guard let source = items.first else { return false }
                return move(source, id)
            }
        }
    }
    /// The value and name, also used as the button label that toggles the icon.
    private var metricLabel: some View {
        HStack(spacing: 6) {
            if !iconHidden, let symbol { Image(systemName: symbol).frame(width: 14) }
            Text(value.isEmpty ? title : value)
                .font(.system(size: 12, weight: .semibold))
                .monospacedDigit()
            Text(title).font(.system(size: 12)).foregroundStyle(.secondary)
        }
    }
}
struct WidgetSettings: View {
    @ObservedObject var model: BatteryModel
    var body: some View {
        CareCard(title: "Menu Bar Popover", symbol: "rectangle.3.group") {
            HStack(spacing: DS.Space.s) {
                Button("Open in Edit Mode") { model.popoverEditing = true; NotificationCenter.default.post(name: .chargeGardenShowPopover, object: nil) }
                Spacer(minLength: 0)
            }
            SettingsGroup {
                SettingsToggleRow(title: "Show Percentage", isOn: model.preference(\.popoverShowPercentage), first: true)
                SettingsToggleRow(title: "Show on Startup", isOn: model.preference(\.showOnStartup))
                SettingsToggleRow(title: "Popup Animation", isOn: model.preference(\.popupAnimation))
                SettingsRow(title: "Graph History") {
                    Picker("Graph History", selection: model.preference(\.graphMinutes)) { Text("15 minutes").tag(15); Text("1 hour").tag(60); Text("6 hours").tag(360); Text("24 hours").tag(1440) }
                        .labelsHidden().fixedSize()
                }
            }
            Text("You can also press and hold the bottom edge of the popover to start editing. In edit mode you add widgets and graphs, remove them, drag them into order and pick the Specifications rows.").font(.caption2).foregroundStyle(.secondary)
        }
        CareCard(title: "Popover Styles", symbol: "rectangle.on.rectangle") {
            ForEach(PopoverPreset.all) { preset in
                HStack(alignment: .top) {
                    VStack(alignment: .leading, spacing: 2) { Text(preset.title).font(.subheadline.weight(.semibold)); Text(preset.detail).font(.caption).foregroundStyle(.secondary) }
                    Spacer()
                    Button(model.state.preferences.popoverWidgets == preset.widgets ? "In use" : "Use") { model.customize { $0.popoverWidgets = preset.widgets; $0.popoverPreset = preset.id } }.disabled(model.state.preferences.popoverWidgets == preset.widgets)
                }
            }
            Text("A style only fills the popover's widget list; edit it freely afterwards.").font(.caption).foregroundStyle(.secondary)
        }
    }
}
struct AppearanceSettings: View {
    @ObservedObject var model: BatteryModel
    var body: some View {
        CareCard(title: "Appearance", symbol: "paintpalette") {
            SettingsGroup {
                SettingsToggleRow(title: "Show Dock Icon", isOn: model.preference(\.showDockIcon), first: true)
                SettingsToggleRow(title: "Reduce Transparency", isOn: model.preference(\.reduceTransparency))
                SettingsToggleRow(title: "Restore Window Layout on Relaunch", isOn: model.preference(\.restoreWindowLayout))
                SettingsRow(title: "Appearance Mode") {
                    Picker("Appearance Mode", selection: model.preference(\.theme)) { Text("System").tag("system"); Text("Light").tag("light"); Text("Dark").tag("dark") }
                        .labelsHidden().fixedSize()
                }
                SettingsRow(title: "Accent Color") {
                    Picker("Accent Color", selection: model.preference(\.accent)) { Text("Blue").tag("blue"); Text("Green").tag("green"); Text("Orange").tag("orange"); Text("Purple").tag("purple") }
                        .labelsHidden().fixedSize()
                }
            }
        }
        CareCard(title: "Dashboard Layout", symbol: "square.grid.2x2") {
            SettingsGroup {
                SettingsToggleRow(title: "Compact Spacing",
                                  detail: "Add, remove and reorder widgets with Edit layout on the Dashboard.",
                                  isOn: model.preference(\.compact), first: true)
            }
        }
    }
}
struct MagSafeSettingsPage: View {
    @ObservedObject var model: BatteryModel
    var body: some View {
        CareCard(title: "MagSafe LED", symbol: "lightbulb") {
            let mode = model.config["controlMagSafeLED"] as? String ?? "disabled"
            let setting = MagSafeSettings.setting(mode: mode, offDuringSleep: model.care?.magSafeOffDuringSleep ?? false)
            let indicate = MagSafeSettings.indicate(mode: mode, remembered: model.state.preferences.magSafeIndicate)
            let unavailable = !model.capabilities.magSafeLED || model.busy
            SettingsGroup {
                SettingsToggleRow(title: "Indicate Charge Limit",
                                  detail: "Green once your charge limit is reached; orange while charging or discharging toward it. Off: macOS controls the LED.",
                                  isOn: Binding(get: { indicate }, set: { value in Task { await model.applyMagSafeSettings(indicate: value, setting: setting) } }),
                                  disabled: unavailable, first: true)
                SettingsToggleRow(title: "Blink Orange during Discharge",
                                  isOn: Binding(get: { model.care?.blinkDuringDischarge ?? false }, set: { value in Task { await model.changeCare(["blinkDuringDischarge": value]) } }),
                                  disabled: !model.gardenReady || unavailable || !indicate)
                SettingsRow(title: "LED Setting") {
                    Picker("LED Setting", selection: Binding(get: { setting }, set: { value in Task { await model.applyMagSafeSettings(indicate: indicate, setting: value) } })) {
                        ForEach(MagSafeSettings.LEDSetting.allCases, id: \.self) { Text($0.title).tag($0) }
                    }
                    .labelsHidden().fixedSize()
                    .disabled(unavailable || !model.gardenReady)
                }
            }
            if !model.capabilities.magSafeLED { Text("This Mac has no MagSafe LED ChargeGarden can control.").font(.caption).foregroundStyle(.secondary) }
            else if !model.helperCurrent { Text("Update the helper for the full colour rules (sleep, Top Up, Heat Protection and Calibration).").font(.caption).foregroundStyle(.orange) }
        }
    }
}
struct GeneralSettings: View {
    @ObservedObject var model: BatteryModel
    @State private var confirmingReset = false
    @State private var confirmingHelperUpdate = false
    @State private var confirmingRemoveHelper = false
    @State private var alsoDeleteHelperSettings = false
    private var removalDetail: String {
        var text = "Stops and removes ChargeGarden's charging helper: its launch daemon (plist) and its binary. Charging returns to normal macOS control and may charge to 100%. ChargeGarden can no longer control charging until you reinstall the helper."
        text += alsoDeleteHelperSettings
            ? " The helper's saved settings (charge limit, sailing, heat protection and MagSafe LED preferences) will also be deleted."
            : " The helper's saved settings are kept, so reinstalling restores your preferences."
        return text + " Your ChargeGarden settings, schedules, task history and backups are never touched."
    }
    var body: some View {
        CareCard(title: "General", symbol: "gearshape") {
            SettingsGroup {
                SettingsToggleRow(title: "Launch at Login",
                                  isOn: Binding(get: { model.loginEnabled }, set: { model.toggleLogin($0) }), first: true)
                SettingsToggleRow(title: "Apply My Limit on User Switching", isOn: model.preference(\.perUserLimits))
                SettingsToggleRow(title: "Background Dashboard Updates", isOn: model.preference(\.backgroundDashboardUpdates))
                SettingsToggleRow(title: "Show Temperatures in Fahrenheit", isOn: model.preference(\.temperatureFahrenheit))
                SettingsToggleRow(title: "macOS Notifications",
                                  detail: "Tells you when an action isn't possible (for example Top Up while unplugged), when the Mac charged above your limit and when macOS calibration needs the cable reconnected.",
                                  isOn: model.preference(\.systemNotifications))
            }
        }
        CareCard(title: "Settings Backup", symbol: "externaldrive") {
            Text("Save the app's settings to a file, or restore them from one.").font(.caption).foregroundStyle(.secondary)
            HStack(spacing: DS.Space.s) {
                Button("Back Up Settings…") { model.backupSettings() }
                    .buttonStyle(PillButtonStyle(color: Hue.adapter, prominent: true))
                Button("Restore Settings…") { model.restoreSettings() }
                Spacer(minLength: 0)
            }
        }
        CareCard(title: "Charging Helper", symbol: "bolt.shield") {
            HStack(spacing: DS.Space.s) {
                Button("Install / Update Helper…") { confirmingHelperUpdate = true }
                    .buttonStyle(PillButtonStyle(color: Hue.charge, prominent: true))
                    .disabled(model.busy)
                Spacer(minLength: 0)
            }
            SettingsGroup {
                SettingsToggleRow(title: "Also delete helper settings when removing",
                                  detail: "Off by default: removing the helper keeps its saved settings so reinstalling restores them.",
                                  isOn: $alsoDeleteHelperSettings, first: true)
            }
            HStack(spacing: DS.Space.s) {
                Button("Remove charging helper…", role: .destructive) { confirmingRemoveHelper = true }.disabled(model.busy)
                Spacer(minLength: 0)
            }
        }
        CareCard(title: "Setup", symbol: "sparkles") {
            HStack(spacing: DS.Space.s) {
                Button("Onboarding and Quick Setup Survey…") { model.customize { $0.onboardingCompleted = false }; model.selectedTab = "dashboard" }
                Spacer(minLength: 0)
            }
            SettingsGroup {
                SettingsToggleRow(title: "Show Onboarding After Reset", isOn: model.preference(\.showOnboardingAfterReset), first: true)
            }
            HStack(spacing: DS.Space.s) {
                Button("Reset Settings…", role: .destructive) { confirmingReset = true }
                Spacer(minLength: 0)
            }
        }
        .alert("Reset Settings?", isPresented: $confirmingReset) {
            Button("Cancel", role: .cancel) {}
            Button("Reset", role: .destructive) { model.resetSettings() }
        } message: { Text("All ChargeGarden settings go back to their defaults. Your charge limit, schedules and task history are kept, and the helper's battery-care settings don't change. A copy of the current settings is saved next to them as state.json.before-reset.") }
        .alert("Install or Update Charging Helper?", isPresented: $confirmingHelperUpdate) {
            Button("Cancel", role: .cancel) {}
            Button("Install / Update") { Task { await model.install() } }
        } message: { Text(BatteryModel.helperV4Explanation) }
        .alert("Remove charging helper?", isPresented: $confirmingRemoveHelper) {
            Button("Cancel", role: .cancel) {}
            Button("Remove", role: .destructive) { Task { await model.removeHelper(alsoDeleteSettings: alsoDeleteHelperSettings) } }
        } message: { Text(removalDetail) }
    }
}
struct SupportSettings: View {
    @ObservedObject var model: BatteryModel
    var body: some View {
        CareCard(title: "Help & Diagnostics", symbol: "questionmark.circle") {
            Text("ChargeGarden is an independent battery-care app. Full source is included in the app's Resources folder.").font(.caption).foregroundStyle(.secondary)
            SettingsGroup {
                SettingsValueRow(title: "Hardware backend", value: model.capabilities.chargeControlMode, first: true)
                SettingsToggleRow(title: "Detailed Helper Logging",
                                  detail: "Detailed logging records charging decisions for troubleshooting. The helper caps the log at 2 MB and keeps one older copy.",
                                  isOn: Binding(get: { model.helperDebugLogging }, set: { value in Task { await model.changeCare(["logLevel": value ? "debug" : "info"]) } }),
                                  disabled: !model.helperCurrent || model.busy)
            }
            HStack(spacing: DS.Space.s) {
                Button("Export Debug File…") { model.exportDiagnostics() }
                Spacer(minLength: 0)
            }
            DisclosureGroup("Diagnostics") { Text(model.details).font(.system(size: 10, design: .monospaced)).textSelection(.enabled) }
            Link("Battery backend community", destination: URL(string: "https://github.com/charlie0129/batt")!)
        }
        CareCard(title: "Keyboard Shortcuts", symbol: "keyboard", hue: Hue.help) {
            SettingsGroup {
                SettingsValueRow(title: "Go to a page", value: "⌘1 – ⌘7", first: true)
                SettingsValueRow(title: "Open Settings", value: "⌘,")
                SettingsValueRow(title: "Open Help", value: "⌘?")
                SettingsValueRow(title: "Refresh battery reading", value: "⌘R")
                SettingsValueRow(title: "Quit ChargeGarden", value: "⌘Q")
            }
            Text("The Go and Battery menus are in the menu bar while ChargeGarden is active.").font(.caption2).foregroundStyle(.secondary)
        }
    }
}
extension BatteryModel {
    func preference<T>(_ key: WritableKeyPath<Preferences, T>) -> Binding<T> { Binding(get: { self.state.preferences[keyPath: key] }, set: { value in self.customize { $0[keyPath: key] = value } }) }
}
