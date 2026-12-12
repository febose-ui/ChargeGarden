import Foundation

/// User-visible action, automation, helper-install and error copy. These strings are lower
/// frequency than chrome labels, but they are exactly the sentences a person sees when something
/// fails or a schedule/shortcut reports back, so they use the same English-keyed copy contract.
extension AppText {
    enum ActionCopy {
        /// Dynamic model/status copy: session events, calibration phases, energy-sampler states
        /// and notification bodies. These are produced at event time in the language then active;
        /// persisted task-history entries therefore stay in the language of their moment.
        static var installHelperForMeasuredEnergy: String { CopyText.tr("Install the helper for measured energy usage.") }
        static func helperCouldNotReportExternalDisplay(_ error: String) -> String {
            CopyText.format("Helper: Could not report the external display. {error}", values: ["error": error])
        }
        static var stopChargingWhenAppClosed: String { CopyText.tr("Stop Charging when App Closed") }
        static var chargingControlResumedAfterRelaunch: String { CopyText.tr("Charging control resumed after relaunch.") }
        static func couldNotResumeCharging(_ error: String) -> String {
            CopyText.format("Could not resume charging: {error}", values: ["error": error])
        }
        static func batteryAboveLimitNotification(percent: Int, limit: Int) -> String {
            CopyText.format("The battery is at {percent}, above your {limit} limit. Open ChargeGarden for details.", values: ["percent": DisplayFormat.percent(Double(percent)), "limit": DisplayFormat.percent(Double(limit))])
        }
        static var reconnectYourChargingCable: String { CopyText.tr("Reconnect your charging cable") }
        static var macOSCalibrationChargingPastLimit: String { CopyText.tr("macOS calibration is charging past your limit. Unplug and reconnect the cable to restore charge control.") }
        static var calibrationPrefix: String { CopyText.tr("Calibration") }
        /// The helper's charge-care status is an English protocol string. Map the known values
        /// to copy and return nil for unknown ones so the localised policy title is used instead
        /// of leaking English into the popover/menu bar (relay7 R7-51).
        static func careStatus(_ status: String) -> String? {
            switch status {
            case "Calibration owns charging": return CopyText.tr("Calibration owns charging")
            case "Top Up · hold at 100% until unplugged": return CopyText.tr("Top Up · hold at 100% until unplugged")
            case "Maintaining charge limit": return CopyText.tr("Maintaining charge limit")
            case "Charging paused": return CopyText.tr("Charging paused")
            case "Heat protection · cooling down": return CopyText.tr("Heat protection · cooling down")
            default:
                let prefix = "Discharging to "
                if status.hasPrefix(prefix), status.hasSuffix("%"), let target = Int(status.dropFirst(prefix.count).dropLast()) {
                    return CopyText.format("Discharging to {target}", values: ["target": DisplayFormat.percent(Double(target))])
                }
                return nil
            }
        }
        /// Calibration phase titles, keyed by the helper's stable phase identifier.
        static func calibrationPhase(_ phase: String) -> String {
            switch phase {
            case "InitialChargeToFull": return CopyText.tr("Charging until full")
            case "DischargeToThreshold": return CopyText.tr("Discharging to threshold")
            case "ChargeToFull": return CopyText.tr("Recharging until full")
            case "HoldAfterFull": return CopyText.tr("Holding full charge")
            case "DischargeAfterHold": return CopyText.tr("Returning to charge limit")
            case "RestoreAndFinish": return CopyText.tr("Restoring your settings")
            case "Error": return CopyText.tr("Needs attention")
            case "Idle": return CopyText.tr("Idle")
            default: return CopyText.tr("Calibrating")
            }
        }

        static var anotherChargingOperation: String { CopyText.tr("Another charging operation is running. Try again shortly.") }
        static var anotherOperation: String { CopyText.tr("Another operation is running.") }
        static var enableChargeLimitsBelow80First: String { CopyText.tr("Enable Allow Charge Limits Below 80% in Charge Control first.") }
        static var invalidAutomationURL: String { CopyText.tr("Invalid ChargeGarden automation URL.") }
        static var invalidTarget: String { CopyText.tr("Charge targets must be between 20 and 100 percent.") }
        static var noBatteryFound: String { CopyText.tr("No battery found.") }
        static var installOrUpdateHelperFirst: String { CopyText.tr("Install or update the charging helper first.") }

        static var topUpNotPossible: String { CopyText.tr("Top Up Not Possible") }
        static var topUpDuringCalibration: String { CopyText.tr("Top Up isn't possible while Calibration Mode is running. Stop Calibration Mode before starting Top Up.") }
        static var topUpNeedsAdapter: String { CopyText.tr("Top Up is only possible when the power adapter is connected.") }
        static var dischargeNotPossible: String { CopyText.tr("Discharge Not Possible") }
        static var dischargeNeedsAdapter: String { CopyText.tr("Discharge is only possible when the power adapter is connected.") }
        static var calibrationNotPossible: String { CopyText.tr("Calibration Not Possible") }
        static var calibrationNeedsAdapter: String { CopyText.tr("Calibration Mode is only available when the power adapter is connected.") }
        static var highPowerUnavailable: String { CopyText.tr("High Power Mode isn't available on this Mac.") }
        static var lowPowerUnavailable: String { CopyText.tr("Low Power Mode isn't available on this Mac.") }
        static var lowPowerSupportUnknown: String { CopyText.tr("Low Power Mode support is still being checked.") }
        static var macOSCalibrationOwnsCharging: String { CopyText.tr("macOS automatic calibration currently owns charging.") }
        static var finishCalibrationBeforeModes: String { CopyText.tr("Finish or cancel calibration before changing charge modes.") }
        static var firmwareNoChargeControl: String { CopyText.tr("This firmware does not expose charge control.") }
        static var firmwareNoDirectStop: String { CopyText.tr("Stopping charging directly is unavailable on this firmware.") }
        static var firmwareNoAdapterControl: String { CopyText.tr("This firmware does not support adapter control.") }
        static var calibrationUnavailableHardware: String { CopyText.tr("Calibration is unavailable on this hardware.") }
        static var noControllableMagSafeLED: String { CopyText.tr("This Mac has no MagSafe LED ChargeGarden can control.") }
        static var updatedHelperNeeded: String { CopyText.tr("This needs the updated charging helper. Use Update helper… in the dashboard first.") }
        static func requested(action: String) -> String {
            CopyText.format("{action} requested.", values: ["action": action])
        }
        static var batteryCareSettingsSaved: String { CopyText.tr("Battery-care settings saved.") }
        static var settingApplied: String { CopyText.tr("Setting applied.") }
        static var missedOccurrenceSkipped: String { CopyText.tr("Missed occurrence skipped. Enable catch-up to run missed tasks after waking.") }
        static var completed: String { CopyText.tr("Completed") }
        /// Task-history title for an action run from Shortcuts. Before relay5 this was built from
        /// the enum's raw identifier ("Shortcut · setLimit") in one of the two intents.
        static func shortcutHistoryTitle(_ action: String) -> String {
            CopyText.format("Shortcut · {action}", values: ["action": action])
        }
        static var longevityProfileHistoryTitle: String { CopyText.tr("Longevity profile") }
        static var lockScreenHistoryTitle: String { CopyText.tr("Lock Screen") }
        static var lockedBecauseLidClosed: String { CopyText.tr("Locked because the lid closed while ChargeGarden kept the Mac awake.") }

        static func loginItem(_ error: String) -> String {
            CopyText.format("Login item: {error}", values: ["error": error])
        }
        static var quitAlDenteBeforeInstall: String { CopyText.tr("Quit AlDente before installing ChargeGarden's charging helper so the two apps do not compete over charging.") }
        static var foreignBattInstallation: String { CopyText.tr("An existing batt installation belongs to another app. It was left untouched; remove or configure that installation before setting up ChargeGarden.") }
        static var bundledHelperMissing: String { CopyText.tr("The bundled helper is missing. Rebuild the app.") }
        static var expectedHelperDidNotConnect: String { CopyText.tr("Setup ran, but the expected helper did not connect. Check the diagnostic report.") }
        static var helperInstalledTitle: String { CopyText.tr("Helper Installed") }
        static func helperInstalledBody(target: Int) -> String {
            CopyText.format("The charging helper was installed and ChargeGarden now manages your {target} limit.", values: ["target": DisplayFormat.percent(Double(target))])
        }
        static var helperUpdatedConnected: String { CopyText.tr("Charging helper updated and connected.") }
        static func setupDidNotComplete(_ output: String) -> String {
            CopyText.format("Setup did not complete: {error}", values: ["error": output])
        }
        static var foreignHelperRemoval: String { CopyText.tr("The installed charging helper belongs to another app. It was left untouched; remove it from that app before using ChargeGarden's removal.") }
        static var helperRemoved: String { CopyText.tr("Charging helper removed. Charging is back under macOS control; reinstall the helper to manage your limit again.") }
        static var helperRemovedTitle: String { CopyText.tr("Charging Helper Removed") }
        static var helperRemovedNotification: String { CopyText.tr("ChargeGarden no longer controls charging. Reinstall the helper to manage your charge limit again.") }
        static func helperCouldNotBeRemoved(_ output: String) -> String {
            CopyText.format("The helper could not be removed: {error}", values: ["error": output])
        }

        /// Friendly, localised settings-save failures. The same Cocoa write-error classification
        /// as exports, but with copy that says "settings", not "export" (relay7 R7-30).
        static func settingsSaveFailure(_ error: Error) -> String {
            switch ExportFailure.classify(error) {
            case .permission: return CopyText.tr("macOS won't let ChargeGarden save its settings. Check the folder's permissions and try again.")
            case .noSpace: return CopyText.tr("The disk is full, so the settings weren't saved.")
            case .missingDestination: return CopyText.tr("The settings folder is no longer available.")
            case .other: return CopyText.tr("The settings couldn't be saved.")
            }
        }
        static var energyModeUpdated: String { CopyText.tr("Energy mode updated.") }
        static func lowPowerPolicy(_ title: String) -> String {
            CopyText.format("Low Power Mode: {policy}.", values: ["policy": title])
        }
        static var manualSleepPreventionEnabled: String { CopyText.tr("Manual sleep prevention enabled.") }
        static var normalSleepRestored: String { CopyText.tr("Normal sleep restored.") }
        static var preventSleepUnpluggedTitle: String { CopyText.tr("Prevent Sleep isn't available while unplugged") }
        static var preventSleepUnpluggedDetail: String { CopyText.tr("\"Re-enable Sleep when Unplugged\" is turned on, so sleep can't be prevented manually while the charger is disconnected.") }
        static var diagnosticsSaved: String { CopyText.tr("Diagnostics saved.") }
        static var settingsBackupSaved: String { CopyText.tr("Settings backup saved.") }
        static var settingsRestored: String { CopyText.tr("Settings restored. Hardware controls are unchanged until applied.") }
        static func settingsNotRestored(_ error: String) -> String {
            CopyText.format("Settings were not restored: {error}", values: ["error": error])
        }
        static var settingsFileInvalid: String { CopyText.tr("That file isn't a ChargeGarden settings backup.") }
        static var screenLockUnavailableVersion: String { CopyText.tr("Screen lock is unavailable on this macOS version.") }
        static var screenLockFrameworkUnavailable: String { CopyText.tr("Screen lock framework is unavailable.") }

        static var longevityRequiresCurrentHelper: String { CopyText.tr("The longevity profile requires the current helper and direct charging/sleep controls.") }
        static var finishCalibrationBeforeLongevity: String { CopyText.tr("Finish calibration before applying the longevity profile.") }
        static var couldNotSnapshotSettings: String { CopyText.tr("Could not snapshot existing settings; nothing was changed.") }
        static var endCurrentChargingSessionFirst: String { CopyText.tr("End the current Top Up, pause, discharge or manual sleep session first.") }
        static var helperDidNotConfirmLongevity: String { CopyText.tr("The helper did not confirm all longevity settings.") }
        static var previousHardwareSettingsRestored: String { CopyText.tr(" Previous hardware settings restored.") }
        static func someSettingsNotRestored(_ errors: String) -> String {
            CopyText.format(" Some settings could not be restored: {errors}", values: ["errors": errors])
        }
        /// Names of the settings a failed longevity rollback could not restore. These used to be
        /// raw identifiers ("care policy", "preventIdleSleep") spliced into the error sentence.
        static func longevityRollbackLabel(_ id: String) -> String {
            switch id {
            case "target": return CopyText.tr("charge limit")
            case "sailing": return CopyText.tr("sailing range")
            case "care": return CopyText.tr("heat and discharge settings")
            case "preventIdleSleep": return CopyText.tr("idle sleep prevention")
            case "preventSystemSleep": return CopyText.tr("system sleep prevention")
            case "disableChargingPreSleep": return CopyText.tr("pause charging before sleep")
            case "batteryPowerMode": return CopyText.tr("battery power mode")
            case "adapterPowerMode": return CopyText.tr("adapter power mode")
            default: return id
            }
        }
        static var longevityProfileApplied: String { CopyText.tr("Longevity profile applied: 50% target, 45–50% sailing, 35 °C heat protection, Low Power Mode.") }

        static var helperDidNotReportPowerModes: String { CopyText.tr("The helper did not report both power modes.") }
        static func couldNotRestorePowerMode(_ sources: String) -> String {
            CopyText.format(" Could not restore the original power mode for {sources}.", values: ["sources": sources])
        }
        static var powerSourceBattery: String { CopyText.tr("battery") }
        static var powerSourceAdapter: String { CopyText.tr("adapter") }

        static var helperSocketUnavailable: String { CopyText.tr("unavailable") }
        static var helperSocketConnectionFailed: String { CopyText.tr("connection failed") }
        static var helperSocketWriteFailed: String { CopyText.tr("write failed") }
        static var helperSocketTimedOut: String { CopyText.tr("timed out") }
        static var helperSocketReadFailed: String { CopyText.tr("read failed") }
        static func helperSocket(operation: String, error: String) -> String {
            CopyText.format("Helper socket {operation}: {error}", values: ["operation": operation, "error": error])
        }
        static var helperSocketPathTooLong: String { CopyText.tr("Helper socket path is too long.") }
        static var helperResponseTooLarge: String { CopyText.tr("Helper response is too large.") }
        static var helperIncompleteResponse: String { CopyText.tr("Helper returned an incomplete response.") }
        static var helperInvalidStatusLine: String { CopyText.tr("Helper returned an invalid status line.") }
        static var helperInvalidChunkedResponse: String { CopyText.tr("Helper returned an invalid chunked response.") }
        static var helperTruncatedResponse: String { CopyText.tr("Helper returned a truncated response.") }
        static func savedSettingsUnreadable(_ error: String) -> String {
            CopyText.format("Saved settings could not be read: {error}. The original file has been preserved.", values: ["error": error])
        }
    }
}
