import Foundation

/// Machine-readable daemon error codes. The wire values mirror `pkg/apierror` in the helper;
/// UI copy is selected only from the code, never from the daemon's diagnostic detail string.
enum DaemonErrorCode: String, CaseIterable {
    case invalidJSON = "invalid_json"
    case configReadFailed = "config_read_failed"
    case configSaveFailed = "config_save_failed"
    case capabilityUnavailable = "capability_unavailable"
    case legacyDaemonError = "legacy_daemon_error"
    case unexpectedResponse = "unexpected_response"
    case macOSCalibrationOwnsCharging = "macos_calibration_owns_charging"
    case calibrationControlsChargeLimit = "calibration_controls_charge_limit"
    case calibrationControlsAdapter = "calibration_controls_adapter"
    case invalidChargeLimit = "invalid_charge_limit"
    case invalidLowerLimitDelta = "invalid_lower_limit_delta"
    case invalidDuration = "invalid_duration"
    case disableRestoreUnavailable = "disable_restore_unavailable"
    case sleepAssertionReleaseFailed = "sleep_assertion_release_failed"
    case adapterWriteFailed = "adapter_write_failed"
    case adapterStateReadFailed = "adapter_state_read_failed"
    case chargingStateUnavailable = "charging_state_unavailable"
    case chargingStateReadFailed = "charging_state_read_failed"
    case chargingWriteFailed = "charging_write_failed"
    case batteryInfoUnavailable = "battery_info_unavailable"
    case magSafeUnavailable = "magsafe_unavailable"
    case magSafeWriteFailed = "magsafe_write_failed"
    case invalidMagSafeMode = "invalid_magsafe_mode"
    case powerCapabilitiesUnavailable = "power_capabilities_unavailable"
    case invalidPowerSource = "invalid_power_source"
    case invalidPowerMode = "invalid_power_mode"
    case highPowerUnsupported = "high_power_unsupported"
    case powerModeWriteFailed = "power_mode_write_failed"
    case powerStateReadFailed = "power_state_read_failed"
    case energySamplerUnavailable = "energy_sampler_unavailable"
    case invalidLEDColor = "invalid_led_color"
    case invalidLogLevel = "invalid_log_level"
    case invalidCalibrationContinuation = "invalid_calibration_continuation"
    case invalidTemperatureRange = "invalid_temperature_range"
    case heatPauseUnavailable = "heat_pause_unavailable"
    case adapterControlUnavailable = "adapter_control_unavailable"
    case chargingControlUnavailable = "charging_control_unavailable"
    case calibrationActive = "calibration_active"
    case invalidChargeTarget = "invalid_charge_target"
    case topUpRequiresAdapter = "topup_requires_adapter"
    case directPauseUnavailable = "direct_pause_unavailable"
    case unknownCareAction = "unknown_care_action"
    case careStateSaveFailed = "care_state_save_failed"
    case batteryChargeReadFailed = "battery_charge_read_failed"
    case invalidManualSleepLimits = "invalid_manual_sleep_limits"
    case manualSleepRequiresAdapter = "manual_sleep_requires_adapter"
    case manualSleepUpdateFailed = "manual_sleep_update_failed"
    case sleepControlWriteFailed = "sleep_control_write_failed"
    case calibrationStartFailed = "calibration_start_failed"
    case calibrationPauseFailed = "calibration_pause_failed"
    case calibrationResumeFailed = "calibration_resume_failed"
    case calibrationCancelFailed = "calibration_cancel_failed"
    case invalidCronExpression = "invalid_cron_expression"
    case storedCronInvalid = "stored_cron_invalid"
    case scheduleSkipFailed = "schedule_skip_failed"
    case schedulePostponeFailed = "schedule_postpone_failed"
    case invalidCalibrationThreshold = "invalid_calibration_threshold"
    case invalidCalibrationHoldDuration = "invalid_calibration_hold_duration"
    case powerTelemetryUnavailable = "power_telemetry_unavailable"
    case telemetryUnavailable = "telemetry_unavailable"
    case temperatureReadFailed = "temperature_read_failed"

    /// A typed object whose code this app does not know is a version mismatch/transport surprise,
    /// while a legacy string body means the helper predates typed errors.
    static func typed(_ wireValue: String) -> DaemonErrorCode {
        DaemonErrorCode(rawValue: wireValue) ?? .unexpectedResponse
    }
    static func legacy(_ wireValue: String) -> DaemonErrorCode {
        DaemonErrorCode(rawValue: wireValue) ?? .legacyDaemonError
    }
}

enum DaemonErrorWire {
    /// Extracts only the code from an error response body. `detail` is intentionally unread:
    /// it is daemon-generated English diagnostic text for the CLI and logs, not UI copy.
    static func decodeCode(from data: Data) -> DaemonErrorCode? {
        guard let object = try? JSONSerialization.jsonObject(with: data, options: [.fragmentsAllowed]) else { return nil }
        if let direct = object as? [String: Any], let code = direct["code"] as? String {
            return .typed(code)
        }
        if let legacy = object as? String, !legacy.isEmpty {
            return .legacy(legacy)
        }
        guard let dictionary = object as? [String: Any], let error = dictionary["error"] else { return nil }
        if let typed = error as? [String: Any], let code = typed["code"] as? String {
            return .typed(code)
        }
        if let legacy = error as? String, !legacy.isEmpty {
            return .legacy(legacy)
        }
        return nil
    }
}

enum DaemonErrorCopy {
    static func text(_ code: DaemonErrorCode) -> String {
        switch code {
        case .macOSCalibrationOwnsCharging: return AppText.ActionCopy.macOSCalibrationOwnsCharging
        case .calibrationActive, .calibrationControlsChargeLimit, .calibrationControlsAdapter:
            return AppText.ActionCopy.finishCalibrationBeforeModes
        case .legacyDaemonError: return AppText.ActionCopy.updatedHelperNeeded
        case .adapterControlUnavailable: return AppText.ActionCopy.firmwareNoAdapterControl
        case .chargingControlUnavailable: return AppText.ActionCopy.firmwareNoChargeControl
        case .directPauseUnavailable: return AppText.ActionCopy.firmwareNoDirectStop
        case .magSafeUnavailable: return AppText.ActionCopy.noControllableMagSafeLED
        case .highPowerUnsupported: return AppText.ActionCopy.highPowerUnavailable
        case .invalidJSON:
            return CopyText.tr("The charging helper could not understand that request.")
        case .configReadFailed:
            return CopyText.tr("The charging helper could not read its settings.")
        case .configSaveFailed, .careStateSaveFailed:
            return CopyText.tr("The charging helper could not save its settings.")
        case .capabilityUnavailable:
            return CopyText.tr("This Mac or firmware does not support that charging feature.")
        case .unexpectedResponse:
            return CopyText.tr("The charging helper returned an unexpected response.")
        case .invalidChargeLimit:
            return CopyText.tr("Choose a charge limit between 10% and 100%.")
        case .invalidLowerLimitDelta:
            return CopyText.tr("Choose a sailing range that keeps the lower limit at or above 10%.")
        case .invalidDuration:
            return CopyText.tr("Enter a valid positive duration.")
        case .disableRestoreUnavailable:
            return CopyText.tr("No previous charge limit is available to restore. Set a charge limit first.")
        case .sleepAssertionReleaseFailed:
            return CopyText.tr("The charging helper could not release its sleep-prevention assertion.")
        case .adapterWriteFailed:
            return CopyText.tr("The charging helper could not change the power adapter state.")
        case .adapterStateReadFailed:
            return CopyText.tr("The charging helper could not read the power adapter state.")
        case .chargingStateUnavailable:
            return CopyText.tr("Direct charging state is not available on this firmware.")
        case .chargingStateReadFailed:
            return CopyText.tr("The charging helper could not read the charging state.")
        case .chargingWriteFailed:
            return CopyText.tr("The charging helper could not change the charging state.")
        case .batteryInfoUnavailable:
            return CopyText.tr("Battery information is unavailable.")
        case .magSafeWriteFailed:
            return CopyText.tr("The charging helper could not change the MagSafe LED.")
        case .invalidMagSafeMode:
            return CopyText.tr("Choose a supported MagSafe LED mode.")
        case .powerCapabilitiesUnavailable:
            return CopyText.tr("The charging helper could not read this Mac's power-mode capabilities.")
        case .invalidPowerSource:
            return CopyText.tr("Choose battery, power adapter or both power sources.")
        case .invalidPowerMode:
            return CopyText.tr("Choose automatic, Low Power Mode or High Power Mode.")
        case .powerModeWriteFailed:
            return CopyText.tr("macOS did not apply the requested power mode.")
        case .powerStateReadFailed:
            return CopyText.tr("The charging helper could not read the current power mode.")
        case .energySamplerUnavailable:
            return CopyText.tr("Measured app energy is unavailable right now.")
        case .invalidLEDColor:
            return CopyText.tr("Choose green, orange, blinking or off for the MagSafe LED.")
        case .invalidLogLevel:
            return CopyText.tr("Choose the info or debug helper log level.")
        case .invalidCalibrationContinuation:
            return CopyText.tr("Choose whether charging discharges or continues after macOS calibration.")
        case .invalidTemperatureRange:
            return CopyText.tr("Choose a heat-protection temperature between 25 °C and 45 °C.")
        case .heatPauseUnavailable:
            return CopyText.tr("Heat pause requires direct charging control on this firmware.")
        case .invalidChargeTarget:
            return CopyText.tr("Choose a target between 20% and 100%.")
        case .topUpRequiresAdapter:
            return CopyText.tr("Connect the power adapter to use Top Up.")
        case .unknownCareAction:
            return CopyText.tr("The charging helper did not recognise that battery-care action.")
        case .batteryChargeReadFailed:
            return CopyText.tr("The charging helper could not read the battery charge.")
        case .invalidManualSleepLimits:
            return CopyText.tr("Choose a sleep-prevention threshold from 5% to 95% and a duration up to 24 hours.")
        case .manualSleepRequiresAdapter:
            return CopyText.tr("Connect the power adapter or turn off ending sleep prevention on unplug.")
        case .manualSleepUpdateFailed:
            return CopyText.tr("The charging helper could not update sleep prevention.")
        case .sleepControlWriteFailed:
            return CopyText.tr("The charging helper could not change the sleep setting.")
        case .calibrationStartFailed:
            return CopyText.tr("The calibration could not be started.")
        case .calibrationPauseFailed:
            return CopyText.tr("The calibration could not be paused.")
        case .calibrationResumeFailed:
            return CopyText.tr("The calibration could not be resumed.")
        case .calibrationCancelFailed:
            return CopyText.tr("The calibration could not be cancelled.")
        case .invalidCronExpression:
            return CopyText.tr("Enter a valid calibration schedule with a future run time.")
        case .storedCronInvalid:
            return CopyText.tr("The saved calibration schedule is invalid. Set the schedule again.")
        case .scheduleSkipFailed:
            return CopyText.tr("The next scheduled calibration could not be skipped.")
        case .schedulePostponeFailed:
            return CopyText.tr("The scheduled calibration could not be postponed.")
        case .invalidCalibrationThreshold:
            return CopyText.tr("Choose a calibration discharge threshold between 10% and 50%.")
        case .invalidCalibrationHoldDuration:
            return CopyText.tr("Choose a calibration hold duration between 10 minutes and 24 hours.")
        case .powerTelemetryUnavailable, .telemetryUnavailable:
            return CopyText.tr("Power telemetry is unavailable.")
        case .temperatureReadFailed:
            return CopyText.tr("The charging helper could not read the battery temperature. It will retry automatically; no action is needed.")
        }
    }
}
