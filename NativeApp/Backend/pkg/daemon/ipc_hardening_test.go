package daemon

import (
	"net/http"
	"net/http/httptest"
	"strings"
	"testing"

	"github.com/charlie0129/batt/pkg/compatibility"
)

func ipcRequest(t *testing.T, method, path, body string) *httptest.ResponseRecorder {
	t.Helper()
	request := httptest.NewRequest(method, path, strings.NewReader(body))
	request.Header.Set("Content-Type", "application/json")
	response := httptest.NewRecorder()
	setupRoutes().ServeHTTP(response, request)
	return response
}

func TestJSONHandlersRejectUnknownFields(t *testing.T) {
	response := ipcRequest(t, http.MethodPut, "/garden", `{"unknownField":true}`)
	if response.Code != http.StatusBadRequest {
		t.Fatalf("status = %d, want 400; body: %s", response.Code, response.Body.String())
	}
	if !strings.Contains(response.Body.String(), "invalid_json") {
		t.Fatalf("typed invalid_json error missing: %s", response.Body.String())
	}
}

func TestJSONHandlersRejectTrailingDocuments(t *testing.T) {
	previousConf, previousCapabilities := conf, capabilities
	t.Cleanup(func() { conf, capabilities = previousConf, previousCapabilities })
	conf = &mockConf{upper: 80, lower: 78}
	capabilities = compatibility.Capabilities{ChargingControl: true, ChargeControlMode: compatibility.ChargeControlLegacy}

	response := ipcRequest(t, http.MethodPut, "/limit", `80 {}`)
	if response.Code != http.StatusBadRequest {
		t.Fatalf("status = %d, want 400; body: %s", response.Code, response.Body.String())
	}
	if !strings.Contains(response.Body.String(), "invalid_json") {
		t.Fatalf("typed invalid_json error missing: %s", response.Body.String())
	}
}

func TestJSONHandlersRejectOversizedBodies(t *testing.T) {
	previousConf, previousCapabilities := conf, capabilities
	t.Cleanup(func() { conf, capabilities = previousConf, previousCapabilities })
	conf = &mockConf{upper: 80, lower: 78}
	capabilities = compatibility.Capabilities{ChargingControl: true, ChargeControlMode: compatibility.ChargeControlLegacy}

	body := strings.Repeat(" ", 64*1024+1) + `80`
	response := ipcRequest(t, http.MethodPut, "/limit", body)
	if response.Code != http.StatusBadRequest {
		t.Fatalf("status = %d, want 400; body prefix: %.200s", response.Code, response.Body.String())
	}
	if !strings.Contains(response.Body.String(), "invalid_json") {
		t.Fatalf("typed invalid_json error missing: %s", response.Body.String())
	}
}

func TestJSONHandlersRejectNullScalarBodies(t *testing.T) {
	previousCapabilities := capabilities
	t.Cleanup(func() { capabilities = previousCapabilities })
	capabilities = compatibility.Capabilities{SleepHooks: true}

	response := ipcRequest(t, http.MethodPut, "/prevent-idle-sleep", `null`)
	if response.Code != http.StatusBadRequest {
		t.Fatalf("status = %d, want 400; body: %s", response.Code, response.Body.String())
	}
}
