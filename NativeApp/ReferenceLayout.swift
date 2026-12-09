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
                Label(AppText.ReferenceLayout.aldenteIsAlsoRunningQuitItSo, systemImage: "exclamationmark.triangle.fill")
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
                if !model.helperCurrent { Button(model.ready ? AppText.ReferenceLayout.updateHelper : AppText.ReferenceLayout.installHelper) { confirmingHelperUpdate = true }.controlSize(.small).disabled(model.busy || !model.battery.available) }
            }.padding(.horizontal, DS.Layout.footerHorizontal).padding(.bottom, DS.Layout.footerBottom).padding(.top, DS.Layout.footerTop)
            .alert(AppText.ReferenceLayout.installOrUpdateChargingHelper, isPresented: $confirmingHelperUpdate) {
                Button(AppText.Common.cancel, role: .cancel) {}
                Button(AppText.Common.installUpdate) { Task { await model.install() } }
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
                Text(AppText.ReferenceLayout.chargegarden).font(DS.Font.cardTitle)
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
        CareCard(title: AppText.ReferenceLayout.batteryLongevity, symbol: "heart.fill") {
            let active = model.longevityProfileActive
            Label(active ? AppText.ReferenceLayout.longevityProfileActive : AppText.ReferenceLayout.prioritizeBatteryLongevity, systemImage: active ? "checkmark.circle.fill" : "leaf")
            VStack(alignment: .leading, spacing: DS.Space.s) {
                Self.longevityFact(symbol: "battery.75percent", color: Hue.charge, text: AppText.ReferenceLayout.text50chargelimit)
                Self.longevityFact(symbol: "paperplane", color: Hue.adapter, text: "45–50% sailing")
                Self.longevityFact(symbol: "thermometer.medium", color: Hue.heat, text: AppText.ReferenceLayout.text35cheatprotection)
                Self.longevityFact(symbol: "leaf.fill", color: Hue.power, text: AppText.ReferenceLayout.lowPowerModeOnBatteryAndAdapter)
            }
            Text(AppText.ReferenceLayout.normalSleepStaysAvailableTheBatteryReaches).font(.caption).foregroundStyle(.secondary)
            Text(AppText.ReferenceLayout.thisTradesPortableRuntimeAndPeakPerformance).font(.caption).foregroundStyle(.secondary)
            if !active {
                Button(AppText.ReferenceLayout.applyLongevityProfile) { Task { await model.enableLongevityProfile() } }.disabled(!model.gardenReady || !model.directControl || model.busy || model.calibrationActive)
            }
        }
        CareCard(title: AppText.ReferenceLayout.chargeControl, symbol: "bolt.badge.a") {
            MacOSPolicyStatus(model: model)
            Toggle(AppText.ReferenceLayout.allowChargeLimitsBelow80, isOn: model.preference(\.allowBelow80))
            Text(AppText.ReferenceLayout.allowsLowerLimitsThatFurtherReduceCharge).font(.caption).foregroundStyle(.secondary)
            Toggle(AppText.ReferenceLayout.automaticDischarge, isOn: Binding(get: { model.care?.automaticDischarge ?? false }, set: { value in Task { await model.changeCare(["automaticDischarge": value]) } })).disabled(!model.gardenReady || !model.capabilities.adapterControl || model.busy)
            Text(AppText.ReferenceLayout.whenTheBatteryIsAboveYourLimit).font(.caption).foregroundStyle(.secondary)
            Toggle(AppText.ReferenceLayout.sailingMode, isOn: Binding(get: { (model.config["lowerLimitDelta"] as? Int ?? 0) > 0 }, set: { value in Task { await model.setSailing(value ? sailing : 0) } }))
                .disabled(!canEditSailing)
            HStack {
                Stepper(AppText.ReferenceLayout.sailingLevel(sailing), value: $sailing, in: 1...maximumSailing)
                Button(AppText.Common.apply) { Task { await model.setSailing(sailing) } }
                    .disabled(sailing == model.config["lowerLimitDelta"] as? Int)
            }
            .disabled(!canEditSailing)
            Text(AppText.ReferenceLayout.sailingPausesMicroChargingUntilTheLower).font(.caption).foregroundStyle(.secondary)
            Toggle(AppText.ReferenceLayout.heatProtection, isOn: Binding(get: { model.care?.heatEnabled ?? false }, set: { value in Task { await model.changeCare(["heatEnabled": value, "maxTemperature": maxTemperature]) } })).disabled(!model.gardenReady || !model.directControl || model.busy)
            Text(AppText.ReferenceLayout.pausesChargingWhenTheBatteryReachesYour).font(.caption).foregroundStyle(.secondary)
            HStack { Stepper(AppText.ReferenceLayout.maximumTemperature(maxTemperature), value: $maxTemperature, in: 25...45); Button(AppText.Common.save) { Task { await model.changeCare(["maxTemperature": maxTemperature]) } }.disabled(!model.gardenReady || model.busy) }
        }
        CalibrationWidget(model: model)
        CareCard(title: AppText.ReferenceLayout.afterMacosCalibration, symbol: "apple.logo") {
            Picker(AppText.ReferenceLayout.whenMacosFinishesChargingToFull, selection: Binding(get: { model.careValues["afterMacOSCalibration"] as? String ?? "discharge" }, set: { mode in Task { await model.changeCare(["afterMacOSCalibration": mode]) } })) {
                Text(AppText.ReferenceLayout.dischargeToChargeLimit).tag("discharge"); Text(AppText.ReferenceLayout.continueCalibration).tag("continue")
            }.disabled(!model.gardenReady || model.busy)
            Text(AppText.ReferenceLayout.macOSAutomaticCalibrationOwnsChargingUntilIts).font(.caption).foregroundStyle(.secondary)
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
        CareCard(title: AppText.ReferenceLayout.sleepBehavior, symbol: "moon.zzz") {
            Toggle(AppText.ReferenceLayout.stopChargingWhenSleeping, isOn: Binding(get: { flag("disableChargingPreSleep") }, set: { on in Task { await model.backendSetting(["disable-charging-pre-sleep", on ? "enable" : "disable"]) } }))
                .disabled(!model.ready || !model.capabilities.sleepHooks || model.busy)
            Text(AppText.ReferenceLayout.chargingPausesRightBeforeTheMacSleeps).font(.caption).foregroundStyle(.secondary)
            Toggle(AppText.ReferenceLayout.disableSleepUntilChargeLimit, isOn: Binding(get: { flag("preventSystemSleep") }, set: { on in Task { await model.backendSetting(["prevent-system-sleep", on ? "enable" : "disable"]) } }))
                .disabled(!model.ready || !model.capabilities.sleepHooks || model.busy)
            Text(AppText.ReferenceLayout.whilePluggedInAndChargingTowardYour).font(.caption).foregroundStyle(.secondary)
        }
        ManualSleepWidget(model: model)
        CareCard(title: AppText.ReferenceLayout.manualSleepControl, symbol: "moon") {
            Stepper(AppText.ReferenceLayout.reEnableSleep(at: model.state.preferences.sleepBatteryThreshold), value: model.preference(\.sleepBatteryThreshold), in: 5...95)
            Toggle(AppText.ReferenceLayout.reEnableSleepWhenUnplugged, isOn: model.preference(\.sleepOnUnplug))
            Text(AppText.ReferenceLayout.withThisOnSleepControlEndsAs).font(.caption).foregroundStyle(.secondary)
        }
        CareCard(title: AppText.ReferenceLayout.advanced, symbol: "slider.horizontal.3") {
            DisclosureGroup(AppText.ReferenceLayout.showAdvancedSettings, isExpanded: $showAdvanced) {
                VStack(alignment: .leading, spacing: 12) {
                    Text(AppText.ReferenceLayout.theseApplyWheneverChargegardenKeepsYourMac).font(.caption).foregroundStyle(.secondary)
                    Picker(AppText.ReferenceLayout.allowDisplaySleepAndScreenSaver, selection: model.preference(\.keepDisplayAwake)) { Text(AppText.ReferenceLayout.followMacos).tag(false); Text(AppText.ReferenceLayout.never).tag(true) }
                    Toggle(AppText.ReferenceLayout.muteWhenDisplayIsOffAndSleep, isOn: model.preference(\.muteDuringDisplaySleep))
                    Toggle(AppText.ReferenceLayout.lockScreenWhenLidClosedWhileSleep, isOn: model.preference(\.lockWhenLidClosed))
                    Text(AppText.ReferenceLayout.locksWhenYouCloseTheLidWhile).font(.caption).foregroundStyle(.secondary)
                    Toggle(AppText.ReferenceLayout.stopChargingWhenAppClosed, isOn: model.preference(\.stopOnQuit)).disabled(!model.directControl || !model.gardenReady)
                    Text(AppText.ReferenceLayout.onQuittingChargegardenStopsChargingAtThe).font(.caption).foregroundStyle(.secondary)
                    Text(AppText.ReferenceLayout.whileTheMacIsShutDownNo).font(.caption).foregroundStyle(.secondary)
                    Toggle(AppText.ReferenceLayout.dischargeWithLidClosed, isOn: Binding(get: { model.care?.keepAwakeDuringDischarge ?? false }, set: { value in Task { await model.changeCare(["keepAwakeDuringDischarge": value]) } })).disabled(!model.gardenReady || !model.capabilities.adapterControl || model.busy)
                    Text(AppText.ReferenceLayout.keepsTheMacAwakeDuringDischargeSo).font(.caption).foregroundStyle(.secondary)
                }.padding(.top, DS.Inset.rowVertical)
            }
        }
    }
}
struct EnergyOptions: View {
    @ObservedObject var model: BatteryModel
    var body: some View {
        CareCard(title: AppText.ReferenceLayout.energyUse, symbol: "waveform.path.ecg") {
            Picker(AppText.ReferenceLayout.showAppsAbove, selection: model.preference(\.energyUsageThreshold)) { Text(AppText.ReferenceLayout.lowUsage).tag("low"); Text(AppText.ReferenceLayout.mediumUsageMacosDefault).tag("medium"); Text(AppText.ReferenceLayout.highUsage).tag("high") }
            Text(AppText.ReferenceLayout.lowListsAppsWithLightEnergyUse).font(.caption).foregroundStyle(.secondary)
            Toggle(AppText.ReferenceLayout.includeBackgroundProcesses, isOn: model.preference(\.includeBackground))
            Text(AppText.ReferenceLayout.alsoListsBackgroundProcessesAndSystemServices).font(.caption).foregroundStyle(.secondary)
            Picker(AppText.ReferenceLayout.powerModeWidget, selection: model.preference(\.compactPowerMode)) { Text(AppText.Common.full).tag(false); Text(AppText.ReferenceLayout.compactOnlyWhileLowOrHighPower).tag(true) }
            Text(AppText.ReferenceLayout.fullAlwaysShowsPowerModeControlsCompact).font(.caption).foregroundStyle(.secondary)
        }
    }
}
struct MenuBarSettings: View {
    @ObservedObject var model: BatteryModel
    let groups: [(String, [String])] = [
        (AppText.ReferenceLayout.batteryHealth, ["health", "capacity", "condition", "cycles"]),
        (AppText.ReferenceLayout.batterySpecs, ["hardware", "temperature", "remaining", "current", "voltage", "power", "system"]),
        (AppText.ReferenceLayout.powerAdapterSpecs, ["adapterCurrent", "adapterVoltage", "adapterPower"]),
        (AppText.ReferenceLayout.chargegardenStatusShownOnlyWhileActive, ["calibration", "heat", "sailing", "topUp"])
    ]
    var body: some View {
        CareCard(title: AppText.ReferenceLayout.mainIconStyle, symbol: "menubar.rectangle") {
            Picker(AppText.ReferenceLayout.style, selection: model.preference(\.iconStyle)) {
                Text(AppText.ReferenceLayout.liveStatus).tag("status"); Text(AppText.ReferenceLayout.chargegardenLeaf).tag("leaf"); Text(AppText.ReferenceLayout.battery).tag("battery"); Text(AppText.ReferenceLayout.batteryColoured).tag("colored"); Text(AppText.ReferenceLayout.donTShow).tag("none")
            }
            Text(AppText.ReferenceLayout.liveStatusShowsWhatTheMacIs).font(.caption).foregroundStyle(.secondary)
            Toggle(AppText.ReferenceLayout.showPercentage, isOn: Binding(get: { model.state.preferences.menuItems.contains("percentage") }, set: { on in model.customize { p in p.menuItems.removeAll { $0 == "percentage" }; if on { p.menuItems.insert("percentage", at: 0) } } }))
            Toggle(AppText.ReferenceLayout.lowPowerModeTint, isOn: model.preference(\.lowPowerTint))
            Text(AppText.ReferenceLayout.tintsTheMenuBarIconYellowWhile).font(.caption).foregroundStyle(.secondary)
        }
        CareCard(title: AppText.ReferenceLayout.menuBarItemCatalog, symbol: "square.grid.3x3") {
            Text(AppText.ReferenceLayout.clickAnItemToAddItClick).font(.caption).foregroundStyle(.secondary)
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
        CareCard(title: AppText.ReferenceLayout.selectedMenuBarItems, symbol: "line.3.horizontal") {
            Text(AppText.ReferenceLayout.dragToReorderClickAnItemTo).font(.caption).foregroundStyle(.secondary)
            if model.state.preferences.menuItems.isEmpty { EmptyState(symbol: "line.3.horizontal", message: AppText.ReferenceLayout.noItemsSelected) }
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
                    }.buttonStyle(.plain).help(id == "percentage" ? AppText.ReferenceLayout.thePercentageSitsNextToTheMain : iconHidden ? AppText.ReferenceLayout.showIcon : AppText.ReferenceLayout.hideIcon)
                    Spacer()
                    Button { model.customize { $0.menuItems.removeAll { $0 == id } } } label: { Image(systemName: "minus.circle") }.buttonStyle(.borderless).accessibilityLabel(AppText.ReferenceLayout.removeMetric(metric?.title ?? id))
                }.font(.caption).padding(.vertical, DS.Inset.rowVerticalTight).draggable(id).dropDestination(for: String.self) { items, _ in
                    guard let source = items.first, source != id, let from = model.state.preferences.menuItems.firstIndex(of: source) else { return false }
                    model.customize { $0.menuItems.remove(at: from); $0.menuItems.insert(source, at: $0.menuItems.firstIndex(of: id) ?? 0) }; return true
                }
            }
            HStack {
                Button(AppText.Common.reset) { model.customize { $0.iconStyle = "status"; $0.menuItems = ["percentage"]; $0.hiddenItemIcons = []; $0.lowPowerTint = true; $0.separateMenuItems = false } }
                Button(AppText.ReferenceLayout.clearAll, role: .destructive) { model.customize { $0.menuItems = [] } }
            }
        }
        CareCard(title: "Fine-tune", symbol: "slider.horizontal.3") {
            Toggle(AppText.ReferenceLayout.separateMenuBarItems, isOn: model.preference(\.separateMenuItems))
            Text(model.state.preferences.separateMenuItems
                 ? AppText.ReferenceLayout.eachValueIsItsOwnMenuBar
                 : AppText.ReferenceLayout.allValuesShareTheIconSMenu).font(.caption).foregroundStyle(.secondary)
            Slider(value: model.preference(\.menuSpacing), in: 0...20, step: 1) { Text(AppText.ReferenceLayout.menuBarItemSpacing).padding(.trailing, DS.Inset.chipHorizontal) }
                .disabled(model.state.preferences.separateMenuItems)
            Text(model.state.preferences.separateMenuItems ? AppText.ReferenceLayout.macOSSpacesSeparateItems : AppText.ReferenceLayout.menuSpacingGap(points: Int(model.state.preferences.menuSpacing))).font(.caption)
            Slider(value: model.preference(\.updateInterval), in: 2...20, step: 1) { Text(AppText.ReferenceLayout.menuBarUpdateInterval).padding(.trailing, DS.Inset.chipHorizontal) }
            Text(AppText.ReferenceLayout.menuUpdateInterval(seconds: Int(model.state.preferences.updateInterval))).font(.caption)
            Picker(AppText.ReferenceLayout.menuBarRightClick, selection: model.preference(\.rightClickAction)) {
                Text(AppText.ReferenceLayout.doNothing).tag("none"); Text(AppText.ReferenceLayout.startStopCharging).tag("toggleCharging")
                if model.lowPowerSupported { Text(AppText.ReferenceLayout.turnLowPowerModeOnOff).tag("toggleLowPower") }
                Text(AppText.ReferenceLayout.likeLeftClick).tag("popover"); Text(AppText.ReferenceLayout.openDashboard).tag("dashboard"); Text(AppText.ReferenceLayout.quickActionsMenu).tag("context")
            }
        }
    }
}
struct WidgetSettings: View {
    @ObservedObject var model: BatteryModel
    var body: some View {
        CareCard(title: AppText.ReferenceLayout.menuBarPopover, symbol: "rectangle.3.group") {
            Button(AppText.ReferenceLayout.openInEditMode) { model.popoverEditing = true; NotificationCenter.default.post(name: .chargeGardenShowPopover, object: nil) }
            Text(AppText.ReferenceLayout.youCanAlsoPressAndHoldThe).font(.caption).foregroundStyle(.secondary)
            Toggle(AppText.ReferenceLayout.showPercentage, isOn: model.preference(\.popoverShowPercentage))
            Text(AppText.ReferenceLayout.showsTheLargeChargePercentageInThe).font(.caption).foregroundStyle(.secondary)
            Toggle(AppText.ReferenceLayout.showOnStartup, isOn: model.preference(\.showOnStartup))
            Text(AppText.ReferenceLayout.opensThePopoverOnceAfterChargegardenLaunches).font(.caption).foregroundStyle(.secondary)
            Toggle(AppText.ReferenceLayout.popupAnimation, isOn: model.preference(\.popupAnimation))
            Text(AppText.ReferenceLayout.animatesThePopoverAsItOpensAnd).font(.caption).foregroundStyle(.secondary)
            Picker(AppText.ReferenceLayout.graphHistory, selection: model.preference(\.graphMinutes)) { Text("15 minutes").tag(15); Text("1 hour").tag(60); Text("6 hours").tag(360); Text("24 hours").tag(1440) }
            Text(AppText.ReferenceLayout.setsHowMuchHistoryThePopoverAnd).font(.caption).foregroundStyle(.secondary)
        }
        CareCard(title: AppText.ReferenceLayout.popoverStyles, symbol: "rectangle.on.rectangle") {
            ForEach(PopoverPreset.all) { preset in
                HStack(alignment: .top) {
                    VStack(alignment: .leading, spacing: 2) { Text(preset.title).font(.subheadline.weight(.semibold)); Text(preset.detail).font(.caption).foregroundStyle(.secondary) }
                    Spacer()
                    Button(model.state.preferences.popoverWidgets == preset.widgets ? AppText.ReferenceLayout.inUse : AppText.ReferenceLayout.use) { model.customize { $0.popoverWidgets = preset.widgets; $0.popoverPreset = preset.id } }.disabled(model.state.preferences.popoverWidgets == preset.widgets)
                }
            }
            Text(AppText.ReferenceLayout.aStyleOnlyFillsThePopoverS).font(.caption).foregroundStyle(.secondary)
        }
    }
}
struct AppearanceSettings: View {
    @ObservedObject var model: BatteryModel
    var body: some View {
        CareCard(title: AppText.ReferenceLayout.appearance, symbol: "paintpalette") {
            Toggle(AppText.ReferenceLayout.showDockIcon, isOn: model.preference(\.showDockIcon))
            Text(AppText.ReferenceLayout.keepsChargegardenVisibleInTheDockWhile).font(.caption).foregroundStyle(.secondary)
            Toggle(AppText.ReferenceLayout.reduceTransparency, isOn: model.preference(\.reduceTransparency))
            Text(AppText.ReferenceLayout.usesMoreSolidWindowAndSidebarBackgrounds).font(.caption).foregroundStyle(.secondary)
            Toggle(AppText.ReferenceLayout.restoreWindowLayoutOnRelaunch, isOn: model.preference(\.restoreWindowLayout))
            Text(AppText.ReferenceLayout.reopensTheDashboardAtItsPreviousSize).font(.caption).foregroundStyle(.secondary)
            Picker(AppText.ReferenceLayout.appearanceMode, selection: model.preference(\.theme)) { Text(AppText.ReferenceLayout.system).tag("system"); Text(AppText.ReferenceLayout.light).tag("light"); Text(AppText.ReferenceLayout.dark).tag("dark") }
            Picker(AppText.ReferenceLayout.accentColor, selection: model.preference(\.accent)) { Text(AppText.ReferenceLayout.blue).tag("blue"); Text(AppText.ReferenceLayout.green).tag("green"); Text(AppText.ReferenceLayout.orange).tag("orange"); Text(AppText.ReferenceLayout.purple).tag("purple") }
        }
        CareCard(title: AppText.ReferenceLayout.dashboardLayout, symbol: "square.grid.2x2") {
            Toggle(AppText.ReferenceLayout.compactSpacing, isOn: model.preference(\.compact))
            Text(AppText.ReferenceLayout.usesTighterGapsAndSmallerCardsIn).font(.caption).foregroundStyle(.secondary)
            Text(AppText.ReferenceLayout.addRemoveAndReorderWidgetsWithEdit).font(.caption).foregroundStyle(.secondary)
        }
    }
}
struct MagSafeSettingsPage: View {
    @ObservedObject var model: BatteryModel
    var body: some View {
        CareCard(title: AppText.ReferenceLayout.magSafeLed, symbol: "lightbulb") {
            let mode = model.config["controlMagSafeLED"] as? String ?? "disabled"
            let setting = MagSafeSettings.setting(mode: mode, offDuringSleep: model.care?.magSafeOffDuringSleep ?? false)
            let indicate = MagSafeSettings.indicate(mode: mode, remembered: model.state.preferences.magSafeIndicate)
            let unavailable = !model.capabilities.magSafeLED || model.busy
            Toggle(AppText.ReferenceLayout.indicateChargeLimit, isOn: Binding(get: { indicate }, set: { value in Task { await model.applyMagSafeSettings(indicate: value, setting: setting) } })).disabled(unavailable)
            Text(AppText.ReferenceLayout.greenOnceYourChargeLimitIsReached).font(.caption).foregroundStyle(.secondary)
            Toggle(AppText.ReferenceLayout.blinkOrangeDuringDischarge, isOn: Binding(get: { model.care?.blinkDuringDischarge ?? false }, set: { value in Task { await model.changeCare(["blinkDuringDischarge": value]) } })).disabled(!model.gardenReady || unavailable || !indicate)
            Text(AppText.ReferenceLayout.blinksOrangeWhileAControlledDischargeIs).font(.caption).foregroundStyle(.secondary)
            Picker(AppText.ReferenceLayout.ledSetting, selection: Binding(get: { setting }, set: { value in Task { await model.applyMagSafeSettings(indicate: indicate, setting: value) } })) {
                ForEach(MagSafeSettings.LEDSetting.allCases, id: \.self) { Text($0.title).tag($0) }
            }.disabled(unavailable || !model.gardenReady)
            if !model.capabilities.magSafeLED { Text(AppText.ReferenceLayout.thisMacHasNoMagsafeLedChargegarden).font(.caption).foregroundStyle(.secondary) }
            else if !model.helperCurrent { Text(AppText.ReferenceLayout.updateTheHelperForTheFullColour).font(.caption).foregroundStyle(.orange) }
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
        var text = AppText.ReferenceLayout.stopsAndRemovesChargegardenSChargingHelper
        text += alsoDeleteHelperSettings
            ? AppText.ReferenceLayout.theHelperSSavedSettingsChargeLimit
            : AppText.ReferenceLayout.theHelperSSavedSettingsAreKept
        return text + AppText.ReferenceLayout.yourChargegardenSettingsSchedulesTaskHistoryAnd
    }
    var body: some View {
        CareCard(title: AppText.ReferenceLayout.startupUpdates, symbol: "gearshape") {
            Toggle(AppText.ReferenceLayout.launchAtLogin, isOn: Binding(get: { model.loginEnabled }, set: { model.toggleLogin($0) }))
            Text(AppText.ReferenceLayout.startsChargegardenAutomaticallyWhenYouLogIn).font(.caption).foregroundStyle(.secondary)
            Toggle(AppText.ReferenceLayout.applyMyLimitOnUserSwitching, isOn: model.preference(\.perUserLimits))
            Text(AppText.ReferenceLayout.keepsYourChargeLimitWhenAnotherUser).font(.caption).foregroundStyle(.secondary)
            Toggle(AppText.ReferenceLayout.backgroundDashboardUpdates, isOn: model.preference(\.backgroundDashboardUpdates))
            Text(AppText.ReferenceLayout.keepsDashboardValuesCurrentWhileTheWindow).font(.caption).foregroundStyle(.secondary)
        }
        CareCard(title: AppText.ReferenceLayout.unitsFeedback, symbol: "textformat") {
            Toggle(AppText.ReferenceLayout.showTemperaturesInFahrenheit, isOn: model.preference(\.temperatureFahrenheit))
            Text(AppText.ReferenceLayout.usesFahrenheitEverywhereTemperaturesAreShownExports).font(.caption).foregroundStyle(.secondary)
            Toggle(AppText.ReferenceLayout.macOSNotifications, isOn: model.preference(\.systemNotifications))
            Text(AppText.ReferenceLayout.tellsYouWhenAnActionIsnT).font(.caption).foregroundStyle(.secondary)
        }
        CareCard(title: AppText.ReferenceLayout.settingsBackup, symbol: "externaldrive") {
            Text(AppText.ReferenceLayout.savesOrRestoresPreferencesSchedulesAndTask).font(.caption).foregroundStyle(.secondary)
            Button(AppText.ReferenceLayout.backUpSettings) { model.backupSettings() }
            Button(AppText.ReferenceLayout.restoreSettings) { model.restoreSettings() }
        }
        CareCard(title: AppText.ReferenceLayout.chargingHelper, symbol: "bolt.shield") {
            Text(AppText.ReferenceLayout.theSmallPrivilegedHelperAppliesChargeControl).font(.caption).foregroundStyle(.secondary)
            Button(AppText.ReferenceLayout.installUpdateHelper) { confirmingHelperUpdate = true }.disabled(model.busy)
            Toggle(AppText.ReferenceLayout.alsoDeleteHelperSettingsWhenRemoving, isOn: $alsoDeleteHelperSettings).font(.caption)
            Text(AppText.ReferenceLayout.offByDefaultRemovingTheHelperKeeps).font(.caption2).foregroundStyle(.secondary)
            Button(AppText.ReferenceLayout.removeChargingHelper, role: .destructive) { confirmingRemoveHelper = true }.disabled(model.busy)
        }
        CareCard(title: AppText.ReferenceLayout.setup, symbol: "sparkles") {
            Text(AppText.ReferenceLayout.revisitTheFirstRunGuideOrReturn).font(.caption).foregroundStyle(.secondary)
            Button(AppText.ReferenceLayout.onboardingAndQuickSetupSurvey) { model.customize { $0.onboardingCompleted = false }; model.selectedTab = "dashboard" }
            Toggle(AppText.ReferenceLayout.showOnboardingAfterReset, isOn: model.preference(\.showOnboardingAfterReset))
            Button(AppText.ReferenceLayout.resetSettings, role: .destructive) { confirmingReset = true }
        }
        .alert(AppText.ReferenceLayout.resetSettingsConfirmation, isPresented: $confirmingReset) {
            Button(AppText.Common.cancel, role: .cancel) {}
            Button(AppText.Common.reset, role: .destructive) { model.resetSettings() }
        } message: { Text(AppText.ReferenceLayout.allChargegardenSettingsGoBackToTheir) }
        .alert(AppText.ReferenceLayout.installOrUpdateChargingHelper, isPresented: $confirmingHelperUpdate) {
            Button(AppText.Common.cancel, role: .cancel) {}
            Button(AppText.Common.installUpdate) { Task { await model.install() } }
        } message: { Text(BatteryModel.helperV4Explanation) }
        .alert(AppText.ReferenceLayout.removeHelperConfirmation, isPresented: $confirmingRemoveHelper) {
            Button(AppText.Common.cancel, role: .cancel) {}
            Button(AppText.ReferenceLayout.remove, role: .destructive) { Task { await model.removeHelper(alsoDeleteSettings: alsoDeleteHelperSettings) } }
        } message: { Text(removalDetail) }
    }
}
struct SupportSettings: View {
    @ObservedObject var model: BatteryModel
    var body: some View {
        CareCard(title: AppText.ReferenceLayout.helpDiagnostics, symbol: "questionmark.circle") {
            Text(AppText.ReferenceLayout.chargegardenIsAnIndependentBatteryCareApp)
            Text(AppText.ReferenceLayout.hardwareBackend + model.capabilities.chargeControlMode).font(.caption)
            Button(AppText.ReferenceLayout.exportDebugFile) { model.exportDiagnostics() }
            Toggle(AppText.ReferenceLayout.detailedHelperLogging, isOn: Binding(get: { model.helperDebugLogging }, set: { value in Task { await model.changeCare(["logLevel": value ? "debug" : "info"]) } })).disabled(!model.helperCurrent || model.busy)
            Text(AppText.ReferenceLayout.detailedLoggingRecordsChargingDecisionsForTroubleshooting).font(.caption).foregroundStyle(.secondary)
            DisclosureGroup(AppText.ReferenceLayout.diagnostics) { Text(model.details).font(DS.Font.diagnostics).textSelection(.enabled) }
            Link(AppText.ReferenceLayout.batteryBackendCommunity, destination: URL(string: "https://github.com/charlie0129/batt")!)
        }
    }
}
extension BatteryModel {
    func preference<T>(_ key: WritableKeyPath<Preferences, T>) -> Binding<T> { Binding(get: { self.state.preferences[keyPath: key] }, set: { value in self.customize { $0[keyPath: key] = value } }) }
}
