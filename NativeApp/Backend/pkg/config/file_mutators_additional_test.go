package config

import (
	"testing"
	"time"
)

func requirePanic(t *testing.T, body func()) {
	t.Helper()
	defer func() {
		if recover() == nil {
			t.Error("expected panic")
		}
	}()
	body()
}

func TestConfigScalarMutatorsAndExportRoundTrip(t *testing.T) {
	cfg := NewFileFromConfig(nil, "")
	cfg.SetCron("0 3 * * 1")
	cfg.SetCalibrationDischargeThreshold(12)
	cfg.SetCalibrationHoldDurationMinutes(90)
	cfg.SetPreventIdleSleep(false)
	cfg.SetDisableChargingPreSleep(false)
	cfg.SetPreventSystemSleep(true)
	cfg.SetAllowNonRootAccess(true)
	cfg.SetControlMagSafeLED(ControlMagSafeModeAlwaysOff)
	if cfg.Cron() != "0 3 * * 1" || cfg.CalibrationDischargeThreshold() != 12 || cfg.CalibrationHoldDurationMinutes() != 90 {
		t.Fatalf("calibration/cron values did not round trip")
	}
	if cfg.PreventIdleSleep() || cfg.DisableChargingPreSleep() || !cfg.PreventSystemSleep() || !cfg.AllowNonRootAccess() || cfg.ControlMagSafeLED() != ControlMagSafeModeAlwaysOff {
		t.Fatalf("boolean/LED values did not round trip")
	}
	raw, err := NewRawFileConfigFromConfig(cfg)
	if err != nil {
		t.Fatal(err)
	}
	if raw.Cron == nil || *raw.Cron != "0 3 * * 1" || raw.ControlMagSafeLED == nil || *raw.ControlMagSafeLED != ControlMagSafeModeAlwaysOff {
		t.Fatalf("export lost scalar fields: %+v", raw)
	}
	exported := NewFileFromConfig(raw, "")
	if exported.Cron() != cfg.Cron() || exported.ControlMagSafeLED() != cfg.ControlMagSafeLED() || exported.UpperLimit() != cfg.UpperLimit() {
		t.Fatalf("exported config did not reload equivalently")
	}
}

func TestDisableAndAdapterTimers(t *testing.T) {
	cfg := NewFileFromConfig(nil, "")
	until := time.Date(2026, 12, 14, 12, 0, 0, 0, time.UTC)
	cfg.SetDisableTimer(until, 82)
	if !cfg.DisableUntil().Equal(until) || cfg.PreDisableLimit() != 82 {
		t.Fatalf("disable timer not recorded")
	}
	cfg.ClearDisableTimer()
	if !cfg.DisableUntil().IsZero() || cfg.PreDisableLimit() != 0 {
		t.Fatalf("disable timer not cleared")
	}
	cfg.SetAdapterDisableTimer(until)
	if !cfg.AdapterDisableUntil().Equal(until) {
		t.Fatalf("adapter timer not recorded")
	}
	cfg.ClearAdapterDisableTimer()
	if !cfg.AdapterDisableUntil().IsZero() {
		t.Fatalf("adapter timer not cleared")
	}
}

func TestTimerValidationPanicsOnInvalidInputs(t *testing.T) {
	cfg := NewFileFromConfig(nil, "")
	requirePanic(t, func() { cfg.SetDisableTimer(time.Time{}, 80) })
	requirePanic(t, func() { cfg.SetDisableTimer(time.Now(), 9) })
	requirePanic(t, func() { cfg.SetDisableTimer(time.Now(), 101) })
	requirePanic(t, func() { cfg.SetAdapterDisableTimer(time.Time{}) })
}
