package daemon

import (
	"fmt"
	"net/http/httptest"
	"path/filepath"
	"strings"
	"testing"
	"time"

	"github.com/charlie0129/batt/pkg/apierror"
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
	if garden.LastError != apierror.CodeTemperatureReadFailed {
		t.Fatalf("sensor failure code = %q, want %q", garden.LastError, apierror.CodeTemperatureReadFailed)
	}
	if strings.Contains(string(garden.LastError), "sensor unavailable") {
		t.Fatalf("raw sensor diagnostic leaked into persisted care state: %q", garden.LastError)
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

func TestGardenPowerErrorsUseTypedEnvelope(t *testing.T) {
	router := setupRoutes()

	request := httptest.NewRequest("PUT", "/garden/power", strings.NewReader(`not-json`))
	request.Header.Set("Content-Type", "application/json")
	response := httptest.NewRecorder()
	router.ServeHTTP(response, request)
	typed, ok := apierror.Decode(response.Body.Bytes())
	if !ok || typed.Code != apierror.CodeInvalidJSON {
		t.Fatalf("invalid JSON code = %+v, ok=%v; body %s", typed, ok, response.Body.String())
	}

	oldCommand, oldCaps := gardenPowerCommand, powerCapsCached
	t.Cleanup(func() { gardenPowerCommand, powerCapsCached = oldCommand, oldCaps })
	powerCapsCached = nil
	gardenPowerCommand = func(args ...string) ([]byte, error) {
		if strings.Join(args, " ") != "-g cap" {
			t.Fatalf("power mode validation reached pmset write path: %v", args)
		}
		return []byte("lowpowermode"), nil
	}
	request = httptest.NewRequest("PUT", "/garden/power", strings.NewReader(`{"source":"invalid","mode":"low"}`))
	request.Header.Set("Content-Type", "application/json")
	response = httptest.NewRecorder()
	router.ServeHTTP(response, request)
	typed, ok = apierror.Decode(response.Body.Bytes())
	if !ok || typed.Code != apierror.CodeInvalidPowerSource {
		t.Fatalf("invalid power source code = %+v, ok=%v; body %s", typed, ok, response.Body.String())
	}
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
