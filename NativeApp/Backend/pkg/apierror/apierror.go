// Package apierror defines the machine-readable error contract shared by the
// ChargeGarden daemon, its Go client and the Swift app. Details are diagnostic
// text for logs/CLI users; clients that show UI must branch on Code instead.
package apierror

import (
	"encoding/json"
	"fmt"
)

type Code string

const (
	CodeInvalidJSON                    Code = "invalid_json"
	CodeConfigReadFailed               Code = "config_read_failed"
	CodeConfigSaveFailed               Code = "config_save_failed"
	CodeCapabilityUnavailable          Code = "capability_unavailable"
	CodeLegacyDaemonError              Code = "legacy_daemon_error"
	CodeUnexpectedResponse             Code = "unexpected_response"
	CodeMacOSCalibrationOwnsCharging   Code = "macos_calibration_owns_charging"
	CodeCalibrationControlsChargeLimit Code = "calibration_controls_charge_limit"
	CodeCalibrationControlsAdapter     Code = "calibration_controls_adapter"
	CodeInvalidChargeLimit             Code = "invalid_charge_limit"
	CodeInvalidLowerLimitDelta         Code = "invalid_lower_limit_delta"
	CodeInvalidDuration                Code = "invalid_duration"
	CodeDisableRestoreUnavailable      Code = "disable_restore_unavailable"
	CodeSleepAssertionReleaseFailed    Code = "sleep_assertion_release_failed"
	CodeAdapterWriteFailed             Code = "adapter_write_failed"
	CodeAdapterStateReadFailed         Code = "adapter_state_read_failed"
	CodeChargingStateUnavailable       Code = "charging_state_unavailable"
	CodeChargingStateReadFailed        Code = "charging_state_read_failed"
	CodeChargingWriteFailed            Code = "charging_write_failed"
	CodeBatteryInfoUnavailable         Code = "battery_info_unavailable"
	CodeMagSafeUnavailable             Code = "magsafe_unavailable"
	CodeMagSafeWriteFailed             Code = "magsafe_write_failed"
	CodeInvalidMagSafeMode             Code = "invalid_magsafe_mode"
	CodePowerCapabilitiesUnavailable   Code = "power_capabilities_unavailable"
	CodeInvalidPowerSource             Code = "invalid_power_source"
	CodeInvalidPowerMode               Code = "invalid_power_mode"
	CodeHighPowerUnsupported           Code = "high_power_unsupported"
	CodePowerModeWriteFailed           Code = "power_mode_write_failed"
	CodePowerStateReadFailed           Code = "power_state_read_failed"
	CodeEnergySamplerUnavailable       Code = "energy_sampler_unavailable"
	CodeInvalidLEDColor                Code = "invalid_led_color"
	CodeInvalidLogLevel                Code = "invalid_log_level"
	CodeInvalidCalibrationContinuation Code = "invalid_calibration_continuation"
	CodeInvalidTemperatureRange        Code = "invalid_temperature_range"
	CodeHeatPauseUnavailable           Code = "heat_pause_unavailable"
	CodeAdapterControlUnavailable      Code = "adapter_control_unavailable"
	CodeChargingControlUnavailable     Code = "charging_control_unavailable"
	CodeCalibrationActive              Code = "calibration_active"
	CodeInvalidChargeTarget            Code = "invalid_charge_target"
	CodeTopUpRequiresAdapter           Code = "topup_requires_adapter"
	CodeDirectPauseUnavailable         Code = "direct_pause_unavailable"
	CodeUnknownCareAction              Code = "unknown_care_action"
	CodeCareStateSaveFailed            Code = "care_state_save_failed"
	CodeBatteryChargeReadFailed        Code = "battery_charge_read_failed"
	CodeInvalidManualSleepLimits       Code = "invalid_manual_sleep_limits"
	CodeManualSleepRequiresAdapter     Code = "manual_sleep_requires_adapter"
	CodeManualSleepUpdateFailed        Code = "manual_sleep_update_failed"
	CodeSleepControlWriteFailed        Code = "sleep_control_write_failed"
	CodeCalibrationStartFailed         Code = "calibration_start_failed"
	CodeCalibrationPauseFailed         Code = "calibration_pause_failed"
	CodeCalibrationResumeFailed        Code = "calibration_resume_failed"
	CodeCalibrationCancelFailed        Code = "calibration_cancel_failed"
	CodeInvalidCronExpression          Code = "invalid_cron_expression"
	CodeStoredCronInvalid              Code = "stored_cron_invalid"
	CodeScheduleSkipFailed             Code = "schedule_skip_failed"
	CodeSchedulePostponeFailed         Code = "schedule_postpone_failed"
	CodeInvalidCalibrationThreshold    Code = "invalid_calibration_threshold"
	CodeInvalidCalibrationHoldDuration Code = "invalid_calibration_hold_duration"
	CodePowerTelemetryUnavailable      Code = "power_telemetry_unavailable"
	CodeTelemetryUnavailable           Code = "telemetry_unavailable"
	CodeTemperatureReadFailed          Code = "temperature_read_failed"
)

// IsCode reports whether code belongs to this version's typed contract. It is
// used when loading persisted helper state: an old helper could have written
// prose into lastError, and that prose must never be reinterpreted as a code.
func IsCode(code Code) bool {
	switch code {
	case CodeInvalidJSON,
		CodeConfigReadFailed,
		CodeConfigSaveFailed,
		CodeCapabilityUnavailable,
		CodeLegacyDaemonError,
		CodeUnexpectedResponse,
		CodeMacOSCalibrationOwnsCharging,
		CodeCalibrationControlsChargeLimit,
		CodeCalibrationControlsAdapter,
		CodeInvalidChargeLimit,
		CodeInvalidLowerLimitDelta,
		CodeInvalidDuration,
		CodeDisableRestoreUnavailable,
		CodeSleepAssertionReleaseFailed,
		CodeAdapterWriteFailed,
		CodeAdapterStateReadFailed,
		CodeChargingStateUnavailable,
		CodeChargingStateReadFailed,
		CodeChargingWriteFailed,
		CodeBatteryInfoUnavailable,
		CodeMagSafeUnavailable,
		CodeMagSafeWriteFailed,
		CodeInvalidMagSafeMode,
		CodePowerCapabilitiesUnavailable,
		CodeInvalidPowerSource,
		CodeInvalidPowerMode,
		CodeHighPowerUnsupported,
		CodePowerModeWriteFailed,
		CodePowerStateReadFailed,
		CodeEnergySamplerUnavailable,
		CodeInvalidLEDColor,
		CodeInvalidLogLevel,
		CodeInvalidCalibrationContinuation,
		CodeInvalidTemperatureRange,
		CodeHeatPauseUnavailable,
		CodeAdapterControlUnavailable,
		CodeChargingControlUnavailable,
		CodeCalibrationActive,
		CodeInvalidChargeTarget,
		CodeTopUpRequiresAdapter,
		CodeDirectPauseUnavailable,
		CodeUnknownCareAction,
		CodeCareStateSaveFailed,
		CodeBatteryChargeReadFailed,
		CodeInvalidManualSleepLimits,
		CodeManualSleepRequiresAdapter,
		CodeManualSleepUpdateFailed,
		CodeSleepControlWriteFailed,
		CodeCalibrationStartFailed,
		CodeCalibrationPauseFailed,
		CodeCalibrationResumeFailed,
		CodeCalibrationCancelFailed,
		CodeInvalidCronExpression,
		CodeStoredCronInvalid,
		CodeScheduleSkipFailed,
		CodeSchedulePostponeFailed,
		CodeInvalidCalibrationThreshold,
		CodeInvalidCalibrationHoldDuration,
		CodePowerTelemetryUnavailable,
		CodeTelemetryUnavailable,
		CodeTemperatureReadFailed:
		return true
	default:
		return false
	}
}

// Error is the typed transport error. Detail is deliberately not localisable
// user copy: it preserves the underlying diagnostic for the terminal and logs,
// while UI clients localize Code themselves.
type Error struct {
	Code   Code   `json:"code"`
	Detail string `json:"detail,omitempty"`
}

func New(code Code, err error) *Error {
	if err == nil {
		return &Error{Code: code}
	}
	return &Error{Code: code, Detail: err.Error()}
}

func NewDetail(code Code, detail string) *Error {
	return &Error{Code: code, Detail: detail}
}

func (e *Error) Error() string {
	if e == nil {
		return ""
	}
	if e.Detail == "" {
		return string(e.Code)
	}
	return fmt.Sprintf("%s: %s", e.Code, e.Detail)
}

type envelope struct {
	Error json.RawMessage `json:"error"`
}

// Decode extracts a typed daemon error. It accepts the current object envelope
// and, for mixed-version helper/app pairs, the old string forms. Legacy detail
// remains diagnostic only and is always labelled CodeLegacyDaemonError.
func Decode(body []byte) (*Error, bool) {
	var direct Error
	if err := json.Unmarshal(body, &direct); err == nil && direct.Code != "" {
		return &direct, true
	}
	var quoted string
	if err := json.Unmarshal(body, &quoted); err == nil && quoted != "" {
		return &Error{Code: CodeLegacyDaemonError, Detail: quoted}, true
	}
	var box envelope
	if err := json.Unmarshal(body, &box); err != nil || len(box.Error) == 0 {
		return nil, false
	}
	var typed Error
	if err := json.Unmarshal(box.Error, &typed); err == nil && typed.Code != "" {
		return &typed, true
	}
	var legacy string
	if err := json.Unmarshal(box.Error, &legacy); err == nil && legacy != "" {
		return &Error{Code: CodeLegacyDaemonError, Detail: legacy}, true
	}
	return nil, false
}
