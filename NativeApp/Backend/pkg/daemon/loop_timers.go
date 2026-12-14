package daemon

import (
	"time"

	"github.com/sirupsen/logrus"

	"github.com/charlie0129/batt/pkg/config"
)

// maintainAdapterDisable keeps a temporary adapter disable active across
// daemon restarts and enables the adapter once its deadline has passed. It
// reports whether an expired schedule was completed.
func maintainAdapterDisable(conf config.Config, now time.Time) bool {
	chargeControlTransitionMu.Lock()
	defer chargeControlTransitionMu.Unlock()

	until := conf.AdapterDisableUntil()
	if until.IsZero() {
		return false
	}
	// Calibration owns the adapter throughout its workflow and restores its
	// snapshot on completion or cancellation. Keep the timer pending until then.
	if calibrationOwnsChargeLimit() {
		return false
	}

	enabled, err := smcIsAdapterEnabled()
	if err != nil {
		logrus.WithError(err).Error("failed to check power adapter for temporary disable")
		return false
	}

	if now.Before(until) {
		if enabled {
			if err := smcDisableAdapter(); err != nil {
				logrus.WithError(err).Error("failed to maintain temporary power adapter disable")
			}
		}
		return false
	}

	if !enabled {
		if err := smcEnableAdapter(); err != nil {
			logrus.WithError(err).Error("failed to enable power adapter after temporary disable")
			return false
		}
	}
	conf.ClearAdapterDisableTimer()
	if err := conf.Save(); err != nil {
		logrus.Errorf("saveConfig failed: %v", err)
	}
	logrus.Info("adapter disable duration elapsed, power adapter enabled")
	return true
}

// restoreDisabledLimit restores the upper limit saved by a "batt disable --for"
// once its deadline has passed. It reports whether the limit was restored.
func restoreDisabledLimit(conf config.Config, now time.Time) bool {
	chargeControlTransitionMu.Lock()
	defer chargeControlTransitionMu.Unlock()

	until := conf.DisableUntil()
	if until.IsZero() || now.Before(until) {
		return false
	}

	// Calibration force-writes the upper limit it snapshotted when it finishes,
	// which would silently undo the restore. This also resolves persisted
	// conflicts after a daemon restart: calibration keeps ownership and the
	// timer remains pending until calibration finishes or is cancelled.
	if calibrationOwnsChargeLimit() {
		return false
	}

	limit := conf.PreDisableLimit()
	conf.ClearDisableTimer()

	if limit < 10 || limit > 100 {
		logrus.Warnf("invalid saved charge limit %d%%, not restoring", limit)
		if err := conf.Save(); err != nil {
			logrus.Errorf("saveConfig failed: %v", err)
		}
		return false
	}

	// The sailing delta is validated against the upper limit in force when it is set. A
	// temporary disable raises that to 100, so a delta accepted during the window (e.g.
	// 90, leaving lower 10) can exceed the saved limit this timer restores. Clamp it to
	// keep the lower limit at or above 10 — the same floor setLowerLimitDelta enforces —
	// instead of panicking inside the maintain loop, which crash-loops the helper.
	delta := conf.UpperLimit() - conf.LowerLimit()
	if delta < 0 {
		delta = 0
	}
	if delta > limit-10 {
		delta = limit - 10
	}
	conf.SetLimits(limit, limit-delta)
	if err := conf.Save(); err != nil {
		logrus.Errorf("saveConfig failed: %v", err)
	}

	logrus.WithField("limit", limit).Infof("disable duration elapsed, charge limit restored")

	return true
}

// checkMissedMaintainLoops checks if there are too many missed maintain loops,
// which could indicate that the system was in sleep mode or there is some issue
// with the maintain loop execution.
// It returns true if there are too many missed loops.
func checkMissedMaintainLoops(logStatus bool) bool {
	maintainLoopCount := loopRecorder.GetRecordsIn(continuousLoopThreshold)
	expectedMaintainLoopCount := int(continuousLoopThreshold / loopInterval)
	minMaintainLoopCount := expectedMaintainLoopCount - 1
	if maintainLoopCount < minMaintainLoopCount {
		if logStatus {
			relativeTimes := loopRecorder.GetLastRecords(continuousLoopThreshold)
			logrus.WithFields(logrus.Fields{
				"maintainLoopCount":         maintainLoopCount,
				"expectedMaintainLoopCount": expectedMaintainLoopCount,
				"minMaintainLoopCount":      minMaintainLoopCount,
				"recentRecords":             formatRelativeTimes(relativeTimes),
			}).Infof("Possibly missed maintain loop")
		}

		return true
	}

	// Another loopInterval is added to the threshold so we can get
	// loop counts greater than minMaintainLoopCount, so we only print
	// once when the maintain loop is stabilized, instead of printing
	// every time when maintainLoopCount == minMaintainLoopCount (always
	// this case if using maintainLoopCount), which could be very spammy.
	if loopRecorder.GetRecordsIn(continuousLoopThreshold+loopInterval) == minMaintainLoopCount {
		if logStatus {
			relativeTimes := loopRecorder.GetLastRecords(continuousLoopThreshold)
			logrus.WithFields(logrus.Fields{
				"maintainLoopCount":         maintainLoopCount,
				"expectedMaintainLoopCount": expectedMaintainLoopCount,
				"minMaintainLoopCount":      minMaintainLoopCount,
				"recentRecords":             formatRelativeTimes(relativeTimes),
			}).Infof("Maintain loop has been stabilized")
		}
	}

	return false
}
