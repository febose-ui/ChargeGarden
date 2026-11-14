// ChargeGarden extensions to batt, distributed under batt's GPL-2.0 license.
package daemon

import (
	"os"
	"path/filepath"
	"syscall"
	"testing"

	"github.com/sirupsen/logrus"

	"github.com/charlie0129/batt/pkg/config"
	"github.com/charlie0129/batt/pkg/smc"
)

// base: plugged in, Indicate Charge Limit on, 60% with an 80% limit, charging.
func ledBase() ledInputs {
	return ledInputs{Mode: config.ControlMagSafeModeEnabled, Plugged: true, ChargingEnabled: true, Percent: 60, Upper: 80, Lower: 75}
}

// One case per row of the spec's MagSafe LED tables (docs/aldente_features.md).
func TestGardenLEDDecisionSpecTables(t *testing.T) {
	cases := []struct {
		name   string
		edit   func(*ledInputs)
		want   smc.MagSafeLedState
		manage bool
	}{
		{"charging toward the limit is orange", func(in *ledInputs) {}, smc.LEDOrange, true},
		{"limit reached is green", func(in *ledInputs) { in.Percent = 80; in.ChargingEnabled = false }, smc.LEDGreen, true},
		{"above the limit is green", func(in *ledInputs) { in.Percent = 90; in.ChargingEnabled = false }, smc.LEDGreen, true},
		{"sailing below the limit is green", func(in *ledInputs) { in.Percent = 77; in.ChargingEnabled = false }, smc.LEDGreen, true},
		{"stop charging when sleeping before the limit is orange", func(in *ledInputs) { in.ChargingEnabled = false; in.Sleeping = true; in.SleepPaused = true }, smc.LEDOrange, true},
		{"sleep pause at the limit is green", func(in *ledInputs) { in.Percent = 80; in.ChargingEnabled = false; in.SleepPaused = true }, smc.LEDGreen, true},
		{"stopped (incl. app closed) before the limit is orange", func(in *ledInputs) { in.ChargingEnabled = false; in.Paused = true }, smc.LEDOrange, true},
		{"stopped at the limit is green", func(in *ledInputs) { in.Percent = 82; in.ChargingEnabled = false; in.Paused = true }, smc.LEDGreen, true},
		{"heat protection is orange", func(in *ledInputs) { in.ChargingEnabled = false; in.HeatHeld = true }, smc.LEDOrange, true},
		{"top up charging is orange", func(in *ledInputs) { in.TopUp = true; in.Percent = 90 }, smc.LEDOrange, true},
		{"top up at 100% is green", func(in *ledInputs) { in.TopUp = true; in.Percent = 100; in.ChargingEnabled = false }, smc.LEDGreen, true},
		{"top up reported full is green", func(in *ledInputs) { in.TopUp = true; in.Percent = 99; in.Full = true }, smc.LEDGreen, true},
		{"calibration is orange even above the limit", func(in *ledInputs) { in.Calibrating = true; in.Percent = 100 }, smc.LEDOrange, true},
		{"discharge is orange", func(in *ledInputs) { in.Discharging = true; in.Percent = 90; in.ChargingEnabled = false }, smc.LEDOrange, true},
		{"discharge with blink blinks", func(in *ledInputs) { in.Discharging = true; in.Blink = true; in.Percent = 90 }, smc.LEDErrorPermSlow, true},
		{"always off is off", func(in *ledInputs) { in.Mode = config.ControlMagSafeModeAlwaysOff }, smc.LEDOff, true},
		{"always off wins over overrides", func(in *ledInputs) { in.Mode = config.ControlMagSafeModeAlwaysOff; in.Override = "green" }, smc.LEDOff, true},
		{"off during sleep while asleep is off", func(in *ledInputs) { in.Sleeping = true; in.OffDuringSleep = true }, smc.LEDOff, true},
		{"off during sleep while awake is normal", func(in *ledInputs) { in.OffDuringSleep = true }, smc.LEDOrange, true},
		{"system mode is left to macOS", func(in *ledInputs) { in.Mode = config.ControlMagSafeModeDisabled }, smc.LEDSystem, false},
		{"unplugged is never managed", func(in *ledInputs) { in.Plugged = false; in.Mode = config.ControlMagSafeModeAlwaysOff }, smc.LEDSystem, false},
		{"override green", func(in *ledInputs) { in.Override = "green" }, smc.LEDGreen, true},
		{"override orange", func(in *ledInputs) { in.Override = "orange"; in.Percent = 80 }, smc.LEDOrange, true},
		{"override blink", func(in *ledInputs) { in.Override = "blink" }, smc.LEDErrorPermSlow, true},
		{"override off", func(in *ledInputs) { in.Override = "off" }, smc.LEDOff, true},
		{"override works in system mode", func(in *ledInputs) { in.Mode = config.ControlMagSafeModeDisabled; in.Override = "green" }, smc.LEDGreen, true},
		{"unknown override is ignored", func(in *ledInputs) { in.Override = "purple" }, smc.LEDOrange, true},
	}
	for _, c := range cases {
		in := ledBase()
		c.edit(&in)
		got, manage := gardenLEDDecision(in)
		if got != c.want || manage != c.manage {
			t.Errorf("%s: got (%#x, %v), want (%#x, %v)", c.name, got, manage, c.want, c.manage)
		}
	}
}

func TestDischargeKeepsAwake(t *testing.T) {
	for _, c := range []struct{ lid, external, want bool }{{false, false, false}, {true, false, true}, {false, true, true}, {true, true, true}} {
		if got := dischargeKeepsAwake(c.lid, c.external); got != c.want {
			t.Errorf("dischargeKeepsAwake(%v, %v) = %v, want %v", c.lid, c.external, got, c.want)
		}
	}
}

func TestRotateLogFile(t *testing.T) {
	dir := t.TempDir()
	path := filepath.Join(dir, "batt.log")
	log, err := os.OpenFile(path, os.O_CREATE|os.O_WRONLY|os.O_APPEND, 0o644)
	if err != nil {
		t.Fatal(err)
	}
	defer log.Close()
	// A spare descriptor stands in for stdout/stderr.
	spare, err := syscall.Dup(int(log.Fd()))
	if err != nil {
		t.Fatal(err)
	}
	defer syscall.Close(spare)

	if _, err := log.WriteString("small\n"); err != nil {
		t.Fatal(err)
	}
	if rotated, err := rotateLogFile(log, 1024, []int{spare}); err != nil || rotated {
		t.Fatalf("below the limit: rotated=%v err=%v", rotated, err)
	}
	if _, err := log.Write(make([]byte, 2048)); err != nil {
		t.Fatal(err)
	}
	rotated, err := rotateLogFile(log, 1024, []int{spare})
	if err != nil || !rotated {
		t.Fatalf("over the limit: rotated=%v err=%v", rotated, err)
	}
	old, err := os.Stat(path + ".1")
	if err != nil || old.Size() < 2048 {
		t.Fatalf("previous log not kept: %v", err)
	}
	if _, err := syscall.Write(spare, []byte("after\n")); err != nil {
		t.Fatal(err)
	}
	fresh, err := os.ReadFile(path)
	if err != nil || string(fresh) != "after\n" {
		t.Fatalf("descriptor not moved to the fresh file: %q %v", fresh, err)
	}
}

func TestApplyGardenLogLevel(t *testing.T) {
	applyGardenLogLevel("debug")
	if !debugEnabled() {
		t.Fatal("debug level not applied")
	}
	applyGardenLogLevel("info")
	if debugEnabled() {
		t.Fatal("info level not applied")
	}
}

func debugEnabled() bool { return logrus.GetLevel() == logrus.DebugLevel }
