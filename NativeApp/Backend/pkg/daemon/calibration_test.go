package daemon

import (
	"encoding/json"
	"github.com/charlie0129/batt/pkg/calibration"
	"github.com/charlie0129/batt/pkg/compatibility"
	"github.com/charlie0129/batt/pkg/config"
	"github.com/sirupsen/logrus"
	"net/http"
	"net/http/httptest"
	"path/filepath"
	"strings"
	"testing"
	"time"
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
