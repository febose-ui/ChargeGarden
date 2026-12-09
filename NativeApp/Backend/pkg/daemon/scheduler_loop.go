package daemon

import (
	"fmt"
	"github.com/robfig/cron/v3"
	"github.com/sirupsen/logrus"
	"time"
)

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
		var timer schedulerTimer
		if schedule == nil || nextRun.IsZero() {
			timer = s.clock.NewTimer(time.Hour * 10000)
		} else {
			wait := nextRun.Sub(s.clock.Now()) - leadDuration
			if wait < 0 {
				wait = 0
			}
			timer = s.clock.NewTimer(wait)
		}

		for {
			select {
			case <-timer.C():
				if schedulerStopped(stopCh) {
					return
				}
				if schedule == nil || nextRun.IsZero() {
					break
				}

				if leading {
					logrus.Debugf("upcoming scheduled task at %s", nextRun.Format(time.DateTime))
					leading = false
					runWait := nextRun.Sub(s.clock.Now())
					if runWait <= 0 {
						runWait = overdueTaskDelay
						logrus.Debugf("task overdue/due, delaying %s", runWait)
					}
					timer.Reset(runWait)
					s.sendNotify(s.clock.Now().Add(runWait))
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
						s.nextRun = cs.schedule.Next(s.clock.Now())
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
					wait := p.until.Sub(s.clock.Now())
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
						case <-timer.C():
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
					wait := target.Sub(s.clock.Now())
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
	next := s.schedule.Next(occurrence)
	if now := s.clock.Now(); !next.After(now) {
		// The system slept past one or more further occurrences: replaying them
		// in a burst would repeat the task pointlessly (a calibration run is not
		// cheap). Catch up once, then skip every stale occurrence in one step.
		next = s.schedule.Next(now)
	}
	s.nextRun = next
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
