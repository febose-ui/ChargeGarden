// ChargeGarden extensions to batt, distributed under batt's GPL-2.0 license.
package daemon

import (
	"encoding/json"
	"fmt"
	"time"

	"github.com/charlie0129/batt/pkg/apierror"
	"github.com/charlie0129/batt/pkg/compatibility"
	"github.com/peterneutron/powerkit-go/pkg/powerkit"
)

func readGardenTemperature() (float64, error) {
	info, err := powerkit.GetSystemInfo(powerkit.FetchOptions{QueryIOKit: true, QuerySMC: false})
	if err != nil {
		return 0, err
	}
	if info == nil || info.IOKit == nil || info.IOKit.Battery.Temperature <= 0 {
		return 0, fmt.Errorf("battery temperature unavailable")
	}
	return info.IOKit.Battery.Temperature, nil
}

// heatDecision is pure so temperature hysteresis is verified without hardware writes.
func heatDecision(enabled, held bool, temperature, threshold float64, now, until time.Time) (bool, time.Time) {
	if !enabled {
		return false, time.Time{}
	}
	if held {
		if now.Before(until) {
			return true, until
		}
		if temperature >= threshold {
			return true, now.Add(5 * time.Minute)
		}
		return false, now.Add(5 * time.Minute)
	}
	if now.Before(until) {
		return false, until
	}
	if temperature >= threshold {
		return true, now.Add(5 * time.Minute)
	}
	return false, time.Time{}
}

// applyGardenCare runs under the same mutex as batt's charging loop. Returning
// true skips normal charging, so heat/pause cannot be undone in that loop.
func applyGardenCare() bool {
	gardenMu.Lock()
	defer gardenMu.Unlock()
	if gardenShuttingDown {
		return true
	}
	if garden.ManualSleep {
		if err := updateManualSleep(); err != nil {
			setGardenLastErrorLocked(apierror.CodeManualSleepUpdateFailed, err)
		}
	}
	if !garden.HeatEnabled && !garden.HeatHeld && !garden.Paused && !garden.AutomaticDischarge && garden.DischargeTarget == 0 && !garden.TopUp && !garden.OwnsAdapter && !garden.ManualSleep && garden.SleepSnapshot == nil && garden.LEDOverride == "" {
		return false
	}
	before, _ := json.Marshal(garden)
	defer func() {
		after, _ := json.Marshal(garden)
		if string(before) != string(after) {
			if err := saveGarden(); err != nil {
				setGardenLastErrorLocked(apierror.CodeCareStateSaveFailed, err)
			}
		}
	}()
	if calibrationOwnsChargeLimit() {
		if err := gardenDischargeSleep(false); err != nil {
			setGardenLastErrorLocked(apierror.CodeSleepControlWriteFailed, err)
		}
		garden.Status = "Calibration owns charging"
		return false
	}
	current, err := smcGetBatteryCharge()
	if err != nil {
		setGardenLastErrorLocked(apierror.CodeBatteryChargeReadFailed, err)
		return false
	}
	garden.LastError = ""
	connected, connectionError := gardenPluggedIn()
	if connectionError != nil {
		setGardenLastErrorLocked(apierror.CodeAdapterStateReadFailed, connectionError)
		if garden.OwnsAdapter {
			if err := smcEnableAdapter(); err == nil {
				garden.OwnsAdapter = false
			}
		}
		_ = gardenDischargeSleep(false)
		return true
	}
	if !connected && garden.OwnsAdapter {
		if err := smcEnableAdapter(); err != nil {
			setGardenLastErrorLocked(apierror.CodeAdapterWriteFailed, err)
			return true
		}
		garden.OwnsAdapter = false
		garden.DischargeTarget = 0
		if err := gardenDischargeSleep(false); err != nil {
			setGardenLastErrorLocked(apierror.CodeSleepControlWriteFailed, err)
		}
	}
	if garden.TopUp {
		if connected, err := gardenPluggedIn(); err == nil && !connected {
			restoreTopUpLimit()
			if err = conf.Save(); err != nil {
				setGardenLastErrorLocked(apierror.CodeConfigSaveFailed, err)
			} else {
				garden.TopUp = false
			}
		}
	}
	if garden.TopUp {
		garden.Status = "Top Up · hold at 100% until unplugged"
	} else {
		garden.Status = "Maintaining charge limit"
	}
	temp := 0.0
	if garden.HeatEnabled {
		temp, err = gardenTemperature()
		if err != nil {
			setGardenLastErrorLocked(apierror.CodeTemperatureReadFailed, err)
			temp = 100
		} // fail closed while temperature is unavailable
	}
	wasHeld := garden.HeatHeld
	garden.HeatHeld, garden.HeatUntil = heatDecision(garden.HeatEnabled, garden.HeatHeld, temp, garden.MaxTemperature, time.Now(), garden.HeatUntil)
	if (garden.HeatHeld || garden.Paused) && capabilities.ChargeControlMode == compatibility.ChargeControlLegacy {
		if garden.OwnsAdapter {
			if err := smcEnableAdapter(); err == nil {
				garden.OwnsAdapter = false
			} else {
				setGardenLastErrorLocked(apierror.CodeAdapterWriteFailed, err)
			}
		}
		if err := smcDisableCharging(); err != nil {
			setGardenLastErrorLocked(apierror.CodeChargingWriteFailed, err)
		} else {
			garden.Status = "Charging paused"
			if garden.HeatHeld {
				garden.Status = "Heat protection · cooling down"
			}
		}
		if err := gardenDischargeSleep(false); err != nil {
			setGardenLastErrorLocked(apierror.CodeSleepControlWriteFailed, err)
		}
		maintainedChargingInProgress.Store(false)
		return true
	}
	if wasHeld && !garden.HeatHeld && current < conf.UpperLimit() {
		if err := smcEnableCharging(); err != nil {
			setGardenLastErrorLocked(apierror.CodeChargingWriteFailed, err)
		}
	}
	target := garden.DischargeTarget
	if target == 0 && garden.AutomaticDischarge && !garden.TopUp {
		target = conf.UpperLimit()
	}
	if connected && target > 0 && current > target && capabilities.AdapterControl {
		if err := gardenDischargeSleep(true); err != nil {
			setGardenLastErrorLocked(apierror.CodeSleepControlWriteFailed, err)
			return false
		}
		if err := smcDisableAdapter(); err != nil {
			setGardenLastErrorLocked(apierror.CodeAdapterWriteFailed, err)
		} else {
			garden.OwnsAdapter = true
			garden.Status = fmt.Sprintf("Discharging to %d%%", target)
		}
	} else if garden.OwnsAdapter {
		if err := smcEnableAdapter(); err != nil {
			setGardenLastErrorLocked(apierror.CodeAdapterWriteFailed, err)
		} else {
			garden.OwnsAdapter = false
			garden.DischargeTarget = 0
		}
	} else if target > 0 && current <= target {
		garden.DischargeTarget = 0
	}
	if !garden.OwnsAdapter {
		if err := gardenDischargeSleep(false); err != nil {
			setGardenLastErrorLocked(apierror.CodeSleepControlWriteFailed, err)
		}
	}
	return false
}
