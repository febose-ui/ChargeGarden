import Foundation
// Central copy for view surfaces. These values deliberately preserve the exact wording that
// used to live at each call site; dynamic sentences are typed functions beside these constants.
// Keeping copy in AppText makes terminology consistent and gives future translation extraction
// one complete inventory instead of hundreds of anonymous literals.

extension AppText {
    enum EnhancementsActiveModes {
        static var calibrating: String { CopyText.tr("Calibrating") }
        static var heatProtection: String { CopyText.tr("Heat Protection") }
        static var topUp: String { CopyText.tr("Top Up") }
        static var discharging: String { CopyText.tr("Discharging") }
        static var sailing: String { CopyText.tr("Sailing") }
        static var paused: String { CopyText.tr("Paused") }
        static var lowPower: String { CopyText.tr("Low Power") }
        static var activeModes: String { CopyText.tr("Active modes: ") }
    }
}

extension AppText {
    enum EnhancementsHealth {
        static var excellent: String { CopyText.tr("Excellent") }
        static var good: String { CopyText.tr("Good") }
        static var fair: String { CopyText.tr("Fair") }
        static var poor: String { CopyText.tr("Poor") }
        static var healthAtAGlance: String { CopyText.tr("Health at a Glance") }
        static var noHealthData: String { CopyText.tr("No health data") }
        static var batteryHealthDataUnavailable: String { CopyText.tr("Battery health data unavailable") }
    }
}

extension AppText {
    enum EnhancementsPresets {
        static var storage: String { CopyText.tr("Storage") }
        static var everyday: String { CopyText.tr("Everyday") }
        static var travel: String { CopyText.tr("Travel") }
        // The real reason a preset is disabled. Until relay7 every disabled preset claimed the
        // below-80 permission was missing, even when the helper was unreachable or macOS owned
        // charging — a false instruction in the most common first-run state.
        static var unavailableNeedsHelper: String { CopyText.tr("Charge controls need the charging helper.") }
        static var unavailableWhileBusy: String { CopyText.tr("Wait for the current action to finish.") }
        static var unavailableDuringCalibration: String { CopyText.tr("Charge controls are paused during calibration.") }
        static var unavailableCalibrationStopped: String { CopyText.tr("End the stopped calibration to change charge controls.") }
        static var unavailableUnsupported: String { CopyText.tr("This Mac doesn't support charge limits.") }
    }
}
