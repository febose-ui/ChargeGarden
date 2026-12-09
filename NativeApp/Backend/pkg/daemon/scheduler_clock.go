package daemon

import (
	"sync"
	"time"
)

// schedulerClock abstracts time so scheduler edge cases (DST transitions,
// overlapping schedules, missed runs while asleep) can be tested with a fake
// clock instead of real-time sleeps. Production uses realSchedulerClock; the
// zero-cost wrapper calls the same time package functions the loop used before.
type schedulerClock interface {
	Now() time.Time
	NewTimer(d time.Duration) schedulerTimer
}

type schedulerTimer interface {
	C() <-chan time.Time
	Stop() bool
	Reset(d time.Duration) bool
}

type realSchedulerClock struct{}

func (realSchedulerClock) Now() time.Time { return time.Now() }

func (realSchedulerClock) NewTimer(d time.Duration) schedulerTimer {
	return realSchedulerTimer{timer: time.NewTimer(d)}
}

type realSchedulerTimer struct {
	timer *time.Timer
}

func (t realSchedulerTimer) C() <-chan time.Time        { return t.timer.C }
func (t realSchedulerTimer) Stop() bool                 { return t.timer.Stop() }
func (t realSchedulerTimer) Reset(d time.Duration) bool { return t.timer.Reset(d) }

// fakeSchedulerClock is a manually advanced clock for tests. Timers fire only
// when Advance moves time past their deadline, which mirrors how a real system
// timer behaves across sleep: nothing fires while time does not move, and a
// deadline crossed during the jump fires once afterwards.
type fakeSchedulerClock struct {
	mu     sync.Mutex
	now    time.Time
	timers map[*fakeSchedulerTimer]struct{}
}

func newFakeSchedulerClock(start time.Time) *fakeSchedulerClock {
	return &fakeSchedulerClock{now: start, timers: map[*fakeSchedulerTimer]struct{}{}}
}

func (c *fakeSchedulerClock) Now() time.Time {
	c.mu.Lock()
	defer c.mu.Unlock()
	return c.now
}

func (c *fakeSchedulerClock) NewTimer(d time.Duration) schedulerTimer {
	c.mu.Lock()
	defer c.mu.Unlock()
	t := &fakeSchedulerTimer{
		clock:    c,
		c:        make(chan time.Time, 1),
		deadline: c.now.Add(d),
		active:   true,
	}
	c.timers[t] = struct{}{}
	return t
}

// Advance moves the clock forward and fires every timer whose deadline the jump
// reached or crossed, in deadline order. Each fires once with its deadline as the
// channel value, matching time.Timer semantics.
func (c *fakeSchedulerClock) Advance(d time.Duration) {
	c.mu.Lock()
	fireTime := c.now.Add(d)
	c.now = fireTime
	var fired []*fakeSchedulerTimer
	for t := range c.timers {
		if t.active && !t.deadline.After(fireTime) {
			fired = append(fired, t)
		}
	}
	c.mu.Unlock()
	for _, t := range fired {
		t.fire()
	}
}

type fakeSchedulerTimer struct {
	clock    *fakeSchedulerClock
	c        chan time.Time
	deadline time.Time
	active   bool
}

func (t *fakeSchedulerTimer) fire() {
	t.clock.mu.Lock()
	if !t.active {
		t.clock.mu.Unlock()
		return
	}
	t.active = false
	delete(t.clock.timers, t)
	deadline := t.deadline
	t.clock.mu.Unlock()
	select {
	case t.c <- deadline:
	default:
	}
}

func (t *fakeSchedulerTimer) C() <-chan time.Time { return t.c }

func (t *fakeSchedulerTimer) Stop() bool {
	t.clock.mu.Lock()
	defer t.clock.mu.Unlock()
	was := t.active
	t.active = false
	delete(t.clock.timers, t)
	return was
}

func (t *fakeSchedulerTimer) Reset(d time.Duration) bool {
	t.clock.mu.Lock()
	defer t.clock.mu.Unlock()
	was := t.active
	t.deadline = t.clock.now.Add(d)
	t.active = true
	t.clock.timers[t] = struct{}{}
	return was
}
