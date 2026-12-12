package daemon

import (
	"encoding/json"
	"net/http"
	"net/http/httptest"
	"strings"
	"testing"

	"github.com/charlie0129/batt/pkg/apierror"
	"github.com/charlie0129/batt/pkg/compatibility"
)

func TestPostponeScheduleRejectsNegativeDurationWithTypedValidationCode(t *testing.T) {
	previousCapabilities := capabilities
	t.Cleanup(func() { capabilities = previousCapabilities })
	capabilities = compatibility.Capabilities{Calibration: true}

	request := httptest.NewRequest(http.MethodPut, "/schedule/postpone", strings.NewReader(`"-1h"`))
	request.Header.Set("Content-Type", "application/json")
	response := httptest.NewRecorder()
	setupRoutes().ServeHTTP(response, request)
	if response.Code != http.StatusBadRequest {
		t.Fatalf("status = %d, want 400; body %s", response.Code, response.Body.String())
	}
	var envelope struct {
		Error struct {
			Code apierror.Code `json:"code"`
		} `json:"error"`
	}
	if err := json.Unmarshal(response.Body.Bytes(), &envelope); err != nil {
		t.Fatal(err)
	}
	if envelope.Error.Code != apierror.CodeInvalidDuration {
		t.Fatalf("code = %q, want %q; body %s", envelope.Error.Code, apierror.CodeInvalidDuration, response.Body.String())
	}
}
