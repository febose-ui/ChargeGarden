package daemon

import (
	"fmt"
	"testing"

	"github.com/charlie0129/batt/pkg/calibration"
)

func TestGardenCalibrationTakesPriority(t *testing.T) {
	_, disabled, _ := setupGardenTest(t)
	garden.AutomaticDischarge = true
	garden.HeatEnabled = true
	calibrationState.Phase = calibration.PhaseCharge
	if applyGardenCare() || *disabled != 0 {
		t.Fatal("care policy must not interfere with calibration")
	}
}

func TestPausedCalibrationRetainsControl(t *testing.T) {
	setupGardenTest(t)
	stubCalibrationSleep(t)
	oldPath := calibrationStatePath
	t.Cleanup(func() { calibrationStatePath = oldPath })
	calibrationStatePath = ""
	calibrationState = &calibration.State{Phase: calibration.PhaseDischarge, Paused: true}
	if !calibrationNeedsMaintainLoop() || !applyCalibrationWithinLoop(70) || calibrationState.Phase != calibration.PhaseDischarge {
		t.Fatal("paused calibration must retain loop ownership")
	}
}

func TestCalibrationResumeRestoresCharging(t *testing.T) {
	setupGardenTest(t)
	stubCalibrationSleep(t)
	oldPath := calibrationStatePath
	t.Cleanup(func() { calibrationStatePath = oldPath })
	calibrationStatePath = ""
	calibrationState = &calibration.State{Phase: calibration.PhaseCharge, Paused: true}
	charging := false
	smcEnableCharging = func() error { charging = true; return nil }
	if err := resumeCalibration(); err != nil {
		t.Fatal(err)
	}
	if calibrationState.Paused || !charging {
		t.Fatal("resuming recharge must re-enable charging")
	}
}

func TestCalibrationErrorRestoresAdapterAndTarget(t *testing.T) {
	_, disabled, enabled := setupGardenTest(t)
	stubCalibrationSleep(t)
	oldPath, oldAdapter := calibrationStatePath, smcIsAdapterEnabled
	t.Cleanup(func() { calibrationStatePath = oldPath; smcIsAdapterEnabled = oldAdapter })
	calibrationStatePath = ""
	calibrationState = &calibration.State{Phase: calibration.PhaseDischarge, Threshold: 10, SnapshotUpperLimit: 65, SnapshotLowerLimit: 60, SnapshotAdapterOn: false}
	conf.SetUpperLimit(100)
	smcIsAdapterEnabled = func() (bool, error) { return false, fmt.Errorf("lost controller") }
	applyCalibrationWithinLoop(70)
	if calibrationState.Phase != calibration.PhaseError || *disabled != 1 || *enabled != 0 || conf.UpperLimit() != 65 || conf.LowerLimit() != 60 {
		t.Fatal("calibration errors must restore the adapter to its pre-calibration state and the saved limits")
	}
}

func TestCalibrationErrorRestoresAdapterThatWasOn(t *testing.T) {
	_, disabled, enabled := setupGardenTest(t)
	stubCalibrationSleep(t)
	oldPath, oldAdapter := calibrationStatePath, smcIsAdapterEnabled
	t.Cleanup(func() { calibrationStatePath = oldPath; smcIsAdapterEnabled = oldAdapter })
	calibrationStatePath = ""
	calibrationState = &calibration.State{Phase: calibration.PhaseDischarge, Threshold: 10, SnapshotUpperLimit: 65, SnapshotLowerLimit: 60, SnapshotAdapterOn: true}
	conf.SetUpperLimit(100)
	smcIsAdapterEnabled = func() (bool, error) { return false, fmt.Errorf("lost controller") }
	applyCalibrationWithinLoop(70)
	if calibrationState.Phase != calibration.PhaseError || *enabled != 1 || *disabled != 0 {
		t.Fatal("calibration errors must re-enable an adapter that was on before calibration")
	}
}
