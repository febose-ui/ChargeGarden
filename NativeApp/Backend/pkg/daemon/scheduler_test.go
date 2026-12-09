package daemon

import (
	"errors"
	"fmt"
	"sync/atomic"
	"testing"
	"time"

	"github.com/robfig/cron/v3"
)

func TestCronParse(t *testing.T) {
	parser := cron.NewParser(cron.SecondOptional | cron.Minute | cron.Hour | cron.Dom | cron.Month | cron.Dow | cron.Descriptor)
	schedule, err := parser.Parse("@every 10m")
	if err != nil {
		t.Fatalf("failed to parse cron expression: %v", err)
	}

	now := time.Now()
	next1 := schedule.Next(now)
	t.Logf("next1: %v", next1)
	next2 := schedule.Next(next1)
	t.Logf("next2: %v", next2)

	if !next2.After(next1) {
		t.Fatalf("expected next2 to be after next1, got next1=%v next2=%v", next1, next2)
	}
}

func TestSchedulerRejectsInvalidInputWithoutChangingState(t *testing.T) {
	defer func() {
		if recover() == nil {
			t.Fatal("NewScheduler should reject a nil task")
		}
	}()
	_ = NewScheduler(nil, nil, nil, nil)
}

func TestSchedulerControlValidation(t *testing.T) {
	s := NewScheduler(func() error { return nil }, nil, nil, nil)

	if err := s.Schedule("not a cron expression"); err == nil {
		t.Fatal("invalid cron expression should be rejected")
	}
	if next, running := s.Status(); !next.IsZero() || running {
		t.Fatalf("invalid schedule changed state: next=%v running=%v", next, running)
	}
	if err := s.Postpone(time.Minute); err == nil {
		t.Fatal("postpone without an active schedule should be rejected")
	}
	if err := s.Skip(); err == nil {
		t.Fatal("skip without an active schedule should be rejected")
	}
	if err := s.Schedule("@every 1h"); err != nil {
		t.Fatal(err)
	}
	for _, d := range []time.Duration{0, -time.Second} {
		if err := s.Postpone(d); err == nil {
			t.Fatalf("non-positive postpone duration %v should be rejected", d)
		}
	}
	if err := s.Postpone(2 * time.Hour); err == nil {
		t.Fatal("postponing past the following occurrence should be rejected")
	}
}

func TestSchedulerScheduleStatus(t *testing.T) {
	s := NewScheduler(func() error { return nil }, nil, nil, nil)

	if err := s.Schedule("@every 1m"); err != nil {
		t.Fatalf("Schedule returned error: %v", err)
	}

	next, running := s.Status()
	if running {
		t.Fatalf("scheduler should not be running")
	}
	if next.IsZero() {
		t.Fatalf("next run should be set after scheduling")
	}
}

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

func TestSchedulerRestartAfterStop(t *testing.T) {
	taskCh := make(chan struct{}, 4)
	s := NewScheduler(func() error { taskCh <- struct{}{}; return nil }, nil, nil, nil)
	if err := s.Schedule("@every 1s"); err != nil {
		t.Fatal(err)
	}
	s.mu.Lock()
	s.nextRun = time.Now().Add(50 * time.Millisecond)
	s.mu.Unlock()
	s.Start()
	select {
	case <-taskCh:
	case <-time.After(2 * time.Second):
		t.Fatal("task did not run before stop")
	}
	s.Stop()
	deadline := time.Now().Add(time.Second)
	for {
		_, running := s.Status()
		if !running {
			break
		}
		if time.Now().After(deadline) {
			t.Fatal("scheduler did not stop")
		}
		time.Sleep(10 * time.Millisecond)
	}
	select {
	case <-taskCh:
	default:
	}

	// Re-enabling a schedule must launch a goroutine that actually runs; Stop had closed stopCh.
	s.mu.Lock()
	s.nextRun = time.Now().Add(50 * time.Millisecond)
	s.mu.Unlock()
	s.Start()
	defer s.Stop()
	select {
	case <-taskCh:
	case <-time.After(2 * time.Second):
		t.Fatal("task did not run after scheduler restart")
	}
}

// Disabling and immediately re-enabling a schedule (no wait between Stop and Start) must leave a
// running scheduler; Start used to see the exiting goroutine's running flag and do nothing.
func TestSchedulerImmediateRestart(t *testing.T) {
	taskCh := make(chan struct{}, 4)
	s := NewScheduler(func() error { taskCh <- struct{}{}; return nil }, nil, nil, nil)
	if err := s.Schedule("@every 1h"); err != nil {
		t.Fatal(err)
	}
	s.Start()
	for i := 0; i < 50; i++ {
		s.Stop()
		if err := s.Schedule("@every 2s"); err != nil {
			t.Fatal(err)
		}
		s.Start()
	}
	defer s.Stop()
	time.Sleep(20 * time.Millisecond) // let any exiting goroutines finish
	if _, running := s.Status(); !running {
		t.Fatal("scheduler not running after immediate stop/start")
	}
	select {
	case <-taskCh:
	case <-time.After(3 * time.Second):
		t.Fatal("task did not run after immediate restart")
	}
}

func TestSchedulerConcurrentWakeAndRestart(t *testing.T) {
	s := NewScheduler(func() error { return nil }, nil, nil, nil)
	s.Start()
	defer s.Stop()
	start := make(chan struct{})
	done := make(chan struct{})
	go func() {
		defer close(done)
		<-start
		for i := 0; i < 500; i++ {
			s.HandleWakeUp()
		}
	}()
	close(start)
	for i := 0; i < 100; i++ {
		s.Stop()
		s.Start()
	}
	<-done
	if _, running := s.Status(); !running {
		t.Fatal("the latest scheduler generation must remain running")
	}
}

func TestSchedulerRetainsLatestScheduleInBurst(t *testing.T) {
	s := NewScheduler(func() error { return nil }, nil, nil, nil)
	// Model a live worker that hasn't had a chance to read any controls yet.
	s.running = true
	for hour := 1; hour <= 6; hour++ {
		if err := s.Schedule(fmt.Sprintf("@every %dh", hour)); err != nil {
			t.Fatal(err)
		}
	}
	s.running = false
	s.Start()
	defer s.Stop()
	deadline := time.Now().Add(2 * time.Second)
	for time.Now().Before(deadline) {
		if next, _ := s.Status(); time.Until(next) > 5*time.Hour {
			return
		}
		time.Sleep(5 * time.Millisecond)
	}
	next, _ := s.Status()
	t.Fatalf("the final 6h schedule was lost; next run in %v", time.Until(next))
}

func TestSchedulerRunCycle(t *testing.T) {
	notifyCh := make(chan struct{}, 1)
	taskCh := make(chan struct{}, 1)
	errCh := make(chan error, 1)
	var preChecks int32

	task := func() error {
		taskCh <- struct{}{}
		return nil
	}

	preCheck := func() error {
		atomic.AddInt32(&preChecks, 1)
		return nil
	}

	beforeRun := func(data any) {
		notifyCh <- struct{}{}
	}

	onError := func(data any) {
		if err, ok := data.(error); ok {
			errCh <- err
		}
	}

	s := NewScheduler(task, preCheck, beforeRun, onError)
	if err := s.Schedule("@every 1s"); err != nil {
		t.Fatalf("Schedule returned error: %v", err)
	}

	s.mu.Lock()
	s.nextRun = time.Now().Add(50 * time.Millisecond)
	s.mu.Unlock()

	s.Start()
	defer s.Stop()

	select {
	case <-notifyCh:
	case <-time.After(time.Second):
		t.Fatalf("did not receive before-run notification in time")
	}

	select {
	case <-taskCh:
	case <-time.After(2 * time.Second):
		t.Fatalf("task did not execute in time")
	}

	if atomic.LoadInt32(&preChecks) == 0 {
		t.Fatalf("precheck should have been executed")
	}

	select {
	case err := <-errCh:
		t.Fatalf("unexpected error callback: %v", err)
	default:
	}
}

func TestSchedulerPreCheckFailure(t *testing.T) {
	taskCh := make(chan struct{}, 1)
	errCh := make(chan error, 2)

	task := func() error {
		taskCh <- struct{}{}
		return nil
	}

	preCheck := func() error {
		return errors.New("boom")
	}

	onError := func(data any) {
		if err, ok := data.(error); ok {
			errCh <- err
		}
	}

	s := NewScheduler(task, preCheck, nil, onError)
	if err := s.Schedule("@every 1s"); err != nil {
		t.Fatalf("Schedule returned error: %v", err)
	}

	forcedNext := time.Now().Add(50 * time.Millisecond)

	s.mu.Lock()
	s.nextRun = forcedNext
	s.mu.Unlock()

	s.Start()
	defer s.Stop()

	select {
	case <-errCh:
	case <-time.After(time.Second):
		t.Fatalf("expected error callback from failed precheck")
	}

	select {
	case <-taskCh:
		t.Fatalf("task should not execute when precheck fails")
	default:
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
