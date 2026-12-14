package config

import (
	"os"
	"path/filepath"
	"testing"
)

func TestLoadSalvagesValidFieldsFromPartiallyCorruptConfig(t *testing.T) {
	path := filepath.Join(t.TempDir(), "batt.json")
	if err := os.WriteFile(path, []byte(`{"limit":"75","preventIdleSleep":false,"lowerLimitDelta":3,"disableUntil":7}`), 0o644); err != nil {
		t.Fatal(err)
	}
	file, err := NewFile(path)
	if err != nil {
		t.Fatalf("partially corrupt config must not prevent startup: %v", err)
	}
	if got := file.UpperLimit(); got != 80 {
		t.Fatalf("wrong-type limit was not discarded: got %d, want default 80", got)
	}
	if got := file.PreventIdleSleep(); got != false {
		t.Fatalf("valid preventIdleSleep field was not preserved: got %v", got)
	}
	if got := file.DisableUntil(); !got.IsZero() {
		t.Fatalf("wrong-type disableUntil was not discarded: %v", got)
	}
}

func TestReloadKeepsLastGoodConfigWhenFileIsMalformed(t *testing.T) {
	path := filepath.Join(t.TempDir(), "batt.json")
	if err := os.WriteFile(path, []byte(`{"limit":70,"preventIdleSleep":false}`), 0o644); err != nil {
		t.Fatal(err)
	}
	file, err := NewFile(path)
	if err != nil {
		t.Fatal(err)
	}
	if err := os.WriteFile(path, []byte(`{"limit":`), 0o644); err != nil {
		t.Fatal(err)
	}
	if err := file.Load(); err == nil {
		t.Fatal("malformed reload must report an error")
	}
	if got := file.UpperLimit(); got != 70 {
		t.Fatalf("malformed reload replaced last good limit: got %d, want 70", got)
	}
	if got := file.PreventIdleSleep(); got != false {
		t.Fatalf("malformed reload replaced last good boolean: got %v", got)
	}
}

func TestInitialMalformedConfigStartsWithDefaultsInsteadOfFailing(t *testing.T) {
	path := filepath.Join(t.TempDir(), "batt.json")
	if err := os.WriteFile(path, []byte(`{"limit":`), 0o644); err != nil {
		t.Fatal(err)
	}
	file, err := NewFile(path)
	if err != nil {
		t.Fatalf("initial malformed config must not restart-loop the daemon: %v", err)
	}
	if got := file.UpperLimit(); got != 80 {
		t.Fatalf("initial malformed limit = %d, want default 80", got)
	}
}
