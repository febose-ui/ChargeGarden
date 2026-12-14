package main

import (
	"io"
	"net/http"
	"strings"
	"sync"
	"testing"

	"github.com/spf13/cobra"
)

type commandRequest struct {
	method string
	path   string
	body   string
}

func startCommandDaemon(t *testing.T) *[]commandRequest {
	t.Helper()
	var mu sync.Mutex
	requests := []commandRequest{}
	startFakeBattDaemon(t, func(w http.ResponseWriter, r *http.Request) {
		body, err := io.ReadAll(r.Body)
		if err != nil {
			t.Errorf("read request body: %v", err)
		}
		mu.Lock()
		requests = append(requests, commandRequest{method: r.Method, path: r.URL.Path, body: string(body)})
		mu.Unlock()
		w.Header().Set("Content-Type", "application/json")
		switch r.URL.Path {
		case "/version":
			_, _ = w.Write([]byte(`"test"`))
		case "/compatibility":
			_, _ = w.Write([]byte(`{"chargingControl":true,"chargeControlMode":"legacy","sleepHooks":true,"magSafeLED":true,"adapterControl":true,"calibration":true}`))
		default:
			_, _ = w.Write([]byte(`"ok"`))
		}
	})
	return &requests
}

func requireCommandRequest(t *testing.T, requests []commandRequest, method, path, body string) {
	t.Helper()
	if len(requests) != 1 {
		t.Fatalf("requests = %#v, want exactly one", requests)
	}
	got := requests[0]
	if got.method != method || got.path != path || got.body != body {
		t.Fatalf("request = %s %s %q, want %s %s %q", got.method, got.path, got.body, method, path, body)
	}
}

func TestPowerCommandsWireFlagsToDocumentedAPIs(t *testing.T) {
	for _, row := range []struct {
		name    string
		run     func() error
		method  string
		path    string
		body    string
		wantErr string
	}{
		{"limit", func() error { return NewLimitCommand().RunE(nil, []string{"80"}) }, http.MethodPut, "/limit", "80", ""},
		{"disable indefinite", func() error { return NewDisableCommand().RunE(nil, nil) }, http.MethodPut, "/limit", "100", ""},
		{"disable temporary", func() error {
			cmd := NewDisableCommand()
			if err := cmd.Flags().Set("for", "90m"); err != nil {
				return err
			}
			return cmd.RunE(cmd, nil)
		}, http.MethodPut, "/disable", `"1h30m0s"`, ""},
		{"disable negative rejected before ipc", func() error {
			cmd := NewDisableCommand()
			if err := cmd.Flags().Set("for", "-1s"); err != nil {
				return err
			}
			return cmd.RunE(cmd, nil)
		}, "", "", "", "negative durations are not supported"},
		{"adapter enable", func() error {
			cmd, _, err := NewAdapterCommand().Find([]string{"enable"})
			if err != nil {
				return err
			}
			return cmd.RunE(cmd, nil)
		}, http.MethodPut, "/adapter", "true", ""},
		{"adapter disable indefinite", func() error {
			cmd, _, err := NewAdapterCommand().Find([]string{"disable"})
			if err != nil {
				return err
			}
			return cmd.RunE(cmd, nil)
		}, http.MethodPut, "/adapter", "false", ""},
		{"adapter disable temporary", func() error {
			parent := NewAdapterCommand()
			cmd, _, err := parent.Find([]string{"disable"})
			if err != nil {
				return err
			}
			if err := cmd.Flags().Set("for", "2h"); err != nil {
				return err
			}
			return cmd.RunE(cmd, nil)
		}, http.MethodPut, "/adapter/disable", `"2h0m0s"`, ""},
		{"lower delta", func() error { return NewLowerLimitDeltaCommand().RunE(nil, []string{"5"}) }, http.MethodPut, "/lower-limit-delta", "5", ""},
	} {
		t.Run(row.name, func(t *testing.T) {
			requests := startCommandDaemon(t)
			err := row.run()
			if row.wantErr != "" {
				if err == nil || !strings.Contains(err.Error(), row.wantErr) {
					t.Fatalf("error = %v, want substring %q", err, row.wantErr)
				}
				if len(*requests) != 0 {
					t.Fatalf("rejected command performed IPC: %#v", *requests)
				}
				return
			}
			if err != nil {
				t.Fatal(err)
			}
			requireCommandRequest(t, *requests, row.method, row.path, row.body)
		})
	}
}

func TestEnableDisableCommandPairWiring(t *testing.T) {
	for _, row := range []struct {
		name   string
		parent func() *cobra.Command
		path   string
	}{
		{"idle sleep", NewSetPreventIdleSleepCommand, "/prevent-idle-sleep"},
		{"pre sleep", NewSetDisableChargingPreSleepCommand, "/disable-charging-pre-sleep"},
		{"system sleep", NewSetPreventSystemSleepCommand, "/prevent-system-sleep"},
	} {
		for _, child := range []string{"enable", "disable"} {
			t.Run(row.name+" "+child, func(t *testing.T) {
				requests := startCommandDaemon(t)
				cmd, _, err := row.parent().Find([]string{child})
				if err != nil {
					t.Fatal(err)
				}
				if err := cmd.RunE(cmd, nil); err != nil {
					t.Fatal(err)
				}
				requireCommandRequest(t, *requests, http.MethodPut, row.path, map[string]string{"enable": "true", "disable": "false"}[child])
			})
		}
	}
}
