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

    /// Built once per copy language: the catalogue is localised (so it follows live language
    /// switches) but was rebuilt on every access — 0.86 ms per `section(for:)`, about ten times
    /// per window update (relay5 R5-9).
    private static let catalogue = CopyCatalogCache<[NavSection]>()
    static var all: [NavSection] { catalogue.value { build() } }
    private static func build() -> [NavSection] { [
        .init(id: "dashboard", title: AppText.Navigation.dashboardTitle, symbol: "square.grid.2x2", subtitle: AppText.Navigation.dashboardSubtitle, tabs: [("dashboard", AppText.Navigation.dashboardTitle)]),
        .init(id: "insights", title: AppText.Navigation.insightsTitle, symbol: "chart.line.uptrend.xyaxis", subtitle: AppText.Navigation.insightsSubtitle, tabs: [("insights", AppText.Navigation.insightsTitle)]),
        .init(id: "charge", title: AppText.Navigation.chargingTitle, symbol: "battery.100percent.bolt", subtitle: AppText.Navigation.chargingSubtitle, tabs: [("charge", AppText.Navigation.chargeControlTab), ("magsafe", AppText.Navigation.magSafeTab)]),
        .init(id: "energy", title: AppText.Navigation.energyTitle, symbol: "leaf", subtitle: AppText.Navigation.energySubtitle, tabs: [("energy", AppText.Navigation.energyTab), ("sleep", AppText.Navigation.sleepTab)]),
        .init(id: "schedule", title: AppText.Navigation.automationTitle, symbol: "calendar.badge.clock", subtitle: AppText.Navigation.automationSubtitle, tabs: [("schedule", AppText.Navigation.schedulesTab), ("shortcuts", AppText.Navigation.shortcutsTab)]),
        .init(id: "general", title: AppText.Navigation.settingsTitle, symbol: "gearshape", subtitle: AppText.Navigation.settingsSubtitle, tabs: [("general", AppText.Navigation.generalTab), ("appearance", AppText.Navigation.appearanceTab), ("menubar", AppText.Navigation.menuBarTab), ("popover", AppText.Navigation.popoverTab)]),
        .init(id: "help", title: AppText.Navigation.helpTitle, symbol: "questionmark.circle", subtitle: AppText.Navigation.helpSubtitle, tabs: [("features", AppText.Navigation.featureFinderTab), ("help", AppText.Navigation.diagnosticsTab)])
    ] }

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
    @Environment(\.accessibilityReduceMotionEffective) private var reduceMotion
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    @Namespace private var sidebarSelection
    @State private var confirmingHelperUpdate = false
    var menu = false
    var body: some View {
        Group {
            if menu {
                PopoverView(model: model)
            } else {
                HStack(spacing: DS.Space.none) {
                    sidebar.frame(width: dynamicTypeSize.isAccessibilitySize ? 280 : 220)
                    Divider()
                    VStack(spacing: DS.Space.none) {
                        ScrollViewReader { proxy in
                            FillingLayout {
                                ScrollView {
                                    page.padding(.horizontal, DS.Layout.pageHorizontal).padding(.top, DS.Layout.pageTop).padding(.bottom, DS.Layout.pageBottom)
                                        .frame(maxWidth: 1120, alignment: .topLeading)
                                        .frame(maxWidth: .infinity, alignment: .top)
                                        .onAppear { scrollToSettingsTarget(proxy) }
                                        .onChange(of: model.settingsSearchTarget) { _, _ in scrollToSettingsTarget(proxy) }
                                }
                            }
                            .id(NavSection.canonical(model.selectedTab))
                            .transition(Motion.Transition.page)
                            .background(alignment: .top) {
                            // A soft glow of the section's colour behind the page header.
                            LinearGradient(colors: [NavSection.section(for: model.selectedTab).color.opacity(SurfaceTint.pageWash), .clear], startPoint: .top, endPoint: .bottom)
                                .frame(height: 220)
                                .allowsHitTesting(false)
                                .accessibilityHidden(true)
                                .animation(reduceMotion ? nil : Motion.gentle, value: NavSection.section(for: model.selectedTab).id)
                            }
                        }
                        statusFooter
                    }
                }.frame(minWidth: 920, idealWidth: 1000, minHeight: 730, idealHeight: 810)
                    .background(WindowLayoutProbe(restore: model.state.preferences.restoreWindowLayout))
                    .sheet(isPresented: Binding(get: { !model.state.preferences.onboardingCompleted }, set: { shown in if !shown && !model.state.preferences.onboardingCompleted { model.customize { $0.onboardingCompleted = true } } })) { OnboardingView(model: model).copyLanguageEnvironment() }
            }
        }
        .background(ThemedBackdrop())
        .preferredColorScheme(model.state.preferences.theme == "system" ? nil : model.state.preferences.theme == "light" ? .light : .dark)
        .readableAccentTint(model.accentColor)
        .environment(\.cardAccent, model.accentColor)
        .copyLanguageEnvironment()
    }
    var sidebar: some View {
        VStack(alignment: .leading, spacing: DS.Space.none) {
            SidebarBrand(model: model)
                .padding(.horizontal, DS.Layout.sidebarBrandHorizontal).padding(.top, DS.Layout.sidebarBrandTop).padding(.bottom, DS.Layout.sidebarBrandBottom)
            SettingsSearchField(model: model)
            ScrollView {
                VStack(alignment: .leading, spacing: DS.Space.xxs) {
                    ForEach(NavSection.all) { section in nav(section) }
                }
                .padding(.horizontal, DS.Layout.sidebarContentHorizontal)
                .padding(.vertical, DS.Space.xs)
            }
            Spacer(minLength: 0)
            Divider().opacity(0.6)
            Button { NSApplication.shared.terminate(nil) } label: {
                Label(AppText.Common.quitChargeGarden, systemImage: "power")
                    .dsFont(size: DS.Font.rowDetailSize)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(.horizontal, DS.Layout.sidebarContentHorizontal).padding(.vertical, DS.Space.s)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .foregroundStyle(.secondary)
            .padding(.horizontal, DS.Layout.sidebarContentHorizontal).padding(.vertical, DS.Space.s)
        }
        .background(ReferenceLayoutAccessibility.reduceTransparency(preference: model.state.preferences.reduceTransparency,
                                                                 system: NSWorkspace.shared.accessibilityDisplayShouldReduceTransparency)
                    ? Color(nsColor: .windowBackgroundColor) : Color.primary.opacity(0.03))
    }
    func nav(_ section: NavSection) -> some View {
        let selected = NavSection.section(for: model.selectedTab).id == section.id
        return Button { Motion.run(reduceMotion) { model.settingsSearchTarget = nil; model.selectedTab = section.tabs[0].id } } label: {
            HStack(spacing: 10) {
                SymbolTile(symbol: section.symbol, size: 24, color: section.color)
                Text(section.title)
                    .dsFont(size: DS.Font.sidebarRowSize, weight: selected ? .semibold : .regular)
                    .foregroundStyle(selected ? Color.primary : Color.primary.opacity(0.85))
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.horizontal, DS.Layout.sidebarRowHorizontal)
            .padding(.vertical, DS.Layout.sidebarRowVertical)
            .background {
                if selected {
                    RoundedRectangle(cornerRadius: DS.Radius.control, style: .continuous)
                        .fill(section.color.opacity(SurfaceTint.sidebarSelection))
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
                        PageTabs(tabs: section.tabs, selection: tab, color: section.color) { value in
                            Motion.run(reduceMotion) { model.settingsSearchTarget = nil; model.selectedTab = value }
                        }
                    }
                }
            }
            if tab == "dashboard" {
                WidgetDashboard(model: model)
            } else {
                settingsPage(tab).dsFont(size: DS.Font.pageSubtitleSize).toggleStyle(SettingsSwitchStyle()).buttonStyle(PillButtonStyle())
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
            case "energy": VStack(spacing: 20) { PowerModeWidget(model: model, forceExpanded: true).settingsSearchAnchor("power-mode"); EnergyWidget(model: model); EnergyOptions(model: model) }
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

    /// Scrolls to the exact control requested by settings search. The page scroll view is
    /// recreated when the tab changes, so this runs both from the target change and from the new
    /// page's first appearance; consuming the target makes later manual tab clicks unaffected.
    private func scrollToSettingsTarget(_ proxy: ScrollViewProxy) {
        guard let target = model.settingsSearchTarget, NavSection.canonical(model.selectedTab) == target.page else { return }
        DispatchQueue.main.async {
            if reduceMotion {
                proxy.scrollTo(target.anchor, anchor: .center)
            } else {
                withAnimation(Motion.gentle) { proxy.scrollTo(target.anchor, anchor: .center) }
            }
            model.settingsSearchTarget = nil
        }
    }

    var statusFooter: some View {
        VStack(alignment: .leading, spacing: 6) {
            Divider().opacity(0.6)
            if model.competingController {
                Label(AppText.ReferenceLayout.aldenteIsAlsoRunningQuitItSo, systemImage: "exclamationmark.triangle.fill")
                    .dsFont(style: .caption).readableForeground(.orange).padding(.horizontal, DS.Layout.footerHorizontal)
            }
            HStack(alignment: .center, spacing: DS.Space.s) {
                Circle()
                    .fill(model.ready ? (model.helperCurrent ? Hue.charge : Hue.heat) : Color.secondary)
                    .frame(width: 7, height: 7)
                    .accessibilityHidden(true)
                Text(model.displayMessage).dsFont(style: .caption).foregroundStyle(.secondary).lineLimit(2).textSelection(.enabled)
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
/// Page tabs as padded pills rather than a segmented control: native segmented labels ignore the
/// app's Dynamic Type scaling, so at accessibility sizes they stayed at 13 pt while the page title
/// grew. Pills use the shared action typography and `FlowLayout`, so they scale and wrap.
private struct PageTabs: View {
    var tabs: [(id: String, title: String)]
    var selection: String
    var color: Color
    var select: (String) -> Void
    var body: some View {
        FlowLayout(spacing: DS.Space.xs, lineSpacing: DS.Space.xs) {
            ForEach(tabs, id: \.id) { tab in
                Button(tab.title) { select(tab.id) }
                    .buttonStyle(PillButtonStyle(color: color, prominent: tab.id == selection))
                    .controlSize(.small)
                    .accessibilityLabel(tab.title)
                    .accessibilityAddTraits(tab.id == selection ? .isSelected : [])
            }
        }
    }
}

enum ReferenceLayoutAccessibility {
    /// macOS's Reduce Transparency setting is honoured even when the app-specific appearance
    /// toggle is off; the app toggle remains an additional opt-in.
    static func reduceTransparency(preference: Bool, system: Bool) -> Bool { preference || system }
}

struct ThemedBackdrop: View {
    @Environment(\.colorScheme) private var colorScheme
    var body: some View { DS.windowBackground(dark: colorScheme == .dark).ignoresSafeArea() }
}

/// App identity and the live state at the top of the sidebar, so every page shows the battery.
struct SidebarBrand: View {
    @Environment(\.accessibilityReduceMotionEffective) private var reduce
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
                Text(AppText.ReferenceLayout.chargegarden).dsFont(size: DS.Font.cardTitleSize, weight: .semibold)
                Text(BatteryReadoutCopy.percentageText(percent: model.battery.percent, available: model.battery.available) + " · " + model.statusTitle)
                    .dsFont(style: .caption).foregroundStyle(.secondary).lineLimit(1)
                    .contentTransition(.numericTextUnlessReduced(reduce))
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
extension BatteryModel {
    func preference<T>(_ key: WritableKeyPath<Preferences, T>) -> Binding<T> { Binding(get: { self.state.preferences[keyPath: key] }, set: { value in self.customize { $0[keyPath: key] = value } }) }
}

extension View {
    /// SwiftUI controls that format on their own — `DatePicker`, `Text(_:style:)`, `format:`
    /// styles — read the environment's locale and calendar, which default to the *system*
    /// locale. Without this a Portuguese UI showed English month names and AM/PM in the
    /// schedule editor and the charge-by planner (relay5 R5-4; same family as A2/A6). Applied at
    /// every hosting root and on each sheet, so the whole tree follows the copy language.
    func copyLanguageEnvironment() -> some View {
        environment(\.locale, CopyText.locale).environment(\.calendar, CopyCalendar.current)
    }
}
