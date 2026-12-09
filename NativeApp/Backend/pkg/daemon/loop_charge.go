package daemon

import (
	"github.com/sirupsen/logrus"

	"github.com/charlie0129/batt/pkg/calibration"
	"github.com/charlie0129/batt/pkg/config"
	"github.com/charlie0129/batt/pkg/smc"
)

func handleNoMaintain(isChargingEnabled bool) bool {
	if !isChargingEnabled {
		logrus.Debug("limit set to 100%, but charging is disabled, enabling")
		err := smcConn.EnableCharging()
		if err != nil {
			logrus.Errorf("EnableCharging failed: %v", err)
			return false
		}

		if smcConn.CheckMagSafeExistence() && !gardenManagesLED() {
			switch conf.ControlMagSafeLED() {
			case config.ControlMagSafeModeAlwaysOff:
				err := smcConn.DisableMagSafeLed()
				if err != nil {
					// no fail
					logrus.Errorf("DisableMagSafeLed failed: %v", err)
				}
			default:
				// Reset MagSafe LED to system state.
				err = smcConn.SetMagSafeLedState(smc.LEDSystem)
				if err != nil {
					// no fail
					logrus.Errorf("SetMagSafeLedState(LEDSystem) failed: %v", err)
				}
			}
		}
	}

	if smcConn.CheckMagSafeExistence() && !gardenManagesLED() {
		// Set MagSafe LED according to config.
		currentMagSafeLEDState, err := smcConn.GetMagSafeLedState()
		if err != nil {
			// no fail
			logrus.Errorf("GetMagSafeLedState failed: %v", err)
		}
		switch conf.ControlMagSafeLED() {
		case config.ControlMagSafeModeAlwaysOff:
			if currentMagSafeLEDState != smc.LEDOff {
				err := smcConn.DisableMagSafeLed()
				if err != nil {
					// no fail
					logrus.Errorf("DisableMagSafeLed failed: %v", err)
				}
			}
		default:
			// This applies to both ControlMagSafeModeEnabled and ControlMagSafeModeDisabled
			// modes. Because in Disabled mode we should not interfere with the LED state,
			// in Enabled mode we want to show the system state (which is the same as
			// apple's default behavior when limit=100%).
			if currentMagSafeLEDState != smc.LEDSystem {
				err := smcConn.SetMagSafeLedState(smc.LEDSystem)
				if err != nil {
					// no fail
					logrus.Errorf("SetMagSafeLedState(LEDSystem) failed: %v", err)
				}
			}
		}
	}

	// Calling this multiple times is no-op.
	err := AllowSleepOnAC()
	if err != nil {
		logrus.Errorf("AllowSleepOnAC failed: %v", err)
	}

	cancelCalibrationForPermanentDisable()

	maintainedChargingInProgress.Store(false)
	return true
}

func cancelCalibrationForPermanentDisable() {
	// A persisted temporary-disable/calibration conflict can be loaded after a
	// restart. Calibration is restored paused for safety, so keep it intact and
	// let the disable timer wait for the user to resume or cancel calibration.
	if !conf.DisableUntil().IsZero() {
		return
	}
	cancelCalibrationNoRestoreNoError()
}

func handleChargingLogic(ignoreMissedLoops, isChargingEnabled, isPluggedIn bool, batteryCharge, lower, upper int) bool {
	if lower < 20 {
		lower = 20
	}
	if gardenSailing.hold(batteryCharge, lower, upper, isPluggedIn) && isChargingEnabled {
		if err := smcConn.DisableCharging(); err != nil {
			logrus.WithError(err).Error("failed to enter sailing range")
			return false
		}
		isChargingEnabled = false
		maintainedChargingInProgress.Store(false)
	}
	maintainLoopsMissed := !ignoreMissedLoops && checkMissedMaintainLoops(false)

	// Fix for #123.
	// Consider this case:
	//   1. charging is enabled (batteryCharge < lower)
	//   2. batt execution is interrupted constantly (maintain loop is executed with unexpected interval), the maintain loop is missed for some reason (macOS didn't send a sleep notification)
	//   3. batt could not disable charging in-time because it's constantly interrupted, and the battery keeps charging, which could cause overcharging.
	//
	// In this case, we can stop charging immediately when we detect that
	// there are too many missed maintain loops, even if the battery charge is
	// below the lower limit, to prevent overcharging.
	if isChargingEnabled && maintainLoopsMissed {
		logrus.WithFields(logrus.Fields{
			"batteryCharge": batteryCharge,
			"lower":         lower,
			"upper":         upper,
		}).Infof("Too many missed maintain loops detected while charging is enabled. Disabling charging to prevent overcharging.")
		err := smcConn.DisableCharging()
		if err != nil {
			logrus.Errorf("DisableCharging failed: %v", err)
			return false
		}
		isChargingEnabled = false
		maintainedChargingInProgress.Store(false)
	}

	// Should enable charging. A charge that "Stop Charging when Sleeping" paused
	// below the limit resumes after wake even inside the sailing range.
	if batteryCharge < upper && (batteryCharge <= lower || gardenResumeAfterSleep()) && !isChargingEnabled {
		// If there are too many missed maintain loops, it could indicate that
		// the system was in sleep mode, or macOS interrupted executing the
		// maintain loop for some reason, or system has just woken up.
		// In this case, we should wait until the maintain loops are stable
		// before enabling charging, to avoid enabling charging when the
		// system is in sleep mode, which could overcharge.
		if !ignoreMissedLoops && maintainLoopsMissed {
			logrus.WithFields(logrus.Fields{
				"batteryCharge": batteryCharge,
				"lower":         lower,
				"upper":         upper,
			}).Infof("Battery charge is below lower limit, but too many missed maintain loops are missed. Will wait until maintain loops are stable")
			return true
		}

		logrus.WithFields(logrus.Fields{
			"batteryCharge": batteryCharge,
			"lower":         lower,
			"upper":         upper,
		}).Infof("Battery charge is below lower limit, enabling charging")
		err := smcConn.EnableCharging()
		if err != nil {
			logrus.Errorf("EnableCharging failed: %v", err)
			return false
		}
		isChargingEnabled = true
		maintainedChargingInProgress.Store(true)
	}

	// Should disable charging.
	if batteryCharge >= upper && isChargingEnabled {
		logrus.WithFields(logrus.Fields{
			"batteryCharge": batteryCharge,
			"lower":         lower,
			"upper":         upper,
		}).Infof("Battery charge is above upper limit, disabling charging")
		err := smcConn.DisableCharging()
		if err != nil {
			logrus.Errorf("DisableCharging failed: %v", err)
			return false
		}
		isChargingEnabled = false
		maintainedChargingInProgress.Store(false)
	}

	switch conf.ControlMagSafeLED() {
	case config.ControlMagSafeModeAlwaysOff:
		_ = smcConn.DisableMagSafeLed()
	case config.ControlMagSafeModeEnabled:
		updateMagSafeLed(isChargingEnabled)
	default:
		// nothing
	}

	if conf.PreventSystemSleep() {
		if isChargingEnabled {
			err := PreventSleepOnAC()
			if err != nil {
				logrus.Errorf("PreventSleepOnAC failed: %v", err)
			}
		} else {
			err := AllowSleepOnAC()
			if err != nil {
				logrus.Errorf("AllowSleepOnAC failed: %v", err)
			}
		}
	}

	// batteryCharge >= upper - delta && batteryCharge < upper
	// do nothing, keep as-is

	return true
}

// maintainLegacyCharging contains the original batt-managed charge loop.
func maintainLegacyCharging(ignoreMissedLoops bool) bool {
	if !conf.PreventSystemSleep() {
		if err := releaseChargeSleep(); err != nil {
			logrus.WithError(err).Error("failed to release disabled charging sleep assertion")
		}
	}

	upper := conf.UpperLimit()
	lower := conf.LowerLimit()
	maintain := upper < 100

	isChargingEnabled, err := smcConn.IsChargingEnabled()
	if err != nil {
		logrus.Errorf("IsChargingEnabled failed: %v", err)
		return false
	}

	// Always get current battery charge to possibly drive calibration first.
	batteryCharge, err := smcConn.GetBatteryCharge()
	if err != nil {
		logrus.Errorf("GetBatteryCharge failed: %v", err)
		return false
	}

	isPluggedIn, err := smcConn.IsPluggedIn()
	if err != nil {
		logrus.Errorf("IsPluggedIn failed: %v", err)
		return false
	}

	// Read the phase once under the lock: calibrationState is reassigned and mutated by the
	// calibration loop on other goroutines.
	calibrationMu.Lock()
	phase := calibrationPhaseLocked()
	calibrationMu.Unlock()
	maintainedChargingInProgress.Store(isChargingEnabled && isPluggedIn && phase == calibration.PhaseIdle)
	printStatus(batteryCharge, lower, upper, isChargingEnabled, isPluggedIn, maintainedChargingInProgress.Load(), phase != calibration.PhaseIdle)

	// If calibration is active, advance it and skip normal maintain logic.
	if applyCalibrationWithinLoop(batteryCharge) {
		switch conf.ControlMagSafeLED() {
		case config.ControlMagSafeModeAlwaysOff:
			_ = smcConn.DisableMagSafeLed()
		case config.ControlMagSafeModeEnabled:
			updateMagSafeLed(isChargingEnabled)
		default:
			// nothing
		}
		return true
	}

	// If maintain is disabled, we don't care about the battery charge, enable charging anyway.
	if !maintain {
		return handleNoMaintain(isChargingEnabled)
	}

	return handleChargingLogic(ignoreMissedLoops, isChargingEnabled, isPluggedIn, batteryCharge, lower, upper)
}

func updateMagSafeLed(isChargingEnabled bool) {
	// ChargeGarden picks the colour (spec LED tables) in applyGardenLED, which
	// runs after every loop; writing here as well would flicker.
	if gardenManagesLED() {
		return
	}
	err := smcConn.SetMagSafeCharging(isChargingEnabled)
	if err != nil {
		logrus.Errorf("SetMagSafeCharging failed: %v", err)
	}
}
