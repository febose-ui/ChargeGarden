package daemon

import (
	"encoding/json"
	"net/http"
	"net/http/httptest"
	"path/filepath"
	"strings"
	"testing"
	"time"

	"github.com/charlie0129/gosmc"
	"github.com/sirupsen/logrus"

	"github.com/charlie0129/batt/pkg/calibration"
	"github.com/charlie0129/batt/pkg/compatibility"
	"github.com/charlie0129/batt/pkg/config"
	"github.com/charlie0129/batt/pkg/smc"
)

// NOTE: These tests are simplified and mock minimal parts; smcConn and conf must be
// initialized externally for full integration. Here we focus on state transitions logic.

// mockConf implements the subset of Config used in calibration for test.
type mockConf struct {
	upper               int
	lower               int
	disableUntil        time.Time
	preDisableLimit     int
	adapterDisableUntil time.Time
}

func (m *mockConf) UpperLimit() int               { return m.upper }
func (m *mockConf) LowerLimit() int               { return m.lower }
func (m *mockConf) PreventIdleSleep() bool        { return false }
func (m *mockConf) DisableChargingPreSleep() bool { return false }
func (m *mockConf) PreventSystemSleep() bool      { return false }
func (m *mockConf) AllowNonRootAccess() bool      { return false }
func (m *mockConf) ControlMagSafeLED() config.ControlMagSafeMode {
	return config.ControlMagSafeModeDisabled
}
func (m *mockConf) CalibrationDischargeThreshold() int             { return 15 }
func (m *mockConf) CalibrationHoldDurationMinutes() int            { return 1 }
func (m *mockConf) SetCalibrationDischargeThreshold(int)           {}
func (m *mockConf) SetCalibrationHoldDurationMinutes(int)          {}
func (m *mockConf) SetLimits(upper, lower int)                     { m.upper, m.lower = upper, lower }
func (m *mockConf) SetUpperLimit(i int)                            { m.upper = i }
func (m *mockConf) SetLowerLimit(i int)                            { m.lower = i }
func (m *mockConf) SetPreventIdleSleep(bool)                       {}
func (m *mockConf) SetDisableChargingPreSleep(bool)                {}
func (m *mockConf) SetPreventSystemSleep(bool)                     {}
func (m *mockConf) SetAllowNonRootAccess(bool)                     {}
func (m *mockConf) SetControlMagSafeLED(config.ControlMagSafeMode) {}
func (m *mockConf) LogrusFields() logrus.Fields                    { return logrus.Fields{} }
func (m *mockConf) Load() error                                    { return nil }
func (m *mockConf) Save() error                                    { return nil }
func (m *mockConf) Cron() string                                   { return "" }
func (m *mockConf) SetCron(string)                                 {}
func (m *mockConf) DisableUntil() time.Time                        { return m.disableUntil }
func (m *mockConf) PreDisableLimit() int                           { return m.preDisableLimit }
func (m *mockConf) SetDisableTimer(until time.Time, prevLimit int) {
	m.disableUntil = until
	m.preDisableLimit = prevLimit
}
func (m *mockConf) ClearDisableTimer() {
	m.disableUntil = time.Time{}
	m.preDisableLimit = 0
}
func (m *mockConf) AdapterDisableUntil() time.Time { return m.adapterDisableUntil }
func (m *mockConf) SetAdapterDisableTimer(until time.Time) {
	m.adapterDisableUntil = until
}
func (m *mockConf) ClearAdapterDisableTimer() { m.adapterDisableUntil = time.Time{} }

// Fake smcConn implementation.
type fakeSMC struct {
	charge   int
	charging bool
	adapter  bool
}

func newFakeSMC(c, ch int, adapter bool) *fakeSMC {
	return &fakeSMC{charge: c, charging: ch != 0, adapter: adapter}
}

func (f *fakeSMC) inject() {
	calibrationBatteryFull = func() bool { return f.charge >= 100 && !f.charging }
	smcGetBatteryCharge = func() (int, error) { return f.charge, nil }
	smcIsChargingEnabled = func() (bool, error) { return f.charging, nil }
	smcEnableCharging = func() error { f.charging = true; return nil }
	smcDisableCharging = func() error { f.charging = false; return nil }
	smcIsAdapterEnabled = func() (bool, error) { return f.adapter, nil }
	smcEnableAdapter = func() error { f.adapter = true; return nil }
	smcDisableAdapter = func() error { f.adapter = false; return nil }
	smcIsPluggedIn = func() (bool, error) { return f.adapter, nil }
}

type calibrationSleepCalls struct {
	prevent int
	allow   int
}

func stubCalibrationSleep(t *testing.T) *calibrationSleepCalls {
	t.Helper()
	previousPrevent, previousAllow := preventCalibrationSleep, allowCalibrationSleep
	t.Cleanup(func() {
		preventCalibrationSleep, allowCalibrationSleep = previousPrevent, previousAllow
	})
	calls := &calibrationSleepCalls{}
	preventCalibrationSleep = func() error {
		calls.prevent++
		return nil
	}
	allowCalibrationSleep = func() error {
		calls.allow++
		return nil
	}
	return calls
}

func TestStartCalibrationRejectsTemporaryDisable(t *testing.T) {
	previousConf, previousState, previousStatePath := conf, calibrationState, calibrationStatePath
	t.Cleanup(func() {
		conf, calibrationState, calibrationStatePath = previousConf, previousState, previousStatePath
	})

	sleepCalls := stubCalibrationSleep(t)
	conf = &mockConf{
		upper:           100,
		lower:           78,
		disableUntil:    time.Now().Add(time.Hour),
		preDisableLimit: 80,
	}
	calibrationState = &calibration.State{Phase: calibration.PhaseIdle}
	calibrationStatePath = ""

	if err := startCalibration(15, 10); err != ErrTemporaryDisableInProgress {
		t.Fatalf("startCalibration() error = %v, want %v", err, ErrTemporaryDisableInProgress)
	}
	if calibrationState.Phase != calibration.PhaseIdle {
		t.Fatalf("phase = %s, want idle", calibrationState.Phase)
	}
	if sleepCalls.prevent != 0 {
		t.Fatal("rejected calibration acquired a sleep assertion")
	}
}

func TestStartCalibrationRejectsTemporaryAdapterDisable(t *testing.T) {
	previousConf, previousState, previousStatePath := conf, calibrationState, calibrationStatePath
	t.Cleanup(func() {
		conf, calibrationState, calibrationStatePath = previousConf, previousState, previousStatePath
	})

	sleepCalls := stubCalibrationSleep(t)
	conf = &mockConf{
		upper:               80,
		lower:               78,
		adapterDisableUntil: time.Now().Add(time.Hour),
	}
	calibrationState = &calibration.State{Phase: calibration.PhaseIdle}
	calibrationStatePath = ""

	if err := startCalibration(15, 10); err != ErrTemporaryAdapterDisableInProgress {
		t.Fatalf("startCalibration() error = %v, want %v", err, ErrTemporaryAdapterDisableInProgress)
	}
	if sleepCalls.prevent != 0 {
		t.Fatal("rejected calibration acquired a sleep assertion")
	}
}

func TestCalibrationTimesOutWhenFullChargeCannotBeConfirmed(t *testing.T) {
	oldConf, oldState, oldPath := conf, calibrationState, calibrationStatePath
	oldFull := calibrationBatteryFull
	t.Cleanup(func() {
		conf, calibrationState, calibrationStatePath = oldConf, oldState, oldPath
		calibrationBatteryFull = oldFull
	})
	stubCalibrationSleep(t)
	fake := newFakeSMC(100, 1, true) // rounded 100% but still charging: FullCharged is unavailable
	fake.inject()
	conf = &mockConf{upper: 80, lower: 75}
	calibrationStatePath = ""
	if err := startCalibration(10, 0); err != nil {
		t.Fatal(err)
	}
	calibrationState.FullReachedAt = time.Now().Add(-time.Hour)
	applyCalibrationWithinLoop(100)
	if calibrationState.Phase != calibration.PhaseError || calibrationState.LastError == "" {
		t.Fatal("calibration stuck at an unconfirmable full charge must enter the error phase")
	}
}

// TestCalibrationFlow simulates the main phase transitions.
func TestCalibrationFlow(t *testing.T) {
	sleepCalls := stubCalibrationSleep(t)
	// Inject mocks
	fake := newFakeSMC(40, 0, true)
	fake.inject()
	conf = &mockConf{upper: 80, lower: 78}
	calibrationStatePath = "" // disable persistence

	if err := startCalibration(15, 1); err != nil {
		t.Fatalf("startCalibration failed: %v", err)
	}
	if calibrationState.Phase != calibration.PhaseInitialCharge {
		t.Fatalf("expected initial full charge, got %s", calibrationState.Phase)
	}
	fake.charge = 100
	fake.charging = false
	applyCalibrationWithinLoop(100)
	if calibrationState.Phase != calibration.PhaseDischarge {
		t.Fatal("full initial charge must precede discharge")
	}
	if err := pauseCalibration(); err != nil {
		t.Fatal(err)
	}
	if sleepCalls.allow != 0 {
		t.Fatal("pausing calibration released its sleep assertion")
	}
	if err := resumeCalibration(); err != nil {
		t.Fatal(err)
	}

	// Move charge below threshold to trigger charging phase
	fake.charge = 14
	applyCalibrationWithinLoop(fake.charge)
	if calibrationState.Phase != calibration.PhaseCharge {
		t.Fatalf("expected charge phase, got %s", calibrationState.Phase)
	}
	if !fake.charging {
		t.Fatalf("expected charging enabled")
	}
	// In current implementation, we enable adapter to allow charging to full
	if !fake.adapter {
		t.Fatalf("expected adapter enabled")
	}

	// Simulate a fully saturated battery, not only a rounded percentage.
	fake.charge = 100
	fake.charging = false
	applyCalibrationWithinLoop(fake.charge)
	if calibrationState.Phase != calibration.PhaseHold {
		t.Fatalf("expected hold phase, got %s", calibrationState.Phase)
	}
	if calibrationState.HoldEndTime.IsZero() {
		t.Fatalf("HoldEndTime should be set")
	}

	// Fast-forward hold period
	calibrationState.HoldEndTime = time.Now().Add(-time.Second)
	applyCalibrationWithinLoop(fake.charge)
	if calibrationState.Phase != calibration.PhasePostHold {
		t.Fatalf("expected post-hold discharge phase, got %s", calibrationState.Phase)
	}

	// Simulate discharging back down to snapshot upper limit (original upper 80)
	fake.charge = 80
	applyCalibrationWithinLoop(fake.charge)
	if calibrationState.Phase != calibration.PhaseRestore {
		t.Fatalf("expected restore phase after post-hold discharge, got %s", calibrationState.Phase)
	}

	// Perform restore
	applyCalibrationWithinLoop(fake.charge)
	if calibrationState.Phase != calibration.PhaseIdle {
		t.Fatalf("expected idle at end, got %s", calibrationState.Phase)
	}
	if sleepCalls.prevent != 1 || sleepCalls.allow != 1 {
		t.Fatalf("sleep assertion calls = prevent:%d allow:%d, want 1/1", sleepCalls.prevent, sleepCalls.allow)
	}
}

// TestCalibrationContinueAfterMacOSOverrideInterruption reproduces the edge case where a
// macOS automatic calibration (a system charging override) interrupts an internal
// calibration. While macOS owns charging the maintenance loop yields, freezing the
// internal session; a helper restart mid-override marks it paused. The "continue"
// follow-up calls startCalibration again and must not be rejected with
// ErrCalibrationInProgress, which used to be reported to the user as an error.
func TestCalibrationContinueAfterMacOSOverrideInterruption(t *testing.T) {
	tests := []struct {
		name         string
		phase        calibration.Phase
		paused       bool
		wantPhase    calibration.Phase
		wantPaused   bool
		wantCharging bool
		wantAdapter  bool
	}{
		{
			name:         "paused interrupted session resumes in charge phase",
			phase:        calibration.PhaseInitialCharge,
			paused:       true,
			wantPhase:    calibration.PhaseInitialCharge,
			wantPaused:   false,
			wantCharging: true,
			wantAdapter:  true,
		},
		{
			name:         "paused interrupted session resumes in discharge phase",
			phase:        calibration.PhaseDischarge,
			paused:       true,
			wantPhase:    calibration.PhaseDischarge,
			wantPaused:   false,
			wantCharging: false,
			wantAdapter:  false,
		},
		{
			name:         "running interrupted session is left continuing",
			phase:        calibration.PhaseDischarge,
			paused:       false,
			wantPhase:    calibration.PhaseDischarge,
			wantPaused:   false,
			wantCharging: false,
			wantAdapter:  true, // unchanged from the fixture
		},
	}

	for _, tt := range tests {
		t.Run(tt.name, func(t *testing.T) {
			previousConf, previousState, previousPath := conf, calibrationState, calibrationStatePath
			previousOverride, previousGarden, previousGardenPath := gardenSystemOverride, garden, gardenPath
			previousCaps := capabilities
			t.Cleanup(func() {
				conf, calibrationState, calibrationStatePath = previousConf, previousState, previousPath
				gardenSystemOverride, garden, gardenPath = previousOverride, previousGarden, previousGardenPath
				capabilities = previousCaps
			})

			sleepCalls := stubCalibrationSleep(t)
			fake := newFakeSMC(50, 0, true)
			fake.inject()
			conf = &mockConf{upper: 80, lower: 75}
			capabilities = compatibility.Capabilities{ChargingControl: true, ChargeControlMode: compatibility.ChargeControlLegacy, AdapterControl: true}
			calibrationStatePath = ""
			gardenPath = ""
			garden.SystemOverride = false
			garden.AfterMacOSCalibration = "continue"
			calibrationState = &calibration.State{
				Phase:              tt.phase,
				Paused:             tt.paused,
				SnapshotUpperLimit: 80,
				SnapshotLowerLimit: 75,
			}

			// macOS takes over charging: the override flag flips while the internal
			// session is still active. The maintenance loop would freeze it here.
			gardenSystemOverride = func() bool { return true }
			observeGardenSystemCalibration()
			if !garden.SystemOverride {
				t.Fatal("system override flag must be set while macOS calibrates")
			}

			// macOS calibration finishes and the "continue" follow-up arrives.
			gardenSystemOverride = func() bool { return false }
			observeGardenSystemCalibration()
			if garden.SystemOverride {
				t.Fatal("system override flag must be cleared after macOS calibration")
			}
			// The automatic "continue" follow-up must resume the interrupted session on
			// override end (it used to be dropped while the session still owned the limit).
			if calibrationState.Paused {
				t.Fatal("automatic continuation was dropped: interrupted session is still paused")
			}
			if garden.LastError != "" {
				t.Fatalf("automatic continuation reported an error: %s", garden.LastError)
			}
			// An explicit follow-up arriving afterwards is now a safe no-op, not an error.
			if err := startCalibration(10, 0); err != nil {
				t.Fatalf("continue follow-up reported an error: %v", err)
			}

			if got := calibrationState.Phase; got != tt.wantPhase {
				t.Fatalf("phase = %s, want %s", got, tt.wantPhase)
			}
			if calibrationState.Paused != tt.wantPaused {
				t.Fatalf("paused = %v, want %v", calibrationState.Paused, tt.wantPaused)
			}
			if fake.charging != tt.wantCharging {
				t.Fatalf("charging = %v, want %v", fake.charging, tt.wantCharging)
			}
			if fake.adapter != tt.wantAdapter {
				t.Fatalf("adapter = %v, want %v", fake.adapter, tt.wantAdapter)
			}
			// Resuming/continuing an existing session must not acquire a second sleep
			// assertion; the one taken when the session started is still held.
			if sleepCalls.prevent != 0 || sleepCalls.allow != 0 {
				t.Fatalf("sleep assertion calls = prevent:%d allow:%d, want 0/0", sleepCalls.prevent, sleepCalls.allow)
			}
		})
	}
}

func TestCalibrationFlowWithFirmwareChargeControl(t *testing.T) {
	sleepCalls := stubCalibrationSleep(t)
	value := func(key string, dataType gosmc.DataType, data ...byte) gosmc.Value {
		v, err := gosmc.NewValue(key, dataType, data)
		if err != nil {
			t.Fatal(err)
		}
		return v
	}
	mock := smc.NewMockValues(
		value(smc.FirmwareChargeLimitActivationKey, gosmc.TypeUInt8, 0),
		value(smc.FirmwareChargeLimitUpperKey, gosmc.TypeUInt32, 0, 0, 0, 0),
		value(smc.FirmwareChargeLimitLowerKey, gosmc.TypeUInt32, 0, 0, 0, 0),
		value(smc.AdapterKey1, gosmc.TypeUInt8, 0),
	)
	if err := mock.Open(); err != nil {
		t.Fatal(err)
	}
	t.Cleanup(func() { _ = mock.Close() })
	if _, err := mock.EnsureFirmwareChargeLimit(78, 80); err != nil {
		t.Fatal(err)
	}

	previousSMC, previousConf, previousCapabilities := smcConn, conf, capabilities
	previousState, previousStatePath := calibrationState, calibrationStatePath
	previousIsAdapter := smcIsAdapterEnabled
	previousEnableAdapter, previousDisableAdapter := smcEnableAdapter, smcDisableAdapter
	t.Cleanup(func() {
		smcConn, conf, capabilities = previousSMC, previousConf, previousCapabilities
		calibrationState, calibrationStatePath = previousState, previousStatePath
		smcIsAdapterEnabled = previousIsAdapter
		smcEnableAdapter, smcDisableAdapter = previousEnableAdapter, previousDisableAdapter
	})
	smcConn = mock
	conf = &mockConf{upper: 80, lower: 78}
	capabilities = compatibility.Capabilities{
		ChargingControl:   true,
		ChargeControlMode: compatibility.ChargeControlFirmware,
		AdapterControl:    true,
		Calibration:       true,
	}
	calibrationState = &calibration.State{Phase: calibration.PhaseIdle}
	calibrationStatePath = ""
	smcIsAdapterEnabled = func() (bool, error) { return mock.IsAdapterEnabled() }
	smcEnableAdapter = func() error { return mock.EnableAdapter() }
	smcDisableAdapter = func() error { return mock.DisableAdapter() }

	if err := startCalibration(15, 10); err != nil {
		t.Fatal(err)
	}
	oldFull := calibrationBatteryFull
	t.Cleanup(func() { calibrationBatteryFull = oldFull })
	calibrationBatteryFull = func() bool { return true }
	applyCalibrationWithinLoop(100)
	applyCalibrationWithinLoop(40)
	adapterEnabled, err := mock.IsAdapterEnabled()
	if err != nil {
		t.Fatal(err)
	}
	if adapterEnabled {
		t.Fatal("adapter should be disabled during discharge")
	}

	applyCalibrationWithinLoop(14)
	if calibrationState.Phase != calibration.PhaseCharge {
		t.Fatalf("phase = %s, want charge", calibrationState.Phase)
	}
	firmwareState, err := mock.GetFirmwareChargeLimit()
	if err != nil {
		t.Fatal(err)
	}
	if firmwareState.Active {
		t.Fatal("firmware charge limit should be inactive while charging to full")
	}

	applyCalibrationWithinLoop(100)
	calibrationState.HoldEndTime = time.Now().Add(-time.Second)
	applyCalibrationWithinLoop(100)
	applyCalibrationWithinLoop(80)
	applyCalibrationWithinLoop(80)
	if calibrationState.Phase != calibration.PhaseIdle {
		t.Fatalf("phase = %s, want idle", calibrationState.Phase)
	}
	firmwareState, err = mock.GetFirmwareChargeLimit()
	if err != nil {
		t.Fatal(err)
	}
	if !firmwareState.Active || firmwareState.Lower != 78 || firmwareState.Upper != 80 {
		t.Fatalf("firmware charge limit was not restored: %+v", firmwareState)
	}
	if sleepCalls.prevent != 1 || sleepCalls.allow != 1 {
		t.Fatalf("sleep assertion calls = prevent:%d allow:%d, want 1/1", sleepCalls.prevent, sleepCalls.allow)
	}
}

// The hold→post-hold transition disables the adapter once and only logs a failure. A single
// transient SMC write failure must not leave the session charging at 100% forever: the next
// maintain tick re-checks the adapter and re-disables it (the discharge phase's self-heal).
func TestCalibrationPostHoldReDisablesAdapter(t *testing.T) {
	stubCalibrationSleep(t)
	previousConf, previousState, previousStatePath := conf, calibrationState, calibrationStatePath
	t.Cleanup(func() { conf, calibrationState, calibrationStatePath = previousConf, previousState, previousStatePath })

	fake := newFakeSMC(100, 0, true) // adapter left enabled, as a failed transition leaves it
	fake.inject()
	conf = &mockConf{upper: 80, lower: 78}
	calibrationStatePath = "" // disable persistence
	calibrationState = &calibration.State{Phase: calibration.PhasePostHold, SnapshotUpperLimit: 80}

	applyCalibrationWithinLoop(fake.charge)
	if calibrationState.Phase != calibration.PhasePostHold {
		t.Fatalf("post-hold must continue until the battery drains to the snapshot limit, got %s", calibrationState.Phase)
	}
	if fake.adapter {
		t.Fatal("post-hold must re-disable an adapter the failed transition left enabled")
	}

	// Draining to the snapshot limit must still start the restore phase.
	fake.charge = 80
	applyCalibrationWithinLoop(fake.charge)
	if calibrationState.Phase != calibration.PhaseRestore {
		t.Fatalf("draining to the snapshot limit must start the restore phase, got %s", calibrationState.Phase)
	}
}

func TestCalibrationScheduleRejectsNoUpcomingOccurrence(t *testing.T) {
	path := filepath.Join(t.TempDir(), "batt.json")
	real, err := config.NewFile(path)
	if err != nil {
		t.Fatal(err)
	}
	const valid = "0 10 * * 0"
	real.SetCron(valid)
	if err := real.Save(); err != nil {
		t.Fatal(err)
	}
	previousConf, previousScheduler, previousHub := conf, scheduler, sseHub
	conf = real
	scheduler = NewScheduler(func() error { return nil }, nil, nil, nil)
	sseHub = nil
	t.Cleanup(func() {
		scheduler.Stop()
		conf, scheduler, sseHub = previousConf, previousScheduler, previousHub
	})
	if _, err := schedule("0 10 31 2 *"); err == nil {
		t.Fatal("an impossible calendar date was accepted")
	}
	if real.Cron() != valid {
		t.Fatal("rejecting the invalid calendar replaced the existing schedule")
	}
}

// `batt schedule show` used to reuse the mutating PUT endpoint, whose empty cron means
// "disable" — merely checking the schedule silently deleted it and stopped the scheduler.
// The read endpoint must report the saved cron and its next runs without touching anything.
func TestShowScheduleEndpointIsReadOnly(t *testing.T) {
	path := filepath.Join(t.TempDir(), "batt.json")
	real, err := config.NewFile(path)
	if err != nil {
		t.Fatalf("NewFile: %v", err)
	}
	previousConf, previousCapabilities := conf, capabilities
	t.Cleanup(func() { conf, capabilities = previousConf, previousCapabilities })
	conf = real
	capabilities = compatibility.Capabilities{Calibration: true}
	real.SetCron("0 10 * * 0")
	if err := real.Save(); err != nil {
		t.Fatal(err)
	}

	router := setupRoutes()

	response := httptest.NewRecorder()
	router.ServeHTTP(response, httptest.NewRequest(http.MethodGet, "/schedule", nil))
	if response.Code != http.StatusOK {
		t.Fatalf("GET /schedule = %d: %s", response.Code, response.Body.String())
	}
	var parsed struct {
		Cron     string      `json:"cron"`
		NextRuns []time.Time `json:"next_runs"`
	}
	if err := json.Unmarshal(response.Body.Bytes(), &parsed); err != nil {
		t.Fatalf("response is not JSON: %v", err)
	}
	if parsed.Cron != "0 10 * * 0" {
		t.Fatalf("cron = %q, want the saved expression", parsed.Cron)
	}
	if len(parsed.NextRuns) != 3 {
		t.Fatalf("next runs = %d, want 3", len(parsed.NextRuns))
	}
	for i, run := range parsed.NextRuns {
		if run.Hour() != 10 || run.Minute() != 0 || run.Weekday() != time.Sunday {
			t.Fatalf("next run %d = %s, want a Sunday 10:00 occurrence", i, run)
		}
	}
	if conf.Cron() != "0 10 * * 0" {
		t.Fatal("GET /schedule modified the saved schedule")
	}

	// A disabled schedule reports itself without error.
	real.SetCron("")
	if err := real.Save(); err != nil {
		t.Fatal(err)
	}
	response = httptest.NewRecorder()
	router.ServeHTTP(response, httptest.NewRequest(http.MethodGet, "/schedule", nil))
	if response.Code != http.StatusOK {
		t.Fatalf("GET /schedule with no schedule = %d: %s", response.Code, response.Body.String())
	}
	if !strings.Contains(response.Body.String(), `"cron": ""`) {
		t.Fatalf("disabled schedule response: %s", response.Body.String())
	}
}
