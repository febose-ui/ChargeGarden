package config

import (
	"os"
	"path/filepath"
	"testing"
	"time"
)

func TestSaveIsAtomicAndKeepsEqualLimits(t *testing.T) {
	dir := t.TempDir()
	path := filepath.Join(dir, "batt.json")
	f, err := NewFile(path)
	if err != nil {
		t.Fatal(err)
	}
	f.SetLimits(20, 20)
	if err := f.Save(); err != nil {
		t.Fatal(err)
	}
	entries, err := os.ReadDir(dir)
	if err != nil {
		t.Fatal(err)
	}
	if len(entries) != 1 || entries[0].Name() != "batt.json" {
		t.Fatalf("Save left temporary files behind: %v", entries)
	}
	info, err := os.Stat(path)
	if err != nil {
		t.Fatal(err)
	}
	if info.Mode().Perm() != 0644 {
		t.Fatalf("config mode = %v, want 0644", info.Mode().Perm())
	}
	reloaded, err := NewFile(path)
	if err != nil {
		t.Fatal(err)
	}
	if reloaded.UpperLimit() != 20 || reloaded.LowerLimit() != 20 {
		t.Fatalf("limits = %d/%d, want 20/20", reloaded.UpperLimit(), reloaded.LowerLimit())
	}
}

func TestAdapterDisableTimerPersists(t *testing.T) {
	path := filepath.Join(t.TempDir(), "batt.json")
	configured, err := NewFile(path)
	if err != nil {
		t.Fatal(err)
	}
	until := time.Date(2026, time.July, 21, 12, 30, 0, 0, time.FixedZone("UTC+8", 8*60*60))
	configured.SetAdapterDisableTimer(until)
	if err := configured.Save(); err != nil {
		t.Fatal(err)
	}

	reloaded, err := NewFile(path)
	if err != nil {
		t.Fatal(err)
	}
	if got := reloaded.AdapterDisableUntil(); !got.Equal(until) {
		t.Fatalf("AdapterDisableUntil() = %s, want %s", got, until)
	}

	reloaded.ClearAdapterDisableTimer()
	if err := reloaded.Save(); err != nil {
		t.Fatal(err)
	}
	reloadedAgain, err := NewFile(path)
	if err != nil {
		t.Fatal(err)
	}
	if got := reloadedAgain.AdapterDisableUntil(); !got.IsZero() {
		t.Fatalf("AdapterDisableUntil() after clear = %s, want zero", got)
	}
}

// A malformed controlMagSafeLED in /etc/batt.json must not stop the helper from loading its
// config (a fatal start-up error crash-loops the daemon); API requests are validated strictly.
func TestMagSafeModeLoadIsTolerantRequestIsStrict(t *testing.T) {
	path := filepath.Join(t.TempDir(), "batt.json")
	if err := os.WriteFile(path, []byte(`{"limit": 70, "controlMagSafeLED": 3}`), 0644); err != nil {
		t.Fatal(err)
	}
	f, err := NewFile(path)
	if err != nil {
		t.Fatalf("config with bad MagSafe mode failed to load: %v", err)
	}
	if f.UpperLimit() != 70 || f.ControlMagSafeLED() != ControlMagSafeModeDisabled {
		t.Fatalf("got limit %d mode %v", f.UpperLimit(), f.ControlMagSafeLED())
	}
	for _, bad := range []string{`3`, `"bogus"`, `{}`} {
		if _, err := ParseControlMagSafeMode([]byte(bad)); err == nil {
			t.Fatalf("request %s accepted", bad)
		}
	}
	for body, want := range map[string]ControlMagSafeMode{`"enabled"`: ControlMagSafeModeEnabled, `"always-off"`: ControlMagSafeModeAlwaysOff, `false`: ControlMagSafeModeDisabled, `true`: ControlMagSafeModeEnabled} {
		if got, err := ParseControlMagSafeMode([]byte(body)); err != nil || got != want {
			t.Fatalf("request %s = %v, %v", body, got, err)
		}
	}
}
