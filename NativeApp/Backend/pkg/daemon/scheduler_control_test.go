package daemon

import (
	"testing"
	"time"
)

func TestSchedulerSkip(t *testing.T) {
	s := NewScheduler(func() error { return nil }, nil, nil, nil)
	if err := s.Schedule("@every 10m"); err != nil {
		t.Fatalf("Schedule returned error: %v", err)
	}

	orig, _ := s.Status()
	if orig.IsZero() {
		t.Fatalf("expected next run after scheduling")
	}

	s.Start()
	defer s.Stop()

	s.Skip()
	skipped, _ := s.Status()
	if !skipped.After(orig) {
		t.Fatalf("expected skip to move schedule forward, got %v <= %v", skipped, orig)
	}
}

func TestSchedulerSkipDuringPreCheck(t *testing.T) {
	taskCh := make(chan struct{}, 1)
	notifyCh := make(chan struct{}, 2)
	preCheckStarted := make(chan struct{}, 1)
	preCheckRelease := make(chan struct{})
	s := NewScheduler(
		func() error { taskCh <- struct{}{}; return nil },
		func() error {
			preCheckStarted <- struct{}{}
			<-preCheckRelease
			return nil
		},
		func(any) { notifyCh <- struct{}{} },
		nil,
	)
	if err := s.Schedule("@every 1m"); err != nil {
		t.Fatal(err)
	}
	s.nextRun = time.Now().Add(250 * time.Millisecond)
	wantNext := s.schedule.Next(s.nextRun)
	s.Start()
	defer s.Stop()

	select {
	case <-preCheckStarted:
	case <-time.After(2 * time.Second):
		close(preCheckRelease)
		t.Fatal("the first occurrence did not reach its precheck")
	}
	skipErr := s.Skip()
	close(preCheckRelease)
	if skipErr != nil {
		t.Fatal(skipErr)
	}

	// Wait for the worker to move past the skipped occurrence. Both the original
	// run and the next run are inside the lead window and send a notification.
	for range 2 {
		select {
		case <-taskCh:
			t.Fatal("the skipped occurrence ran")
		case <-notifyCh:
		case <-time.After(2 * time.Second):
			t.Fatal("the scheduler did not arm the following occurrence")
		}
	}
	if next, _ := s.Status(); !next.Equal(wantNext) {
		t.Fatalf("next run = %v after skipping, want %v", next, wantNext)
	}
}

// Postponing before the lead notification must move the whole lead window — upcoming at
// until-leadDuration, run at until. Resetting the timer only to the postponed time fired the
// lead branch at pp itself, declared the run overdue and executed it 20 s late with no notice.
func TestSchedulerPostponeDuringLeadWindow(t *testing.T) {
	notifyCh := make(chan struct{}, 1)
	s := NewScheduler(func() error { return nil }, nil, func(any) { notifyCh <- struct{}{} }, nil)
	if err := s.Schedule("@every 1h"); err != nil {
		t.Fatal(err)
	}

	// Far enough out that the lead notification (5 minutes ahead) has not fired yet.
	orig := time.Now().Add(leadDuration + 2*time.Second)
	s.mu.Lock()
	s.nextRun = orig
	s.mu.Unlock()

	s.Start()
	defer s.Stop()

	if err := s.Postpone(2 * time.Second); err != nil {
		t.Fatalf("Postpone: %v", err)
	}
	select {
	case <-notifyCh:
	case <-time.After(6 * time.Second):
		t.Fatal("postponing during the lead window did not re-arm the lead notification")
	}
}

// A postpone left in the control channel after its occurrence already ran must be dropped:
// applying it would move the timer to a dead time — a phantom notification at best, an early
// run of the next occurrence at worst.
func TestSchedulerDropsStalePostpone(t *testing.T) {
	notifyCh := make(chan struct{}, 1)
	taskCh := make(chan struct{}, 4)
	s := NewScheduler(func() error { taskCh <- struct{}{}; return nil }, nil, func(any) { notifyCh <- struct{}{} }, nil)
	if err := s.Schedule("@every 1h"); err != nil {
		t.Fatal(err)
	}

	orig := time.Now().Add(50 * time.Millisecond)
	s.mu.Lock()
	s.nextRun = orig
	s.mu.Unlock()
	s.Start()
	defer s.Stop()

	// Let the occurrence run and its lead notification fire.
	<-notifyCh
	<-taskCh

	// Re-arm far in the future, then deliver a postpone that still targets the finished run.
	s.mu.Lock()
	s.nextRun = time.Now().Add(time.Hour)
	s.mu.Unlock()
	s.HandleWakeUp()
	s.mu.Lock()
	s.enqueueControlLocked(ctrlPostpone, controlPostpone{occurrence: orig, until: orig.Add(time.Minute)})
	s.mu.Unlock()

	select {
	case <-taskCh:
		t.Fatal("a stale postpone ran the next occurrence early")
	case <-notifyCh:
		t.Fatal("a stale postpone produced a phantom notification")
	case <-time.After(3 * time.Second):
	}
}
