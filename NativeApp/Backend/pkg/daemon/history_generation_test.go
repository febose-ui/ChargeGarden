package daemon

import (
	"sync"
	"sync/atomic"
	"testing"
	"time"
)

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
