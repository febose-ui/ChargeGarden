package daemon

import (
	"fmt"
	"github.com/charlie0129/batt/pkg/calibration"
	"github.com/charlie0129/batt/pkg/compatibility"
	"github.com/charlie0129/batt/pkg/events"
	"github.com/sirupsen/logrus"
	"time"
)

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
