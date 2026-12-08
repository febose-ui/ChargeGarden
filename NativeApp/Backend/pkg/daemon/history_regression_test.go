package daemon

// Deterministic regressions for scheduler fixes whose original tests leave a path open.
// Commit-to-test map (the tests named here already catch the rest of each fix):
//
//	c32d91e  Bind scheduler controls to the active helper generation
//	         TestSchedulerConcurrentWakeAndRestart only detects the unlocked send under -race.
//	         TestStaleSchedulerGenerationCannotRunOrAdvanceSuccessor covers the stale worker's
//	         task launch and nextRun advance after Stop/Start.
//	         TestRestartDropsCommandsQueuedForReplacedGeneration covers the cross-case: a
//	         schedule/skip/postpone/wake burst queued for a busy generation, then disable and
//	         re-enable with a new schedule. The burst must die with its generation.
//	e200c3b  Retain scheduler commands during bursts
//	         Already caught by TestSchedulerRetainsLatestScheduleInBurst. The cross-case above
//	         queues its burst in the e200c3b queue and checks retention stops at Stop.
//	dabfa18  Reject calibration schedules with no upcoming occurrence
//	         The write path is caught by TestCalibrationScheduleRejectsNoUpcomingOccurrence.
//	         TestUpcomingRunsStopsAtExhaustedSchedule and
//	         TestShowScheduleWithStoredExhaustedCronReportsNoRuns cover the read path and the
//	         occurrence list itself.
//
// API gap (Schedule while running, then Stop and Start with no new Schedule):
//   TestRestartKeepsUnappliedScheduleReplacement - the replacement is applied by the restart.
//
// No test here talks to SMC, the charger or a real calibration: Task and PreCheck are fakes,
// the schedule is a fake cron.Schedule and the config lives in t.TempDir().

import (
	"encoding/json"
	"io"
	"net/http"
	"net/http/httptest"
	"path/filepath"
	"sync"
	"sync/atomic"
	"testing"
	"time"

	"github.com/robfig/cron/v3"
	"github.com/sirupsen/logrus"

	"github.com/charlie0129/batt/pkg/compatibility"
	"github.com/charlie0129/batt/pkg/config"
)

// stepSchedule is a fake cron.Schedule: every occurrence is exactly step after the last.
type stepSchedule struct{ step time.Duration }

func (s stepSchedule) Next(t time.Time) time.Time { return t.Add(s.step) }

// finiteSchedule is a fake cron.Schedule with a fixed list of occurrences, after which Next
// returns the zero time — what robfig/cron does for a date that never comes (Feb 31).
type finiteSchedule struct{ runs []time.Time }

func (s finiteSchedule) Next(t time.Time) time.Time {
	for _, run := range s.runs {
		if run.After(t) {
			return run
		}
	}
	return time.Time{}
}

// schedulerEventHook reports two debug lines from runScheduled: "scheduler stopped", logged from
// its deferred exit (the only observable point after which a worker can do nothing more), and
// "received control msg", logged with the kind of every command a worker takes off its queue.
type schedulerEventHook struct {
	exited   chan struct{}
	received chan controlKind
}

func (h schedulerEventHook) Levels() []logrus.Level { return []logrus.Level{logrus.DebugLevel} }
func (h schedulerEventHook) Fire(entry *logrus.Entry) error {
	switch entry.Message {
	case "scheduler stopped":
		h.exited <- struct{}{}
	case "received control msg":
		h.received <- entry.Data["kind"].(controlKind)
	}
	return nil
}

func captureSchedulerEvents(t *testing.T) schedulerEventHook {
	t.Helper()
	logger := logrus.StandardLogger()
	previousLevel, previousOut := logger.GetLevel(), logger.Out
	previousHooks := logger.ReplaceHooks(make(logrus.LevelHooks))
	hook := schedulerEventHook{exited: make(chan struct{}, 8), received: make(chan controlKind, 16)}
	logger.AddHook(hook)
	logger.SetLevel(logrus.DebugLevel)
	logger.SetOutput(io.Discard)
	t.Cleanup(func() {
		logger.ReplaceHooks(previousHooks)
		logger.SetLevel(previousLevel)
		logger.SetOutput(previousOut)
	})
	return hook
}

func captureSchedulerExits(t *testing.T) <-chan struct{} {
	t.Helper()
	return captureSchedulerEvents(t).exited
}

// Invariant: once a generation is stopped, its worker can neither launch the scheduled task nor
// move the next run of the generation that replaced it. Fixture: the old worker is parked
// inside PreCheck (it has already decided to run), the scheduler is stopped and restarted with
// a new schedule, then the old worker is released. Before c32d91e the released worker started
// the calibration task and advanced the successor's nextRun by one step, silently dropping the
// successor's first occurrence.
func TestStaleSchedulerGenerationCannotRunOrAdvanceSuccessor(t *testing.T) {
	exited := captureSchedulerExits(t)

	var taskRuns atomic.Int32
	taskRan := make(chan struct{}, 4)
	entered := make(chan struct{})
	release := make(chan struct{})
	var parkOnce sync.Once
	var preChecks atomic.Int32
	s := NewScheduler(
		func() error { taskRuns.Add(1); taskRan <- struct{}{}; return nil },
		func() error {
			preChecks.Add(1)
			parkOnce.Do(func() { close(entered); <-release })
			return nil
		},
		nil, nil,
	)

	// Old generation: an occurrence 100 ms away, inside the lead window so the worker goes
	// straight from the lead notice to the run branch.
	s.mu.Lock()
	s.schedule = stepSchedule{step: time.Hour}
	s.nextRun = time.Now().Add(100 * time.Millisecond)
	s.mu.Unlock()
	s.Start()
	select {
	case <-entered:
	case <-time.After(5 * time.Second):
		t.Fatal("the old generation never reached its pre-check")
	}

	// Replace the generation while the old worker is parked.
	s.Stop()
	successorNext := time.Now().Add(48 * time.Hour).Truncate(time.Second)
	s.mu.Lock()
	s.schedule = stepSchedule{step: 24 * time.Hour}
	s.nextRun = successorNext
	s.mu.Unlock()
	s.Start()
	t.Cleanup(s.Stop)

	close(release)
	select {
	case <-exited:
	case <-time.After(5 * time.Second):
		t.Fatal("the stale worker did not exit after its generation was stopped")
	}
	// The task is launched on its own goroutine; give a stale launch every chance to land.
	select {
	case <-taskRan:
	case <-time.After(200 * time.Millisecond):
	}

	if n := taskRuns.Load(); n != 0 {
		t.Fatalf("a stopped generation ran the scheduled task %d time(s)", n)
	}
	next, running := s.Status()
	if !running {
		t.Fatal("the successor generation is not running")
	}
	if !next.Equal(successorNext) {
		t.Fatalf("the stale worker moved the successor's next run from %s to %s", successorNext, next)
	}
	if n := preChecks.Load(); n != 1 {
		t.Fatalf("pre-check ran %d times; only the parked stale call was expected", n)
	}
}

// Invariant: commands queued for a generation die with it. After disable and re-enable, only the
// re-enabled schedule's occurrence may fire, and nothing queued before the disable is applied.
// Fixture, the helper's HTTP sequence at its fastest: schedule A is live and its worker is busy
// in the pre-check of A's occurrence, so it reads no commands. The user then replaces the
// schedule with B, skips, postpones, and the Mac wakes; all four commands queue. The schedule
// is disabled (Stop) and re-enabled with C (Schedule while stopped, then Start), and the busy
// worker is released. If the burst followed the scheduler into the new generation, B's
// recalculation would replace C and C's occurrence would never fire.
func TestRestartDropsCommandsQueuedForReplacedGeneration(t *testing.T) {
	events := captureSchedulerEvents(t)

	var taskRuns, preChecks atomic.Int32
	taskRan := make(chan struct{}, 4)
	entered := make(chan struct{})
	release := make(chan struct{})
	var parkOnce sync.Once
	s := NewScheduler(
		func() error { taskRuns.Add(1); taskRan <- struct{}{}; return nil },
		func() error {
			preChecks.Add(1)
			parkOnce.Do(func() { close(entered); <-release })
			return nil
		},
		nil, nil,
	)
	t.Cleanup(s.Stop)

	// Generation 1: schedule A with an occurrence inside the lead window.
	if err := s.Schedule("@every 1h"); err != nil {
		t.Fatal(err)
	}
	s.mu.Lock()
	s.nextRun = time.Now().Add(100 * time.Millisecond)
	s.mu.Unlock()
	s.Start()
	select {
	case <-entered:
	case <-time.After(5 * time.Second):
		t.Fatal("generation 1 never reached the pre-check of A's occurrence")
	}

	// The burst, queued while generation 1 is busy.
	if err := s.Schedule("@every 2h"); err != nil { // B
		t.Fatal(err)
	}
	if err := s.Skip(); err != nil {
		t.Fatal(err)
	}
	if err := s.Postpone(10 * time.Minute); err != nil {
		t.Fatal(err)
	}
	s.HandleWakeUp()
	s.mu.Lock()
	queued := len(s.controls.pending)
	s.mu.Unlock()
	if queued != 4 {
		t.Fatalf("%d commands queued for generation 1, want the whole burst of 4", queued)
	}

	// Disable, then re-enable with C. C's occurrence is pinned 200 ms out, before Start, so the
	// new worker's first snapshot is the only schedule it has seen.
	s.Stop()
	if _, running := s.Status(); running {
		t.Fatal("Stop left the scheduler running")
	}
	const cronC = "@every 24h"
	if err := s.Schedule(cronC); err != nil {
		t.Fatal(err)
	}
	occurrenceC := time.Now().Add(200 * time.Millisecond)
	s.mu.Lock()
	s.nextRun = occurrenceC
	s.mu.Unlock()
	s.Start()
	if next, running := s.Status(); !running || !next.Equal(occurrenceC) {
		t.Fatalf("after re-enable: next %s running %v, want C's occurrence %s running", next, running, occurrenceC)
	}

	// Release the busy worker; it must leave without touching the burst or generation 2.
	close(release)
	select {
	case <-events.exited:
	case <-time.After(5 * time.Second):
		t.Fatal("generation 1 did not exit after it was stopped")
	}

	// C's occurrence is the one that fires.
	select {
	case <-taskRan:
	case <-time.After(5 * time.Second):
		next, _ := s.Status()
		t.Fatalf("C's occurrence never fired; next run is %s", next)
	}

	// Barrier: a wake sent now reaches generation 2 after everything already in its queue, and
	// after it has advanced past C's occurrence, so the state read below is settled.
	s.HandleWakeUp()
	select {
	case kind := <-events.received:
		if kind != ctrlWake {
			t.Fatalf("generation 2 received a %v command queued for generation 1", kind)
		}
	case <-time.After(5 * time.Second):
		t.Fatal("generation 2 never received the barrier wake")
	}
	select {
	case kind := <-events.received:
		t.Fatalf("a %v command was received after the barrier; only one command was sent to generation 2", kind)
	default:
	}

	if n := taskRuns.Load(); n != 1 {
		t.Fatalf("the task ran %d times; only C's occurrence may fire", n)
	}
	if n := preChecks.Load(); n != 2 {
		t.Fatalf("pre-check ran %d times; want A's parked call and C's occurrence", n)
	}
	sched, err := cron.ParseStandard(cronC)
	if err != nil {
		t.Fatal(err)
	}
	want := sched.Next(occurrenceC)
	if next, running := s.Status(); !running || !next.Equal(want) {
		t.Fatalf("after C ran: next %s running %v, want C's following occurrence %s", next, running, want)
	}
}

// Invariant: a schedule replacement survives a restart even when the stopped generation never
// applied it. Fixture: A is live and its worker is parked in A's pre-check, so it reads no
// commands; Schedule(B) queues. The scheduler is then stopped and started again with no new
// Schedule call. Before this was made explicit, B died with generation 1's queue and the
// restarted scheduler silently went back to A. No daemon path does this today (re-enabling
// always calls Schedule first), so this pins the API so a future caller cannot hit it.
func TestRestartKeepsUnappliedScheduleReplacement(t *testing.T) {
	events := captureSchedulerEvents(t)

	var taskRuns atomic.Int32
	entered := make(chan struct{})
	release := make(chan struct{})
	var parkOnce sync.Once
	s := NewScheduler(
		func() error { taskRuns.Add(1); return nil },
		func() error {
			parkOnce.Do(func() { close(entered); <-release })
			return nil
		},
		nil, nil,
	)
	t.Cleanup(s.Stop)

	if err := s.Schedule("@every 1h"); err != nil { // A
		t.Fatal(err)
	}
	s.mu.Lock()
	s.nextRun = time.Now().Add(100 * time.Millisecond)
	s.mu.Unlock()
	s.Start()
	select {
	case <-entered:
	case <-time.After(5 * time.Second):
		t.Fatal("generation 1 never reached the pre-check of A's occurrence")
	}

	const cronB = "@every 2h"
	if err := s.Schedule(cronB); err != nil {
		t.Fatal(err)
	}
	s.mu.Lock()
	queued := len(s.controls.pending)
	s.mu.Unlock()
	if queued != 1 {
		t.Fatalf("%d commands queued, want B's replacement", queued)
	}

	s.Stop()
	restarted := time.Now()
	s.Start() // no Schedule in between
	next, running := s.Status()
	if !running {
		t.Fatal("Start did not restart the scheduler")
	}
	// "@every" rounds to whole seconds, so compare the offset: B is two hours out, A one.
	if offset := next.Sub(restarted); offset < 2*time.Hour-2*time.Second || offset > 2*time.Hour+2*time.Second {
		t.Fatalf("after restart the next run is %s from now; want B's two-hour step, not A's one hour", offset)
	}

	close(release)
	select {
	case <-events.exited:
	case <-time.After(5 * time.Second):
		t.Fatal("generation 1 did not exit after it was stopped")
	}
	// Barrier: generation 2 reads only its own commands; the replacement queued for generation 1
	// is not received a second time, and B stays in place.
	s.HandleWakeUp()
	select {
	case kind := <-events.received:
		if kind != ctrlWake {
			t.Fatalf("generation 2 received a %v command queued for generation 1", kind)
		}
	case <-time.After(5 * time.Second):
		t.Fatal("generation 2 never received the barrier wake")
	}
	if again, _ := s.Status(); !again.Equal(next) {
		t.Fatalf("next run moved from %s to %s after the barrier", next, again)
	}
	if n := taskRuns.Load(); n != 0 {
		t.Fatalf("the task ran %d times; A's parked occurrence was stopped and B's is two hours out", n)
	}
	s.mu.Lock()
	leftover := s.requested
	s.mu.Unlock()
	if leftover != nil {
		t.Fatal("the applied replacement is still marked as requested")
	}
}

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
