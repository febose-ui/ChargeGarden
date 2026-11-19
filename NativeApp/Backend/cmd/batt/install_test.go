package main

import (
	"os"
	"path/filepath"
	"testing"
)

func TestRemoveHelperConfig(t *testing.T) {
	dir := t.TempDir()
	config := filepath.Join(dir, "batt.json")
	state := config + ".garden.json"
	calibrationState := filepath.Join(dir, "batt.state.json")
	backup := filepath.Join(dir, "state.json.before-reset") // an app backup; must survive

	for _, p := range []string{config, state, calibrationState, backup} {
		if err := os.WriteFile(p, []byte("data"), 0644); err != nil {
			t.Fatal(err)
		}
	}

	if err := removeHelperConfig(config); err != nil {
		t.Fatalf("removeHelperConfig: %v", err)
	}
	for _, p := range []string{config, state, calibrationState} {
		if _, err := os.Stat(p); !os.IsNotExist(err) {
			t.Errorf("%s should have been removed, stat error = %v", p, err)
		}
	}
	if _, err := os.Stat(backup); err != nil {
		t.Errorf("app backup must be left untouched: %v", err)
	}

	// Idempotent: removing an already-absent config is not an error.
	if err := removeHelperConfig(config); err != nil {
		t.Errorf("second removeHelperConfig call: %v", err)
	}
}

func TestUninstallCommandWiring(t *testing.T) {
	cmd := NewUninstallCommand()
	if cmd.Use != "uninstall" {
		t.Fatalf("Use = %q, want uninstall", cmd.Use)
	}
	flag := cmd.Flags().Lookup("also-remove-config")
	if flag == nil {
		t.Fatal("uninstall is missing the --also-remove-config flag the app relies on")
	}
	if flag.DefValue != "false" {
		t.Errorf("--also-remove-config default = %q, want false (config kept by default)", flag.DefValue)
	}
	if cmd.Flags().Lookup("no-reset-charging") == nil {
		t.Error("uninstall is missing the upstream --no-reset-charging flag")
	}
}
