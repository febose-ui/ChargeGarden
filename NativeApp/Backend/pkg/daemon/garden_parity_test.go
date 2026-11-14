package daemon

import (
	"github.com/charlie0129/batt/pkg/calibration"
	"strings"
	"testing"
	"time"
)

func TestEnergyPlistMeasurements(t *testing.T) {
	fixture := `<?xml version="1.0"?><plist version="1.0"><dict><key>processes</key><array><dict><key>pid</key><integer>42</integer><key>name</key><string>Editor</string><key>energy_impact_per_s</key><real>12.5</real></dict><dict><key>pid</key><integer>8</integer><key>name</key><string>Idle</string><key>energy_impact</key><real>0.1</real></dict></array></dict></plist>`
	got, err := parseEnergyProcesses([]byte(fixture + "\x00ignored next sample"))
	if err != nil || len(got) != 2 {
		t.Fatalf("measurement parse: %v, %v", got, err)
	}
	if got[0].PID != 42 || got[0].Name != "Editor" || got[0].Impact != 12.5 {
		t.Fatal("must preserve measured impact, not substitute CPU use")
	}
}
func TestEnergyRejectsMissingMeasurements(t *testing.T) {
	for _, fixture := range []string{`<plist><dict><key>processes</key><array/></dict></plist>`, `not XML`, `<plist><dict><key>pid</key><integer>1</integer></dict></plist>`} {
		if _, err := parseEnergyProcesses([]byte(fixture)); err == nil {
			t.Fatalf("expected explicit unavailable measurement for %s", fixture)
		}
	}
}
func TestPowerModeCommandWhitelist(t *testing.T) {
	tests := []struct {
		source, mode string
		high         bool
		want         string
	}{
		{"battery", "high", true, "-b powermode 2"}, {"adapter", "low", true, "-c powermode 1"}, {"both", "automatic", true, "-a powermode 0"}, {"both", "low", false, "-a lowpowermode 1"},
	}
	for _, test := range tests {
		got, err := powerArguments(test.source, test.mode, test.high)
		if err != nil || strings.Join(got, " ") != test.want {
			t.Fatalf("%+v => %v %v", test, got, err)
		}
	}
	for _, bad := range [][2]string{{"battery; touch /tmp/x", "low"}, {"both", "high; reboot"}, {"both", "high"}} {
		if _, err := powerArguments(bad[0], bad[1], false); err == nil {
			t.Fatal("unvalidated mode or unsupported high power accepted")
		}
	}
}
func TestManualSleepEscapeConditions(t *testing.T) {
	now := time.Now()
	tests := []struct {
		name              string
		enabled           bool
		percent           int
		onUnplug, plugged bool
		until             time.Time
		want              bool
	}{
		{"connected", true, 80, true, true, time.Time{}, true}, {"battery cutoff", true, 20, false, false, time.Time{}, false}, {"unplug", true, 80, true, false, time.Time{}, false}, {"expiry", true, 80, false, false, now.Add(-time.Second), false}, {"future deadline", true, 80, false, false, now.Add(time.Hour), true}, {"disabled", false, 80, false, false, time.Time{}, false},
	}
	for _, test := range tests {
		t.Run(test.name, func(t *testing.T) {
			if got := manualSleepContinues(test.enabled, test.percent, 20, test.onUnplug, test.plugged, now, test.until); got != test.want {
				t.Fatalf("got %v want %v", got, test.want)
			}
		})
	}
}
func TestHeatMinimumResumeWindow(t *testing.T) {
	now := time.Now()
	held, until := heatDecision(true, true, 30, 35, now, now.Add(-time.Second))
	if held || !until.Equal(now.Add(5*time.Minute)) {
		t.Fatal("cool battery resumes for at least five minutes")
	}
	held, _ = heatDecision(true, false, 40, 35, now.Add(time.Minute), until)
	if held {
		t.Fatal("resume window must prevent rapid charge toggling")
	}
	held, _ = heatDecision(true, false, 40, 35, now.Add(6*time.Minute), until)
	if !held {
		t.Fatal("heat must pause again after the minimum resume window")
	}
}
func TestCalibrationWaitsForRealFullCharge(t *testing.T) {
	setupGardenTest(t)
	stubCalibrationSleep(t)
	oldFull := calibrationBatteryFull
	t.Cleanup(func() { calibrationBatteryFull = oldFull })
	full := false
	calibrationBatteryFull = func() bool { return full }
	calibrationState = &calibration.State{Phase: calibration.PhaseInitialCharge, SnapshotUpperLimit: 80, SnapshotLowerLimit: 75, Threshold: 10, HoldMinutes: 0}
	applyCalibrationWithinLoop(100)
	if calibrationState.Phase != calibration.PhaseInitialCharge {
		t.Fatal("rounded 100% must not end initial saturation phase")
	}
	full = true
	applyCalibrationWithinLoop(100)
	if calibrationState.Phase != calibration.PhaseDischarge {
		t.Fatal("full saturation must advance to discharge")
	}
	applyCalibrationWithinLoop(10)
	if calibrationState.Phase != calibration.PhaseCharge {
		t.Fatal("threshold must advance to second full charge")
	}
	applyCalibrationWithinLoop(100)
	if calibrationState.Phase != calibration.PhasePostHold {
		t.Fatal("default cycle must skip fixed full-charge hold")
	}
	applyCalibrationWithinLoop(80)
	applyCalibrationWithinLoop(80)
	if calibrationState.Phase != calibration.PhaseIdle {
		t.Fatal("cycle must return to the original target")
	}
}
func TestMacOSOverrideRejectsModeChange(t *testing.T) {
	setupGardenTest(t)
	previous := gardenSystemOverride
	t.Cleanup(func() { gardenSystemOverride = previous })
	gardenSystemOverride = func() bool { return true }
	if err := cancelCalibration(); err == nil {
		t.Fatal("macOS calibration must not be interrupted")
	}
	if !maintainLoopInner(true) {
		t.Fatal("maintain loop must yield to macOS override")
	}
}
func TestSailingRangeAndReconnection(t *testing.T) {
	session := sailingSession{}
	if !session.hold(77, 70, 80, true) {
		t.Fatal("connecting inside the sailing range must pause")
	}
	if session.hold(70, 70, 80, true) {
		t.Fatal("reaching the lower boundary must begin a charge session")
	}
	if session.hold(77, 70, 80, true) {
		t.Fatal("active charging must continue to the upper target")
	}
	session.hold(80, 70, 80, true)
	if !session.hold(77, 70, 80, true) {
		t.Fatal("after reaching target, small drops must sail without recharging")
	}
	session.hold(74, 70, 80, false)
	if !session.hold(74, 70, 80, true) {
		t.Fatal("briefly unplugging must not reset sailing to charge")
	}
	if session.hold(19, 15, 80, true) {
		t.Fatal("sailing must not block charging below 20%")
	}
}
