package daemon

import (
	"encoding/json"
	"github.com/charlie0129/batt/pkg/compatibility"
	"github.com/charlie0129/batt/pkg/config"
	"github.com/robfig/cron/v3"
	"net/http"
	"net/http/httptest"
	"path/filepath"
	"testing"
	"time"
)

// Invariant: every reported occurrence is a real time strictly after the previous one, and the
// list stops when the schedule is exhausted instead of padding it with the zero time.
func TestUpcomingRunsStopsAtExhaustedSchedule(t *testing.T) {
	now := time.Date(2026, 12, 8, 9, 0, 0, 0, time.UTC)
	only := now.Add(36 * time.Hour)
	cases := []struct {
		name string
		sch  cron.Schedule
		want []time.Time
	}{
		{"never", finiteSchedule{}, nil},
		{"one left", finiteSchedule{runs: []time.Time{only}}, []time.Time{only}},
		{"open-ended", stepSchedule{step: time.Hour}, []time.Time{now.Add(time.Hour), now.Add(2 * time.Hour), now.Add(3 * time.Hour)}},
	}
	for _, tc := range cases {
		got := upcomingRuns(tc.sch, now, 3)
		if len(got) != len(tc.want) {
			t.Fatalf("%s: upcomingRuns = %v, want %v", tc.name, got, tc.want)
		}
		previous := now
		for i, run := range got {
			if run.IsZero() || !run.After(previous) || !run.Equal(tc.want[i]) {
				t.Fatalf("%s: occurrence %d = %s (previous %s), want %s", tc.name, i, run, previous, tc.want[i])
			}
			previous = run
		}
	}
}

// Invariant: GET /schedule never reports the zero time as an upcoming run. Fixture: a config
// file written before dabfa18, when the helper accepted and saved "0 10 31 2 *" (no Feb 31).
// The read path must keep reporting the stored expression, with no runs, and must not change it.
func TestShowScheduleWithStoredExhaustedCronReportsNoRuns(t *testing.T) {
	const stored = "0 10 31 2 *"
	real, err := config.NewFile(filepath.Join(t.TempDir(), "batt.json"))
	if err != nil {
		t.Fatal(err)
	}
	real.SetCron(stored)
	if err := real.Save(); err != nil {
		t.Fatal(err)
	}
	previousConf, previousCapabilities := conf, capabilities
	t.Cleanup(func() { conf, capabilities = previousConf, previousCapabilities })
	conf = real
	capabilities = compatibility.Capabilities{Calibration: true}

	response := httptest.NewRecorder()
	setupRoutes().ServeHTTP(response, httptest.NewRequest(http.MethodGet, "/schedule", nil))
	if response.Code != http.StatusOK {
		t.Fatalf("GET /schedule = %d: %s", response.Code, response.Body.String())
	}
	var parsed struct {
		Cron     string      `json:"cron"`
		NextRuns []time.Time `json:"next_runs"`
	}
	if err := json.Unmarshal(response.Body.Bytes(), &parsed); err != nil {
		t.Fatalf("response is not JSON: %v", err)
	}
	if parsed.Cron != stored {
		t.Fatalf("cron = %q, want the stored %q", parsed.Cron, stored)
	}
	if len(parsed.NextRuns) != 0 {
		t.Fatalf("an impossible date reported upcoming runs %v", parsed.NextRuns)
	}
	if real.Cron() != stored {
		t.Fatal("reading the schedule changed the stored expression")
	}
}
