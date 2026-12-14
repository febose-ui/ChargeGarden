package main

import (
	"bytes"
	"encoding/json"
	"errors"
	"net"
	"net/http"
	"os"
	"path/filepath"
	"strings"
	"testing"
	"time"

	"github.com/spf13/cobra"

	"github.com/charlie0129/batt/pkg/client"
	"github.com/charlie0129/batt/pkg/compatibility"
	"github.com/charlie0129/batt/pkg/config"
	"github.com/charlie0129/batt/pkg/powerinfo"
	"github.com/charlie0129/batt/pkg/utils/ptr"
)

var errTestCommand = errors.New("ordinary failure")

func statusFixture(limit int) (*statusData, *config.File) {
	raw := &config.RawFileConfig{
		Limit:                   ptr.To(limit),
		LowerLimitDelta:         ptr.To(5),
		PreventIdleSleep:        ptr.To(true),
		DisableChargingPreSleep: ptr.To(false),
		PreventSystemSleep:      ptr.To(true),
		AllowNonRootAccess:      ptr.To(false),
		ControlMagSafeLED:       ptr.To(config.ControlMagSafeModeAlwaysOff),
	}
	data := &statusData{
		charging: true, pluggedIn: true, adapter: true, currentCharge: 70,
		batteryInfo:  &powerinfo.Battery{State: powerinfo.Charging, DesignCapacity: 5000, MaxCapacity: 4200, ChargeRate: 24000, DesignVoltage: 12},
		config:       raw,
		capabilities: compatibility.Capabilities{ChargingControl: true, ChargeControlMode: compatibility.ChargeControlLegacy, SleepHooks: true, MagSafeLED: true, AdapterControl: true, Calibration: true},
	}
	return data, config.NewFileFromConfig(raw, "")
}

func TestParseIntArg(t *testing.T) {
	for _, row := range []struct {
		name    string
		args    []string
		want    int
		wantErr bool
	}{
		{"valid", []string{"80"}, 80, false},
		{"negative accepted as integer for command-specific validation", []string{"-1"}, -1, false},
		{"missing", nil, 0, true},
		{"extra", []string{"1", "2"}, 0, true},
		{"not integer", []string{"abc"}, 0, true},
		{"empty", []string{""}, 0, true},
	} {
		t.Run(row.name, func(t *testing.T) {
			got, err := parseIntArg(row.args, "percent")
			if (err != nil) != row.wantErr {
				t.Fatalf("error = %v, wantErr %v", err, row.wantErr)
			}
			if got != row.want {
				t.Fatalf("value = %d, want %d", got, row.want)
			}
		})
	}
}

func TestFormatRestoreDelay(t *testing.T) {
	if got := formatRestoreDelay(59 * time.Second); got != "less than a minute" {
		t.Fatalf("sub-minute = %q", got)
	}
	if got := formatRestoreDelay(90 * time.Second); got != "2m0s" {
		t.Fatalf("rounded = %q, want 2m0s", got)
	}
}

func TestComputeTimeToLimit(t *testing.T) {
	data, cfg := statusFixture(80)
	got := computeTimeToLimit(data, cfg)
	if got == nil || *got != 12 {
		t.Fatalf("time = %v, want 12 minutes", got)
	}
	for name, mutate := range map[string]func(){
		"at limit":      func() { data.currentCharge = 80 },
		"not charging":  func() { data.batteryInfo.State = powerinfo.Discharging },
		"full limit":    func() { cfg.SetUpperLimit(100) },
		"zero rate":     func() { data.batteryInfo.ChargeRate = 0 },
		"negative rate": func() { data.batteryInfo.ChargeRate = -1000 },
		"zero voltage":  func() { data.batteryInfo.DesignVoltage = 0 },
	} {
		data, cfg = statusFixture(80)
		mutate()
		if got := computeTimeToLimit(data, cfg); got != nil {
			t.Errorf("%s: time = %v, want nil", name, *got)
		}
	}
}

func TestBatteryStateString(t *testing.T) {
	rows := []struct {
		state powerinfo.BatteryState
		rate  int
		want  string
	}{
		{powerinfo.Charging, 10, "charging"}, {powerinfo.Discharging, -10, "discharging"},
		{powerinfo.Discharging, 0, "notCharging"}, {powerinfo.Full, 0, "full"}, {powerinfo.BatteryState(99), 0, "notCharging"},
	}
	for _, row := range rows {
		if got := batteryStateString(row.state, row.rate); got != row.want {
			t.Errorf("state(%d,%d)=%q want %q", row.state, row.rate, got, row.want)
		}
	}
}

func startFakeBattDaemon(t *testing.T, handler http.HandlerFunc) string {
	t.Helper()
	dir, err := os.MkdirTemp("/tmp", "cgbatt-")
	if err != nil {
		t.Fatal(err)
	}
	t.Cleanup(func() { _ = os.RemoveAll(dir) })
	socket := filepath.Join(dir, "b.sock")
	listener, err := net.Listen("unix", socket)
	if err != nil {
		t.Fatal(err)
	}
	server := &http.Server{Handler: handler}
	go func() { _ = server.Serve(listener) }()
	t.Cleanup(func() { _ = server.Close(); _ = listener.Close() })
	old := apiClient
	t.Cleanup(func() { apiClient = old })
	apiClient = client.NewClient(socket)
	return socket
}

func TestFetchStatusDataAndJSONShapeAgainstFakeDaemon(t *testing.T) {
	startFakeBattDaemon(t, func(w http.ResponseWriter, r *http.Request) {
		w.Header().Set("Content-Type", "application/json")
		switch r.URL.Path {
		case "/compatibility":
			_, _ = w.Write([]byte(`{"chargingControl":true,"chargeControlMode":"legacy","sleepHooks":true,"magSafeLED":true,"adapterControl":true,"calibration":true}`))
		case "/plugged-in":
			_, _ = w.Write([]byte("true"))
		case "/current-charge":
			_, _ = w.Write([]byte("70"))
		case "/battery-info":
			_, _ = w.Write([]byte(`{"State":1,"DesignCapacity":5000,"MaxCapacity":4200,"ChargeRate":24000,"DesignVoltage":12}`))
		case "/config":
			_, _ = w.Write([]byte(`{"limit":80,"lowerLimitDelta":5,"preventIdleSleep":true,"disableChargingPreSleep":false,"preventSystemSleep":true,"allowNonRootAccess":false,"controlMagSafeLED":"always-off"}`))
		case "/charging":
			_, _ = w.Write([]byte("true"))
		case "/adapter":
			_, _ = w.Write([]byte("true"))
		case "/telemetry":
			if r.URL.Query().Get("power") != "0" {
				t.Errorf("telemetry power query = %q", r.URL.RawQuery)
			}
			_, _ = w.Write([]byte(`{"calibration":{"phase":"DischargeToThreshold","startedAt":"2026-12-13T12:00:00Z","paused":false,"canPause":true,"canCancel":true,"message":"discharging","scheduledAt":"2026-12-20T12:00:00Z"}}`))
		default:
			http.NotFound(w, r)
		}
	})
	data, err := fetchStatusData()
	if err != nil {
		t.Fatal(err)
	}
	if !data.charging || !data.pluggedIn || !data.adapter || data.currentCharge != 70 || data.batteryInfo.MaxCapacity != 4200 {
		t.Fatalf("bad status data: %+v", data)
	}
	cfg := config.NewFileFromConfig(data.config, "")
	cmd := &cobra.Command{}
	var out bytes.Buffer
	cmd.SetOut(&out)
	if err := printStatusJSON(cmd, data, cfg); err != nil {
		t.Fatal(err)
	}
	var decoded map[string]any
	if err := json.Unmarshal(out.Bytes(), &decoded); err != nil {
		t.Fatalf("invalid json %q: %v", out.String(), err)
	}
	if decoded["charging"].(map[string]any)["allowCharging"] != true {
		t.Errorf("allowCharging missing/false: %s", out.String())
	}
	if decoded["battery"].(map[string]any)["timeToLimitMinutes"] != float64(12) {
		t.Errorf("timeToLimitMinutes wrong: %s", out.String())
	}
	if decoded["configuration"].(map[string]any)["controlMagSafeLed"].(map[string]any)["mode"] != "always-off" {
		t.Errorf("magsafe mode wrong: %s", out.String())
	}
	calibration := decoded["calibration"].(map[string]any)
	if calibration["phase"] != "DischargeToThreshold" || calibration["startedAt"] == nil || calibration["message"] != "discharging" {
		t.Errorf("calibration wrong: %s", out.String())
	}
}

func TestPrintStatusJSONOmitsUnsupportedOptionalFields(t *testing.T) {
	startFakeBattDaemon(t, func(w http.ResponseWriter, r *http.Request) {
		if r.URL.Path == "/telemetry" {
			_, _ = w.Write([]byte(`{}`))
			return
		}
		http.NotFound(w, r)
	})
	data, cfg := statusFixture(100)
	data.capabilities = compatibility.Capabilities{ChargeControlMode: compatibility.ChargeControlFirmware}
	cmd := &cobra.Command{}
	var out bytes.Buffer
	cmd.SetOut(&out)
	if err := printStatusJSON(cmd, data, cfg); err != nil {
		t.Fatal(err)
	}
	var decoded map[string]any
	if err := json.Unmarshal(out.Bytes(), &decoded); err != nil {
		t.Fatal(err)
	}
	for _, absent := range []string{"allowCharging", "useAdapter"} {
		if _, present := decoded["charging"].(map[string]any)[absent]; present {
			t.Errorf("%s should be omitted in firmware/unsupported shape: %s", absent, out.String())
		}
	}
	if _, present := decoded["calibration"]; present {
		t.Errorf("calibration should be omitted in unsupported shape: %s", out.String())
	}
	if decoded["configuration"].(map[string]any)["lowerLimitPercent"] != float64(100) {
		t.Errorf("disabled limit should report lower=upper: %s", out.String())
	}
}

func TestStatusTextShapeAgainstFakeDaemon(t *testing.T) {
	startFakeBattDaemon(t, func(w http.ResponseWriter, r *http.Request) {
		w.Header().Set("Content-Type", "application/json")
		switch r.URL.Path {
		case "/compatibility":
			_, _ = w.Write([]byte(`{"chargingControl":true,"chargeControlMode":"legacy","sleepHooks":true,"magSafeLED":true,"adapterControl":true,"calibration":true}`))
		case "/plugged-in":
			_, _ = w.Write([]byte("true"))
		case "/current-charge":
			_, _ = w.Write([]byte("70"))
		case "/battery-info":
			_, _ = w.Write([]byte(`{"State":1,"DesignCapacity":5000,"MaxCapacity":4200,"ChargeRate":24000,"DesignVoltage":12}`))
		case "/config":
			_, _ = w.Write([]byte(`{"limit":80,"lowerLimitDelta":5,"preventIdleSleep":true,"disableChargingPreSleep":false,"preventSystemSleep":true,"allowNonRootAccess":false,"controlMagSafeLED":"always-off"}`))
		case "/charging":
			_, _ = w.Write([]byte("true"))
		case "/adapter":
			_, _ = w.Write([]byte("true"))
		case "/telemetry":
			_, _ = w.Write([]byte(`{"calibration":{"phase":"DischargeToThreshold","startedAt":"2026-12-13T12:00:00Z","message":"discharging","scheduledAt":"2026-12-20T12:00:00Z"}}`))
		default:
			http.NotFound(w, r)
		}
	})
	cmd := NewStatusCommand()
	var out bytes.Buffer
	cmd.SetOut(&out)
	if err := cmd.RunE(cmd, nil); err != nil {
		t.Fatal(err)
	}
	text := out.String()
	for _, want := range []string{
		"Charging status:",
		"Allow charging:",
		"Use power adapter:",
		"Battery status:",
		"Current charge: 70%",
		"Time to limit (80%): ~12 minutes",
		"State: charging",
		"Full capacity: 4200 mAh / 5000 mAh (84%)",
		"Charge rate: +24.0 W",
		"Voltage: 12.00 V",
		"Battery configuration:",
		"Upper limit: 80%",
		"Lower limit: 75%",
		"Control MagSafe LED:",
		"always off",
		"Hardware compatibility:",
		"Calibration status:",
		"Phase: DischargeToThreshold",
	} {
		if !strings.Contains(text, want) {
			t.Errorf("status text missing %q:\n%s", want, text)
		}
	}
	if strings.Contains(text, "timeToLimitMinutes") {
		t.Errorf("text output leaked JSON field name:\n%s", text)
	}
}

func TestCommandErrorDiagnosticsAndExitMapping(t *testing.T) {
	for _, row := range []struct {
		name     string
		err      error
		wantCode int
		wantText []string
	}{
		{"daemon unavailable", client.ErrDaemonNotRunning, 69, []string{"batt daemon is not running", "Have you installed it?"}},
		{"socket permission", client.ErrPermissionDenied, 77, []string{"Permission Denied", "sudo", "allow-non-root-access"}},
		{"ordinary failure", errTestCommand, 1, nil},
	} {
		t.Run(row.name, func(t *testing.T) {
			if got := exitCodeForError(row.err); got != row.wantCode {
				t.Fatalf("exitCodeForError() = %d, want %d", got, row.wantCode)
			}
			var stderr bytes.Buffer
			handleCmdError(row.err, &stderr)
			for _, want := range row.wantText {
				if !strings.Contains(stderr.String(), want) {
					t.Errorf("diagnostic missing %q: %q", want, stderr.String())
				}
			}
			if row.wantText == nil && stderr.Len() != 0 {
				t.Errorf("ordinary failure should not print daemon-specific advice: %q", stderr.String())
			}
		})
	}
}
