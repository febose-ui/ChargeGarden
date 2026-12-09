package daemon

import (
	"net/http/httptest"
	"strings"
	"testing"

	"github.com/charlie0129/batt/pkg/calibration"
	"github.com/charlie0129/batt/pkg/compatibility"
)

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

func gardenRequest(t *testing.T, body string) int {
	t.Helper()
	request := httptest.NewRequest("PUT", "/garden", strings.NewReader(body))
	request.Header.Set("Content-Type", "application/json")
	response := httptest.NewRecorder()
	setupRoutes().ServeHTTP(response, request)
	return response.Code
}
