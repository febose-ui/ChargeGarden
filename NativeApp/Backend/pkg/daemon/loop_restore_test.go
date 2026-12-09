package daemon

import (
	"fmt"
	"github.com/charlie0129/batt/pkg/calibration"
	"github.com/charlie0129/batt/pkg/config"
	"os"
	"path/filepath"
	"testing"
	"time"
)

func TestRestoreDisabledLimit(t *testing.T) {
	now := time.Now()
	tests := []struct {
		name             string
		disableUntil     time.Time
		preDisableLimit  int
		calibrationPhase calibration.Phase
		want             bool
		wantUpper        int
		wantTimer        bool
	}{
		{
			name:      "no timer set",
			want:      false,
			wantUpper: 100,
			wantTimer: false,
		},
		{
			name:            "deadline not reached",
			disableUntil:    now.Add(time.Hour),
			preDisableLimit: 80,
			want:            false,
			wantUpper:       100,
			wantTimer:       true,
		},
		{
			name:            "deadline reached",
			disableUntil:    now.Add(-time.Second),
			preDisableLimit: 80,
			want:            true,
			wantUpper:       80,
			wantTimer:       false,
		},
		{
			name:            "deadline elapsed while daemon was down",
			disableUntil:    now.Add(-48 * time.Hour),
			preDisableLimit: 75,
			want:            true,
			wantUpper:       75,
			wantTimer:       false,
		},
		{
			name:            "invalid saved limit",
			disableUntil:    now.Add(-time.Second),
			preDisableLimit: 0,
			want:            false,
			wantUpper:       100,
			wantTimer:       false,
		},
		{
			// Calibration force-writes the upper limit it snapshotted, so
			// restoring now would be silently undone. Wait for it to finish.
			name:             "deadline reached during calibration",
			disableUntil:     now.Add(-time.Second),
			preDisableLimit:  80,
			calibrationPhase: calibration.PhaseCharge,
			want:             false,
			wantUpper:        100,
			wantTimer:        true,
		},
		{
			// A failed calibration still holds its snapshot until it is
			// cancelled, and cancelling force-writes the limit.
			name:             "deadline reached after a failed calibration",
			disableUntil:     now.Add(-time.Second),
			preDisableLimit:  80,
			calibrationPhase: calibration.PhaseError,
			want:             false,
			wantUpper:        100,
			wantTimer:        true,
		},
	}

	for _, tt := range tests {
		t.Run(tt.name, func(t *testing.T) {
			phase := tt.calibrationPhase
			if phase == "" {
				phase = calibration.PhaseIdle
			}
			calibrationState = &calibration.State{Phase: phase}
			t.Cleanup(func() {
				calibrationState = &calibration.State{Phase: calibration.PhaseIdle}
			})

			c := &mockConf{
				upper:           100,
				lower:           98,
				disableUntil:    tt.disableUntil,
				preDisableLimit: tt.preDisableLimit,
			}

			if got := restoreDisabledLimit(c, now); got != tt.want {
				t.Errorf("restoreDisabledLimit() = %v, want %v", got, tt.want)
			}
			if c.upper != tt.wantUpper {
				t.Errorf("upper limit = %d, want %d", c.upper, tt.wantUpper)
			}
			if gotTimer := !c.disableUntil.IsZero(); gotTimer != tt.wantTimer {
				t.Errorf("timer set = %v, want %v", gotTimer, tt.wantTimer)
			}
		})
	}
}

func TestRestoreDisabledLimitWaitsForPersistedCalibration(t *testing.T) {
	previousState := calibrationState
	t.Cleanup(func() { calibrationState = previousState })

	now := time.Now()
	configured := &mockConf{
		upper:           100,
		lower:           78,
		disableUntil:    now.Add(-time.Hour),
		preDisableLimit: 80,
	}
	calibrationState = &calibration.State{Phase: calibration.PhaseCharge}

	if restoreDisabledLimit(configured, now) {
		t.Fatal("temporary disable restored while calibration owned the charge limit")
	}
	if configured.disableUntil.IsZero() {
		t.Fatal("temporary disable timer was cleared while calibration was active")
	}

	calibrationState = &calibration.State{Phase: calibration.PhaseIdle}
	if !restoreDisabledLimit(configured, now) {
		t.Fatal("temporary disable was not restored after calibration finished")
	}
	if configured.upper != 80 || !configured.disableUntil.IsZero() {
		t.Fatalf("restored config = %+v, want upper 80 with no timer", configured)
	}
}

// A hand-edited or corrupt batt.json can carry limits the strict setters reject (a negative
// sailing delta puts the lower limit above the upper one). restoreDisabledLimit runs at the top
// of every maintain-loop tick while a temporary disable is pending, so without clamped reads it
// would panic the daemon into a launchd crash-loop after every restart.
func TestRestoreDisabledLimitSurvivesCorruptConfig(t *testing.T) {
	previousState := calibrationState
	t.Cleanup(func() { calibrationState = previousState })
	calibrationState = &calibration.State{Phase: calibration.PhaseIdle}

	path := filepath.Join(t.TempDir(), "batt.json")
	body := fmt.Sprintf(`{"limit": 60, "lowerLimitDelta": -20, "disableUntil": %q, "preDisableLimit": 80}`,
		time.Now().Add(-time.Minute).UTC().Format(time.RFC3339))
	if err := os.WriteFile(path, []byte(body), 0o600); err != nil {
		t.Fatal(err)
	}
	real, err := config.NewFile(path)
	if err != nil {
		t.Fatalf("corrupt config failed to load: %v", err)
	}

	if !restoreDisabledLimit(real, time.Now()) {
		t.Fatal("elapsed disable timer was not restored")
	}
	if real.UpperLimit() != 80 || real.LowerLimit() != 80 {
		t.Fatalf("restored limits = %d/%d, want 80/80 (corrupt delta clamped)", real.UpperLimit(), real.LowerLimit())
	}
	if !real.DisableUntil().IsZero() {
		t.Fatal("disable timer was not cleared")
	}
}

// The sailing delta is validated against the upper limit in force when it is set. A temporary
// disable raises that to 100, so a delta accepted during the window (90, leaving lower 10)
// can exceed the saved limit the timer restores. The restore must clamp — SetUpperLimit with
// that delta panics inside the maintain loop and crash-loops the helper under launchd.
func TestRestoreDisabledLimitClampsOversizedDelta(t *testing.T) {
	previousState := calibrationState
	t.Cleanup(func() { calibrationState = previousState })
	calibrationState = &calibration.State{Phase: calibration.PhaseIdle}

	path := filepath.Join(t.TempDir(), "batt.json")
	real, err := config.NewFile(path)
	if err != nil {
		t.Fatalf("NewFile: %v", err)
	}
	// The exact sequence the CLI allows: disable for an hour (upper 100, saved limit 80),
	// then a 90-point sailing delta (the handler floor check passes: 100-90 = 10).
	real.SetLimits(100, 10)
	real.SetDisableTimer(time.Now().Add(-time.Minute), 80)

	if !restoreDisabledLimit(real, time.Now()) {
		t.Fatal("elapsed disable timer was not restored")
	}
	if real.UpperLimit() != 80 {
		t.Fatalf("upper limit = %d, want 80", real.UpperLimit())
	}
	if real.LowerLimit() != 10 {
		t.Fatalf("lower limit = %d, want 10 (delta clamped to limit-10)", real.LowerLimit())
	}
	if !real.DisableUntil().IsZero() {
		t.Fatal("disable timer was not cleared")
	}
}
