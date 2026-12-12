import Foundation
// Central copy for view surfaces. These values deliberately preserve the exact wording that
// used to live at each call site; dynamic sentences are typed functions beside these constants.
// Keeping copy in AppText makes terminology consistent and gives future translation extraction
// one complete inventory instead of hundreds of anonymous literals.

extension AppText {
    enum Guidance {
        static var chargeLimitInSystemSettingsBatteryCharging: String { CopyText.tr("Charge Limit in System Settings → Battery → Charging") }
        static var optimizedBatteryChargingOrAnotherMacosCharging: String { CopyText.tr("Optimized Battery Charging or another macOS charging policy") }
        static var thisInstallsTheLatestHelperV4It: String { CopyText.tr("This installs the latest helper (v4). It adds the full MagSafe LED colour rules — green once your limit is reached, orange while charging or discharging, and the correct colours during sleep, Top Up, Heat Protection and Calibration — keeps Discharge running with the lid closed in clamshell mode, and uses quieter info-level logging with rotation. macOS will ask for your administrator password; ChargeGarden never sees or stores it.") }
        static var reconnectYourChargingCable: String { CopyText.tr("Reconnect your charging cable") }
        static var yourBatteryIsChargingBeyondTheCharge: String { CopyText.tr("Your battery is charging beyond the charge limit because macOS is running its own battery calibration. Unplug and reconnect the charging cable to give charge control back to ChargeGarden.") }
        static var taskHistoryCleared: String { CopyText.tr("Task history cleared.") }
        static var settingsWereNotReset: String { CopyText.tr("Settings were not reset: ") }
        static var minimalist: String { CopyText.tr("Minimalist") }
        static var statusPowerFlowAndTheEssentialBattery: String { CopyText.tr("Status, Power Flow and the essential battery values") }
        static var healthFocused: String { CopyText.tr("Health Focused") }
        static var statusPowerFlowHighUsageAppsThe: String { CopyText.tr("Status, Power Flow, high-usage apps, the Maximum Capacity graph and battery values") }
        static var powerUser: String { CopyText.tr("Power User") }
        static var statusPowerFlowHighUsageAppsPower: String { CopyText.tr("Status, Power Flow, high-usage apps, Power Mode, Battery Level graph, battery values and Power Consumption graph") }
        static var mostlyHome: String { CopyText.tr("Mostly Home") }
        static var pluggedInAtADeskMostOf: String { CopyText.tr("Plugged in at a desk most of the day") }
        static var aBitOfBoth: String { CopyText.tr("A Bit of Both") }
        static var someDaysAtADeskSomeDays: String { CopyText.tr("Some days at a desk, some days out") }
        static var onTheGo: String { CopyText.tr("On the Go") }
        static var oftenUnpluggedForLongStretches: String { CopyText.tr("Often unplugged for long stretches") }
        static var heatProtectionPauseChargingAt35C: String { CopyText.tr("Heat protection: pause charging at 35 °C") }
        static var popoverStyle: String { CopyText.tr("Popover style: ") }
        static var tipUseTopUpTheNightBefore: String { CopyText.tr("Tip: use Top Up the night before a long trip") }
        static var chargeLimitNotChanged: String { CopyText.tr("Charge limit not changed: ") }
        static var sailingRangeNotChanged: String { CopyText.tr("Sailing range not changed: ") }
        static var heatProtectionOnAt35C: String { CopyText.tr("Heat protection on at 35 °C") }
        static var heatProtectionNotChanged: String { CopyText.tr("Heat protection not changed: ") }
        static var heatProtectionNeedsDirectChargeControlWhich: String { CopyText.tr("Heat protection needs direct charge control, which this Mac's firmware doesn't offer") }
        static var quickSetup: String { CopyText.tr("Quick Setup") }
        static var notChanged: String { CopyText.tr("not changed") }
        static var helperUnavailableDetail: String { CopyText.tr("The charging helper isn't installed or isn't responding. macOS will charge normally until it is connected.") }
        static var noBatteryTitle: String { CopyText.tr("No battery found") }
        static var noBatteryDetail: String { CopyText.tr("This Mac does not report a battery. Charging control, battery health and power history are unavailable here.") }
        static var noBatteryAction: String { CopyText.tr("You can use the Mac normally on adapter power; no ChargeGarden setup is needed.") }
        static var unsupportedTitle: String { CopyText.tr("Charge control isn't supported on this Mac") }
        static var unsupportedDetail: String { CopyText.tr("This Mac's firmware does not expose the charging controls ChargeGarden needs. macOS will manage charging normally.") }
        static var unsupportedCompactSummary: String { CopyText.tr("Battery monitoring and insights still work; charge-control features are unavailable on this Mac.") }
        static var unsupportedPausedDetail: String { CopyText.tr("Charge limit, Top Up, Discharge, pause, calibration and heat-protection controls.") }
        static var unsupportedMenuDescription: String { CopyText.tr("charge control unsupported on this Mac") }
        static var helperCompactSummary: String { CopyText.tr("Battery monitoring and insights still work; charge controls need the helper.") }
        static var helperWorksTitle: String { CopyText.tr("Still available") }
        static var helperWorksDetail: String { CopyText.tr("Battery level, health, power use, history and insights.") }
        static var helperPausedTitle: String { CopyText.tr("Needs the helper") }
        static var helperPausedDetail: String { CopyText.tr("Charge limit, Top Up, Discharge, calibration, sleep, power-mode and MagSafe controls.") }
        static var installHelper: String { CopyText.tr("Install Helper…") }
        static var limitNotEnforcedChargingHelperNotConnected: String { CopyText.tr("limit not enforced, charging helper not connected") }
        static var installOrUpdateChargingHelper: String { CopyText.tr("Install or Update Charging Helper?") }
        static var dismiss: String { CopyText.tr("Dismiss") }
        static var dismissNotification: String { CopyText.tr("Dismiss notification") }
        static var macOSIsnTLimitingChargingRightNow: String { CopyText.tr("macOS isn't limiting charging right now.") }
        static var macOSRecordsOptimizedBatteryChargingOnlyWhile: String { CopyText.tr("macOS records Optimized Battery Charging only while it is holding the battery, so make sure it's off in System Settings → Battery.") }
        static var welcomeToChargegarden: String { CopyText.tr("Welcome to ChargeGarden") }
        static var setupProgress: String { CopyText.tr("Setup progress") }
        static func setupStep(step: Int, count: Int) -> String {
            CopyText.format("Step {step} of {count}", values: ["step": "\(step)", "count": "\(count)"])
        }
        static var chargegardenKeepsYourBatteryAtAHealthy: String { CopyText.tr("ChargeGarden keeps your battery at a healthy charge level instead of always at 100%. This short setup installs the helper, checks macOS's own charging settings and picks settings that suit how you use your Mac.") }
        static var holdACustomChargeLimitWithSailing: String { CopyText.tr("Hold a custom charge limit with Sailing & Heat Protection") }
        static var automateLimitsCalibrationAndLowPowerMode: String { CopyText.tr("Automate limits, calibration, and Low Power Mode via Schedules & Shortcuts") }
        static var keepSleepMagsafeLedAndLivePower: String { CopyText.tr("Keep sleep, MagSafe LED, and live power telemetry under your control") }
        static var firstThingsFirstInstallTheHelper: String { CopyText.tr("First things first: install the helper") }
        static var toControlChargingChargegardenNeedsASmall: String { CopyText.tr("To control charging, ChargeGarden needs a small helper that runs in the background. It talks to macOS and the battery hardware to manage the charge limit, Discharge, Heat Protection and the rest. It uses very little energy and keeps your limit while ChargeGarden is closed.") }
        static var youCanRemoveTheHelperAtAny: String { CopyText.tr("You can remove the helper at any time from General → Setup → Remove charging helper…, or as the README describes.") }
        static var helperInstalledAndConnected: String { CopyText.tr("Helper installed and connected") }
        static var updateHelper: String { CopyText.tr("Update Helper…") }
        static var macOSChargingSettings: String { CopyText.tr("macOS charging settings") }
        static var macOSHasItsOwnChargeLimitAnd: String { CopyText.tr("macOS has its own Charge Limit and Optimized Battery Charging. While either is holding the battery, ChargeGarden can't charge past it. For ChargeGarden to have full control, set macOS's Charge Limit to 100% and turn off Optimized Battery Charging.") }
        static var quickSetupSurvey: String { CopyText.tr("Quick Setup Survey") }
        static var howOftenDoYouUseYourMac: String { CopyText.tr("How often do you use your Mac on the go?") }
        static var chooseYourPreferredPopoverStyle: String { CopyText.tr("Choose your preferred popover style") }
        static var thisIsWhatOpensWhenYouClick: String { CopyText.tr("This is what opens when you click the menu bar icon. You can change it any time under Popover.") }
        static var chargegardenWillBeSetUpWithThese: String { CopyText.tr("ChargeGarden will be set up with these settings:") }
        static var chargegardenIsNowSetUp: String { CopyText.tr("ChargeGarden is now set up") }
        static var youCanChangeAnyOfTheseLater: String { CopyText.tr("You can change any of these later in Charge Control and Popover.") }
        static var skipSetup: String { CopyText.tr("Skip Setup") }
        static var getStarted: String { CopyText.tr("Get Started") }
        static var startSurvey: String { CopyText.tr("Start Survey") }
        static var continueSetup: String { CopyText.tr("Continue") }
        static var applySettings: String { CopyText.tr("Apply Settings") }
    }
}
