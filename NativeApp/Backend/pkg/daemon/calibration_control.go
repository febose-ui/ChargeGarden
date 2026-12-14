package daemon

import (
	"fmt"
	"github.com/charlie0129/batt/pkg/calibration"
	"github.com/charlie0129/batt/pkg/events"
	"github.com/sirupsen/logrus"
	"time"
)

func pauseCalibration() error {
	calibrationMu.Lock()
	defer calibrationMu.Unlock()
	if calibrationState.Phase == calibration.PhaseIdle {
		return ErrCalibrationNotRunning
	}
	if !calibrationState.Paused {
		calibrationState.Paused = true
		calibrationState.PauseStartedAt = time.Now()

		if sseHub != nil {
			sseHub.Publish(events.CalibrationAction, events.CalibrationActionEvent{
				Action:  string(calibration.ActionPause),
				Message: fmt.Sprintf("Calibration paused at phase %s", calibrationState.Phase),
				Ts:      time.Now().Unix(),
			})
		}

		persistCalibrationState()
	}

	return nil
}

func resumeCalibration() error {
	calibrationMu.Lock()
	defer calibrationMu.Unlock()
	return resumeCalibrationLocked()
}

// resumeCalibrationLocked resumes a paused calibration. The caller must hold calibrationMu.
func resumeCalibrationLocked() error {
	if calibrationState.Phase == calibration.PhaseIdle {
		return ErrCalibrationNotRunning
	}
	if !calibrationState.Paused {
		return nil
	}
	if calibrationState.Phase == calibration.PhaseHold && !calibrationState.PauseStartedAt.IsZero() {
		pausedDur := time.Since(calibrationState.PauseStartedAt)
		calibrationState.HoldEndTime = calibrationState.HoldEndTime.Add(pausedDur)
	}

	if sseHub != nil {
		sseHub.Publish(events.CalibrationAction, events.CalibrationActionEvent{
			Action:  string(calibration.ActionResume),
			Message: fmt.Sprintf("Calibration resumed (paused at %s)", calibrationState.PauseStartedAt.Format("Jan _2 15:04")),
			Ts:      time.Now().Unix(),
		})
	}

	switch calibrationState.Phase {
	case calibration.PhaseInitialCharge, calibration.PhaseCharge, calibration.PhaseHold:
		if err := smcEnableAdapter(); err != nil {
			return err
		}
		if err := enableChargingForCalibration(); err != nil {
			return err
		}
	case calibration.PhaseDischarge, calibration.PhasePostHold:
		if err := smcDisableAdapter(); err != nil {
			return err
		}
	}
	calibrationState.Paused = false
	calibrationState.PauseStartedAt = time.Time{}
	calibrationState.LastError = ""

	persistCalibrationState()
	return nil
}

func cancelCalibration() error {
	if gardenSystemOverride() {
		return fmt.Errorf("macOS automatic calibration cannot be interrupted")
	}
	calibrationMu.Lock()
	defer calibrationMu.Unlock()
	if calibrationState.Phase == calibration.PhaseIdle {
		return ErrCalibrationNotRunning
	}

	st := calibrationState
	conf.SetLimits(st.SnapshotUpperLimit, st.SnapshotLowerLimit)
	if err := conf.Save(); err != nil {
		logrus.WithError(err).Warn("failed to save config while canceling calibration")
	}

	restoreChargeControlAfterCalibration(st)
	if st.SnapshotAdapterOn {
		_ = smcEnableAdapter()
	} else {
		_ = smcDisableAdapter()
	}

	if sseHub != nil {
		sseHub.Publish(events.CalibrationAction, events.CalibrationActionEvent{
			Action:  string(calibration.ActionCancel),
			Message: fmt.Sprintf("Calibration canceled at phase %s and restored to previous state", st.Phase),
			Ts:      time.Now().Unix(),
		})
	}

	calibrationState = &calibration.State{Phase: calibration.PhaseIdle}
	persistCalibrationState()
	releaseCalibrationSleepAssertion()
	return nil
}

// cancelCalibrationNoRestoreNoError cancels calibration without restoring previous
// charging state and does not return error if not running.
//
// It does restore the adapter and charging state to the snapshot values.
//
// This is used when disabling batt (limit=100%) to ensure calibration is not left
// in a non-idle state.
func cancelCalibrationNoRestoreNoError() {
	calibrationMu.Lock()
	defer calibrationMu.Unlock()
	if calibrationState.Phase == calibration.PhaseIdle {
		return
	}

	st := calibrationState
	if st.SnapshotAdapterOn {
		_ = smcEnableAdapter()
	} else {
		_ = smcDisableAdapter()
	}

	if sseHub != nil {
		sseHub.Publish(events.CalibrationAction, events.CalibrationActionEvent{
			Action:  string(calibration.ActionCancel),
			Message: fmt.Sprintf("Calibration cancelled because at phase %s", calibrationState.Phase),
			Ts:      time.Now().Unix(),
		})
	}

	calibrationState = &calibration.State{Phase: calibration.PhaseIdle}
	persistCalibrationState()
	releaseCalibrationSleepAssertion()
}

func getCalibrationStatus() *calibration.Status {
	calibrationMu.Lock()
	defer calibrationMu.Unlock()
	st := calibrationState
	charge, _ := smcGetBatteryCharge()
	if charge < 0 {
		charge = 0
	} else if charge > 100 {
		charge = 100
	}
	plugged, _ := smcIsPluggedIn()
	remain := 0
	if st.Phase == calibration.PhaseHold && !st.HoldEndTime.IsZero() {
		effectiveEnd := st.HoldEndTime
		if st.Paused && !st.PauseStartedAt.IsZero() {
			effectiveEnd = effectiveEnd.Add(time.Since(st.PauseStartedAt))
		}
		if time.Until(effectiveEnd) > 0 {
			remain = int(time.Until(effectiveEnd).Seconds())
		}
	}
	msg := st.LastError
	// Default target for PostHold is the snapshot upper limit (fallback to current conf upper if invalid)
	target := 0
	if st.Phase == calibration.PhasePostHold {
		if st.SnapshotUpperLimit > 0 && st.SnapshotUpperLimit <= 100 {
			target = st.SnapshotUpperLimit
		} else {
			target = conf.UpperLimit()
		}
	}

	var next time.Time
	running := false
	if scheduler != nil {
		next, running = scheduler.Status()
	}
	if !running {
		next = time.Time{}
	}

	return &calibration.Status{
		Phase: st.Phase, ChargePercent: charge, PluggedIn: plugged,
		RemainingHoldSecs: remain, StartedAt: st.StartedAt, Paused: st.Paused,
		CanPause:      st.Phase != calibration.PhaseIdle && st.Phase != calibration.PhaseRestore && st.Phase != calibration.PhaseError,
		CanCancel:     st.Phase != calibration.PhaseIdle,
		Message:       msg,
		TargetPercent: target,
		ScheduledAt:   next,
	}
}
