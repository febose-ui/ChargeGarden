package daemon

import (
	"encoding/json"
	"fmt"
	"github.com/charlie0129/batt/pkg/calibration"
	"github.com/charlie0129/batt/pkg/compatibility"
	"github.com/charlie0129/batt/pkg/events"
	"github.com/charlie0129/batt/pkg/utils/atomicfile"
	"github.com/peterneutron/powerkit-go/pkg/powerkit"
	"github.com/sirupsen/logrus"
	"os"
	"sync"
	"time"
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

// validPersistedCalibrationState rejects state that cannot have been written by
// this daemon's admission path. Without this check a hand-edited or torn state
// file containing an unknown phase was treated as an active calibration forever:
// every loop iteration took the calibration branch, but no switch arm advanced it.
func validPersistedCalibrationState(st *calibration.State) bool {
	switch st.Phase {
	case calibration.PhaseIdle, calibration.PhaseError:
		return true
	case calibration.PhaseInitialCharge, calibration.PhaseDischarge, calibration.PhaseCharge,
		calibration.PhaseHold, calibration.PhasePostHold, calibration.PhaseRestore:
	default:
		return false
	}
	if st.Threshold < 5 || st.Threshold > 95 || st.HoldMinutes < 0 || st.HoldMinutes > 24*60 {
		return false
	}
	if st.SnapshotUpperLimit < 10 || st.SnapshotUpperLimit > 100 || st.SnapshotLowerLimit < 0 || st.SnapshotLowerLimit > 100 || st.SnapshotLowerLimit > st.SnapshotUpperLimit {
		return false
	}
	return true
}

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
	if !validPersistedCalibrationState(&st) {
		logrus.WithField("phase", st.Phase).Warn("discarding invalid persisted calibration state")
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
	if err := atomicfile.WriteFile(calibrationStatePath, b, 0644); err != nil {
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
