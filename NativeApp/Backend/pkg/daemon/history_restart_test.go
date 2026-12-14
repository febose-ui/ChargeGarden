package daemon

import (
	"sync"
	"sync/atomic"
	"testing"
	"time"

	"github.com/robfig/cron/v3"
)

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
