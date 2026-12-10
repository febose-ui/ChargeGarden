package apierror

import (
	"errors"
	"testing"
)

func TestEnvelopeRoundTrip(t *testing.T) {
	body := []byte(`{"error":{"code":"invalid_charge_target","detail":"target 101"}}`)
	decoded, ok := Decode(body)
	if !ok {
		t.Fatal("typed envelope was not decoded")
	}
	if decoded.Code != CodeInvalidChargeTarget || decoded.Detail != "target 101" {
		t.Fatalf("unexpected decoded error: %+v", decoded)
	}
}

func TestDecodeLegacyStringEnvelope(t *testing.T) {
	decoded, ok := Decode([]byte(`{"error":"raw daemon text"}`))
	if !ok {
		t.Fatal("legacy string envelope was not decoded")
	}
	if decoded.Code != CodeLegacyDaemonError || decoded.Detail != "raw daemon text" {
		t.Fatalf("unexpected legacy error: %+v", decoded)
	}
}

func TestDecodeLegacyBareString(t *testing.T) {
	decoded, ok := Decode([]byte(`"raw daemon text"`))
	if !ok {
		t.Fatal("legacy bare string was not decoded")
	}
	if decoded.Code != CodeLegacyDaemonError {
		t.Fatalf("code = %q, want %q", decoded.Code, CodeLegacyDaemonError)
	}
}

func TestErrorStringKeepsCodeStable(t *testing.T) {
	err := New(CodeAdapterWriteFailed, errors.New("smc write failed"))
	if got := err.Error(); got != "adapter_write_failed: smc write failed" {
		t.Fatalf("Error() = %q", got)
	}
	if got := New(CodeInvalidJSON, nil).Error(); got != "invalid_json" {
		t.Fatalf("detail-less Error() = %q", got)
	}
}
