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

	mu      sync.Mutex
	running bool

	controlCh chan controlMsg
	stopCh    chan struct{}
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
		controlCh:  make(chan controlMsg, 4),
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
		// A fresh control channel for the new run: the exiting goroutine keeps consuming from
		// the old one (captured in runScheduled), so it can never swallow a control message
		// meant for the new run. Sharing the channel (as Stop→Start used to) let the exiting
		// goroutine eat a ctrlWake/ctrlSkip aimed at its successor.
		s.controlCh = make(chan controlMsg, 4)
	default:
	}
	s.running = true
	go s.runScheduled(s.stopCh)
}

func (s *Scheduler) Schedule(cronExpr string) error {
	sh, err := s.parser.Parse(cronExpr)
	if err != nil {
		return err
	}

	s.mu.Lock()
	running := s.running
	if !running {
		s.schedule = sh
		s.nextRun = sh.Next(time.Now())
	}
	s.mu.Unlock()

	if running {
		s.trySendControl(ctrlRecalculate, sh)
	}
	return nil
}

// HandleWakeUp notifies the scheduler that the system has woken up.
// It triggers a recalculation of the timer to account for time spent in sleep.
func (s *Scheduler) HandleWakeUp() {
	s.trySendControl(ctrlWake, nil)
}

// Postpone postpones the next scheduled run by the given duration.
func (s *Scheduler) Postpone(d time.Duration) error {
	if d <= 0 {
		return fmt.Errorf("postpone duration must be positive")
	}

	s.mu.Lock()
	if s.schedule == nil || s.nextRun.IsZero() {
		s.mu.Unlock()
		return fmt.Errorf("no active schedule to postpone")
	}
	orig := s.nextRun
	next := s.schedule.Next(orig).Truncate(time.Second)
	running := s.running
	s.mu.Unlock()

	if !running {
		return fmt.Errorf("no active schedule to postpone")
	}

	pp := orig.Add(d).Truncate(time.Second)
	if pp.Compare(next) >= 0 {
		return fmt.Errorf("postpone duration too long")
	}

	s.trySendControl(ctrlPostpone, controlPostpone{occurrence: orig, until: pp})
	return nil
}

// Skip skips the next scheduled run.
func (s *Scheduler) Skip() error {
	s.mu.Lock()
	if s.schedule == nil || s.nextRun.IsZero() {
		s.mu.Unlock()
		return fmt.Errorf("no active schedule to skip")
	}
	next := s.schedule.Next(s.nextRun)
	if !s.running {
		s.nextRun = next
		s.mu.Unlock()
		return nil
	}
	s.nextRun = next
	s.mu.Unlock()
	s.trySendControl(ctrlSkip, nil)
	return nil
}

func (s *Scheduler) Status() (nextRun time.Time, running bool) {
	s.mu.Lock()
	defer s.mu.Unlock()

	nextRun = s.nextRun
	running = s.running
	return
}

func (s *Scheduler) runScheduled(stopCh <-chan struct{}) {
	// This goroutine's own control channel: Start replaces s.controlCh for the next run, and a
	// select re-evaluates its channel operands on every pass, so an exiting goroutine reading
	// s.controlCh directly could steal a message meant for the new run's channel. Snapshot it
	// once, under the same mutex Start writes it with.
	s.mu.Lock()
	controlCh := s.controlCh
	s.mu.Unlock()
	defer func() {
		s.finishRun(stopCh)
		logrus.Debug("scheduler stopped")
	}()

	logrus.Debug("scheduler started")

	for {
		leading := true

		attempts := 0
		var precheckErr error

		schedule, nextRun := s.snapshot()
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
						s.advanceNextRun()
						break
					}
				}

				timer.Stop()

				go func() {
					if err := s.Task(); err != nil {
						s.sendError(fmt.Errorf("task failed: %v", err))
					}
				}()
				s.advanceNextRun()
			case <-stopCh:
				timer.Stop()
				return
			case msg := <-controlCh: // internal control messages
				logrus.WithFields(logrus.Fields{
					"kind": msg.kind,
					"data": msg.data,
				}).Debug("received control msg")

				switch msg.kind {
				case ctrlRecalculate:
					timer.Stop()
					sh := msg.data.(cron.Schedule)
					s.mu.Lock()
					s.schedule = sh
					s.nextRun = sh.Next(time.Now())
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

func (s *Scheduler) advanceNextRun() {
	s.mu.Lock()
	defer s.mu.Unlock()
	if s.schedule == nil {
		return
	}
	s.nextRun = s.schedule.Next(s.nextRun)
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

func (s *Scheduler) trySendControl(kind controlKind, data any) {
	select {
	case s.controlCh <- controlMsg{kind: kind, data: data}:
	default:
	}
}
