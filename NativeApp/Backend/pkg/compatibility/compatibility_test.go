package compatibility

import (
	"encoding/json"
	"strings"
	"testing"
)

func TestPermissiveFallbackPreservesHistoricalAccess(t *testing.T) {
	got := Permissive()
	if !got.ChargingControl || !got.SleepHooks || !got.MagSafeLED || !got.AdapterControl || !got.Calibration {
		t.Fatalf("Permissive() = %#v, want every legacy feature enabled", got)
	}
	if got.ChargeControlMode != ChargeControlLegacy {
		t.Fatalf("Permissive().ChargeControlMode = %q, want %q", got.ChargeControlMode, ChargeControlLegacy)
	}
}

func TestSupportsMapsEveryDocumentedFeature(t *testing.T) {
	supported := Capabilities{ChargingControl: true, SleepHooks: true, MagSafeLED: true, AdapterControl: true, Calibration: true}
	for _, feature := range []Feature{FeatureChargingControl, FeatureSleepHooks, FeatureMagSafeLED, FeatureAdapterControl, FeatureCalibration} {
		if !supported.Supports(feature) {
			t.Fatalf("supported Capabilities rejected %q", feature)
		}
	}
	unsupported := Capabilities{}
	for _, feature := range []Feature{FeatureChargingControl, FeatureSleepHooks, FeatureMagSafeLED, FeatureAdapterControl, FeatureCalibration} {
		if unsupported.Supports(feature) {
			t.Fatalf("empty Capabilities accepted %q", feature)
		}
	}
	if !unsupported.Supports(Feature("future feature")) {
		t.Fatal("unknown future features must remain permissive for forward compatibility")
	}
}

func TestCapabilitiesJSONContract(t *testing.T) {
	body, err := json.Marshal(Capabilities{ChargingControl: true, ChargeControlMode: ChargeControlFirmware, SleepHooks: true, MagSafeLED: false, AdapterControl: true, Calibration: false})
	if err != nil {
		t.Fatal(err)
	}
	for _, fragment := range []string{`"chargingControl":true`, `"chargeControlMode":"firmware"`, `"sleepHooks":true`, `"magSafeLED":false`, `"adapterControl":true`, `"calibration":false`} {
		if !strings.Contains(string(body), fragment) {
			t.Fatalf("JSON %s missing %s", body, fragment)
		}
	}
}
