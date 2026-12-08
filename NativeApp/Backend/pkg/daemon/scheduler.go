package daemon

import (
	"fmt"
	"sync"
	"time"

	"github.com/robfig/cron/v3"
	"github.com/sirupsen/logrus"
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
			s.nextRun = s.requested.Next(time.Now())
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
		s.nextRun = sh.Next(time.Now())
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

func schedulerStopped(stopCh <-chan struct{}) bool {
	select {
	case <-stopCh:
		return true
	default:
		return false
	}
}

func (s *Scheduler) runScheduled(stopCh <-chan struct{}, controls *schedulerControlQueue) {
	defer func() {
		s.finishRun(stopCh)
		logrus.Debug("scheduler stopped")
	}()

	logrus.Debug("scheduler started")

	for !schedulerStopped(stopCh) {
		leading := true

		attempts := 0
		var precheckErr error

		schedule, occurrence := s.snapshot()
		nextRun := occurrence
		var timer *time.Timer
		if schedule == nil || nextRun.IsZero() {
			timer = time.NewTimer(time.Hour * 10000)
		} else {
			wait := time.Until(nextRun) - leadDuration
			if wait < 0 {
				wait = 0
			}
			timer = time.NewTimer(wait)
		}

		for {
			select {
			case <-timer.C:
				if schedulerStopped(stopCh) {
					return
				}
				if schedule == nil || nextRun.IsZero() {
					break
				}

				if leading {
					logrus.Debugf("upcoming scheduled task at %s", nextRun.Format(time.DateTime))
					leading = false
					runWait := time.Until(nextRun)
					if runWait <= 0 {
						runWait = overdueTaskDelay
						logrus.Debugf("task overdue/due, delaying %s", runWait)
					}
					timer.Reset(runWait)
					s.sendNotify(time.Now().Add(runWait))
					continue
				}

				logrus.Debugf("running scheduled task at %s", nextRun.Format(time.DateTime))

				if s.PreCheck != nil {
					if err := s.PreCheck(); err != nil {
						if precheckErr == nil || err.Error() != precheckErr.Error() {
							precheckErr = err
							s.sendError(fmt.Errorf("precheck failed: %v", err))
						}

						attempts++
						if attempts <= preCheckMaxTimes {
							logrus.Debugf("precheck failed (%d/%d): %v; retrying in %s", attempts, preCheckMaxTimes, err, preCheckInterval)
							timer.Reset(preCheckInterval)
							continue
						}

						timer.Stop()
						s.advanceNextRun(stopCh, occurrence)
						break
					}
				}

				timer.Stop()

				if s.advanceNextRun(stopCh, occurrence) {
					go func() {
						if schedulerStopped(stopCh) {
							return
						}
						if err := s.Task(); err != nil {
							s.sendError(fmt.Errorf("task failed: %v", err))
						}
					}()
				}
			case <-stopCh:
				timer.Stop()
				return
			case <-controls.ready:
				if schedulerStopped(stopCh) {
					timer.Stop()
					return
				}
				msg := s.popControl(controls)
				logrus.WithFields(logrus.Fields{
					"kind": msg.kind,
					"data": msg.data,
				}).Debug("received control msg")

				switch msg.kind {
				case ctrlRecalculate:
					timer.Stop()
					cs := msg.data.(controlSchedule)
					s.mu.Lock()
					if s.stopCh == stopCh && s.running {
						s.schedule = cs.schedule
						s.nextRun = cs.schedule.Next(time.Now())
						if s.requestedSeq == cs.seq {
							s.requested = nil
						}
					}
					s.mu.Unlock()
				case ctrlPostpone: // only postpone current run
					p := msg.data.(controlPostpone)
					if !nextRun.Equal(p.occurrence) {
						logrus.WithFields(logrus.Fields{
							"current":  nextRun.Format(time.DateTime),
							"staleFor": p.occurrence.Format(time.DateTime),
						}).Debug("dropping stale postpone")
						continue
					}
					nextRun = p.until
					wait := time.Until(p.until)
					if leading {
						// Postponing before the lead notification moves the whole lead
						// window: upcoming at until-leadDuration, run at until. Resetting
						// only to until used to fire the lead branch at the postponed time,
						// find the run overdue and execute it 20 s late with no lead notice.
						wait -= leadDuration
					}
					if wait < 0 {
						wait = 0
					}
					timer.Reset(wait)
					continue
				case ctrlSkip:
					timer.Stop()
				case ctrlWake:
					if !timer.Stop() {
						select {
						case <-timer.C:
						default:
						}
					}
					if schedule == nil || nextRun.IsZero() {
						timer.Reset(time.Hour * 10000)
						continue
					}
					var target time.Time
					if leading {
						target = nextRun.Add(-leadDuration)
					} else {
						target = nextRun
					}
					wait := time.Until(target)
					if wait <= 0 {
						wait = overdueTaskDelay
						logrus.Debugf("system woke up, task overdue/due, delaying %s", wait)
					} else {
						logrus.Debugf("system woke up, resetting timer to %s", wait)
					}
					timer.Reset(wait)
					continue
				}
			}

			break
		}
	}
}

func (s *Scheduler) snapshot() (cron.Schedule, time.Time) {
	s.mu.Lock()
	defer s.mu.Unlock()
	return s.schedule, s.nextRun
}

// advanceNextRun claims the original cron occurrence under the same lock Skip
// uses. A postpone can move the timer without changing the cron occurrence.
func (s *Scheduler) advanceNextRun(stopCh <-chan struct{}, occurrence time.Time) bool {
	s.mu.Lock()
	defer s.mu.Unlock()
	if s.stopCh != stopCh || !s.running || s.schedule == nil || !s.nextRun.Equal(occurrence) {
		return false
	}
	s.nextRun = s.schedule.Next(occurrence)
	return true
}

func (s *Scheduler) sendNotify(runAt time.Time) {
	if s.OnUpcoming == nil {
		return
	}

	go s.OnUpcoming(runAt)
}

func (s *Scheduler) sendError(err error) {
	if s.OnError == nil {
		return
	}

	go s.OnError(err)
}

// The caller holds mu so a command cannot be sent to a different generation.
func (s *Scheduler) enqueueControlLocked(kind controlKind, data any) {
	queue := s.controls
	if len(queue.pending) == 0 {
		queue.ready <- struct{}{}
	}
	queue.pending = append(queue.pending, controlMsg{kind: kind, data: data})
}

func (s *Scheduler) popControl(queue *schedulerControlQueue) controlMsg {
	s.mu.Lock()
	defer s.mu.Unlock()
	msg := queue.pending[0]
	queue.pending[0] = controlMsg{}
	queue.pending = queue.pending[1:]
	if len(queue.pending) > 0 {
		queue.ready <- struct{}{}
	} else {
		queue.pending = nil
	}
	return msg
}
