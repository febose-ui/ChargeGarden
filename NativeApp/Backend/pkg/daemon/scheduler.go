package daemon

import (
	"fmt"
	"github.com/robfig/cron/v3"
	"sync"
	"time"
)

const (
	overdueTaskDelay = time.Second * 20 // delay for overdue tasks
	leadDuration     = time.Minute * 5  // leadDuration is the duration before the scheduled time to ask for confirmation.
	preCheckMaxTimes = 30
	preCheckInterval = time.Second * 10
)

type NotifyFunc func(data any)

// TaskFunc represents a runnable task.
type TaskFunc func() error

type Scheduler struct {
	OnUpcoming NotifyFunc // called before running the task
	OnError    NotifyFunc // called on task error
	Task       TaskFunc   // task callback
	PreCheck   TaskFunc   // health / condition check callback

	parser cron.Parser
	clock  schedulerClock

	schedule cron.Schedule
	nextRun  time.Time

	// requested is the latest schedule passed to Schedule while running that its worker has
	// not applied yet, and requestedSeq identifies it. Commands queued for a generation die
	// with it, but a schedule replacement must not: if the generation stops before applying
	// it, the next Start applies it, so Stop+Start never silently restores the old schedule.
	requested    cron.Schedule
	requestedSeq uint64
	scheduleSeq  uint64

	mu      sync.Mutex
	running bool

	controls *schedulerControlQueue
	stopCh   chan struct{}
}

// Each running generation has its own ordered queue. The signal is coalesced;
// enqueueing several commands while a worker is busy retains all their data.
type schedulerControlQueue struct {
	ready   chan struct{}
	pending []controlMsg
}

func newSchedulerControlQueue() *schedulerControlQueue {
	return &schedulerControlQueue{ready: make(chan struct{}, 1)}
}

// internal control kinds (not user visible events)
type controlKind int

const (
	ctrlRecalculate controlKind = iota // timer needs recalculation due to schedule change
	ctrlPostpone                       // next run postponed
	ctrlSkip                           // next run skipped
	ctrlWake                           // system woke up
)

type controlMsg struct {
	kind controlKind
	data any
}

// controlPostpone is sent by Postpone and carries the occurrence it was issued for. The run
// loop drops the message if that occurrence has already run (or was skipped, or the schedule
// changed): a stale postpone must not move the timer to a dead time — at best a phantom
// notification, at worst an early run of the next occurrence.
type controlPostpone struct {
	occurrence time.Time
	until      time.Time
}

// controlSchedule is sent by Schedule while running; seq lets the worker tell whether the
// schedule it applies is the latest one requested.
type controlSchedule struct {
	schedule cron.Schedule
	seq      uint64
}

func NewScheduler(task, preCheck TaskFunc, onUpcoming, onError NotifyFunc) *Scheduler {
	if task == nil {
		panic("task function cannot be nil")
	}

	s := &Scheduler{
		OnUpcoming: onUpcoming,
		OnError:    onError,
		Task:       task,
		PreCheck:   preCheck,
		parser:     cron.NewParser(cron.SecondOptional | cron.Minute | cron.Hour | cron.Dom | cron.Month | cron.Dow | cron.Descriptor),
		clock:      realSchedulerClock{},
		controls:   newSchedulerControlQueue(),
		stopCh:     make(chan struct{}),
	}
	return s
}

func (s *Scheduler) Stop() {
	s.mu.Lock()
	defer s.mu.Unlock()
	select {
	case <-s.stopCh: // already closed
	default:
		close(s.stopCh)
	}
	// Mark stopped now, not when the goroutine notices. Otherwise a Stop immediately followed by
	// Schedule+Start (disable then re-enable) saw running == true, sent the new schedule to the
	// exiting goroutine and returned early, leaving no scheduler running at all.
	s.running = false
}

// finishRun clears running only if no newer run has started since this goroutine's stopCh.
func (s *Scheduler) finishRun(stopCh <-chan struct{}) {
	s.mu.Lock()
	defer s.mu.Unlock()
	if s.stopCh == stopCh {
		s.running = false
	}
}

func (s *Scheduler) Start() {
	s.mu.Lock()
	defer s.mu.Unlock()
	if s.running {
		return
	}
	// Stop closes stopCh permanently. Reopen it for a new run or a later Start would launch
	// a goroutine that exits immediately, silently killing scheduled tasks for good.
	select {
	case <-s.stopCh:
		s.stopCh = make(chan struct{})
		// A fresh control channel keeps wake and skip commands with their generation.
		s.controls = newSchedulerControlQueue()
		// A replacement the stopped generation never applied is still the user's latest
		// choice; it is not a command for that generation, so it carries over.
		if s.requested != nil {
			s.schedule = s.requested
			s.nextRun = s.requested.Next(s.clock.Now())
			s.requested = nil
		}
	default:
	}
	s.running = true
	go s.runScheduled(s.stopCh, s.controls)
}

func (s *Scheduler) Schedule(cronExpr string) error {
	sh, err := s.parser.Parse(cronExpr)
	if err != nil {
		return err
	}

	s.mu.Lock()
	defer s.mu.Unlock()
	s.scheduleSeq++
	if s.running {
		s.requested = sh
		s.requestedSeq = s.scheduleSeq
		s.enqueueControlLocked(ctrlRecalculate, controlSchedule{schedule: sh, seq: s.scheduleSeq})
	} else {
		// Applied now, and newer than any replacement a stopped generation left unapplied.
		s.schedule = sh
		s.nextRun = sh.Next(s.clock.Now())
		s.requested = nil
	}
	return nil
}

// HandleWakeUp notifies the scheduler that the system has woken up.
// It triggers a recalculation of the timer to account for time spent in sleep.
func (s *Scheduler) HandleWakeUp() {
	s.mu.Lock()
	defer s.mu.Unlock()
	if s.running {
		s.enqueueControlLocked(ctrlWake, nil)
	}
}

// Postpone postpones the next scheduled run by the given duration.
func (s *Scheduler) Postpone(d time.Duration) error {
	if d <= 0 {
		return fmt.Errorf("postpone duration must be positive")
	}

	s.mu.Lock()
	defer s.mu.Unlock()
	if !s.running || s.schedule == nil || s.nextRun.IsZero() {
		return fmt.Errorf("no active schedule to postpone")
	}
	orig := s.nextRun
	next := s.schedule.Next(orig).Truncate(time.Second)

	pp := orig.Add(d).Truncate(time.Second)
	if pp.Compare(next) >= 0 {
		return fmt.Errorf("postpone duration too long")
	}

	s.enqueueControlLocked(ctrlPostpone, controlPostpone{occurrence: orig, until: pp})
	return nil
}

// Skip skips the next scheduled run.
func (s *Scheduler) Skip() error {
	s.mu.Lock()
	defer s.mu.Unlock()
	if s.schedule == nil || s.nextRun.IsZero() {
		return fmt.Errorf("no active schedule to skip")
	}
	s.nextRun = s.schedule.Next(s.nextRun)
	if s.running {
		s.enqueueControlLocked(ctrlSkip, nil)
	}
	return nil
}

func (s *Scheduler) Status() (nextRun time.Time, running bool) {
	s.mu.Lock()
	defer s.mu.Unlock()

	nextRun = s.nextRun
	running = s.running
	return
}
