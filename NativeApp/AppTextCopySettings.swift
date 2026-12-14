import Foundation
// Central copy for view surfaces. These values deliberately preserve the exact wording that
// used to live at each call site; dynamic sentences are typed functions beside these constants.
// Keeping copy in AppText makes terminology consistent and gives future translation extraction
// one complete inventory instead of hundreds of anonymous literals.

extension AppText {
    enum ReferenceLayout {
        static var aldenteIsAlsoRunningQuitItSo: String { CopyText.tr("AlDente is also running. Quit it so ChargeGarden can control charging reliably.") }
        static var updateHelper: String { CopyText.tr("Update helper…") }
        static var installHelper: String { CopyText.tr("Install helper…") }
        static var installOrUpdateChargingHelper: String { CopyText.tr("Install or Update Charging Helper?") }
        static var chargegarden: String { CopyText.tr("ChargeGarden") }
        static var batteryLongevity: String { CopyText.tr("Battery Longevity") }
        static var longevityProfileActive: String { CopyText.tr("Longevity profile active") }
        static var prioritizeBatteryLongevity: String { CopyText.tr("Prioritize battery longevity") }
        static var text50chargelimit: String { CopyText.tr("50% charge limit") }
        static var longevitySailingRange: String {
            CopyText.format("{range} sailing", values: ["range": DisplayFormat.decimal(45, digits: 0) + "–" + DisplayFormat.percent(50)])
        }
        static var text35cheatprotection: String { CopyText.tr("35 °C heat protection") }
        static var lowPowerModeOnBatteryAndAdapter: String { CopyText.tr("Low Power Mode on battery and adapter") }
        static var normalSleepStaysAvailableTheBatteryReaches: String { CopyText.tr("Normal sleep stays available. The battery reaches the lower range through normal use; forced discharge stays off.") }
        static var thisTradesPortableRuntimeAndPeakPerformance: String { CopyText.tr("This trades portable runtime and peak performance for lower charge exposure and energy use. It cannot repair existing battery wear or guarantee a specific health percentage. Use Top Up before a trip; calibration is for gauge accuracy, not restoring capacity.") }
        static var applyLongevityProfile: String { CopyText.tr("Apply Longevity Profile") }
        static var chargeControl: String { CopyText.tr("Charge Control") }
        static var allowChargeLimitsBelow80: String { CopyText.tr("Allow Charge Limits Below 80%") }
        static var allowsLowerLimitsThatFurtherReduceCharge: String { CopyText.tr("Allows lower limits that further reduce charge exposure, at the cost of portable runtime.") }
        static var automaticDischarge: String { CopyText.tr("Automatic Discharge") }
        static var whenTheBatteryIsAboveYourLimit: String { CopyText.tr("When the battery is above your limit, automatically runs on battery until the limit is reached.") }
        static var sailingMode: String { CopyText.tr("Sailing Mode") }
        static var sailingPausesMicroChargingUntilTheLower: String { CopyText.tr("Sailing pauses micro-charging until the lower boundary is reached. Top Up and Calibration temporarily bypass it.") }
        static var heatProtection: String { CopyText.tr("Heat Protection") }
        static var pausesChargingWhenTheBatteryReachesYour: String { CopyText.tr("Pauses charging when the battery reaches your maximum temperature and resumes after it cools.") }
        static var afterMacosCalibration: String { CopyText.tr("After macOS Calibration") }
        static var whenMacosFinishesChargingToFull: String { CopyText.tr("When macOS finishes charging to full") }
        static var dischargeToChargeLimit: String { CopyText.tr("Discharge to Charge Limit") }
        static var continueCalibration: String { CopyText.tr("Continue Calibration") }
        static var macOSAutomaticCalibrationOwnsChargingUntilIts: String { CopyText.tr("macOS automatic calibration owns charging until its override ends. Charge changes are locked while that system override is active.") }
        static var sleepBehavior: String { CopyText.tr("Sleep Behavior") }
        static var stopChargingWhenSleeping: String { CopyText.tr("Stop Charging when Sleeping") }
        static var chargingPausesRightBeforeTheMacSleeps: String { CopyText.tr("Charging pauses right before the Mac sleeps, so it wakes at the same level instead of charging to 100%. It resumes after waking.") }
        static var disableSleepUntilChargeLimit: String { CopyText.tr("Disable Sleep until Charge Limit") }
        static var whilePluggedInAndChargingTowardYour: String { CopyText.tr("While plugged in and charging toward your limit, the Mac stays awake (even with the lid closed). At the limit, or when you unplug, normal sleep comes back.") }
        static var manualSleepControl: String { CopyText.tr("Manual Sleep Control") }
        static var reEnableSleepWhenUnplugged: String { CopyText.tr("Re-enable Sleep when Unplugged") }
        static var withThisOnSleepControlEndsAs: String { CopyText.tr("With this on, Sleep Control ends as soon as you unplug and can't be started on battery.") }
        static var advanced: String { CopyText.tr("Advanced") }
        static var showAdvancedSettings: String { CopyText.tr("Show Advanced Settings") }
        static var theseApplyWheneverChargegardenKeepsYourMac: String { CopyText.tr("These apply whenever ChargeGarden keeps your Mac awake: Disable Sleep until Charge Limit, Sleep Control, Calibration Mode or Discharge with the lid closed.") }
        static var allowDisplaySleepAndScreenSaver: String { CopyText.tr("Allow Display Sleep and Screen Saver") }
        static var followMacos: String { CopyText.tr("Follow macOS") }
        static var never: String { CopyText.tr("Never") }
        static var muteWhenDisplayIsOffAndSleep: String { CopyText.tr("Mute when Display is off and Sleep is Disabled") }
        static var lockScreenWhenLidClosedWhileSleep: String { CopyText.tr("Lock Screen when Lid Closed while Sleep Disabled") }
        static var locksWhenYouCloseTheLidWhile: String { CopyText.tr("Locks when you close the lid while plugged in, ChargeGarden is keeping the Mac awake and no external display is connected.") }
        static var stopChargingWhenAppClosed: String { CopyText.tr("Stop Charging when App Closed") }
        static var onQuittingChargegardenStopsChargingAtThe: String { CopyText.tr("On: quitting ChargeGarden stops charging at the current level until you open it again. Off: the helper keeps holding your charge limit while the app is closed, so the Mac never charges past it.") }
        static var whileTheMacIsShutDownNo: String { CopyText.tr("While the Mac is shut down, no software can limit charging. On Apple silicon the firmware resets the limit, so the battery can charge to 100%; ChargeGarden reapplies your saved limit once macOS boots. Intel Macs can keep the limit in hardware while off. This is an Apple firmware limitation the helper cannot change.") }
        static var dischargeWithLidClosed: String { CopyText.tr("Discharge with Lid Closed") }
        static var keepsTheMacAwakeDuringDischargeSo: String { CopyText.tr("Keeps the Mac awake during Discharge so it continues with the lid closed. In clamshell mode (external display) ChargeGarden does this automatically.") }
        static var energyUse: String { CopyText.tr("Energy Use") }
        static var showAppsAbove: String { CopyText.tr("Show Apps Above") }
        static var lowUsage: String { CopyText.tr("Low Usage") }
        static var mediumUsageMacosDefault: String { CopyText.tr("Medium Usage (macOS default)") }
        static var highUsage: String { CopyText.tr("High Usage") }
        static var lowListsAppsWithLightEnergyUse: String { CopyText.tr("Low lists apps with light energy use too; Medium is close to what macOS reports; High only shows the most demanding apps, such as video editors, 3D tools and games.") }
        static var includeBackgroundProcesses: String { CopyText.tr("Include Background Processes") }
        static var alsoListsBackgroundProcessesAndSystemServices: String { CopyText.tr("Also lists background processes and system services (for example mediaanalysisd). They usually can't be quit safely, so they have no Quit button.") }
        static var powerModeWidget: String { CopyText.tr("Power Mode widget") }
        static var compactOnlyWhileLowOrHighPower: String { CopyText.tr("Compact (only while Low or High Power Mode is on)") }
        static var fullAlwaysShowsPowerModeControlsCompact: String { CopyText.tr("Full always shows power-mode controls; Compact hides the widget until Low or High Power Mode is active.") }
        static var batteryHealth: String { CopyText.tr("Battery Health") }
        static var batterySpecs: String { CopyText.tr("Battery Specs") }
        static var powerAdapterSpecs: String { CopyText.tr("Power Adapter Specs") }
        static var chargegardenStatusShownOnlyWhileActive: String { CopyText.tr("ChargeGarden Status (shown only while active)") }
        static var mainIconStyle: String { CopyText.tr("Main Icon Style") }
        static var style: String { CopyText.tr("Style") }
        static var liveStatus: String { CopyText.tr("Live Status") }
        static var chargegardenLeaf: String { CopyText.tr("ChargeGarden Leaf") }
        static var battery: String { CopyText.tr("Battery") }
        static var batteryColoured: String { CopyText.tr("Battery (coloured)") }
        static var donTShow: String { CopyText.tr("Don't Show") }
        static var liveStatusShowsWhatTheMacIs: String { CopyText.tr("Live Status shows what the Mac is doing: leaf + bolt = charging, leaf + pause = holding at the limit, leaf + arrow = plugged in but running on battery, outline leaf = unplugged. Heat Protection, Top Up and Calibration add their own badge.") }
        static var showPercentage: String { CopyText.tr("Show Percentage") }
        static var lowPowerModeTint: String { CopyText.tr("Low Power Mode Tint") }
        static var tintsTheMenuBarIconYellowWhile: String { CopyText.tr("Tints the menu bar icon yellow while Low Power Mode is active.") }
        static var menuBarItemCatalog: String { CopyText.tr("Menu Bar Item Catalog") }
        static var clickAnItemToAddItClick: String { CopyText.tr("Click an item to add it; click it again to remove it.") }
        static var selectedMenuBarItems: String { CopyText.tr("Selected Menu Bar Items") }
        static var dragToReorderClickAnItemTo: String { CopyText.tr("Drag to reorder. Click an item to hide or show the icon next to its value.") }
        static var noItemsSelected: String { CopyText.tr("No items selected.") }
        static var thePercentageSitsNextToTheMain: String { CopyText.tr("The percentage sits next to the main icon") }
        static var showIcon: String { CopyText.tr("Show icon") }
        static var hideIcon: String { CopyText.tr("Hide icon") }
        static var clearAll: String { CopyText.tr("Clear All") }
        static var separateMenuBarItems: String { CopyText.tr("Separate Menu Bar Items") }
        static var fineTune: String { CopyText.tr("Fine-tune") }
        static var addsToMenuBar: String { CopyText.tr("Adds this value to the menu bar.") }
        static var removesFromMenuBar: String { CopyText.tr("Removes this value from the menu bar.") }
        static var shownOnlyWhileActive: String { CopyText.tr("shown only while active") }
        static var eachValueIsItsOwnMenuBar: String { CopyText.tr("Each value is its own menu bar item, left of the icon: ⌘-drag it anywhere and it stays there after a relaunch. Changing the list here lines them up in list order again. The percentage stays with the icon.") }
        static var allValuesShareTheIconSMenu: String { CopyText.tr("All values share the icon's menu bar item, which redraws the least.") }
        static var menuBarItemSpacing: String { CopyText.tr("Menu Bar Item Spacing") }
        static var menuBarUpdateInterval: String { CopyText.tr("Menu Bar Update Interval") }
        static var menuBarRightClick: String { CopyText.tr("Menu Bar Right-Click") }
        static var doNothing: String { CopyText.tr("Do Nothing") }
        static var startStopCharging: String { CopyText.tr("Start/Stop Charging") }
        static var turnLowPowerModeOnOff: String { CopyText.tr("Turn Low Power Mode On/Off") }
        static var likeLeftClick: String { CopyText.tr("Like Left Click") }
        static var openDashboard: String { CopyText.tr("Open Dashboard") }
        static var quickActionsMenu: String { CopyText.tr("Quick Actions Menu") }
        static var menuBarPopover: String { CopyText.tr("Menu Bar Popover") }
        static var openInEditMode: String { CopyText.tr("Open in Edit Mode") }
        static var youCanAlsoPressAndHoldThe: String { CopyText.tr("You can also press and hold the bottom edge of the popover to start editing. In edit mode you add widgets and graphs, remove them, drag them into order and pick the Specifications rows.") }
        static var showsTheLargeChargePercentageInThe: String { CopyText.tr("Shows the large charge percentage in the popover header.") }
        static var showOnStartup: String { CopyText.tr("Show on Startup") }
        static var opensThePopoverOnceAfterChargegardenLaunches: String { CopyText.tr("Opens the popover once after ChargeGarden launches.") }
        static var popupAnimation: String { CopyText.tr("Popup Animation") }
        static var animatesThePopoverAsItOpensAnd: String { CopyText.tr("Animates the popover as it opens and closes.") }
        static var graphHistory: String { CopyText.tr("Graph History") }
        static var setsHowMuchHistoryThePopoverAnd: String { CopyText.tr("Sets how much history the popover and dashboard graphs show.") }
        static var popoverStyles: String { CopyText.tr("Popover Styles") }
        static var inUse: String { CopyText.tr("In use") }
        static var use: String { CopyText.tr("Use") }
        static func useStyle(_ style: String) -> String { CopyText.format("Use {style}", values: ["style": style]) }
        static var applySailingRange: String { CopyText.tr("Apply sailing range") }
        static var applyMaximumTemperature: String { CopyText.tr("Apply maximum temperature") }
        static var aStyleOnlyFillsThePopoverS: String { CopyText.tr("A style only fills the popover's widget list; edit it freely afterwards.") }
        static var appearance: String { CopyText.tr("Appearance") }
        static var showDockIcon: String { CopyText.tr("Show Dock Icon") }
        static var keepsChargegardenVisibleInTheDockWhile: String { CopyText.tr("Keeps ChargeGarden visible in the Dock while it is running.") }
        static var reduceTransparency: String { CopyText.tr("Reduce Transparency") }
        static var usesMoreSolidWindowAndSidebarBackgrounds: String { CopyText.tr("Uses more solid window and sidebar backgrounds.") }
        static var restoreWindowLayoutOnRelaunch: String { CopyText.tr("Restore Window Layout on Relaunch") }
        static var reopensTheDashboardAtItsPreviousSize: String { CopyText.tr("Reopens the dashboard at its previous size and position.") }
        static var language: String { CopyText.tr("Language") }
        static var searchSettings: String { CopyText.tr("Search settings") }
        static var showsTheSettingOnItsPage: String { CopyText.tr("Shows the setting on its page.") }
        static var noMatchingSettings: String { CopyText.tr("No matching settings") }
        static var portuguesePortugal: String { CopyText.tr("Português (Portugal)") }
        static var englishLanguage: String { CopyText.tr("English") }
        static var appearanceMode: String { CopyText.tr("Appearance Mode") }
        static var system: String { CopyText.tr("System") }
        static var light: String { CopyText.tr("Light") }
        static var dark: String { CopyText.tr("Dark") }
        static var accentColor: String { CopyText.tr("Accent Color") }
        static var blue: String { CopyText.tr("Blue") }
        static var green: String { CopyText.tr("Green") }
        static var orange: String { CopyText.tr("Orange") }
        static var purple: String { CopyText.tr("Purple") }
        static var dashboardLayout: String { CopyText.tr("Dashboard Layout") }
        static var addRemoveAndReorderWidgetsWithEdit: String { CopyText.tr("Add, remove and reorder widgets with Edit layout on the Dashboard.") }
        static var openDashboardLayoutEditor: String { CopyText.tr("Open Dashboard Layout Editor") }
        static var magSafeLed: String { CopyText.tr("MagSafe LED") }
        static var indicateChargeLimit: String { CopyText.tr("Indicate Charge Limit") }
        static var greenOnceYourChargeLimitIsReached: String { CopyText.tr("Green once your charge limit is reached; orange while charging or discharging toward it. Off: macOS controls the LED.") }
        static var blinkOrangeDuringDischarge: String { CopyText.tr("Blink Orange during Discharge") }
        static var blinksOrangeWhileAControlledDischargeIs: String { CopyText.tr("Blinks orange while a controlled discharge is moving the battery toward its target.") }
        static var ledSetting: String { CopyText.tr("LED Setting") }
        static var thisMacHasNoMagsafeLedChargegarden: String { CopyText.tr("This Mac has no MagSafe LED ChargeGarden can control.") }
        static var updateTheHelperForTheFullColour: String { CopyText.tr("Update the helper for the full colour rules (sleep, Top Up, Heat Protection and Calibration).") }
        static var stopsAndRemovesChargegardenSChargingHelper: String { CopyText.tr("Stops and removes ChargeGarden's charging helper: its launch daemon (plist) and its binary. Charging returns to normal macOS control and may charge to 100%. ChargeGarden can no longer control charging until you reinstall the helper.") }
        static var theHelperSSavedSettingsChargeLimit: String { CopyText.tr(" The helper's saved settings (charge limit, sailing, heat protection and MagSafe LED preferences) will also be deleted.") }
        static var theHelperSSavedSettingsAreKept: String { CopyText.tr(" The helper's saved settings are kept, so reinstalling restores your preferences.") }
        static var yourChargegardenSettingsSchedulesTaskHistoryAnd: String { CopyText.tr(" Your ChargeGarden settings, schedules, task history and backups are never touched.") }
        static var startupUpdates: String { CopyText.tr("Startup & Updates") }
        static var launchAtLogin: String { CopyText.tr("Launch at Login") }
        static var startsChargegardenAutomaticallyWhenYouLogIn: String { CopyText.tr("Starts ChargeGarden automatically when you log in.") }
        static var applyMyLimitOnUserSwitching: String { CopyText.tr("Apply My Limit on User Switching") }
        static var keepsYourChargeLimitWhenAnotherUser: String { CopyText.tr("Keeps your charge limit when another user account becomes active.") }
        static var backgroundDashboardUpdates: String { CopyText.tr("Background Dashboard Updates") }
        static var keepsDashboardValuesCurrentWhileTheWindow: String { CopyText.tr("Keeps dashboard values current while the window is not visible.") }
        static var unitsFeedback: String { CopyText.tr("Units & Feedback") }
        static var showTemperaturesInFahrenheit: String { CopyText.tr("Show Temperatures in Fahrenheit") }
        static var usesFahrenheitEverywhereTemperaturesAreShownExports: String { CopyText.tr("Uses Fahrenheit everywhere temperatures are shown; exports stay exact.") }
        static var macOSNotifications: String { CopyText.tr("macOS Notifications") }
        static var tellsYouWhenAnActionIsnT: String { CopyText.tr("Tells you when an action isn't possible (for example Top Up while unplugged), when the Mac charged above your limit and when macOS calibration needs the cable reconnected.") }
        static var settingsBackup: String { CopyText.tr("Settings Backup") }
        static var savesOrRestoresPreferencesSchedulesAndTask: String { CopyText.tr("Saves or restores preferences, schedules and task history as one JSON file. Helper-owned battery settings are not included.") }
        static var backUpSettings: String { CopyText.tr("Back Up Settings…") }
        static var restoreSettings: String { CopyText.tr("Restore Settings…") }
        static var restoreSettingsConfirmation: String { CopyText.tr("Restore Settings?") }
        static var restoringSettingsReplacesTheCurrentPreferencesSchedulesAnd: String { CopyText.tr("Restoring replaces your current preferences, schedules and task history with the selected file. A copy of the current settings is saved next to them as state.json.before-restore.") }
        static var chargingHelper: String { CopyText.tr("Charging Helper") }
        static var theSmallPrivilegedHelperAppliesChargeControl: String { CopyText.tr("The small privileged helper applies charge-control settings; ChargeGarden itself cannot write charging state.") }
        static var installUpdateHelper: String { CopyText.tr("Install / Update Helper…") }
        static var alsoDeleteHelperSettingsWhenRemoving: String { CopyText.tr("Also delete helper settings when removing") }
        static var offByDefaultRemovingTheHelperKeeps: String { CopyText.tr("Off by default: removing the helper keeps its saved settings so reinstalling restores them.") }
        static var removeChargingHelper: String { CopyText.tr("Remove charging helper…") }
        static var setup: String { CopyText.tr("Setup") }
        static var revisitTheFirstRunGuideOrReturn: String { CopyText.tr("Revisit the first-run guide or return ChargeGarden's own settings to their defaults.") }
        static var onboardingAndQuickSetupSurvey: String { CopyText.tr("Onboarding and Quick Setup Survey…") }
        static var showOnboardingAfterReset: String { CopyText.tr("Show Onboarding After Reset") }
        static var resetSettings: String { CopyText.tr("Reset Settings…") }
        static var resetSettingsConfirmation: String { CopyText.tr("Reset Settings?") }
        static var allChargegardenSettingsGoBackToTheir: String { CopyText.tr("All ChargeGarden settings go back to their defaults. Your charge limit, schedules and task history are kept, and the helper's battery-care settings don't change. A copy of the current settings is saved next to them as state.json.before-reset.") }
        static var removeHelperConfirmation: String { CopyText.tr("Remove charging helper?") }
        static var remove: String { CopyText.tr("Remove") }
        static var helpDiagnostics: String { CopyText.tr("Help & Diagnostics") }
        static var chargegardenIsAnIndependentBatteryCareApp: String { CopyText.tr("ChargeGarden is an independent battery-care app. Full source is included in the app's Resources folder.") }
        static var hardwareBackend: String { CopyText.tr("Hardware backend: ") }
        /// The helper's protocol value is a machine identifier ("legacy", "firmware"); the
        /// diagnostics card must not print it raw inside a Portuguese UI (relay7 R7-10).
        static func chargeControlModeText(_ mode: String) -> String {
            switch mode {
            case "legacy": return CopyText.tr("direct control")
            case "firmware": return CopyText.tr("firmware control")
            default: return CopyText.tr("not reported")
            }
        }
        static var exportDebugFile: String { CopyText.tr("Export Debug File…") }
        static var detailedHelperLogging: String { CopyText.tr("Detailed Helper Logging") }
        static var detailedLoggingRecordsChargingDecisionsForTroubleshooting: String { CopyText.tr("Detailed logging records charging decisions for troubleshooting. The helper caps the log at 2 MB and keeps one older copy.") }
        static var diagnostics: String { CopyText.tr("Diagnostics") }
        static var batteryBackendCommunity: String { CopyText.tr("Battery backend community") }
    }
}

extension AppText {
    enum SettingsViews {
        static var schedules: String { CopyText.tr("Schedules") }
        static var runBatteryActionsAtATimeThat: String { CopyText.tr("Run battery actions at a time that suits you.") }
        static var addTask: String { CopyText.tr("Add task") }
        static var noTasksYet: String { CopyText.tr("No tasks yet.") }
        static var tryAWeekdayChargeTargetOrA: String { CopyText.tr("Try a weekday charge target or a monthly calibration.") }
        static var edit: String { CopyText.tr("Edit") }
        static func editTask(_ task: String) -> String { CopyText.format("Edit {task}", values: ["task": task]) }
        static var next: String { CopyText.tr("Next: ") }
        static var addMonthlyCalibrationTemplate: String { CopyText.tr("Add monthly calibration template") }
        static var monthlyCalibration: String { CopyText.tr("Monthly calibration") }
        static var addBiweeklyCalibrationTemplate: String { CopyText.tr("Add biweekly calibration template") }
        static var biweeklyCalibration: String { CopyText.tr("Biweekly calibration") }
        static var tasksRunWhileTheAppIsOpen: String { CopyText.tr("Tasks run while the app is open and the Mac is awake. Enable Open at login for regular use. Each task can catch up once after a missed run; old occurrences are not replayed in a burst.") }
        static var appleShortcutsAndUrlActions: String { CopyText.tr("Apple Shortcuts and URL actions") }
        static var chargegardenIncludesIndividualBatteryActionsPauseTop: String { CopyText.tr("ChargeGarden includes individual battery actions: Pause, Top Up, Set Charge Limit, Calibration, Discharge, Get State, Get Percentage, Get Temperature, Get Charge Limit, Set MagSafe LED, and Low/High Power Mode policies. Use Shortcuts to add these actions or copy a URL below.") }
        static var action: String { CopyText.tr("Action") }
        static var copied: String { CopyText.tr("Copied!") }
        static var copyAutomationUrl: String { CopyText.tr("Copy automation URL") }
        static var taskHistory: String { CopyText.tr("Task history") }
        static var completedActionsAndErrorsWillAppearHere: String { CopyText.tr("Completed actions and errors will appear here.") }
        static var showRecent: String { CopyText.tr("Show recent") }
        static var showAllHistory: String { CopyText.tr("Show all history") }
        static var clearTaskHistory: String { CopyText.tr("Clear Task History…") }
        static var clearTaskHistoryConfirmation: String { CopyText.tr("Clear Task History?") }
        static var deleteTaskConfirmation: String { CopyText.tr("Delete scheduled task?") }
        static var thisPermanentlyDeletesTheScheduledTask: String { CopyText.tr("This permanently deletes the scheduled task. It can't be undone.") }
        static var thisPermanentlyDeletesTheTaskHistoryIt: String { CopyText.tr("This permanently deletes the task history. It can't be undone.") }
        static var scheduledBatteryAction: String { CopyText.tr("Scheduled battery action") }
        static var name: String { CopyText.tr("Name") }
        static var start: String { CopyText.tr("Start") }
        static var repeatCopy: String { CopyText.tr("Repeat") }
        static var automaticallyCatchUpIfMissed: String { CopyText.tr("Automatically Catch Up if Missed") }
        static var chargegardenCanTActWhileTheMac: String { CopyText.tr("ChargeGarden can't act while the Mac sleeps or is off. With this on, a missed run happens once at the next wake or launch. Use it only if you open the Mac most days.") }
        static var enabled: String { CopyText.tr("Enabled") }
        static var saveTask: String { CopyText.tr("Save task") }
    }
}
