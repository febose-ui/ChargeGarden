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
        .init(id: "dashboard", title: AppText.Navigation.dashboardTitle, symbol: "square.grid.2x2", subtitle: AppText.Navigation.dashboardSubtitle, tabs: [("dashboard", AppText.Navigation.dashboardTitle)]),
        .init(id: "insights", title: AppText.Navigation.insightsTitle, symbol: "chart.line.uptrend.xyaxis", subtitle: AppText.Navigation.insightsSubtitle, tabs: [("insights", AppText.Navigation.insightsTitle)]),
        .init(id: "charge", title: AppText.Navigation.chargingTitle, symbol: "battery.100percent.bolt", subtitle: AppText.Navigation.chargingSubtitle, tabs: [("charge", AppText.Navigation.chargeControlTab), ("magsafe", AppText.Navigation.magSafeTab)]),
        .init(id: "energy", title: AppText.Navigation.energyTitle, symbol: "leaf", subtitle: AppText.Navigation.energySubtitle, tabs: [("energy", AppText.Navigation.energyTab), ("sleep", AppText.Navigation.sleepTab)]),
        .init(id: "schedule", title: AppText.Navigation.automationTitle, symbol: "calendar.badge.clock", subtitle: AppText.Navigation.automationSubtitle, tabs: [("schedule", AppText.Navigation.schedulesTab), ("shortcuts", AppText.Navigation.shortcutsTab)]),
        .init(id: "general", title: AppText.Navigation.settingsTitle, symbol: "gearshape", subtitle: AppText.Navigation.settingsSubtitle, tabs: [("general", AppText.Navigation.generalTab), ("appearance", AppText.Navigation.appearanceTab), ("menubar", AppText.Navigation.menuBarTab), ("popover", AppText.Navigation.popoverTab)]),
        .init(id: "help", title: AppText.Navigation.helpTitle, symbol: "questionmark.circle", subtitle: AppText.Navigation.helpSubtitle, tabs: [("features", AppText.Navigation.featureFinderTab), ("help", AppText.Navigation.diagnosticsTab)])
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
}

struct ReferenceAppView: View {
    @ObservedObject var model: BatteryModel
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Namespace private var sidebarSelection
    @State private var confirmingHelperUpdate = false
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
                            page.padding(.horizontal, DS.Layout.pageHorizontal).padding(.top, DS.Layout.pageTop).padding(.bottom, DS.Layout.pageBottom)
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
                .padding(.horizontal, DS.Layout.sidebarBrandHorizontal).padding(.top, DS.Layout.sidebarBrandTop).padding(.bottom, DS.Layout.sidebarBrandBottom)
            ScrollView {
                VStack(alignment: .leading, spacing: 2) {
                    ForEach(NavSection.all) { section in nav(section) }
                }
                .padding(.horizontal, DS.Layout.sidebarContentHorizontal)
                .padding(.vertical, DS.Space.xs)
            }
            Spacer(minLength: 0)
            Divider().opacity(0.6)
            Button { NSApplication.shared.terminate(nil) } label: {
                Label(AppText.Common.quitChargeGarden, systemImage: "power")
                    .font(DS.Font.rowDetail)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(.horizontal, DS.Layout.sidebarContentHorizontal).padding(.vertical, DS.Space.s)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .foregroundStyle(.secondary)
            .padding(.horizontal, DS.Layout.sidebarContentHorizontal).padding(.vertical, DS.Space.s)
        }
        .background(model.state.preferences.reduceTransparency ? Color(nsColor: .windowBackgroundColor) : Color.primary.opacity(0.03))
    }
    func nav(_ section: NavSection) -> some View {
        let selected = NavSection.section(for: model.selectedTab).id == section.id
        return Button { Motion.run(reduceMotion) { model.selectedTab = section.tabs[0].id } } label: {
            HStack(spacing: 10) {
                SymbolTile(symbol: section.symbol, size: 24, color: section.color)
                Text(section.title)
                    .font(.system(size: DS.Font.sidebarRowSize, weight: selected ? .semibold : .regular))
                    .foregroundStyle(selected ? Color.primary : Color.primary.opacity(0.85))
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.horizontal, DS.Layout.sidebarRowHorizontal)
            .padding(.vertical, DS.Layout.sidebarRowVertical)
            .background {
                if selected {
                    RoundedRectangle(cornerRadius: DS.Radius.control, style: .continuous)
                        .fill(section.color.opacity(0.18))
                        .matchedGeometryEffect(id: "sidebarActive", in: sidebarSelection)
                }
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(section.title)
        .accessibilityAddTraits(selected ? .isSelected : [])
    }
    @ViewBuilder var page: some View {
        let tab = NavSection.canonical(model.selectedTab)
        let section = NavSection.section(for: tab)
        VStack(alignment: .leading, spacing: 20) {
            if section.id != "dashboard" {
                PageHeader(title: section.title, subtitle: section.subtitle, symbol: section.symbol, color: section.color) {
                    if section.tabs.count > 1 {
                        Picker(AppText.Common.page, selection: Binding(get: { tab }, set: { value in Motion.run(reduceMotion) { model.selectedTab = value } })) {
                            ForEach(section.tabs, id: \.id) { Text($0.title).tag($0.id) }
                        }
                        .pickerStyle(.segmented)
                        .labelsHidden()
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
                    .font(.caption).foregroundStyle(.orange).padding(.horizontal, DS.Layout.footerHorizontal)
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
            }.padding(.horizontal, DS.Layout.footerHorizontal).padding(.bottom, DS.Layout.footerBottom).padding(.top, DS.Layout.footerTop)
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
                .font(DS.Font.cardHeadline)
                .foregroundStyle(Contrast.tile(model.stateHue).ink)
                .frame(width: 32, height: 32)
                .background(LinearGradient(colors: [Contrast.tile(model.stateHue).top, Contrast.tile(model.stateHue).bottom], startPoint: .topLeading, endPoint: .bottomTrailing),
                            in: RoundedRectangle(cornerRadius: DS.Radius.inset, style: .continuous))
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 1) {
                Text("ChargeGarden").font(DS.Font.cardTitle)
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
struct ChargeReferenceSettings: View {
    @ObservedObject var model: BatteryModel
    @State private var maxTemperature = 35.0
    @State private var sailing = 5
    /// One longevity-profile fact: the tinted symbol tile anchors it, the caption carries the words.
    static func longevityFact(symbol: String, color: Color, text: String) -> some View {
        HStack(spacing: DS.Space.s) {
            SymbolTile(symbol: symbol, size: 20, color: color)
            Text(text).font(.caption)
        }
    }
    var body: some View {
        ChargeWidget(model: model)
        CareCard(title: "Battery Longevity", symbol: "heart.fill") {
            let active = model.longevityProfileActive
            Label(active ? "Longevity profile active" : "Prioritize battery longevity", systemImage: active ? "checkmark.circle.fill" : "leaf")
            VStack(alignment: .leading, spacing: DS.Space.s) {
                Self.longevityFact(symbol: "battery.75percent", color: Hue.charge, text: "50% charge limit")
                Self.longevityFact(symbol: "paperplane", color: Hue.adapter, text: "45–50% sailing")
                Self.longevityFact(symbol: "thermometer.medium", color: Hue.heat, text: "35 °C heat protection")
                Self.longevityFact(symbol: "leaf.fill", color: Hue.power, text: "Low Power Mode on battery and adapter")
            }
            Text("Normal sleep stays available. The battery reaches the lower range through normal use; forced discharge stays off.").font(.caption).foregroundStyle(.secondary)
            Text("This trades portable runtime and peak performance for lower charge exposure and energy use. It cannot repair existing battery wear or guarantee a specific health percentage. Use Top Up before a trip; calibration is for gauge accuracy, not restoring capacity.").font(.caption).foregroundStyle(.secondary)
            if !active {
                Button("Apply Longevity Profile") { Task { await model.enableLongevityProfile() } }.disabled(!model.gardenReady || !model.directControl || model.busy || model.calibrationActive)
            }
        }
        CareCard(title: "Charge Control", symbol: "bolt.badge.a") {
            MacOSPolicyStatus(model: model)
            Toggle("Allow Charge Limits Below 80%", isOn: model.preference(\.allowBelow80))
            Text("Allows lower limits that further reduce charge exposure, at the cost of portable runtime.").font(.caption).foregroundStyle(.secondary)
            Toggle("Automatic Discharge", isOn: Binding(get: { model.care?.automaticDischarge ?? false }, set: { value in Task { await model.changeCare(["automaticDischarge": value]) } })).disabled(!model.gardenReady || !model.capabilities.adapterControl || model.busy)
            Text("When the battery is above your limit, automatically runs on battery until the limit is reached.").font(.caption).foregroundStyle(.secondary)
            Toggle("Sailing Mode", isOn: Binding(get: { (model.config["lowerLimitDelta"] as? Int ?? 0) > 0 }, set: { value in Task { await model.setSailing(value ? sailing : 0) } }))
                .disabled(!canEditSailing)
            HStack {
                Stepper("Sailing Level: \(sailing)%", value: $sailing, in: 1...maximumSailing)
                Button("Apply") { Task { await model.setSailing(sailing) } }
                    .disabled(sailing == model.config["lowerLimitDelta"] as? Int)
            }
            .disabled(!canEditSailing)
            Text("Sailing pauses micro-charging until the lower boundary is reached. Top Up and Calibration temporarily bypass it.").font(.caption).foregroundStyle(.secondary)
            Toggle("Heat Protection", isOn: Binding(get: { model.care?.heatEnabled ?? false }, set: { value in Task { await model.changeCare(["heatEnabled": value, "maxTemperature": maxTemperature]) } })).disabled(!model.gardenReady || !model.directControl || model.busy)
            Text("Pauses charging when the battery reaches your maximum temperature and resumes after it cools.").font(.caption).foregroundStyle(.secondary)
            HStack { Stepper("Maximum Temperature: \(Int(maxTemperature)) °C", value: $maxTemperature, in: 25...45); Button("Save") { Task { await model.changeCare(["maxTemperature": maxTemperature]) } }.disabled(!model.gardenReady || model.busy) }
        }
        CalibrationWidget(model: model)
        CareCard(title: "After macOS Calibration", symbol: "apple.logo") {
            Picker("When macOS finishes charging to full", selection: Binding(get: { model.careValues["afterMacOSCalibration"] as? String ?? "discharge" }, set: { mode in Task { await model.changeCare(["afterMacOSCalibration": mode]) } })) {
                Text("Discharge to Charge Limit").tag("discharge"); Text("Continue Calibration").tag("continue")
            }.disabled(!model.gardenReady || model.busy)
            Text("macOS automatic calibration owns charging until its override ends. Charge changes are locked while that system override is active.").font(.caption).foregroundStyle(.secondary)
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
            Toggle("Stop Charging when Sleeping", isOn: Binding(get: { flag("disableChargingPreSleep") }, set: { on in Task { await model.backendSetting(["disable-charging-pre-sleep", on ? "enable" : "disable"]) } }))
                .disabled(!model.ready || !model.capabilities.sleepHooks || model.busy)
            Text("Charging pauses right before the Mac sleeps, so it wakes at the same level instead of charging to 100%. It resumes after waking.").font(.caption).foregroundStyle(.secondary)
            Toggle("Disable Sleep until Charge Limit", isOn: Binding(get: { flag("preventSystemSleep") }, set: { on in Task { await model.backendSetting(["prevent-system-sleep", on ? "enable" : "disable"]) } }))
                .disabled(!model.ready || !model.capabilities.sleepHooks || model.busy)
            Text("While plugged in and charging toward your limit, the Mac stays awake (even with the lid closed). At the limit, or when you unplug, normal sleep comes back.").font(.caption).foregroundStyle(.secondary)
        }
        ManualSleepWidget(model: model)
        CareCard(title: "Manual Sleep Control", symbol: "moon") {
            Stepper("Re-enable Sleep at \(model.state.preferences.sleepBatteryThreshold)%", value: model.preference(\.sleepBatteryThreshold), in: 5...95)
            Toggle("Re-enable Sleep when Unplugged", isOn: model.preference(\.sleepOnUnplug))
            Text("With this on, Sleep Control ends as soon as you unplug and can't be started on battery.").font(.caption).foregroundStyle(.secondary)
        }
        CareCard(title: "Advanced", symbol: "slider.horizontal.3") {
            DisclosureGroup("Show Advanced Settings", isExpanded: $showAdvanced) {
                VStack(alignment: .leading, spacing: 12) {
                    Text("These apply whenever ChargeGarden keeps your Mac awake: Disable Sleep until Charge Limit, Sleep Control, Calibration Mode or Discharge with the lid closed.").font(.caption).foregroundStyle(.secondary)
                    Picker("Allow Display Sleep and Screen Saver", selection: model.preference(\.keepDisplayAwake)) { Text("Follow macOS").tag(false); Text("Never").tag(true) }
                    Toggle("Mute when Display is off and Sleep is Disabled", isOn: model.preference(\.muteDuringDisplaySleep))
                    Toggle("Lock Screen when Lid Closed while Sleep Disabled", isOn: model.preference(\.lockWhenLidClosed))
                    Text("Locks when you close the lid while plugged in, ChargeGarden is keeping the Mac awake and no external display is connected.").font(.caption).foregroundStyle(.secondary)
                    Toggle("Stop Charging when App Closed", isOn: model.preference(\.stopOnQuit)).disabled(!model.directControl || !model.gardenReady)
                    Text("On: quitting ChargeGarden stops charging at the current level until you open it again. Off: the helper keeps holding your charge limit while the app is closed, so the Mac never charges past it.").font(.caption).foregroundStyle(.secondary)
                    Text("While the Mac is shut down, no software can limit charging. On Apple silicon the firmware resets the limit, so the battery can charge to 100%; ChargeGarden reapplies your saved limit once macOS boots. Intel Macs can keep the limit in hardware while off. This is an Apple firmware limitation the helper cannot change.").font(.caption).foregroundStyle(.secondary)
                    Toggle("Discharge with Lid Closed", isOn: Binding(get: { model.care?.keepAwakeDuringDischarge ?? false }, set: { value in Task { await model.changeCare(["keepAwakeDuringDischarge": value]) } })).disabled(!model.gardenReady || !model.capabilities.adapterControl || model.busy)
                    Text("Keeps the Mac awake during Discharge so it continues with the lid closed. In clamshell mode (external display) ChargeGarden does this automatically.").font(.caption).foregroundStyle(.secondary)
                }.padding(.top, DS.Inset.rowVertical)
            }
        }
    }
}
struct EnergyOptions: View {
    @ObservedObject var model: BatteryModel
    var body: some View {
        CareCard(title: "Energy Use", symbol: "waveform.path.ecg") {
            Picker("Show Apps Above", selection: model.preference(\.energyUsageThreshold)) { Text("Low Usage").tag("low"); Text("Medium Usage (macOS default)").tag("medium"); Text("High Usage").tag("high") }
            Text("Low lists apps with light energy use too; Medium is close to what macOS reports; High only shows the most demanding apps, such as video editors, 3D tools and games.").font(.caption).foregroundStyle(.secondary)
            Toggle("Include Background Processes", isOn: model.preference(\.includeBackground))
            Text("Also lists background processes and system services (for example mediaanalysisd). They usually can't be quit safely, so they have no Quit button.").font(.caption).foregroundStyle(.secondary)
            Picker("Power Mode widget", selection: model.preference(\.compactPowerMode)) { Text("Full").tag(false); Text("Compact (only while Low or High Power Mode is on)").tag(true) }
            Text("Full always shows power-mode controls; Compact hides the widget until Low or High Power Mode is active.").font(.caption).foregroundStyle(.secondary)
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
            Picker("Style", selection: model.preference(\.iconStyle)) {
                Text("Live Status").tag("status"); Text("ChargeGarden Leaf").tag("leaf"); Text("Battery").tag("battery"); Text("Battery (coloured)").tag("colored"); Text("Don't Show").tag("none")
            }
            Text("Live Status shows what the Mac is doing: leaf + bolt = charging, leaf + pause = holding at the limit, leaf + arrow = plugged in but running on battery, outline leaf = unplugged. Heat Protection, Top Up and Calibration add their own badge.").font(.caption).foregroundStyle(.secondary)
            Toggle("Show Percentage", isOn: Binding(get: { model.state.preferences.menuItems.contains("percentage") }, set: { on in model.customize { p in p.menuItems.removeAll { $0 == "percentage" }; if on { p.menuItems.insert("percentage", at: 0) } } }))
            Toggle("Low Power Mode Tint", isOn: model.preference(\.lowPowerTint))
            Text("Tints the menu bar icon yellow while Low Power Mode is active.").font(.caption).foregroundStyle(.secondary)
        }
        CareCard(title: "Menu Bar Item Catalog", symbol: "square.grid.3x3") {
            Text("Click an item to add it; click it again to remove it.").font(.caption).foregroundStyle(.secondary)
            ForEach(groups, id: \.0) { group in
                Text(group.0).font(.caption.weight(.semibold))
                LazyVGrid(columns: [GridItem(.adaptive(minimum: 150), alignment: .leading)], alignment: .leading, spacing: 6) {
                    ForEach(group.1, id: \.self) { id in
                        let on = model.state.preferences.menuItems.contains(id)
                        Button { model.customize { p in if on { p.menuItems.removeAll { $0 == id } } else { p.menuItems.append(id) } } } label: {
                            Label(MenuMetric.catalog.first { $0.id == id }?.title ?? id, systemImage: on ? "checkmark.circle.fill" : (MenuMetric.catalog.first { $0.id == id }?.symbol ?? "circle"))
                        }.controlSize(.small).tint(on ? model.accentColor : nil)
                    }
                }
            }
        }
        CareCard(title: "Selected Menu Bar Items", symbol: "line.3.horizontal") {
            Text("Drag to reorder. Click an item to hide or show the icon next to its value.").font(.caption).foregroundStyle(.secondary)
            if model.state.preferences.menuItems.isEmpty { EmptyState(symbol: "line.3.horizontal", message: "No items selected.") }
            ForEach(model.state.preferences.menuItems, id: \.self) { id in
                let metric = MenuMetric.catalog.first(where: { $0.id == id })
                let iconHidden = id == "percentage" || model.state.preferences.hiddenItemIcons.contains(id)
                HStack {
                    Image(systemName: "line.3.horizontal").foregroundStyle(.secondary).accessibilityHidden(true)
                    Button {
                        guard id != "percentage" else { return }
                        model.customize { p in if p.hiddenItemIcons.contains(id) { p.hiddenItemIcons.removeAll { $0 == id } } else { p.hiddenItemIcons.append(id) } }
                    } label: {
                        HStack(spacing: 6) {
                            if !iconHidden, let symbol = metric?.symbol { Image(systemName: symbol).accessibilityHidden(true) }
                            Text(model.metric(id).isEmpty ? (metric?.title ?? id) : model.metric(id)).monospacedDigit()
                            Text(metric?.title ?? id).foregroundStyle(.secondary)
                        }
                    }.buttonStyle(.plain).help(id == "percentage" ? "The percentage sits next to the main icon" : iconHidden ? "Show icon" : "Hide icon")
                    Spacer()
                    Button { model.customize { $0.menuItems.removeAll { $0 == id } } } label: { Image(systemName: "minus.circle") }.buttonStyle(.borderless).accessibilityLabel("Remove \(metric?.title ?? id)")
                }.font(.caption).padding(.vertical, DS.Inset.rowVerticalTight).draggable(id).dropDestination(for: String.self) { items, _ in
                    guard let source = items.first, source != id, let from = model.state.preferences.menuItems.firstIndex(of: source) else { return false }
                    model.customize { $0.menuItems.remove(at: from); $0.menuItems.insert(source, at: $0.menuItems.firstIndex(of: id) ?? 0) }; return true
                }
            }
            HStack {
                Button("Reset") { model.customize { $0.iconStyle = "status"; $0.menuItems = ["percentage"]; $0.hiddenItemIcons = []; $0.lowPowerTint = true; $0.separateMenuItems = false } }
                Button("Clear All", role: .destructive) { model.customize { $0.menuItems = [] } }
            }
        }
        CareCard(title: "Fine-tune", symbol: "slider.horizontal.3") {
            Toggle("Separate Menu Bar Items", isOn: model.preference(\.separateMenuItems))
            Text(model.state.preferences.separateMenuItems
                 ? "Each value is its own menu bar item, left of the icon: ⌘-drag it anywhere and it stays there after a relaunch. Changing the list here lines them up in list order again. The percentage stays with the icon."
                 : "All values share the icon's menu bar item, which redraws the least.").font(.caption).foregroundStyle(.secondary)
            Slider(value: model.preference(\.menuSpacing), in: 0...20, step: 1) { Text("Menu Bar Item Spacing").padding(.trailing, DS.Inset.chipHorizontal) }
                .disabled(model.state.preferences.separateMenuItems)
            Text(model.state.preferences.separateMenuItems ? "macOS spaces separate items itself." : "Gap between items: \(Int(model.state.preferences.menuSpacing)) pt (needs at least two items)").font(.caption)
            Slider(value: model.preference(\.updateInterval), in: 2...20, step: 1) { Text("Menu Bar Update Interval").padding(.trailing, DS.Inset.chipHorizontal) }
            Text("Values refresh every \(Int(model.state.preferences.updateInterval)) s (5–10 s recommended). State changes update the menu bar immediately.").font(.caption)
            Picker("Menu Bar Right-Click", selection: model.preference(\.rightClickAction)) {
                Text("Do Nothing").tag("none"); Text("Start/Stop Charging").tag("toggleCharging")
                if model.lowPowerSupported { Text("Turn Low Power Mode On/Off").tag("toggleLowPower") }
                Text("Like Left Click").tag("popover"); Text("Open Dashboard").tag("dashboard"); Text("Quick Actions Menu").tag("context")
            }
        }
    }
}
struct WidgetSettings: View {
    @ObservedObject var model: BatteryModel
    var body: some View {
        CareCard(title: "Menu Bar Popover", symbol: "rectangle.3.group") {
            Button("Open in Edit Mode") { model.popoverEditing = true; NotificationCenter.default.post(name: .chargeGardenShowPopover, object: nil) }
            Text("You can also press and hold the bottom edge of the popover to start editing. In edit mode you add widgets and graphs, remove them, drag them into order and pick the Specifications rows.").font(.caption).foregroundStyle(.secondary)
            Toggle("Show Percentage", isOn: model.preference(\.popoverShowPercentage))
            Text("Shows the large charge percentage in the popover header.").font(.caption).foregroundStyle(.secondary)
            Toggle("Show on Startup", isOn: model.preference(\.showOnStartup))
            Text("Opens the popover once after ChargeGarden launches.").font(.caption).foregroundStyle(.secondary)
            Toggle("Popup Animation", isOn: model.preference(\.popupAnimation))
            Text("Animates the popover as it opens and closes.").font(.caption).foregroundStyle(.secondary)
            Picker("Graph History", selection: model.preference(\.graphMinutes)) { Text("15 minutes").tag(15); Text("1 hour").tag(60); Text("6 hours").tag(360); Text("24 hours").tag(1440) }
            Text("Sets how much history the popover and dashboard graphs show.").font(.caption).foregroundStyle(.secondary)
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
            Toggle("Show Dock Icon", isOn: model.preference(\.showDockIcon))
            Text("Keeps ChargeGarden visible in the Dock while it is running.").font(.caption).foregroundStyle(.secondary)
            Toggle("Reduce Transparency", isOn: model.preference(\.reduceTransparency))
            Text("Uses more solid window and sidebar backgrounds.").font(.caption).foregroundStyle(.secondary)
            Toggle("Restore Window Layout on Relaunch", isOn: model.preference(\.restoreWindowLayout))
            Text("Reopens the dashboard at its previous size and position.").font(.caption).foregroundStyle(.secondary)
            Picker("Appearance Mode", selection: model.preference(\.theme)) { Text("System").tag("system"); Text("Light").tag("light"); Text("Dark").tag("dark") }
            Picker("Accent Color", selection: model.preference(\.accent)) { Text("Blue").tag("blue"); Text("Green").tag("green"); Text("Orange").tag("orange"); Text("Purple").tag("purple") }
        }
        CareCard(title: "Dashboard Layout", symbol: "square.grid.2x2") {
            Toggle("Compact Spacing", isOn: model.preference(\.compact))
            Text("Uses tighter gaps and smaller cards in the dashboard grid.").font(.caption).foregroundStyle(.secondary)
            Text("Add, remove and reorder widgets with Edit layout on the Dashboard.").font(.caption).foregroundStyle(.secondary)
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
            Toggle("Indicate Charge Limit", isOn: Binding(get: { indicate }, set: { value in Task { await model.applyMagSafeSettings(indicate: value, setting: setting) } })).disabled(unavailable)
            Text("Green once your charge limit is reached; orange while charging or discharging toward it. Off: macOS controls the LED.").font(.caption).foregroundStyle(.secondary)
            Toggle("Blink Orange during Discharge", isOn: Binding(get: { model.care?.blinkDuringDischarge ?? false }, set: { value in Task { await model.changeCare(["blinkDuringDischarge": value]) } })).disabled(!model.gardenReady || unavailable || !indicate)
            Text("Blinks orange while a controlled discharge is moving the battery toward its target.").font(.caption).foregroundStyle(.secondary)
            Picker("LED Setting", selection: Binding(get: { setting }, set: { value in Task { await model.applyMagSafeSettings(indicate: indicate, setting: value) } })) {
                ForEach(MagSafeSettings.LEDSetting.allCases, id: \.self) { Text($0.title).tag($0) }
            }.disabled(unavailable || !model.gardenReady)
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
        CareCard(title: "Startup & Updates", symbol: "gearshape") {
            Toggle("Launch at Login", isOn: Binding(get: { model.loginEnabled }, set: { model.toggleLogin($0) }))
            Text("Starts ChargeGarden automatically when you log in.").font(.caption).foregroundStyle(.secondary)
            Toggle("Apply My Limit on User Switching", isOn: model.preference(\.perUserLimits))
            Text("Keeps your charge limit when another user account becomes active.").font(.caption).foregroundStyle(.secondary)
            Toggle("Background Dashboard Updates", isOn: model.preference(\.backgroundDashboardUpdates))
            Text("Keeps dashboard values current while the window is not visible.").font(.caption).foregroundStyle(.secondary)
        }
        CareCard(title: "Units & Feedback", symbol: "textformat") {
            Toggle("Show Temperatures in Fahrenheit", isOn: model.preference(\.temperatureFahrenheit))
            Text("Uses Fahrenheit everywhere temperatures are shown; exports stay exact.").font(.caption).foregroundStyle(.secondary)
            Toggle("macOS Notifications", isOn: model.preference(\.systemNotifications))
            Text("Tells you when an action isn't possible (for example Top Up while unplugged), when the Mac charged above your limit and when macOS calibration needs the cable reconnected.").font(.caption).foregroundStyle(.secondary)
        }
        CareCard(title: "Settings Backup", symbol: "externaldrive") {
            Text("Saves or restores preferences, schedules and task history as one JSON file. Helper-owned battery settings are not included.").font(.caption).foregroundStyle(.secondary)
            Button("Back Up Settings…") { model.backupSettings() }
            Button("Restore Settings…") { model.restoreSettings() }
        }
        CareCard(title: "Charging Helper", symbol: "bolt.shield") {
            Text("The small privileged helper applies charge-control settings; ChargeGarden itself cannot write charging state.").font(.caption).foregroundStyle(.secondary)
            Button("Install / Update Helper…") { confirmingHelperUpdate = true }.disabled(model.busy)
            Toggle("Also delete helper settings when removing", isOn: $alsoDeleteHelperSettings).font(.caption)
            Text("Off by default: removing the helper keeps its saved settings so reinstalling restores them.").font(.caption2).foregroundStyle(.secondary)
            Button("Remove charging helper…", role: .destructive) { confirmingRemoveHelper = true }.disabled(model.busy)
        }
        CareCard(title: "Setup", symbol: "sparkles") {
            Text("Revisit the first-run guide or return ChargeGarden's own settings to their defaults.").font(.caption).foregroundStyle(.secondary)
            Button("Onboarding and Quick Setup Survey…") { model.customize { $0.onboardingCompleted = false }; model.selectedTab = "dashboard" }
            Toggle("Show Onboarding After Reset", isOn: model.preference(\.showOnboardingAfterReset))
            Button("Reset Settings…", role: .destructive) { confirmingReset = true }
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
            Text("ChargeGarden is an independent battery-care app. Full source is included in the app's Resources folder.")
            Text("Hardware backend: " + model.capabilities.chargeControlMode).font(.caption)
            Button("Export Debug File…") { model.exportDiagnostics() }
            Toggle("Detailed Helper Logging", isOn: Binding(get: { model.helperDebugLogging }, set: { value in Task { await model.changeCare(["logLevel": value ? "debug" : "info"]) } })).disabled(!model.helperCurrent || model.busy)
            Text("Detailed logging records charging decisions for troubleshooting. The helper caps the log at 2 MB and keeps one older copy.").font(.caption).foregroundStyle(.secondary)
            DisclosureGroup("Diagnostics") { Text(model.details).font(DS.Font.diagnostics).textSelection(.enabled) }
            Link("Battery backend community", destination: URL(string: "https://github.com/charlie0129/batt")!)
        }
    }
}
extension BatteryModel {
    func preference<T>(_ key: WritableKeyPath<Preferences, T>) -> Binding<T> { Binding(get: { self.state.preferences[keyPath: key] }, set: { value in self.customize { $0[keyPath: key] = value } }) }
}
