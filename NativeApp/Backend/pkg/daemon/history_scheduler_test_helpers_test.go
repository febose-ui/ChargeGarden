package daemon

import (
	"io"
	"testing"
	"time"

	"github.com/sirupsen/logrus"
)

type stepSchedule struct{ step time.Duration }

func (s stepSchedule) Next(t time.Time) time.Time { return t.Add(s.step) }

// finiteSchedule is a fake cron.Schedule with a fixed list of occurrences, after which Next
// returns the zero time — what robfig/cron does for a date that never comes (Feb 31).
type finiteSchedule struct{ runs []time.Time }

func (s finiteSchedule) Next(t time.Time) time.Time {
	for _, run := range s.runs {
		if run.After(t) {
			return run
		}
	}
	return time.Time{}
}

// schedulerEventHook reports two debug lines from runScheduled: "scheduler stopped", logged from
// its deferred exit (the only observable point after which a worker can do nothing more), and
// "received control msg", logged with the kind of every command a worker takes off its queue.
type schedulerEventHook struct {
	exited   chan struct{}
	received chan controlKind
}

func (h schedulerEventHook) Levels() []logrus.Level { return []logrus.Level{logrus.DebugLevel} }
func (h schedulerEventHook) Fire(entry *logrus.Entry) error {
	switch entry.Message {
	case "scheduler stopped":
		h.exited <- struct{}{}
	case "received control msg":
		h.received <- entry.Data["kind"].(controlKind)
	}
	return nil
}

func captureSchedulerEvents(t *testing.T) schedulerEventHook {
	t.Helper()
	logger := logrus.StandardLogger()
	previousLevel, previousOut := logger.GetLevel(), logger.Out
	previousHooks := logger.ReplaceHooks(make(logrus.LevelHooks))
	hook := schedulerEventHook{exited: make(chan struct{}, 8), received: make(chan controlKind, 16)}
	logger.AddHook(hook)
	logger.SetLevel(logrus.DebugLevel)
	logger.SetOutput(io.Discard)
	t.Cleanup(func() {
		logger.ReplaceHooks(previousHooks)
		logger.SetLevel(previousLevel)
		logger.SetOutput(previousOut)
	})
	return hook
}

func captureSchedulerExits(t *testing.T) <-chan struct{} {
	t.Helper()
	return captureSchedulerEvents(t).exited
}

// Invariant: once a generation is stopped, its worker can neither launch the scheduled task nor
// move the next run of the generation that replaced it. Fixture: the old worker is parked
// inside PreCheck (it has already decided to run), the scheduler is stopped and restarted with
// a new schedule, then the old worker is released. Before c32d91e the released worker started
// the calibration task and advanced the successor's nextRun by one step, silently dropping the
