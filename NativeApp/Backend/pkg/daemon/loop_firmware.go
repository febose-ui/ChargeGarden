package daemon

import "github.com/sirupsen/logrus"

// maintainFirmwareChargeLimit delegates hysteresis enforcement to the
// firmware. It deliberately does not read battery/charging state or interact
// with sleep, MagSafe, adapter, or calibration features.
// firmwareLimitRange maps the configured limits onto the firmware precondition of a
// non-empty window (lower < upper). Sailing disabled is represented as lower == upper
// throughout the codebase, which on firmware-mode Macs must become a one-percent window
// just below the upper limit — the narrowest representable "stop at upper" range — instead
// of failing to program any limit at all (the reconciler rejected equal limits, leaving the
// battery charging to 100% while the app claimed a limit, and logging an error every tick).
func firmwareLimitRange(lower, upper int) (int, int) {
	if lower >= upper {
		if upper > 0 {
			lower = upper - 1
		} else {
			lower = 0
		}
	}
	return lower, upper
}

func maintainFirmwareChargeLimit() bool {
	if calibrationNeedsMaintainLoop() {
		batteryCharge, err := smcConn.GetBatteryCharge()
		if err != nil {
			logrus.Errorf("GetBatteryCharge failed during calibration: %v", err)
			return false
		}
		if applyCalibrationWithinLoop(batteryCharge) {
			return true
		}
	}

	upper := conf.UpperLimit()
	if upper >= 100 {
		changed, err := smcConn.EnsureFirmwareChargeLimitDisabled()
		if err != nil {
			logrus.Errorf("failed to deactivate firmware charge limit: %v", err)
			return false
		}
		if changed {
			logrus.Info("deactivated firmware charge limit")
		}
		maintainedChargingInProgress.Store(false)
		return true
	}

	lower := conf.LowerLimit()
	lower, upper = firmwareLimitRange(lower, upper)
	changed, err := smcConn.EnsureFirmwareChargeLimit(lower, upper)
	if err != nil {
		logrus.Errorf("failed to reconcile firmware charge limit: %v", err)
		return false
	}
	if changed {
		logrus.WithFields(logrus.Fields{"lower": lower, "upper": upper}).Info("reconciled firmware charge limit")
	} else {
		logrus.WithFields(logrus.Fields{"lower": lower, "upper": upper}).Trace("firmware charge limit is correct")
	}
	maintainedChargingInProgress.Store(false)
	return true
}
