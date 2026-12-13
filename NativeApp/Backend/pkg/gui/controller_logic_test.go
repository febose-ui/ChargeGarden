package gui

import (
	"testing"

	"github.com/charlie0129/batt/pkg/calibration"
)

func TestCalibrationStatusTitleCoversEveryMeaningfulPhase(t *testing.T) {
	controller := &menuController{calibrationThreshold: 12}
	rows := []struct {
		name   string
		status calibration.Status
		want   string
		ok     bool
	}{
		{"idle", calibration.Status{Phase: calibration.PhaseIdle}, "Status: Idle", true},
		{"discharge", calibration.Status{Phase: calibration.PhaseDischarge, ChargePercent: 70}, "Status: Discharging (70% → 12%)", true},
		{"charge", calibration.Status{Phase: calibration.PhaseCharge, ChargePercent: 70}, "Status: Charging (70% → 100%)", true},
		{"hold", calibration.Status{Phase: calibration.PhaseHold, RemainingHoldSecs: 3661}, "Status: Holding (01:01:01 left)", true},
		{"post hold target", calibration.Status{Phase: calibration.PhasePostHold, ChargePercent: 99, TargetPercent: 80}, "Status: Discharging (99% → 80%)", true},
		{"post hold no target", calibration.Status{Phase: calibration.PhasePostHold, ChargePercent: 99}, "Status: Discharging to previous limit...", true},
		{"restore", calibration.Status{Phase: calibration.PhaseRestore}, "Status: Restoring settings...", true},
		{"error message", calibration.Status{Phase: calibration.PhaseError, Message: "unplugged"}, "Status: Error - unplugged", true},
		{"error bare", calibration.Status{Phase: calibration.PhaseError}, "Status: Error", true},
		{"initial charge intentionally unlisted", calibration.Status{Phase: calibration.PhaseInitialCharge}, "", false},
		{"unknown", calibration.Status{Phase: calibration.Phase("Future")}, "", false},
	}
	for _, row := range rows {
		t.Run(row.name, func(t *testing.T) {
			got, ok := controller.calibrationStatusTitle(&row.status)
			if got != row.want || ok != row.ok {
				t.Fatalf("calibrationStatusTitle() = %q,%v want %q,%v", got, ok, row.want, row.ok)
			}
		})
	}
}

func TestCalibrationPhaseNotificationsOnlyForUserVisibleTransitions(t *testing.T) {
	for _, phase := range []calibration.Phase{calibration.PhaseDischarge, calibration.PhaseCharge, calibration.PhaseHold, calibration.PhasePostHold, calibration.PhaseRestore, calibration.PhaseError} {
		if !calibrationPhaseNotifies(phase) {
			t.Errorf("%s should notify", phase)
		}
	}
	for _, phase := range []calibration.Phase{calibration.PhaseIdle, calibration.PhaseInitialCharge, calibration.Phase("Future")} {
		if calibrationPhaseNotifies(phase) {
			t.Errorf("%s should not notify", phase)
		}
	}
}

func TestEscapeShellInAppleScript(t *testing.T) {
	got := escapeShellInAppleScript("quote\" slash\\ line\nboth\\\"")
	want := "quote\\\" slash\\\\ line\\nboth\\\\\\\""
	if got != want {
		t.Fatalf("escapeShellInAppleScript() = %q, want %q", got, want)
	}
}
