import SwiftUI
import AppKit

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
            .settingsSearchAnchor("menubar")
            Text(AppText.ReferenceLayout.liveStatusShowsWhatTheMacIs).dsFont(style: .caption).foregroundStyle(.secondary)
            Toggle(AppText.ReferenceLayout.showPercentage, isOn: Binding(get: { model.state.preferences.menuItems.contains("percentage") }, set: { on in model.customize { p in p.menuItems.removeAll { $0 == "percentage" }; if on { p.menuItems.insert("percentage", at: 0) } } }))
            Toggle(AppText.ReferenceLayout.lowPowerModeTint, isOn: model.preference(\.lowPowerTint))
            Text(AppText.ReferenceLayout.tintsTheMenuBarIconYellowWhile).dsFont(style: .caption).foregroundStyle(.secondary)
        }
        CareCard(title: AppText.ReferenceLayout.menuBarItemCatalog, symbol: "square.grid.3x3") {
            Text(AppText.ReferenceLayout.clickAnItemToAddItClick).dsFont(style: .caption).foregroundStyle(.secondary)
            ForEach(groups, id: \.0) { group in
                Text(group.0).dsFont(style: .caption, weight: .semibold)
                // Chips at their own width, so long translated names wrap to a new line instead of
                // truncating in fixed 150 pt columns. Selection is a solid pill with a checkmark
                // (not colour alone) and the `.isSelected` trait, so it reads without sight too —
                // before relay5 the pill style ignored `.tint` and dropped the icon at small size,
                // so selected and unselected chips were pixel-identical.
                FlowLayout(spacing: DS.Space.s, lineSpacing: DS.Space.s) {
                    ForEach(group.1, id: \.self) { id in
                        let on = model.state.preferences.menuItems.contains(id)
                        Button { model.customize { p in if on { p.menuItems.removeAll { $0 == id } } else { p.menuItems.append(id) } } } label: {
                            HStack(spacing: DS.Space.xxs) {
                                Image(systemName: on ? "checkmark" : "plus").accessibilityHidden(true)
                                Text(MenuMetric.catalog.first { $0.id == id }?.title ?? AppText.WidgetSpecifications.unavailable)
                            }
                        }
                        .buttonStyle(PillButtonStyle(prominent: on))
                        .controlSize(.small)
                        .accessibilityAddTraits(on ? .isSelected : [])
                        .accessibilityHint(on ? AppText.ReferenceLayout.removesFromMenuBar : AppText.ReferenceLayout.addsToMenuBar)
                    }
                }
            }
        }
        CareCard(title: AppText.ReferenceLayout.selectedMenuBarItems, symbol: "line.3.horizontal") {
            Text(AppText.ReferenceLayout.dragToReorderClickAnItemTo).dsFont(style: .caption).foregroundStyle(.secondary)
            if model.state.preferences.menuItems.isEmpty { EmptyState(symbol: "line.3.horizontal", message: AppText.ReferenceLayout.noItemsSelected) }
            ForEach(Array(model.state.preferences.menuItems.enumerated()), id: \.element) { index, id in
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
                            // An inactive status item has no value yet; say when it appears instead of
                            // printing its title twice.
                            let value = model.metric(id)
                            Text(value.isEmpty ? (metric?.title ?? AppText.WidgetSpecifications.unavailable) : value).monospacedDigit()
                            Text(value.isEmpty ? AppText.ReferenceLayout.shownOnlyWhileActive : (metric?.title ?? AppText.WidgetSpecifications.unavailable)).foregroundStyle(.secondary)
                        }
                    }.buttonStyle(.plain)
                        .help(id == "percentage" ? AppText.ReferenceLayout.thePercentageSitsNextToTheMain : iconHidden ? AppText.ReferenceLayout.showIcon : AppText.ReferenceLayout.hideIcon)
                        .accessibilityHint(id == "percentage" ? AppText.ReferenceLayout.thePercentageSitsNextToTheMain : iconHidden ? AppText.ReferenceLayout.showIcon : AppText.ReferenceLayout.hideIcon)
                    Spacer()
                    Button { model.customize { $0.menuItems = MenuBarLayout.moving(id, in: $0.menuItems, offset: -1) } } label: { Image(systemName: "chevron.up") }
                        .buttonStyle(.borderless)
                        .disabled(index == 0)
                        .accessibilityLabel(AppText.WidgetsCore.moveUp(metric?.title ?? AppText.WidgetSpecifications.unavailable))
                    Button { model.customize { $0.menuItems = MenuBarLayout.moving(id, in: $0.menuItems, offset: 1) } } label: { Image(systemName: "chevron.down") }
                        .buttonStyle(.borderless)
                        .disabled(index == model.state.preferences.menuItems.count - 1)
                        .accessibilityLabel(AppText.WidgetsCore.moveDown(metric?.title ?? AppText.WidgetSpecifications.unavailable))
                    Button { model.customize { $0.menuItems.removeAll { $0 == id } } } label: { Image(systemName: "minus.circle") }.buttonStyle(.borderless).accessibilityLabel(AppText.ReferenceLayout.removeMetric(metric?.title ?? AppText.WidgetSpecifications.unavailable))
                }.dsFont(style: .caption).padding(.vertical, DS.Inset.rowVerticalTight).draggable(id).dropDestination(for: String.self) { items, _ in
                    guard let source = items.first, source != id, let from = model.state.preferences.menuItems.firstIndex(of: source) else { return false }
                    model.customize { $0.menuItems.remove(at: from); $0.menuItems.insert(source, at: $0.menuItems.firstIndex(of: id) ?? 0) }; return true
                }
            }
            HStack {
                Button(AppText.Common.reset) { model.customize { $0.iconStyle = "status"; $0.menuItems = ["percentage"]; $0.hiddenItemIcons = []; $0.lowPowerTint = true; $0.separateMenuItems = false } }
                Button(AppText.ReferenceLayout.clearAll, role: .destructive) { model.customize { $0.menuItems = [] } }
            }
        }
        CareCard(title: AppText.ReferenceLayout.fineTune, symbol: "slider.horizontal.3") {
            Toggle(AppText.ReferenceLayout.separateMenuBarItems, isOn: model.preference(\.separateMenuItems))
            Text(model.state.preferences.separateMenuItems
                 ? AppText.ReferenceLayout.eachValueIsItsOwnMenuBar
                 : AppText.ReferenceLayout.allValuesShareTheIconSMenu).dsFont(style: .caption).foregroundStyle(.secondary)
            Slider(value: model.preference(\.menuSpacing), in: 0...20, step: 1) { Text(AppText.ReferenceLayout.menuBarItemSpacing).padding(.trailing, DS.Inset.chipHorizontal) }
                .disabled(model.state.preferences.separateMenuItems)
            Text(model.state.preferences.separateMenuItems ? AppText.ReferenceLayout.macOSSpacesSeparateItems : AppText.ReferenceLayout.menuSpacingGap(points: Int(model.state.preferences.menuSpacing))).dsFont(style: .caption).foregroundStyle(.secondary)
            Slider(value: model.preference(\.updateInterval), in: 2...20, step: 1) { Text(AppText.ReferenceLayout.menuBarUpdateInterval).padding(.trailing, DS.Inset.chipHorizontal) }
            Text(AppText.ReferenceLayout.menuUpdateInterval(seconds: Int(model.state.preferences.updateInterval))).dsFont(style: .caption).foregroundStyle(.secondary)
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
                .settingsSearchAnchor("popover")
            Text(AppText.ReferenceLayout.youCanAlsoPressAndHoldThe).dsFont(style: .caption).foregroundStyle(.secondary)
            Toggle(AppText.ReferenceLayout.showPercentage, isOn: model.preference(\.popoverShowPercentage))
            Text(AppText.ReferenceLayout.showsTheLargeChargePercentageInThe).dsFont(style: .caption).foregroundStyle(.secondary)
            Toggle(AppText.ReferenceLayout.showOnStartup, isOn: model.preference(\.showOnStartup))
            Text(AppText.ReferenceLayout.opensThePopoverOnceAfterChargegardenLaunches).dsFont(style: .caption).foregroundStyle(.secondary)
            Toggle(AppText.ReferenceLayout.popupAnimation, isOn: model.preference(\.popupAnimation))
            Text(AppText.ReferenceLayout.animatesThePopoverAsItOpensAnd).dsFont(style: .caption).foregroundStyle(.secondary)
            Picker(AppText.ReferenceLayout.graphHistory, selection: model.preference(\.graphMinutes)) {
                ForEach(TelemetryExportRange.allCases) { range in Text(range.title).tag(range.minutes) }
            }
            Text(AppText.ReferenceLayout.setsHowMuchHistoryThePopoverAnd).dsFont(style: .caption).foregroundStyle(.secondary)
        }
        CareCard(title: AppText.ReferenceLayout.popoverStyles, symbol: "rectangle.on.rectangle") {
            ForEach(PopoverPreset.all) { preset in
                HStack(alignment: .top) {
                    VStack(alignment: .leading, spacing: DS.Space.xxs) { Text(preset.title).dsFont(style: .subheadline, weight: .semibold); Text(preset.detail).dsFont(style: .caption).foregroundStyle(.secondary) }
                    Spacer()
                    Button(model.state.preferences.popoverWidgets == preset.widgets ? AppText.ReferenceLayout.inUse : AppText.ReferenceLayout.use) { model.customize { $0.popoverWidgets = preset.widgets } }.disabled(model.state.preferences.popoverWidgets == preset.widgets)
                        .accessibilityLabel(AppText.ReferenceLayout.useStyle(preset.title))
                }
            }
            Text(AppText.ReferenceLayout.aStyleOnlyFillsThePopoverS).dsFont(style: .caption).foregroundStyle(.secondary)
        }
    }
}

struct AppearanceSettings: View {
    @ObservedObject var model: BatteryModel
    var body: some View {
        CareCard(title: AppText.ReferenceLayout.appearance, symbol: "paintpalette") {
            Toggle(AppText.ReferenceLayout.showDockIcon, isOn: model.preference(\.showDockIcon))
                .settingsSearchAnchor("appearance")
            Text(AppText.ReferenceLayout.keepsChargegardenVisibleInTheDockWhile).dsFont(style: .caption).foregroundStyle(.secondary)
            Toggle(AppText.ReferenceLayout.reduceTransparency, isOn: model.preference(\.reduceTransparency))
            Text(AppText.ReferenceLayout.usesMoreSolidWindowAndSidebarBackgrounds).dsFont(style: .caption).foregroundStyle(.secondary)
            Toggle(AppText.ReferenceLayout.restoreWindowLayoutOnRelaunch, isOn: model.preference(\.restoreWindowLayout))
            Text(AppText.ReferenceLayout.reopensTheDashboardAtItsPreviousSize).dsFont(style: .caption).foregroundStyle(.secondary)
            Picker(AppText.ReferenceLayout.language, selection: model.preference(\.copyLanguage)) { Text(AppText.ReferenceLayout.system).tag("system"); Text(AppText.ReferenceLayout.englishLanguage).tag("english"); Text(AppText.ReferenceLayout.portuguesePortugal).tag("portuguese") }
                .settingsSearchAnchor("language")
            Picker(AppText.ReferenceLayout.appearanceMode, selection: model.preference(\.theme)) { Text(AppText.ReferenceLayout.system).tag("system"); Text(AppText.ReferenceLayout.light).tag("light"); Text(AppText.ReferenceLayout.dark).tag("dark") }
            Picker(AppText.ReferenceLayout.accentColor, selection: model.preference(\.accent)) { Text(AppText.ReferenceLayout.blue).tag("blue"); Text(AppText.ReferenceLayout.green).tag("green"); Text(AppText.ReferenceLayout.orange).tag("orange"); Text(AppText.ReferenceLayout.purple).tag("purple") }
        }
        CareCard(title: AppText.ReferenceLayout.dashboardLayout, symbol: "square.grid.2x2") {
            Text(AppText.ReferenceLayout.addRemoveAndReorderWidgetsWithEdit).dsFont(style: .caption).foregroundStyle(.secondary)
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
                .settingsSearchAnchor("general")
            Text(AppText.ReferenceLayout.startsChargegardenAutomaticallyWhenYouLogIn).dsFont(style: .caption).foregroundStyle(.secondary)
            Toggle(AppText.ReferenceLayout.applyMyLimitOnUserSwitching, isOn: model.preference(\.perUserLimits))
            Text(AppText.ReferenceLayout.keepsYourChargeLimitWhenAnotherUser).dsFont(style: .caption).foregroundStyle(.secondary)
            Toggle(AppText.ReferenceLayout.backgroundDashboardUpdates, isOn: model.preference(\.backgroundDashboardUpdates))
            Text(AppText.ReferenceLayout.keepsDashboardValuesCurrentWhileTheWindow).dsFont(style: .caption).foregroundStyle(.secondary)
        }
        CareCard(title: AppText.ReferenceLayout.unitsFeedback, symbol: "textformat") {
            Toggle(AppText.ReferenceLayout.showTemperaturesInFahrenheit, isOn: model.preference(\.temperatureFahrenheit))
            Text(AppText.ReferenceLayout.usesFahrenheitEverywhereTemperaturesAreShownExports).dsFont(style: .caption).foregroundStyle(.secondary)
            Toggle(AppText.ReferenceLayout.macOSNotifications, isOn: model.preference(\.systemNotifications))
                .settingsSearchAnchor("notifications")
            Text(AppText.ReferenceLayout.tellsYouWhenAnActionIsnT).dsFont(style: .caption).foregroundStyle(.secondary)
        }
        CareCard(title: AppText.ReferenceLayout.settingsBackup, symbol: "externaldrive") {
            Text(AppText.ReferenceLayout.savesOrRestoresPreferencesSchedulesAndTask).dsFont(style: .caption).foregroundStyle(.secondary)
            Button(AppText.ReferenceLayout.backUpSettings) { model.backupSettings() }
            Button(AppText.ReferenceLayout.restoreSettings) { model.restoreSettings() }
        }
        CareCard(title: AppText.ReferenceLayout.chargingHelper, symbol: "bolt.shield") {
            Text(AppText.ReferenceLayout.theSmallPrivilegedHelperAppliesChargeControl).dsFont(style: .caption).foregroundStyle(.secondary)
            Button(AppText.ReferenceLayout.installUpdateHelper) { confirmingHelperUpdate = true }.disabled(model.busy)
            Toggle(AppText.ReferenceLayout.alsoDeleteHelperSettingsWhenRemoving, isOn: $alsoDeleteHelperSettings).dsFont(style: .caption)
            Text(AppText.ReferenceLayout.offByDefaultRemovingTheHelperKeeps).dsFont(style: .caption2).foregroundStyle(.secondary)
            Button(AppText.ReferenceLayout.removeChargingHelper, role: .destructive) { confirmingRemoveHelper = true }.disabled(model.busy)
        }
        CareCard(title: AppText.ReferenceLayout.setup, symbol: "sparkles") {
            Text(AppText.ReferenceLayout.revisitTheFirstRunGuideOrReturn).dsFont(style: .caption).foregroundStyle(.secondary)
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
            Text(AppText.ReferenceLayout.hardwareBackend + AppText.ReferenceLayout.chargeControlModeText(model.capabilities.chargeControlMode)).dsFont(style: .caption)
            Button(AppText.ReferenceLayout.exportDebugFile) { model.exportDiagnostics() }
            Toggle(AppText.ReferenceLayout.detailedHelperLogging, isOn: Binding(get: { model.helperDebugLogging }, set: { value in Task { await model.changeCare(["logLevel": value ? "debug" : "info"]) } })).disabled(!model.helperCurrent || model.busy)
            Text(AppText.ReferenceLayout.detailedLoggingRecordsChargingDecisionsForTroubleshooting).dsFont(style: .caption).foregroundStyle(.secondary)
            DisclosureGroup(AppText.ReferenceLayout.diagnostics) { Text(model.details).font(DS.Font.diagnostics).textSelection(.enabled) }
            Link(AppText.ReferenceLayout.batteryBackendCommunity, destination: URL(string: "https://github.com/charlie0129/batt")!)
        }
    }
}
