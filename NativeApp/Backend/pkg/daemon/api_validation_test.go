package daemon

import (
	"encoding/json"
	"net/http"
	"net/http/httptest"
	"strings"
	"testing"

	"github.com/charlie0129/batt/pkg/calibration"
	"github.com/charlie0129/batt/pkg/compatibility"
)

func installValidationFixture(t *testing.T) {
	t.Helper()
	previousConf, previousCapabilities := conf, capabilities
	previousState, previousStatePath := calibrationState, calibrationStatePath
	t.Cleanup(func() {
		conf, capabilities = previousConf, previousCapabilities
		calibrationState, calibrationStatePath = previousState, previousStatePath
	})
	conf = &mockConf{upper: 80, lower: 75}
	capabilities = compatibility.Capabilities{
		ChargingControl:   true,
		ChargeControlMode: compatibility.ChargeControlLegacy,
		SleepHooks:        true,
		MagSafeLED:        true,
		AdapterControl:    true,
		Calibration:       true,
	}
	calibrationState = &calibration.State{Phase: calibration.PhaseIdle}
	calibrationStatePath = ""
}

func validationRequest(method, path, body string) *httptest.ResponseRecorder {
	request := httptest.NewRequest(method, path, strings.NewReader(body))
	request.Header.Set("Content-Type", "application/json")
	response := httptest.NewRecorder()
	setupRoutes().ServeHTTP(response, request)
	return response
}

func responseErrorCode(t *testing.T, response *httptest.ResponseRecorder) string {
	t.Helper()
	var decoded struct {
		Error struct {
			Code string `json:"code"`
		} `json:"error"`
	}
	if err := json.Unmarshal(response.Body.Bytes(), &decoded); err != nil {
		t.Fatalf("error response is not typed JSON: %q (%v)", response.Body.String(), err)
	}
	return decoded.Error.Code
}

func TestDaemonAPIRejectsInvalidScalarsAndNumericRanges(t *testing.T) {
	installValidationFixture(t)
	rows := []struct {
		name, method, path, body, code string
	}{
		{"limit low", http.MethodPut, "/limit", "9", "invalid_charge_limit"},
		{"limit high", http.MethodPut, "/limit", "101", "invalid_charge_limit"},
		{"limit null", http.MethodPut, "/limit", "null", "invalid_json"},
		{"limit object", http.MethodPut, "/limit", `{"limit":80}`, "invalid_json"},
		{"limit trailing document", http.MethodPut, "/limit", "80 81", "invalid_json"},
		{"disable zero", http.MethodPut, "/disable", `"0s"`, "invalid_duration"},
		{"disable negative", http.MethodPut, "/disable", `"-1s"`, "invalid_duration"},
		{"disable malformed", http.MethodPut, "/disable", `"tomorrow"`, "invalid_duration"},
		{"adapter disable zero", http.MethodPut, "/adapter/disable", `"0s"`, "invalid_duration"},
		{"adapter disable negative", http.MethodPut, "/adapter/disable", `"-1s"`, "invalid_duration"},
		{"lower delta negative", http.MethodPut, "/lower-limit-delta", "-1", "invalid_lower_limit_delta"},
		{"lower delta leaves too little range", http.MethodPut, "/lower-limit-delta", "71", "invalid_lower_limit_delta"},
		{"boolean wrong type", http.MethodPut, "/prevent-idle-sleep", `"true"`, "invalid_json"},
		{"boolean object", http.MethodPut, "/disable-charging-pre-sleep", `{"enabled":true}`, "invalid_json"},
		{"system sleep null", http.MethodPut, "/prevent-system-sleep", "null", "invalid_json"},
		{"threshold low", http.MethodPut, "/calibration/discharge-threshold", "9", "invalid_calibration_threshold"},
		{"threshold high", http.MethodPut, "/calibration/discharge-threshold", "51", "invalid_calibration_threshold"},
		{"hold low", http.MethodPut, "/calibration/hold-duration", "9", "invalid_calibration_hold_duration"},
		{"hold high", http.MethodPut, "/calibration/hold-duration", "1441", "invalid_calibration_hold_duration"},
		{"schedule malformed cron", http.MethodPut, "/schedule", `"not a cron"`, "invalid_cron_expression"},
	}
	for _, row := range rows {
		t.Run(row.name, func(t *testing.T) {
			response := validationRequest(row.method, row.path, row.body)
			if response.Code != http.StatusBadRequest {
				t.Fatalf("status = %d, want 400; body %s", response.Code, response.Body.String())
			}
			if got := responseErrorCode(t, response); got != row.code {
				t.Fatalf("error code = %q, want %q; body %s", got, row.code, response.Body.String())
			}
		})
	}
}

func TestDaemonAPIRejectsOversizedAndMultiDocumentBodies(t *testing.T) {
	installValidationFixture(t)
	oversized := strings.Repeat(" ", maxRequestBodyBytes) + "true"
	for _, row := range []struct {
		name, body string
	}{
		{"oversized", oversized},
		{"two documents", "true false"},
		{"trailing junk", "true garbage"},
		{"empty", ""},
	} {
		t.Run(row.name, func(t *testing.T) {
			response := validationRequest(http.MethodPut, "/prevent-idle-sleep", row.body)
			if response.Code != http.StatusBadRequest || responseErrorCode(t, response) != "invalid_json" {
				t.Fatalf("status/code = %d/%q; body %s", response.Code, responseErrorCode(t, response), response.Body.String())
			}
		})
	}
}

func TestDaemonAPIUnsupportedCapabilitiesAreTypedConflicts(t *testing.T) {
	installValidationFixture(t)
	capabilities = compatibility.Capabilities{}
	for _, row := range []struct {
		name, method, path, body string
	}{
		{"limit", http.MethodPut, "/limit", "80"},
		{"disable", http.MethodPut, "/disable", `"1h"`},
		{"adapter", http.MethodPut, "/adapter", "true"},
		{"sleep", http.MethodPut, "/prevent-idle-sleep", "true"},
		{"schedule", http.MethodPut, "/schedule", `"0 3 * * 1"`},
	} {
		t.Run(row.name, func(t *testing.T) {
			response := validationRequest(row.method, row.path, row.body)
			if response.Code != http.StatusConflict || responseErrorCode(t, response) != "capability_unavailable" {
				t.Fatalf("status/code = %d/%q; body %s", response.Code, responseErrorCode(t, response), response.Body.String())
			}
		})
	}
}
