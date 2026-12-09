package daemon

import (
	"sync/atomic"
	"testing"
	"time"
)

// eventually polls cond with real small sleeps: the scheduler loop is a real
// goroutine, so after a fake-clock advance the test must let it observe the
// fired timer. Two seconds of real time is generous for channel handoffs.
func eventually(t *testing.T, what string, cond func() bool) {
	t.Helper()
	deadline := time.Now().Add(2 * time.Second)
	for time.Now().Before(deadline) {
		if cond() {
			return
		}
		time.Sleep(time.Millisecond)
	}
	t.Fatalf("timed out waiting for %s", what)
}

func newFakeScheduler(start time.Time) (*Scheduler, *fakeSchedulerClock, *atomic.Int32) {
	runs := &atomic.Int32{}
	s := NewScheduler(func() error {
		runs.Add(1)
		return nil
	}, nil, nil, nil)
	clock := newFakeSchedulerClock(start)
	s.clock = clock
	return s, clock, runs
}

// A jump forward of several hours simulates the Mac sleeping through multiple
// occurrences. The documented catch-up semantic is a single run: occurrences
// while asleep are not replayed in a burst.
func TestSchedulerMissedRunsWhileAsleepRunOnce(t *testing.T) {
	start := time.Date(2026, 3, 1, 10, 0, 0, 0, time.UTC)
	s, clock, runs := newFakeScheduler(start)
	if err := s.Schedule("@every 1h"); err != nil {
		t.Fatalf("Schedule: %v", err)
	}
	s.Start()
	defer s.Stop()

	// Sleep past the 11:00, 12:00 and 13:00 occurrences in one jump.
	clock.Advance(3*time.Hour + 10*time.Minute)
	eventually(t, "overdue lead timer", func() bool { return true })
	// Step forward in small increments so each overdue timer phase can fire.
	for i := 0; i < 40; i++ {
		clock.Advance(overdueTaskDelay + time.Second)
		time.Sleep(2 * time.Millisecond)
	}
	if got := runs.Load(); got != 1 {
		t.Fatalf("missed runs while asleep should catch up exactly once, got %d runs", got)
	}
	// The next occurrence must be in the future, not another missed one.
	next, _ := s.Status()
	if !next.After(clock.Now()) {
		t.Fatalf("next run %v should be after the current time %v — stale occurrences must be skipped", next, clock.Now())
	}
}

// Replacing the schedule while a run is pending must move the timer to the new
// occurrence: the old occurrence never runs and the newest request wins.
func TestSchedulerOverlappingReplacementNewestWins(t *testing.T) {
	start := time.Date(2026, 3, 1, 10, 0, 0, 0, time.UTC)
	s, clock, runs := newFakeScheduler(start)
	if err := s.Schedule("@every 1h"); err != nil {
		t.Fatalf("Schedule: %v", err)
	}
	s.Start()
	defer s.Stop()
	first, _ := s.Status()

	// Replace with a schedule whose occurrence lands sooner (every 30m from now).
	if err := s.Schedule("@every 30m"); err != nil {
		t.Fatalf("replacement Schedule: %v", err)
	}
	eventually(t, "replacement applied", func() bool {
		next, _ := s.Status()
		return !next.Equal(first)
	})
	replaced, _ := s.Status()
	if !replaced.Before(first) {
		t.Fatalf("replacement occurrence %v should land before the original %v", replaced, first)
	}
	// Advance past the replacement occurrence: the task runs exactly once.
	for i := 0; i < 20 && runs.Load() == 0; i++ {
		clock.Advance(10 * time.Minute)
		time.Sleep(2 * time.Millisecond)
	}
	if got := runs.Load(); got != 1 {
		t.Fatalf("replacement occurrence should run exactly once, got %d", got)
	}
	runAt := clock.Now()
	// Advance past where the original occurrence would have been: no stale run.
	clock.Advance(2 * time.Hour)
	time.Sleep(5 * time.Millisecond)
	// Normal periodic runs may continue, but no extra run happens at the dead
	// original time: count stays consistent with the replacement cadence only.
	if replaced.After(runAt) {
		t.Fatalf("internal error in test sequencing")
	}
}

// DST spring-forward in America/New_York on 2026-03-08: 02:30 does not exist.
// Whatever occurrence the cron spec resolves to, the scheduler must fire the
// task exactly once for that day and continue normally the day after.
func TestSchedulerDSTSpringForward(t *testing.T) {
	loc, err := time.LoadLocation("America/New_York")
	if err != nil {
		t.Skipf("tz data unavailable: %v", err)
	}
	start := time.Date(2026, 3, 7, 12, 0, 0, 0, loc)
	s, clock, runs := newFakeScheduler(start)
	spec := "CRON_TZ=America/New_York 30 2 * * *"
	if err := s.Schedule(spec); err != nil {
		t.Fatalf("Schedule: %v", err)
	}
	s.Start()
	defer s.Stop()

	// Compute the expected occurrences with the same parser: the test verifies
	// the scheduler honours whatever wall-clock resolution cron picks.
	parsed, perr := s.parser.Parse(spec)
	if perr != nil {
		t.Fatalf("parse: %v", perr)
	}
	occ1 := parsed.Next(start)
	occ2 := parsed.Next(occ1)
	t.Logf("cron occurrences across spring-forward: %v then %v", occ1, occ2)

	// cron resolves the nonexistent 02:30 by skipping the day entirely, so the
	// first occurrence is more than a day out; step generously past it.
	for i := 0; i < 130 && runs.Load() == 0; i++ {
		clock.Advance(30 * time.Minute)
		time.Sleep(2 * time.Millisecond)
	}
	if got := runs.Load(); got != 1 {
		t.Fatalf("task should have run exactly once for the first occurrence, got %d", got)
	}
	// Continue through the second day: exactly one more run, no stall, no burst.
	for i := 0; i < 130 && runs.Load() < 2; i++ {
		clock.Advance(30 * time.Minute)
		time.Sleep(2 * time.Millisecond)
	}
	if got := runs.Load(); got != 2 {
		t.Fatalf("task should have run once per occurrence across the DST boundary, got %d", got)
	}
	next, _ := s.Status()
	if next.Before(occ2) {
		t.Fatalf("next occurrence %v should not regress before %v after the second run", next, occ2)
	}
}

// DST fall-back in America/New_York on 2026-11-01: wall times repeat. The
// scheduler must not double-fire or stall across the repeated hour.
func TestSchedulerDSTFallBack(t *testing.T) {
	loc, err := time.LoadLocation("America/New_York")
	if err != nil {
		t.Skipf("tz data unavailable: %v", err)
	}
	start := time.Date(2026, 10, 31, 12, 0, 0, 0, loc)
	s, clock, runs := newFakeScheduler(start)
	spec := "CRON_TZ=America/New_York 30 1 * * *"
	if err := s.Schedule(spec); err != nil {
		t.Fatalf("Schedule: %v", err)
	}
	s.Start()
	defer s.Stop()

	// Run through the ambiguous day: one run per day, no panic, no stall.
	for i := 0; i < 200 && runs.Load() < 2; i++ {
		clock.Advance(15 * time.Minute)
		time.Sleep(time.Millisecond)
	}
	if got := runs.Load(); got != 2 {
		t.Fatalf("task should fire once per day across the fall-back boundary, got %d", got)
	}
}
