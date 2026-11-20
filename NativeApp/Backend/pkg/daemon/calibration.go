package daemon

import (
	"encoding/json"
	"fmt"
	"os"
	"sync"
	"time"

	"github.com/peterneutron/powerkit-go/pkg/powerkit"
	"github.com/robfig/cron/v3"
	"github.com/sirupsen/logrus"

	"github.com/charlie0129/batt/pkg/calibration"
	"github.com/charlie0129/batt/pkg/compatibility"
	"github.com/charlie0129/batt/pkg/events"
)

// smc accessors (function vars) for test seam; default to smcConn methods.
var calibrationBatteryFull = func() bool {
	info, err := powerkit.GetSystemInfo(powerkit.FetchOptions{QueryIOKit: true, QuerySMC: false})
	return err == nil && info != nil && info.IOKit != nil && info.IOKit.State.FullyCharged && !info.IOKit.State.IsCharging
}

// A persistent IOKit read failure makes calibrationBatteryFull() return false forever. Without a
// timeout, a battery sitting at a rounded 100% would hold the limit at 100% indefinitely.
var calibrationFullTimeout = 30 * time.Minute

// confirmedFull advances a charge phase when saturation is observed. It returns an error state
// when the Mac has reported >= 100% for longer than calibrationFullTimeout without confirmation.
func confirmedFull(st *calibration.State, charge int, now time.Time) (full bool, timedOut bool) {
	if charge < 100 {
		st.FullReachedAt = time.Time{}
		return false, false
	}
	if calibrationBatteryFull() {
		st.FullReachedAt = time.Time{}
		return true, false
	}
	if st.FullReachedAt.IsZero() {
		st.FullReachedAt = now
	} else if now.Sub(st.FullReachedAt) >= calibrationFullTimeout {
		st.LastError = "could not confirm a full charge: the battery's FullyCharged reading is unavailable"
		return false, true
	}
	return false, false
}

var (
	smcGetBatteryCharge     = func() (int, error) { return smcConn.GetBatteryCharge() }
	smcIsChargingEnabled    = func() (bool, error) { return smcConn.IsChargingEnabled() }
	smcEnableCharging       = func() error { return smcConn.EnableCharging() }
	smcDisableCharging      = func() error { return smcConn.DisableCharging() }
	smcIsAdapterEnabled     = func() (bool, error) { return smcConn.IsAdapterEnabled() }
	smcEnableAdapter        = func() error { return smcConn.EnableAdapter() }
	smcDisableAdapter       = func() error { return smcConn.DisableAdapter() }
	smcIsPluggedIn          = func() (bool, error) { return smcConn.IsPluggedIn() }
	preventCalibrationSleep = PreventCalibrationSleep
	allowCalibrationSleep   = AllowCalibrationSleep
)

// calibrationPhaseLocked returns the phase to callers that already hold calibrationMu.
func calibrationPhaseLocked() calibration.Phase {
	return calibrationState.Phase
}

// calibrationSessionActive is the safe accessor for callers outside the calibration lock.
func calibrationSessionActive() bool {
	calibrationMu.Lock()
	defer calibrationMu.Unlock()
	return calibrationSessionActiveLocked()
}

func calibrationSessionActiveLocked() bool {
	phase := calibrationPhaseLocked()
	return phase != calibration.PhaseIdle && phase != calibration.PhaseError
}

// calibrationOwnsChargeLimit reports whether a calibration still has to write
// back the charge limit it snapshotted. It is broader than
// calibrationSessionActive: a failed calibration keeps its snapshot until it is
// cancelled, and cancelling restores it.
func calibrationOwnsChargeLimit() bool {
	calibrationMu.Lock()
	defer calibrationMu.Unlock()

	return calibrationState.Phase != calibration.PhaseIdle
}

func releaseCalibrationSleepAssertion() {
	if err := allowCalibrationSleep(); err != nil {
		logrus.WithError(err).Error("failed to release calibration sleep assertion")
	}
}

func restoreCalibrationSleepAssertion() {
	calibrationMu.Lock()
	defer calibrationMu.Unlock()
	if !calibrationSessionActiveLocked() {
		return
	}
	if err := preventCalibrationSleep(); err != nil {
		logrus.WithError(err).Error("failed to restore calibration sleep assertion")
	}
}

func calibrationNeedsMaintainLoop() bool {
	calibrationMu.Lock()
	defer calibrationMu.Unlock()
	return calibrationSessionActiveLocked()
}

func enableChargingForCalibration() error {
	if capabilities.ChargeControlMode == compatibility.ChargeControlFirmware {
		_, err := smcConn.EnsureFirmwareChargeLimitDisabled()
		return err
	}
	return smcEnableCharging()
}

func restoreChargeControlAfterCalibration(st *calibration.State) {
	if capabilities.ChargeControlMode == compatibility.ChargeControlFirmware {
		var err error
		if st.SnapshotMaintain {
			_, err = smcConn.EnsureFirmwareChargeLimit(st.SnapshotLowerLimit, st.SnapshotUpperLimit)
		} else {
			_, err = smcConn.EnsureFirmwareChargeLimitDisabled()
		}
		if err != nil {
			logrus.WithError(err).Error("failed to restore firmware charge limit after calibration")
		}
		return
	}

	if st.SnapshotChargingOn {
		_ = smcEnableCharging()
	} else {
		_ = smcDisableCharging()
	}
}

var (
	// chargeControlTransitionMu serializes admission of calibration and temporary
	// charge/adapter disable operations so concurrent requests cannot both pass
	// their conflict checks before either operation persists its state.
	chargeControlTransitionMu = &sync.Mutex{}
	calibrationMu             = &sync.Mutex{}
	calibrationState          = &calibration.State{Phase: calibration.PhaseIdle}
	calibrationStatePath      = "" // set during daemon Run? Could derive from config path + suffix.
)

func initCalibrationState(path string) {
	calibrationStatePath = path
	// Try load existing state
	b, err := os.ReadFile(path)
	if err != nil {
		if os.IsNotExist(err) {
			return
		}
		logrus.WithError(err).Warn("failed to read calibration state")
		return
	}
	var st calibration.State
	if err := json.Unmarshal(b, &st); err != nil {
		logrus.WithError(err).Warn("failed to unmarshal calibration state")
		return
	}
	// On restart, mark paused (safety) if mid-flow
	if st.Phase != calibration.PhaseIdle && st.Phase != calibration.PhaseRestore && st.Phase != calibration.PhaseError {
		st.Paused = true
	}
	calibrationState = &st
}

func persistCalibrationState() {
	if calibrationStatePath == "" {
		return
	}
	b, err := json.MarshalIndent(calibrationState, "", "  ")
	if err != nil {
		logrus.WithError(err).Error("marshal calibration state")
		return
	}
	if err := os.WriteFile(calibrationStatePath, b, 0644); err != nil {
		logrus.WithError(err).Error("write calibration state")
	}
}

func startCalibration(threshold, holdMinutes int) error {
	chargeControlTransitionMu.Lock()
	defer chargeControlTransitionMu.Unlock()

	calibrationMu.Lock()
	defer calibrationMu.Unlock()

	if calibrationState.Phase != calibration.PhaseIdle && calibrationState.Phase != calibration.PhaseError {
		// A calibration is still active. This is the state left behind when a macOS
		// automatic calibration (a system charging override) interrupts an internal
		// session: the session is frozen while macOS owns charging, and a helper
		// restart mid-override marks it paused. The "continue" follow-up calls start
		// again, so treat the existing session as the continuation instead of
		// returning ErrCalibrationInProgress, which would be surfaced to the user as
		// an error. Resuming/leaving it running only performs hardware changes that
		// resume already makes for an ordinary pause; it never restarts from scratch
		// or writes a fresh charge-limit snapshot.
		if calibrationState.Paused {
			return resumeCalibrationLocked()
		}
		// Still running: it is already continuing, so the follow-up is satisfied.
		return nil
	}
	if !conf.DisableUntil().IsZero() {
		return ErrTemporaryDisableInProgress
	}
	if !conf.AdapterDisableUntil().IsZero() {
		return ErrTemporaryAdapterDisableInProgress
	}
	// Snapshot the real hardware state before acquiring the sleep assertion or changing any
	// state. A transient read failure would otherwise default to "off" and restore the Mac with
	// charging or the adapter disabled after calibration.
	upper := conf.UpperLimit()
	lower := conf.LowerLimit()
	chargingEnabled := true
	if capabilities.ChargeControlMode != compatibility.ChargeControlFirmware {
		var err error
		chargingEnabled, err = smcIsChargingEnabled()
		if err != nil {
			return fmt.Errorf("read charging state before calibration: %w", err)
		}
	}
	adapterEnabled, err := smcIsAdapterEnabled()
	if err != nil {
		return fmt.Errorf("read adapter state before calibration: %w", err)
	}

	if err := preventCalibrationSleep(); err != nil {
		return fmt.Errorf("prevent sleep during calibration: %w", err)
	}

	if threshold < 5 {
		threshold = 5
	}
	if threshold > 95 {
		threshold = 95
	}
	if holdMinutes < 0 {
		holdMinutes = 0
	}
	if holdMinutes > 24*60 {
		holdMinutes = 24 * 60
	}
	if sseHub != nil {
		sseHub.Publish(events.CalibrationAction, events.CalibrationActionEvent{
			Action:  string(calibration.ActionStart),
			Message: fmt.Sprintf("Start calibration: discharging to %d%%", threshold),
			Ts:      time.Now().Unix(),
		})
	}

	calibrationState = &calibration.State{
		Phase:              calibration.PhaseInitialCharge,
		StartedAt:          time.Now(),
		Paused:             false,
		SnapshotUpperLimit: upper,
		SnapshotLowerLimit: lower,
		SnapshotMaintain:   upper < 100,
		SnapshotAdapterOn:  adapterEnabled,
		SnapshotChargingOn: chargingEnabled,
		Threshold:          threshold,
		HoldMinutes:        holdMinutes,
	}

	persistCalibrationState()

	return nil
}

var ErrCalibrationInProgress = &calibrationError{"calibration already in progress"}
var ErrCalibrationNotRunning = &calibrationError{"calibration not running"}
var ErrCalibrationPaused = &calibrationError{"calibration paused"}
var ErrCalibrationControlsChargeLimit = &calibrationError{"a calibration is in progress or awaiting cancellation, which controls the charge limit itself. Cancel it first with 'batt calibration cancel'"}
var ErrTemporaryDisableInProgress = &calibrationError{"a temporary charge-limit disable is in progress; wait for it to finish or set a charge limit to cancel it"}
var ErrCalibrationControlsAdapter = &calibrationError{"a calibration is in progress or awaiting cancellation, which controls the power adapter itself. Cancel it first with 'batt calibration cancel'"}
var ErrTemporaryAdapterDisableInProgress = &calibrationError{"a temporary power-adapter disable is in progress; wait for it to finish or run 'batt adapter enable' to cancel it"}

type calibrationError struct{ msg string }

func (e *calibrationError) Error() string { return e.msg }

type calibrationStatus struct {
	charge int
	phase  calibration.Phase
}

var lastCalibrationStatus calibrationStatus

// applyCalibrationWithinLoop advances calibration phases using a provided charge reading.
// Returns true if calibration is active (non-idle & non-error & not paused).
//
//nolint:gocyclo
func applyCalibrationWithinLoop(charge int) bool {
	calibrationMu.Lock()
	defer calibrationMu.Unlock()
	st := calibrationState
	prevPhase := st.Phase
	if st.Phase == calibration.PhaseIdle || st.Phase == calibration.PhaseError {
		return false
	}
	if st.Paused {
		if err := smcEnableAdapter(); err != nil {
			st.LastError = err.Error()
			persistCalibrationState()
			return true
		}
		if capabilities.ChargeControlMode == compatibility.ChargeControlFirmware {
			target := charge
			if target < 10 {
				target = 10
			}
			if target > 99 {
				target = 99
			}
			// A paused session pins the battery at its current level: the firmware needs a
			// non-empty window, so pin it as target-1..target.
			firmwareLower, firmwareUpper := firmwareLimitRange(target, target)
			if _, err := smcConn.EnsureFirmwareChargeLimit(firmwareLower, firmwareUpper); err != nil {
				st.LastError = err.Error()
			}
		} else if err := smcDisableCharging(); err != nil {
			st.LastError = err.Error()
		}
		persistCalibrationState()
		return true
	}

	log := logrus.WithFields(logrus.Fields{
		"phase":     st.Phase,
		"charge":    charge,
		"operation": "calibration",
	})
	// Throttle debug logs to changes only.
	if lastCalibrationStatus.charge != charge || lastCalibrationStatus.phase != st.Phase {
		lastCalibrationStatus.charge = charge
		lastCalibrationStatus.phase = st.Phase
		log.Debug("calibration loop")
	}

	switch st.Phase {
	case calibration.PhaseInitialCharge:
		initiallyFull, timedOut := confirmedFull(st, charge, time.Now())
		if timedOut {
			st.Phase = calibration.PhaseError
			break
		}
		if err := smcEnableAdapter(); err != nil {
			st.LastError = err.Error()
			st.Phase = calibration.PhaseError
			break
		}
		if err := enableChargingForCalibration(); err != nil {
			st.LastError = err.Error()
			st.Phase = calibration.PhaseError
			break
		}
		conf.SetUpperLimit(100)
		if err := conf.Save(); err != nil {
			st.LastError = err.Error()
			st.Phase = calibration.PhaseError
			break
		}
		if initiallyFull {
			st.Phase = calibration.PhaseDischarge
		}
	case calibration.PhaseDischarge:
		if charge <= st.Threshold {
			// Transition to charge phase.
			st.Phase = calibration.PhaseCharge
			logrus.Info("discharge phase complete. starting charge phase")
			logrus.Info("enabling adapter")
			if err := smcEnableAdapter(); err != nil {
				st.LastError = err.Error()
				st.Phase = calibration.PhaseError
				break
			}
			logrus.Info("enabling charging")
			if err := enableChargingForCalibration(); err != nil {
				st.LastError = err.Error()
				st.Phase = calibration.PhaseError
				break
			}
			conf.SetUpperLimit(100)
			if err := conf.Save(); err != nil {
				st.LastError = err.Error()
				st.Phase = calibration.PhaseError
			}
		} else {
			adapterEnabled, err := smcIsAdapterEnabled()
			if err != nil {
				logrus.WithError(err).Error("failed to check adapter state during discharge phase")

				st.LastError = err.Error()
				st.Phase = calibration.PhaseError
				break
			}
			if adapterEnabled {
				log.Info("disabling adapter to allow discharge")
				err := smcDisableAdapter()
				if err != nil {
					logrus.WithError(err).Error("failed to disable adapter during discharge phase")

					st.LastError = err.Error()
					st.Phase = calibration.PhaseError
				}
			}
		}
	case calibration.PhaseCharge:
		full, timedOut := confirmedFull(st, charge, time.Now())
		if timedOut {
			st.Phase = calibration.PhaseError
			break
		}
		if full {
			logrus.WithField("holdDuration", time.Duration(st.HoldMinutes)*time.Minute).Info("charge phase complete. starting hold phase")
			st.Phase = calibration.PhaseHold
			st.HoldEndTime = time.Now().Add(time.Duration(st.HoldMinutes) * time.Minute)
			if st.HoldMinutes == 0 {
				st.Phase = calibration.PhasePostHold
				if err := smcDisableAdapter(); err != nil {
					st.LastError = err.Error()
					st.Phase = calibration.PhaseError
				}
			}
		}
	case calibration.PhaseHold:
		if time.Now().After(st.HoldEndTime) {
			logrus.Info("hold phase complete. starting post-hold phase, draining to previous limits")
			// Begin post-hold discharge back to previous upper limit (if snapshot < 100) or current configured upper.
			st.Phase = calibration.PhasePostHold
			// Ensure charging disabled to allow discharge.
			err := smcDisableAdapter()
			if err != nil {
				logrus.WithError(err).Error("failed to disable adapter during hold phase")
			}
		}
	case calibration.PhasePostHold:
		// Determine target (original snapshot upper limit if it was <100, else current config upper limit).
		// Using snapshotUpperLimit ensures we settle exactly back to prior maintain level before restoring limits & adapter/charging flags.
		target := st.SnapshotUpperLimit
		if target <= 20 || target > 100 { // sanity fallback
			target = conf.UpperLimit()
		}
		if charge <= target {
			logrus.Info("post-hold phase complete. starting restore phase")
			st.Phase = calibration.PhaseRestore
			break
		}
		// The hold→post-hold transition only logs a failed adapter disable. Without this
		// re-check a single transient SMC failure would leave the Mac charging at 100%
		// while this phase waits forever for a drain that cannot happen — the same
		// self-heal the discharge phase uses.
		adapterEnabled, err := smcIsAdapterEnabled()
		if err != nil {
			logrus.WithError(err).Error("failed to check adapter state during post-hold phase")
			st.LastError = err.Error()
			st.Phase = calibration.PhaseError
			break
		}
		if adapterEnabled {
			log.Info("disabling adapter to allow post-hold discharge")
			if err := smcDisableAdapter(); err != nil {
				logrus.WithError(err).Error("failed to disable adapter during post-hold phase")
				st.LastError = err.Error()
				st.Phase = calibration.PhaseError
				break
			}
		}
	case calibration.PhaseRestore:
		logrus.WithFields(logrus.Fields{
			"upperLimit":       st.SnapshotUpperLimit,
			"lowerLimit":       st.SnapshotLowerLimit,
			"isCharging":       st.SnapshotChargingOn,
			"isAdapterEnabled": st.SnapshotAdapterOn,
		}).Info("restoring previous battery config and finishing calibration")
		conf.SetLimits(st.SnapshotUpperLimit, st.SnapshotLowerLimit)
		if err := conf.Save(); err != nil {
			st.LastError = err.Error()
			st.Phase = calibration.PhaseError
			break
		}
		restoreChargeControlAfterCalibration(st)
		if st.SnapshotAdapterOn {
			_ = smcEnableAdapter()
		} else {
			_ = smcDisableAdapter()
		}
		st.Phase = calibration.PhaseIdle
	}
	if st.Phase == calibration.PhaseError {
		// Restore the adapter to its state before calibration, not unconditionally on.
		if st.SnapshotAdapterOn {
			if err := smcEnableAdapter(); err != nil {
				st.LastError += "; adapter restoration failed: " + err.Error()
			}
		} else if err := smcDisableAdapter(); err != nil {
			st.LastError += "; adapter restoration failed: " + err.Error()
		}
		conf.SetLimits(st.SnapshotUpperLimit, st.SnapshotLowerLimit)
		if err := conf.Save(); err != nil {
			st.LastError += "; target restoration failed: " + err.Error()
		}
		restoreChargeControlAfterCalibration(st)
	}
	persistCalibrationState()
	if st.Phase == calibration.PhaseIdle || st.Phase == calibration.PhaseError {
		releaseCalibrationSleepAssertion()
	}

	// Broadcast phase change if any
	if sseHub != nil && st.Phase != prevPhase {
		sseHub.Publish(events.CalibrationPhase, events.CalibrationPhaseEvent{
			From: string(prevPhase),
			To:   string(st.Phase),
			Message: func() string {
				if st.Phase == calibration.PhaseError {
					return st.LastError
				}
				switch st.Phase {
				case calibration.PhaseCharge:
					return "Start charging to full"
				case calibration.PhaseHold:
					return fmt.Sprintf("Holding at full charge for %d minutes (ends %s)", st.HoldMinutes, st.HoldEndTime.Local().Format("03:04 PM"))
				case calibration.PhasePostHold:
					return fmt.Sprintf("Discharging to restore limits to %d%%", st.SnapshotUpperLimit)
				case calibration.PhaseRestore:
					return fmt.Sprintf("Calibration completed in %s", formatDuration(time.Since(st.StartedAt)))
				case calibration.PhaseError:
					return st.LastError
				}
				return ""
			}(),
			Ts: time.Now().Unix(),
		})

		logrus.WithField("event", events.CalibrationPhase).Debug("new event")
	}
	return true
}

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

// upcomingRuns lists the next n occurrences of sched strictly after now, in order.
func upcomingRuns(sched cron.Schedule, now time.Time, n int) []time.Time {
	runs := make([]time.Time, 0, n)
	for range n {
		next := sched.Next(now)
		if next.IsZero() {
			break
		}
		runs = append(runs, next)
		now = next
	}
	return runs
}

// schedule sets the cron expression for scheduled calibrations and returns the next run times.
func schedule(cronExpr string) ([]time.Time, error) {
	if cronExpr == "" {
		prevCron := conf.Cron()
		if prevCron == "" {
			// Already disabled
			return nil, nil
		}

		conf.SetCron("")
		if err := conf.Save(); err != nil {
			logrus.WithError(err).Error("failed to save config")
			return nil, fmt.Errorf("failed to save config: %w", err)
		}
		scheduler.Stop()
		if sseHub != nil {
			sseHub.Publish(events.CalibrationAction, events.CalibrationActionEvent{
				Action:  string(calibration.ActionScheduleDisable),
				Message: "Calibration schedule disabled",
				Ts:      time.Now().Unix(),
			})
		}
		return nil, nil
	}

	// Validate cron expression
	parser := cron.NewParser(cron.SecondOptional | cron.Minute | cron.Hour | cron.Dom | cron.Month | cron.Dow | cron.Descriptor)
	sched, err := parser.Parse(cronExpr)
	if err != nil {
		return nil, fmt.Errorf("invalid cron expression: %w", err)
	}
	nextRuns := upcomingRuns(sched, time.Now(), 3)
	if len(nextRuns) == 0 {
		return nil, fmt.Errorf("cron expression has no upcoming occurrence")
	}

	conf.SetCron(cronExpr)
	if err := conf.Save(); err != nil {
		logrus.WithError(err).Error("failed to save config")
		return nil, fmt.Errorf("failed to save config: %w", err)
	}

	if err := scheduler.Schedule(cronExpr); err != nil {
		logrus.WithError(err).Error("failed to schedule calibration")
		return nil, err
	}
	scheduler.Start()

	if sseHub != nil {
		sseHub.Publish(events.CalibrationAction, events.CalibrationActionEvent{
			Action:  string(calibration.ActionSchedule),
			Message: fmt.Sprintf("Calibration scheduled at %s", nextRuns[0].Format("Jan _2 15:04")), // TODO: use cron descriptor
			Ts:      time.Now().Unix(),
		})
	}

	return nextRuns, nil
}

func postpone(duration time.Duration) error {
	if err := scheduler.Postpone(duration); err != nil {
		logrus.WithError(err).Error("failed to postpone calibration")
		return err
	}

	if sseHub != nil {
		sseHub.Publish(events.CalibrationAction, events.CalibrationActionEvent{
			Action:  string(calibration.ActionSchedulePostpone),
			Message: fmt.Sprintf("Calibration postponed for %s", duration.String()),
			Ts:      time.Now().Unix(),
		})
	}
	return nil
}

func skipNextSchedule() error {
	if err := scheduler.Skip(); err != nil {
		logrus.WithError(err).Error("failed to skip next scheduled calibration")
		return err
	}

	if sseHub != nil {
		sseHub.Publish(events.CalibrationAction, events.CalibrationActionEvent{
			Action:  string(calibration.ActionScheduleSkip),
			Message: "Calibration skipped",
			Ts:      time.Now().Unix(),
		})
	}
	return nil
}
