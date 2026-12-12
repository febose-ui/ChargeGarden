package daemon

import (
	"os"
	"path/filepath"
	"testing"

	"github.com/charlie0129/batt/pkg/calibration"
)

func TestInitCalibrationStateRejectsCorruptPersistedState(t *testing.T) {
	previousState, previousPath := calibrationState, calibrationStatePath
	t.Cleanup(func() { calibrationState, calibrationStatePath = previousState, previousPath })

	path := filepath.Join(t.TempDir(), "calibration.json")
	if err := os.WriteFile(path, []byte(`{"phase":"UnexpectedPhase","threshold":10,"holdMinutes":0,"snapshotUpperLimit":80,"snapshotLowerLimit":75}`), 0o644); err != nil {
		t.Fatal(err)
	}
	calibrationState = &calibration.State{Phase: calibration.PhaseIdle}
	initCalibrationState(path)
	if calibrationState.Phase != calibration.PhaseIdle {
		t.Fatalf("corrupt phase was loaded as %q", calibrationState.Phase)
	}

	if err := os.WriteFile(path, []byte(`{"phase":"DischargeToThreshold","threshold":300,"holdMinutes":0,"snapshotUpperLimit":80,"snapshotLowerLimit":75}`), 0o644); err != nil {
		t.Fatal(err)
	}
	calibrationState = &calibration.State{Phase: calibration.PhaseIdle}
	initCalibrationState(path)
	if calibrationState.Phase != calibration.PhaseIdle {
		t.Fatalf("out-of-range threshold was loaded as phase %q", calibrationState.Phase)
	}
}
