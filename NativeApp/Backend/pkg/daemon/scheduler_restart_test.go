package daemon

import (
	"fmt"
	"testing"
	"time"
)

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
