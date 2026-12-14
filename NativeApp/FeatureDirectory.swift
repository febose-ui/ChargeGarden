import SwiftUI

struct FeatureDirectoryEntry: Equatable {
    let title: String
    let detail: String
    let page: String
    let requirement: String
}

enum FeatureCatalog {
    static var entries: [FeatureDirectoryEntry] { [
        .init(title: AppText.FeatureDirectory.dashboardHeroAndWidgets, detail: AppText.FeatureDirectory.seeChargeHealthPowerAndHistoryAt, page: "dashboard", requirement: "none"),
        .init(title: AppText.FeatureDirectory.chargeLimitTopUpAndPause, detail: AppText.FeatureDirectory.setATargetChargeToFullFor, page: "charge", requirement: "charge"),
        .init(title: AppText.FeatureDirectory.dischargeAndAutomaticDischarge, detail: AppText.FeatureDirectory.useBatteryPowerDownToYourTarget, page: "charge", requirement: "adapter"),
        .init(title: AppText.FeatureDirectory.sailingMode, detail: AppText.FeatureDirectory.allowAConfigurableRangeBelowTheCharge, page: "charge", requirement: "charge"),
        .init(title: AppText.FeatureDirectory.heatProtection, detail: AppText.FeatureDirectory.pauseChargingAtYourChosenTemperature, page: "charge", requirement: "charge"),
        .init(title: AppText.FeatureDirectory.calibrationMode, detail: AppText.FeatureDirectory.fullChargeAndDischargeSequenceWithPause, page: "charge", requirement: "calibration"),
        .init(title: AppText.FeatureDirectory.sleepAndClamshellControls, detail: AppText.FeatureDirectory.controlChargingDuringSleepLidClosedDischarge, page: "sleep", requirement: "sleep"),
        .init(title: AppText.FeatureDirectory.displayAudioAndLock, detail: AppText.FeatureDirectory.keepTheDisplayAwakeMuteWhileSleeping, page: "sleep", requirement: "sleep"),
        .init(title: AppText.FeatureDirectory.lowPowerMode, detail: AppText.FeatureDirectory.choosePowerModesSeparatelyForBatteryAnd, page: "energy", requirement: "helper"),
        .init(title: AppText.FeatureDirectory.highPowerMode, detail: AppText.FeatureDirectory.availableOnlyOnMacsWhoseHardwareSupports, page: "energy", requirement: "high"),
        .init(title: AppText.FeatureDirectory.appsUsingSignificantEnergy, detail: AppText.FeatureDirectory.measuredEnergyImpactAndControlsForBackground, page: "energy", requirement: "helper"),
        .init(title: AppText.FeatureDirectory.schedules, detail: AppText.FeatureDirectory.recurringChargeDischargeCalibrationAndPowerMode, page: "schedule", requirement: "helper"),
        .init(title: AppText.FeatureDirectory.batteryInsights, detail: AppText.FeatureDirectory.chargingSessionsPlugExposureHealthAndCycle, page: "insights", requirement: "none"),
        .init(title: AppText.FeatureDirectory.shortcuts, detail: AppText.FeatureDirectory.individualBatteryActionsAndUrlAutomation, page: "shortcuts", requirement: "helper"),
        .init(title: AppText.FeatureDirectory.magSafeLed, detail: AppText.FeatureDirectory.chargeLimitIndicationAlwaysOffDischargeBlink, page: "magsafe", requirement: "magsafe"),
        .init(title: AppText.FeatureDirectory.popoverWidgetsAndGraphs, detail: AppText.FeatureDirectory.enableHiddenBatteryHealthAdapterFlowHistory, page: "popover", requirement: "none"),
        .init(title: AppText.FeatureDirectory.popoverStyles, detail: AppText.FeatureDirectory.minimalistHealthFocusedAndPowerUserPopover, page: "popover", requirement: "none"),
        .init(title: AppText.FeatureDirectory.menuBar, detail: AppText.FeatureDirectory.configureOrderedMetricsIconStylesSpacingAnd, page: "menubar", requirement: "none"),
        .init(title: AppText.FeatureDirectory.loginBackupsAndHelperSetup, detail: AppText.FeatureDirectory.setLaunchAtLoginBackUpSettings, page: "general", requirement: "none"),
        .init(title: AppText.FeatureDirectory.appearanceAndDashboardLayout, detail: AppText.FeatureDirectory.changeTheThemeAccentDockIconOr, page: "appearance", requirement: "none"),
        .init(title: AppText.FeatureDirectory.featureFinder, detail: AppText.FeatureDirectory.searchEveryPageAndOpenTheControls, page: "features", requirement: "none"),
        .init(title: AppText.FeatureDirectory.diagnosticsAndHelperLogging, detail: AppText.FeatureDirectory.exportAPrivacyRedactedDebugReportOr, page: "help", requirement: "none"),
        .init(title: AppText.FeatureDirectory.onboardingQuickSetupSurveyAndResetSettings, detail: AppText.FeatureDirectory.guidedSetupWithRecommendedSettingsOrReset, page: "general", requirement: "none"),
        .init(title: AppText.FeatureDirectory.macOSChargeLimitAndOptimizedChargingCheck, detail: AppText.FeatureDirectory.detectsWhenMacosSOwnLimitStops, page: "charge", requirement: "none"),
        .init(title: AppText.FeatureDirectory.notifications, detail: AppText.FeatureDirectory.alertsForBlockedActionsChargingAboveThe, page: "general", requirement: "none")
    ] }
    /// Accent- and case-insensitive so a Portuguese query typed without accents ("aplicacoes",
    /// "calibracao") still finds "Aplicações"/"Calibração" (relay7 R7-17).
    static func normalized(_ text: String) -> String {
        text.folding(options: [.diacriticInsensitive, .caseInsensitive], locale: CopyText.locale)
    }
    static func matching(_ search: String) -> [FeatureDirectoryEntry] {
        let needle = normalized(search)
        guard !needle.isEmpty else { return entries }
        return entries.filter { normalized($0.title + " " + $0.detail).contains(needle) }
    }
}

struct FeatureDirectory: View {
    @ObservedObject var model: BatteryModel
    @State private var search = ""
    private let features = FeatureCatalog.entries
    private func availability(_ requirement: String) -> String {
        if requirement == "none" { return AppText.FeatureDirectory.available }
        if !model.gardenReady { return AppText.FeatureDirectory.connectHelperInGeneral }
        switch requirement {
        case "charge": return model.directControl ? AppText.FeatureDirectory.available : AppText.FeatureDirectory.limitedByFirmware
        case "adapter": return model.capabilities.adapterControl ? AppText.FeatureDirectory.available : AppText.FeatureDirectory.unavailableOnThisMac
        case "calibration": return model.capabilities.calibration ? AppText.FeatureDirectory.available : AppText.FeatureDirectory.unavailableOnThisMac
        case "sleep": return model.capabilities.sleepHooks ? AppText.FeatureDirectory.available : AppText.FeatureDirectory.unavailableOnThisMac
        case "magsafe": return model.capabilities.magSafeLED ? AppText.FeatureDirectory.requiresACompatibleMagsafeCable : AppText.FeatureDirectory.unavailableOnThisMac
        case "high":
            guard let supported = model.powerModes["highSupported"] as? Bool else { return AppText.FeatureDirectory.checkingHardwareSupport }
            return supported ? AppText.FeatureDirectory.available : AppText.FeatureDirectory.unavailableOnThisMac
        default: return AppText.FeatureDirectory.available
        }
    }
    var body: some View {
        CareCard(title: AppText.FeatureDirectory.featureFinder, symbol: "list.bullet.rectangle") {
            Text(AppText.FeatureDirectory.openAnyFeatureBelowToFindIts).dsFont(style: .caption).foregroundStyle(.secondary)
            TextField(AppText.FeatureDirectory.findAFeature, text: $search).textFieldStyle(.roundedBorder)
            let matches = FeatureCatalog.matching(search)
            if matches.isEmpty { Text(AppText.FeatureDirectory.noMatchingFeatures).foregroundStyle(.secondary) }
            ForEach(Array(matches.enumerated()), id: \.element.title) { index, feature in
                let status = availability(feature.requirement)
                let usable = status == AppText.FeatureDirectory.available || status.hasPrefix(AppText.FeatureDirectory.checking) || status.hasPrefix(AppText.FeatureDirectory.requires)
                VStack(alignment: .leading, spacing: 5) {
                    HStack {
                        Text(feature.title).dsFont(style: .headline)
                        Spacer()
                        Button(AppText.Common.open) { model.selectedTab = feature.page }.disabled(!usable)
                            .accessibilityLabel(AppText.FeatureDirectory.openFeature(feature.title))
                            .accessibilityHint(status)
                    }
                    Text(feature.detail).dsFont(style: .caption).foregroundStyle(.secondary)
                    if status != AppText.FeatureDirectory.available {
                        Text(status).dsFont(style: .caption2).readableForeground(usable ? model.accentColor : nil)
                    }
                }.padding(.vertical, DS.Space.s)
                if index < matches.count - 1 { Divider() }
            }
        }
    }
}
