package daemon

import (
	"fmt"
	"net/http/httptest"
	"path/filepath"
	"strings"
	"testing"
	"time"

	"github.com/charlie0129/batt/pkg/calibration"
	"github.com/charlie0129/batt/pkg/compatibility"
	"github.com/charlie0129/batt/pkg/config"
)

func TestGardenHeatHysteresis(t *testing.T) {
	now := time.Unix(1000, 0)
	held, until := heatDecision(true, false, 36, 35, now, time.Time{})
	if !held || !until.Equal(now.Add(5*time.Minute)) {
		t.Fatal("must pause immediately at threshold")
	}
	held, _ = heatDecision(true, held, 30, 35, now.Add(time.Minute), until)
	if !held {
		t.Fatal("must stay paused for five minutes")
	}
	held, _ = heatDecision(true, held, 30, 35, now.Add(6*time.Minute), until)
	if held {
		t.Fatal("must resume after cooling and hold time")
	}
	held, until = heatDecision(true, true, 37, 35, now.Add(6*time.Minute), until)
	if !held || until.Before(now.Add(10*time.Minute)) {
		t.Fatal("hot battery must extend hold")
	}
	held, _ = heatDecision(false, true, 37, 35, now, until)
	if held {
		t.Fatal("disabling feature must release heat latch")
	}
}

func setupGardenTest(t *testing.T) (*int, *int, *int) {
	t.Helper()
	oldPlugged, oldMaintain := gardenPluggedIn, gardenMaintain
	oldGarden, oldPath, oldTemp := garden, gardenPath, gardenTemperature
	oldConf, oldCaps, oldCal := conf, capabilities, calibrationState
	oldCurrent, oldDisable, oldEnable := smcGetBatteryCharge, smcDisableAdapter, smcEnableAdapter
	oldDisableCharging, oldEnableCharging, oldCharging := smcDisableCharging, smcEnableCharging, smcIsChargingEnabled
	t.Cleanup(func() {
		gardenPluggedIn, gardenMaintain = oldPlugged, oldMaintain
		garden, gardenPath, gardenTemperature = oldGarden, oldPath, oldTemp
		conf, capabilities, calibrationState = oldConf, oldCaps, oldCal
		smcGetBatteryCharge, smcDisableAdapter, smcEnableAdapter = oldCurrent, oldDisable, oldEnable
		smcDisableCharging, smcEnableCharging, smcIsChargingEnabled = oldDisableCharging, oldEnableCharging, oldCharging
	})
	garden = GardenCare{Version: 1, MaxTemperature: 35}
	gardenMaintain = func() bool { return true }
	gardenPath = ""
	gardenPluggedIn = func() (bool, error) { return true, nil }
	conf = &mockConf{upper: 80, lower: 75}
	capabilities = compatibility.Capabilities{ChargingControl: true, ChargeControlMode: compatibility.ChargeControlLegacy, AdapterControl: true}
	calibrationState = &calibration.State{Phase: calibration.PhaseIdle}
	current, disabled, enabled := 80, 0, 0
	smcGetBatteryCharge = func() (int, error) { return current, nil }
	smcDisableAdapter = func() error { disabled++; return nil }
	smcEnableAdapter = func() error { enabled++; return nil }
	smcDisableCharging = func() error { return nil }
	smcEnableCharging = func() error { return nil }
	smcIsChargingEnabled = func() (bool, error) { return false, nil }
	gardenTemperature = func() (float64, error) { return 30, nil }
	return &current, &disabled, &enabled
}
func TestGardenDischargeRestoresAtTarget(t *testing.T) {
	current, disabled, enabled := setupGardenTest(t)
	*current = 90
	garden.DischargeTarget = 80
	applyGardenCare()
	if *disabled != 1 || !garden.OwnsAdapter {
		t.Fatal("must use battery above target")
	}
	*current = 80
	applyGardenCare()
	if *enabled != 1 || garden.OwnsAdapter || garden.DischargeTarget != 0 {
		t.Fatal("must restore adapter at target")
	}
}
func TestGardenAutomaticDischarge(t *testing.T) {
	current, disabled, enabled := setupGardenTest(t)
	*current = 90
	garden.AutomaticDischarge = true
	applyGardenCare()
	if *disabled != 1 {
		t.Fatal("automatic discharge did not start")
	}
	*current = 79
	applyGardenCare()
	if *enabled != 1 {
		t.Fatal("automatic discharge did not stop")
	}
}
func TestGardenHeatRestoresAdapterAndBlocksCharge(t *testing.T) {
	_, _, enabled := setupGardenTest(t)
	garden.HeatEnabled = true
	garden.OwnsAdapter = true
	garden.DischargeTarget = 50
	gardenTemperature = func() (float64, error) { return 40, nil }
	if !applyGardenCare() || *enabled != 1 || !garden.HeatHeld {
		t.Fatal("heat must restore adapter before holding charging")
	}
}
func TestGardenTemperatureFailurePauses(t *testing.T) {
	setupGardenTest(t)
	garden.HeatEnabled = true
	gardenTemperature = func() (float64, error) { return 0, fmt.Errorf("sensor unavailable") }
	if !applyGardenCare() || !garden.HeatHeld || garden.LastError == "" {
		t.Fatal("sensor failure must fail closed")
	}
}
func TestGardenTopUpHoldsUntilUnplugged(t *testing.T) {
	current, _, _ := setupGardenTest(t)
	*current = 100
	garden.TopUp = true
	garden.RestoreLimit = 65
	conf.SetUpperLimit(100)
	old := gardenPluggedIn
	t.Cleanup(func() { gardenPluggedIn = old })
	connected := true
	gardenPluggedIn = func() (bool, error) { return connected, nil }
	applyGardenCare()
	if !garden.TopUp || conf.UpperLimit() != 100 {
		t.Fatal("Top Up must hold at 100% while connected")
	}
	connected = false
	applyGardenCare()
	if garden.TopUp || conf.UpperLimit() != 65 {
		t.Fatal("unplugging must restore the saved limit")
	}
}

// A Top Up saved by an older helper (or a hand-edited garden.json) has no valid RestoreLimit.
// Unplugging used to pass 0 to SetUpperLimit, which panics inside the maintain loop.
func TestGardenTopUpWithCorruptRestoreLimitDoesNotPanic(t *testing.T) {
	current, _, _ := setupGardenTest(t)
	*current = 100
	garden.TopUp = true
	garden.RestoreLimit = 0
	conf.SetUpperLimit(100)
	old := gardenPluggedIn
	t.Cleanup(func() { gardenPluggedIn = old })
	gardenPluggedIn = func() (bool, error) { return false, nil }
	applyGardenCare()
	if garden.TopUp || conf.UpperLimit() != 80 || conf.LowerLimit() > 80 {
		t.Fatalf("corrupt restore limit must fall back to 80%%, got %d/%d", conf.UpperLimit(), conf.LowerLimit())
	}
}

func TestGardenCalibrationTakesPriority(t *testing.T) {
	_, disabled, _ := setupGardenTest(t)
	garden.AutomaticDischarge = true
	garden.HeatEnabled = true
	calibrationState.Phase = calibration.PhaseCharge
	if applyGardenCare() || *disabled != 0 {
		t.Fatal("care policy must not interfere with calibration")
	}
}
func TestGardenRejectsInvalidAndUnsupportedRequests(t *testing.T) {
	setupGardenTest(t)
	router := setupRoutes()
	for _, body := range []string{`{"maxTemperature":99}`, `{"action":"discharge","target":1}`, `{"action":"unknown"}`} {
		request := httptest.NewRequest("PUT", "/garden", strings.NewReader(body))
		request.Header.Set("Content-Type", "application/json")
		response := httptest.NewRecorder()
		router.ServeHTTP(response, request)
		if response.Code < 400 {
			t.Fatalf("invalid request accepted: %s", body)
		}
	}
	capabilities.ChargeControlMode = compatibility.ChargeControlFirmware
	request := httptest.NewRequest("PUT", "/garden", strings.NewReader(`{"heatEnabled":true}`))
	request.Header.Set("Content-Type", "application/json")
	response := httptest.NewRecorder()
	router.ServeHTTP(response, request)
	if response.Code != 409 || garden.HeatEnabled {
		t.Fatal("unsupported heat control must be rejected without changing state")
	}
}
func TestGardenDischargeSleepRestoresSnapshot(t *testing.T) {
	current, _, _ := setupGardenTest(t)
	oldRead, oldWrite := readGardenSleep, writeGardenSleep
	t.Cleanup(func() { readGardenSleep, writeGardenSleep = oldRead, oldWrite })
	writes := []int{}
	readGardenSleep = func() (int, error) { return 0, nil }
	writeGardenSleep = func(value int) error { writes = append(writes, value); return nil }
	garden.KeepAwakeDuringDischarge = true
	garden.DischargeTarget = 80
	*current = 90
	applyGardenCare()
	if garden.SleepSnapshot == nil || len(writes) != 1 || writes[0] != 1 {
		t.Fatal("must snapshot sleep policy before disabling it")
	}
	*current = 80
	applyGardenCare()
	if garden.SleepSnapshot != nil || writes[len(writes)-1] != 0 {
		t.Fatal("must restore original sleep policy after reaching target")
	}
}
func TestGardenFailedSleepRestoreKeepsSnapshot(t *testing.T) {
	setupGardenTest(t)
	previous := 1
	garden.SleepSnapshot = &previous
	oldWrite := writeGardenSleep
	t.Cleanup(func() { writeGardenSleep = oldWrite })
	writeGardenSleep = func(value int) error { return fmt.Errorf("injected failure") }
	if gardenDischargeSleep(false) == nil || garden.SleepSnapshot == nil {
		t.Fatal("failed restore must retain snapshot for retry")
	}
}

func gardenRequest(t *testing.T, body string) int {
	t.Helper()
	request := httptest.NewRequest("PUT", "/garden", strings.NewReader(body))
	request.Header.Set("Content-Type", "application/json")
	response := httptest.NewRecorder()
	setupRoutes().ServeHTTP(response, request)
	return response.Code
}
func TestGardenTopUpRestoresAdapterFromDischarge(t *testing.T) {
	setupGardenTest(t)
	garden.OwnsAdapter = true
	garden.DischargeTarget = 60
	if code := gardenRequest(t, `{"action":"topup"}`); code != 200 {
		t.Fatalf("HTTP %d", code)
	}
	applyGardenCare()
	if !garden.TopUp || garden.OwnsAdapter || conf.UpperLimit() != 100 {
		t.Fatal("Top Up cancelled itself during discharge transition")
	}
}
func TestGardenUnplugReleasesDischargeAndSleep(t *testing.T) {
	current, _, enabled := setupGardenTest(t)
	*current = 90
	garden.OwnsAdapter = true
	garden.DischargeTarget = 60
	snapshot := 0
	garden.SleepSnapshot = &snapshot
	oldWrite := writeGardenSleep
	t.Cleanup(func() { writeGardenSleep = oldWrite })
	restored := false
	writeGardenSleep = func(value int) error { restored = value == 0; return nil }
	gardenPluggedIn = func() (bool, error) { return false, nil }
	applyGardenCare()
	if *enabled != 1 || garden.OwnsAdapter || garden.DischargeTarget != 0 || !restored {
		t.Fatal("unplug must release adapter control and sleep hold")
	}
}
func TestGardenAtomicTargetClampsSailing(t *testing.T) {
	setupGardenTest(t)
	if code := gardenRequest(t, `{"action":"target","target":20}`); code != 200 {
		t.Fatalf("HTTP %d", code)
	}
	if conf.UpperLimit() != 20 || conf.LowerLimit() != 20 {
		t.Fatal("sailing must never start below 20%")
	}
}

func TestGardenTargetAtFloorWithRealConfig(t *testing.T) {
	setupGardenTest(t)
	// The real config validates that lower < upper; setting 20/20 through two calls panics
	// and used to leave the daemon's maintenance mutexes locked forever.
	realConf, err := config.NewFile(filepath.Join(t.TempDir(), "batt.json"))
	if err != nil {
		t.Fatal(err)
	}
	oldConf := conf
	conf = realConf
	t.Cleanup(func() { conf = oldConf })
	realConf.SetLimits(80, 75)
	if code := gardenRequest(t, `{"action":"target","target":20}`); code != 200 {
		t.Fatalf("HTTP %d", code)
	}
	if realConf.UpperLimit() != 20 || realConf.LowerLimit() != 20 {
		t.Fatalf("limits = %d/%d, want 20/20", realConf.UpperLimit(), realConf.LowerLimit())
	}
	// Lowering both limits from a wide sailing band must also be atomic.
	if code := gardenRequest(t, `{"action":"target","target":30}`); code != 200 {
		t.Fatalf("HTTP %d", code)
	}
	if realConf.UpperLimit() != 30 || realConf.LowerLimit() != 30 {
		t.Fatalf("limits = %d/%d, want 30/30", realConf.UpperLimit(), realConf.LowerLimit())
	}
}
func TestGardenDischargeAboveCurrentSetsChargeTarget(t *testing.T) {
	current, _, _ := setupGardenTest(t)
	*current = 50
	if code := gardenRequest(t, `{"action":"target","target":80,"discharge":true}`); code != 200 {
		t.Fatalf("HTTP %d", code)
	}
	if garden.DischargeTarget != 0 || conf.UpperLimit() != 80 {
		t.Fatal("scheduled Discharge To above current level should charge toward the target")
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

func TestGardenTargetDuringTopUpPreservesSailingWidth(t *testing.T) {
	setupGardenTest(t)
	garden.TopUp = true
	garden.RestoreLimit = 80
	conf.SetUpperLimit(100)
	if code := gardenRequest(t, `{"action":"target","target":65}`); code != 200 {
		t.Fatalf("HTTP %d", code)
	}
	if conf.UpperLimit() != 65 || conf.LowerLimit() != 60 || garden.TopUp {
		t.Fatal("ending Top Up with a new target must preserve the original sailing width")
	}
}

func TestDisablingChargeSleepPreventionReleasesAssertion(t *testing.T) {
	setupGardenTest(t)
	capabilities.SleepHooks = true
	old := releaseChargeSleep
	t.Cleanup(func() { releaseChargeSleep = old })
	calls := 0
	releaseChargeSleep = func() error { calls++; return nil }
	request := httptest.NewRequest("PUT", "/prevent-system-sleep", strings.NewReader("false"))
	request.Header.Set("Content-Type", "application/json")
	response := httptest.NewRecorder()
	setupRoutes().ServeHTTP(response, request)
	if response.Code != 201 || calls != 1 {
		t.Fatalf("HTTP %d, assertion releases %d", response.Code, calls)
	}
}
func TestSleepAssertionReleaseFailureIsReported(t *testing.T) {
	setupGardenTest(t)
	capabilities.SleepHooks = true
	old := releaseChargeSleep
	t.Cleanup(func() { releaseChargeSleep = old })
	releaseChargeSleep = func() error { return fmt.Errorf("injected IOPM error") }
	request := httptest.NewRequest("PUT", "/prevent-system-sleep", strings.NewReader("false"))
	request.Header.Set("Content-Type", "application/json")
	response := httptest.NewRecorder()
	setupRoutes().ServeHTTP(response, request)
	if response.Code != 503 {
		t.Fatalf("release failure reported as HTTP %d", response.Code)
	}
}
