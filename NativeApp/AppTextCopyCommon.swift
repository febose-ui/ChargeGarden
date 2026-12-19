import Foundation
// Central copy for view surfaces. These values deliberately preserve the exact wording that
// used to live at each call site; dynamic sentences are typed functions beside these constants.
// Keeping copy in AppText makes terminology consistent and gives future translation extraction
// one complete inventory instead of hundreds of anonymous literals.

extension AppText.Common {
    static var allow: String { CopyText.tr("Allow") }
    static var apply: String { CopyText.tr("Apply") }
    static var back: String { CopyText.tr("Back") }
    static var cancel: String { CopyText.tr("Cancel") }
    static var clear: String { CopyText.tr("Clear") }
    static var delete: String { CopyText.tr("Delete") }
    static var installUpdate: String { CopyText.tr("Install / Update") }
    static var open: String { CopyText.tr("Open") }
    static var openBatterySettings: String { CopyText.tr("Open Battery Settings") }
    static var reset: String { CopyText.tr("Reset") }
    static var restore: String { CopyText.tr("Restore") }
    static var save: String { CopyText.tr("Save") }
    static var settings: String { CopyText.tr("Settings…") }
    static var stop: String { CopyText.tr("Stop") }
}


extension AppText {
    enum AppSurface {
        static var go: String { CopyText.tr("Go") }
        static var refreshNow: String { CopyText.tr("Refresh Now") }
        static var help: String { CopyText.tr("ChargeGarden Help") }
        static var chargegarden: String { CopyText.tr("ChargeGarden") }
        static var allowThisLinkToChangeBatterySettings: String { CopyText.tr("Allow this link to change battery settings?") }
        static var chargingCouldNotBePaused: String { CopyText.tr("Charging could not be paused") }
        static var stayOpen: String { CopyText.tr("Stay open") }
        static var quitAnyway: String { CopyText.tr("Quit anyway") }
    }
}

extension AppText {
    enum DesignSystem {
        static var batteryCycles: String { CopyText.tr("Battery Cycles") }
        static var cycleCount: String { CopyText.tr("Cycle Count") }
        static var taskHistory: String { CopyText.tr("Task history") }
        static var schedules: String { CopyText.tr("Schedules") }
        static var chargingHelper: String { CopyText.tr("Charging Helper") }
        static var chargingToday: String { CopyText.tr("Charging Today") }
        static var energyUse: String { CopyText.tr("Energy Use") }
        static var appsUsingSignificantEnergy: String { CopyText.tr("Apps Using Significant Energy") }
        static var highUsageApps: String { CopyText.tr("High Usage Apps") }
    }
}

extension AppText {
    enum FeatureDirectory {
        static func openFeature(_ feature: String) -> String { CopyText.format("Open {feature}", values: ["feature": feature]) }
        static var dashboardHeroAndWidgets: String { CopyText.tr("Dashboard Hero and Widgets") }
        static var seeChargeHealthPowerAndHistoryAt: String { CopyText.tr("See charge, health, power and history at a glance; add or rearrange dashboard widgets.") }
        static var chargeLimitTopUpAndPause: String { CopyText.tr("Charge Limit, Top Up and Pause") }
        static var setATargetChargeToFullFor: String { CopyText.tr("Set a target, charge to full for a trip, or pause and resume charging.") }
        static var dischargeAndAutomaticDischarge: String { CopyText.tr("Discharge and Automatic Discharge") }
        static var useBatteryPowerDownToYourTarget: String { CopyText.tr("Use battery power down to your target; stop a manual discharge from Charge Control.") }
        static var sailingMode: String { CopyText.tr("Sailing Mode") }
        static var allowAConfigurableRangeBelowTheCharge: String { CopyText.tr("Allow a configurable range below the charge limit before charging again.") }
        static var heatProtection: String { CopyText.tr("Heat Protection") }
        static var pauseChargingAtYourChosenTemperature: String { CopyText.tr("Pause charging at your chosen temperature.") }
        static var calibrationMode: String { CopyText.tr("Calibration Mode") }
        static var fullChargeAndDischargeSequenceWithPause: String { CopyText.tr("Full-charge and discharge sequence with pause, resume and cancel controls.") }
        static var sleepAndClamshellControls: String { CopyText.tr("Sleep and Clamshell Controls") }
        static var controlChargingDuringSleepLidClosedDischarge: String { CopyText.tr("Control charging during sleep, lid-closed discharge and manual sleep prevention.") }
        static var displayAudioAndLock: String { CopyText.tr("Display, Audio and Lock") }
        static var keepTheDisplayAwakeMuteWhileSleeping: String { CopyText.tr("Keep the display awake, mute while sleeping and lock on lid close.") }
        static var lowPowerMode: String { CopyText.tr("Low Power Mode") }
        static var choosePowerModesSeparatelyForBatteryAnd: String { CopyText.tr("Choose power modes separately for battery and adapter.") }
        static var highPowerMode: String { CopyText.tr("High Power Mode") }
        static var availableOnlyOnMacsWhoseHardwareSupports: String { CopyText.tr("Available only on Macs whose hardware supports this power mode.") }
        static var appsUsingSignificantEnergy: String { CopyText.tr("Apps Using Significant Energy") }
        static var measuredEnergyImpactAndControlsForBackground: String { CopyText.tr("Measured energy impact and controls for background apps and thresholds.") }
        static var schedules: String { CopyText.tr("Schedules") }
        static var recurringChargeDischargeCalibrationAndPowerMode: String { CopyText.tr("Recurring charge, discharge, calibration and power-mode actions with history.") }
        static var batteryInsights: String { CopyText.tr("Battery Insights") }
        static var chargingSessionsPlugExposureHealthAndCycle: String { CopyText.tr("Charging sessions, plug exposure, health and cycle trends, a charge-before-time planner and CSV export.") }
        static var shortcuts: String { CopyText.tr("Shortcuts") }
        static var individualBatteryActionsAndUrlAutomation: String { CopyText.tr("Individual battery actions and URL automation.") }
        static var magSafeLed: String { CopyText.tr("MagSafe LED") }
        static var chargeLimitIndicationAlwaysOffDischargeBlink: String { CopyText.tr("Charge-limit indication, always off, discharge blink and sleep options.") }
        static var popoverWidgetsAndGraphs: String { CopyText.tr("Popover Widgets and Graphs") }
        static var enableHiddenBatteryHealthAdapterFlowHistory: String { CopyText.tr("Enable hidden battery, health, adapter, flow, history and calibration widgets.") }
        static var popoverStyles: String { CopyText.tr("Popover Styles") }
        static var minimalistHealthFocusedAndPowerUserPopover: String { CopyText.tr("Minimalist, Health Focused and Power User popover layouts.") }
        static var menuBar: String { CopyText.tr("Menu Bar") }
        static var configureOrderedMetricsIconStylesSpacingAnd: String { CopyText.tr("Configure ordered metrics, icon styles, spacing and quick actions.") }
        static var loginBackupsAndHelperSetup: String { CopyText.tr("Login, Backups and Helper Setup") }
        static var setLaunchAtLoginBackUpSettings: String { CopyText.tr("Set launch at login, back up settings, and install or update the charging helper.") }
        static var appearanceAndDashboardLayout: String { CopyText.tr("Appearance and Dashboard Layout") }
        static var changeTheThemeAccentDockIconOr: String { CopyText.tr("Change the theme, accent, Dock icon, or dashboard spacing.") }
        static var featureFinder: String { CopyText.tr("Feature Finder") }
        static var searchEveryPageAndOpenTheControls: String { CopyText.tr("Search every page and open the controls directly.") }
        static var diagnosticsAndHelperLogging: String { CopyText.tr("Diagnostics and Helper Logging") }
        static var exportAPrivacyRedactedDebugReportOr: String { CopyText.tr("Export a privacy-redacted debug report or enable detailed charging decision logs.") }
        static var onboardingQuickSetupSurveyAndResetSettings: String { CopyText.tr("Onboarding, Quick Setup Survey and Reset Settings") }
        static var guidedSetupWithRecommendedSettingsOrReset: String { CopyText.tr("Guided setup with recommended settings, or reset everything to defaults.") }
        static var macOSChargeLimitAndOptimizedChargingCheck: String { CopyText.tr("macOS Charge Limit and Optimized Charging Check") }
        static var detectsWhenMacosSOwnLimitStops: String { CopyText.tr("Detects when macOS's own limit stops ChargeGarden charging higher.") }
        static var notifications: String { CopyText.tr("Notifications") }
        static var alertsForBlockedActionsChargingAboveThe: String { CopyText.tr("Alerts for blocked actions, charging above the limit and reconnecting the cable during macOS calibration.") }
        static var available: String { CopyText.tr("Available") }
        static var connectHelperInGeneral: String { CopyText.tr("Connect helper in General") }
        static var limitedByFirmware: String { CopyText.tr("Limited by firmware") }
        static var unavailableOnThisMac: String { CopyText.tr("Unavailable on this Mac") }
        static var requiresACompatibleMagsafeCable: String { CopyText.tr("Requires a compatible MagSafe cable") }
        static var checkingHardwareSupport: String { CopyText.tr("Checking hardware support…") }
        static var openAnyFeatureBelowToFindIts: String { CopyText.tr("Open any feature below to find its controls. Hardware support and the charging helper determine which controls can be used.") }
        static var findAFeature: String { CopyText.tr("Find a feature") }
        static var noMatchingFeatures: String { CopyText.tr("No matching features.") }
        static var checking: String { CopyText.tr("Checking") }
        static var requires: String { CopyText.tr("Requires") }
    }
}

extension AppText {
    enum LayoutPrimitives {
        static var notAvailable: String { CopyText.tr("not available") }
    }
}

extension AppText {
    enum Snapshots {
        static var charging: String { CopyText.tr("Charging") }
        static var holding: String { CopyText.tr("Holding") }
        static var pluggedOnBattery: String { CopyText.tr("Plugged, on battery") }
        static var unplugged: String { CopyText.tr("Unplugged") }
        static var heat: String { CopyText.tr("Heat") }
        static var topUp: String { CopyText.tr("Top Up") }
        static var calibration: String { CopyText.tr("Calibration") }
        static func couldNotCreateDirectory(path: String, error: String) -> String {
            CopyText.format("Snapshots: could not create {path}: {error}", values: ["path": path, "error": error])
        }
        static func failedToWriteImages(count: Int, paths: String) -> String {
            let template = count == 1
                ? CopyText.tr("Snapshots: failed to write {count} image: {paths}")
                : CopyText.tr("Snapshots: failed to write {count} images: {paths}")
            return CopyText.format(template, values: ["count": DisplayFormat.decimal(Double(count), digits: 0), "paths": paths])
        }
        static func couldNotEncodePNG(path: String) -> String {
            CopyText.format("Snapshots: could not encode PNG for {path}", values: ["path": path])
        }
        static func couldNotWritePNG(path: String, error: String) -> String {
            CopyText.format("Snapshots: could not write {path}: {error}", values: ["path": path, "error": error])
        }
    }
}

extension AppText {
    enum StatusBarController {
        static var chargeGardenPrefix: String { CopyText.tr("ChargeGarden · ") }
        static var startCharging: String { CopyText.tr("Start Charging") }
        static var stopCharging: String { CopyText.tr("Stop Charging") }
    }
}
