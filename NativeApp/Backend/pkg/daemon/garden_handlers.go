// ChargeGarden extensions to batt, distributed under batt's GPL-2.0 license.
package daemon

import (
	"fmt"
	"sync"

	"github.com/charlie0129/batt/pkg/apierror"
	"github.com/charlie0129/batt/pkg/compatibility"
	"github.com/gin-gonic/gin"
)

func setGarden(c *gin.Context) {
	var request struct {
		BlinkDuringDischarge     *bool    `json:"blinkDuringDischarge"`
		MagSafeOffDuringSleep    *bool    `json:"magSafeOffDuringSleep"`
		KeepAwakeDuringDischarge *bool    `json:"keepAwakeDuringDischarge"`
		AfterMacOSCalibration    *string  `json:"afterMacOSCalibration"`
		Action                   string   `json:"action"`
		HeatEnabled              *bool    `json:"heatEnabled"`
		MaxTemperature           *float64 `json:"maxTemperature"`
		AutomaticDischarge       *bool    `json:"automaticDischarge"`
		Target                   int      `json:"target"`
		Discharge                bool     `json:"discharge"`
		LEDOverride              *string  `json:"ledOverride"`
		ExternalDisplay          *bool    `json:"externalDisplay"`
		LogLevel                 *string  `json:"logLevel"`
	}
	if err := c.ShouldBindJSON(&request); err != nil {
		writeAPIError(c, 400, apierror.CodeInvalidJSON, err)
		return
	}
	if (request.BlinkDuringDischarge != nil && *request.BlinkDuringDischarge || request.MagSafeOffDuringSleep != nil && *request.MagSafeOffDuringSleep) && !capabilities.MagSafeLED {
		writeAPIError(c, 409, apierror.CodeMagSafeUnavailable, nil)
		return
	}
	if request.LEDOverride != nil {
		switch *request.LEDOverride {
		case "", "green", "orange", "blink", "off":
		default:
			writeAPIError(c, 400, apierror.CodeInvalidLEDColor, nil)
			return
		}
		if *request.LEDOverride != "" && !capabilities.MagSafeLED {
			writeAPIError(c, 409, apierror.CodeMagSafeUnavailable, nil)
			return
		}
	}
	if request.LogLevel != nil && *request.LogLevel != "info" && *request.LogLevel != "debug" {
		writeAPIError(c, 400, apierror.CodeInvalidLogLevel, nil)
		return
	}
	if request.AfterMacOSCalibration != nil && *request.AfterMacOSCalibration != "discharge" && *request.AfterMacOSCalibration != "continue" {
		writeAPIError(c, 400, apierror.CodeInvalidCalibrationContinuation, nil)
		return
	}
	if request.Action != "" && request.Action != "configure" && gardenSystemOverride() {
		writeAPIError(c, 409, apierror.CodeMacOSCalibrationOwnsCharging, nil)
		return
	}
	if request.MaxTemperature != nil && (*request.MaxTemperature < 25 || *request.MaxTemperature > 45) {
		writeAPIError(c, 400, apierror.CodeInvalidTemperatureRange, nil)
		return
	}
	if request.HeatEnabled != nil && *request.HeatEnabled && capabilities.ChargeControlMode != compatibility.ChargeControlLegacy {
		writeAPIError(c, 409, apierror.CodeHeatPauseUnavailable, nil)
		return
	}
	if request.AutomaticDischarge != nil && *request.AutomaticDischarge && !capabilities.AdapterControl {
		writeAPIError(c, 409, apierror.CodeAdapterControlUnavailable, nil)
		return
	}
	chargeControlTransitionMu.Lock()
	defer chargeControlTransitionMu.Unlock()
	maintainLoopInnerLock.Lock()
	gardenMu.Lock()
	// A panic anywhere in this handler (gin.Recovery turns it into a 500) must not leave the
	// daemon's maintenance locks held forever, which would stop all charge maintenance.
	var unlockOnce sync.Once
	unlock := func() {
		unlockOnce.Do(func() {
			gardenMu.Unlock()
			maintainLoopInnerLock.Unlock()
		})
	}
	defer unlock()
	old := garden
	oldUpper, oldLower := conf.UpperLimit(), conf.LowerLimit()
	oldUntil, oldPreLimit := conf.DisableUntil(), conf.PreDisableLimit()
	fail := func(code int, apiCode apierror.Code, err error) {
		garden = old
		conf.SetLimits(oldUpper, oldLower)
		if oldUntil.IsZero() {
			conf.ClearDisableTimer()
		} else {
			conf.SetDisableTimer(oldUntil, oldPreLimit)
		}
		_ = conf.Save()
		unlock()
		writeAPIError(c, code, apiCode, err)
	}
	if calibrationOwnsChargeLimit() && request.Action != "" {
		fail(409, apierror.CodeCalibrationActive, fmt.Errorf("cancel calibration before changing care modes"))
		return
	}
	if request.AfterMacOSCalibration != nil {
		garden.AfterMacOSCalibration = *request.AfterMacOSCalibration
	}
	if request.BlinkDuringDischarge != nil {
		garden.BlinkDuringDischarge = *request.BlinkDuringDischarge
	}
	if request.MagSafeOffDuringSleep != nil {
		garden.MagSafeOffDuringSleep = *request.MagSafeOffDuringSleep
	}
	if request.KeepAwakeDuringDischarge != nil {
		garden.KeepAwakeDuringDischarge = *request.KeepAwakeDuringDischarge
	}
	if request.ExternalDisplay != nil {
		garden.ExternalDisplay = *request.ExternalDisplay
	}
	if request.LogLevel != nil {
		garden.LogLevel = *request.LogLevel
		applyGardenLogLevel(garden.LogLevel)
	}
	if request.LEDOverride != nil {
		garden.LEDOverride = *request.LEDOverride
		if garden.LEDOverride != "" {
			if charging, err := smcConn.IsChargingEnabled(); err == nil {
				if in, ok := currentLEDInputs(charging); ok {
					in.Override = ""
					ledOverrideBasis, _ = gardenLEDDecision(in)
				}
			}
		}
	}
	if request.HeatEnabled != nil {
		garden.HeatEnabled = *request.HeatEnabled
	}
	if request.MaxTemperature != nil {
		garden.MaxTemperature = *request.MaxTemperature
	}
	if request.AutomaticDischarge != nil {
		garden.AutomaticDischarge = *request.AutomaticDischarge
	}
	switch request.Action {
	case "", "configure":
	case "target":
		if !capabilities.ChargingControl {
			fail(409, apierror.CodeChargingControlUnavailable, fmt.Errorf("charging control unavailable"))
			return
		}
		if request.Target < 20 || request.Target > 100 {
			fail(400, apierror.CodeInvalidChargeTarget, fmt.Errorf("charge target must be 20–100"))
			return
		}
		baseUpper := oldUpper
		if old.TopUp {
			baseUpper = old.RestoreLimit
		}
		delta := baseUpper - oldLower
		if delta < 0 {
			delta = 0
		}
		if delta > request.Target-20 {
			delta = request.Target - 20
		}
		conf.SetLimits(request.Target, request.Target-delta)
		conf.ClearDisableTimer()
		garden.TopUp = false
		garden.Paused = false
		garden.DischargeTarget = 0
		if garden.OwnsAdapter {
			if err := smcEnableAdapter(); err != nil {
				fail(500, apierror.CodeAdapterWriteFailed, err)
				return
			}
			garden.OwnsAdapter = false
		}
		if request.Discharge {
			connected, err := gardenPluggedIn()
			if err != nil {
				fail(503, apierror.CodeAdapterStateReadFailed, err)
				return
			}
			current, err := smcGetBatteryCharge()
			if err != nil {
				fail(503, apierror.CodeBatteryChargeReadFailed, err)
				return
			}
			if connected && current > request.Target {
				if !capabilities.AdapterControl {
					fail(409, apierror.CodeAdapterControlUnavailable, fmt.Errorf("adapter control unavailable"))
					return
				}
				garden.DischargeTarget = request.Target
			}
		}
	case "topup":
		connected, err := gardenPluggedIn()
		if err != nil {
			fail(503, apierror.CodeAdapterStateReadFailed, err)
			return
		}
		if !connected {
			fail(409, apierror.CodeTopUpRequiresAdapter, fmt.Errorf("Top Up requires the power adapter to be connected"))
			return
		}
		if garden.OwnsAdapter {
			if err := smcEnableAdapter(); err != nil {
				fail(500, apierror.CodeAdapterWriteFailed, err)
				return
			}
			garden.OwnsAdapter = false
		}
		if !capabilities.ChargingControl {
			fail(409, apierror.CodeChargingControlUnavailable, fmt.Errorf("charging control unavailable"))
			return
		}
		if !garden.TopUp {
			garden.RestoreLimit = conf.UpperLimit()
		}
		garden.TopUp = true
		garden.Paused = false
		garden.DischargeTarget = 0
		conf.SetUpperLimit(100)
		conf.ClearDisableTimer()
	case "discharge":
		if !capabilities.AdapterControl {
			fail(409, apierror.CodeAdapterControlUnavailable, fmt.Errorf("adapter control unavailable"))
			return
		}
		if request.Target < 20 || request.Target > 100 {
			fail(400, apierror.CodeInvalidChargeTarget, fmt.Errorf("discharge target must be 20–100"))
			return
		}
		if garden.TopUp {
			restoreTopUpLimit()
		}
		garden.TopUp = false
		garden.Paused = false
		garden.DischargeTarget = request.Target
	case "pause":
		if capabilities.ChargeControlMode != compatibility.ChargeControlLegacy {
			fail(409, apierror.CodeDirectPauseUnavailable, fmt.Errorf("direct charging pause unavailable"))
			return
		}
		garden.Paused = true
	case "resume", "cancel":
		if garden.TopUp {
			restoreTopUpLimit()
		}
		garden.TopUp = false
		garden.Paused = false
		garden.DischargeTarget = 0
		if old.Paused && !garden.HeatHeld && capabilities.ChargeControlMode == compatibility.ChargeControlLegacy {
			if current, err := smcGetBatteryCharge(); err == nil && current < conf.UpperLimit() {
				if err = smcEnableCharging(); err != nil {
					fail(500, apierror.CodeChargingWriteFailed, err)
					return
				}
			}
		}
		if garden.OwnsAdapter {
			if err := smcEnableAdapter(); err != nil {
				garden = old
				fail(500, apierror.CodeAdapterWriteFailed, err)
				return
			}
			garden.OwnsAdapter = false
		}
	default:
		garden = old
		fail(400, apierror.CodeUnknownCareAction, fmt.Errorf("unknown care action"))
		return
	}
	if err := conf.Save(); err != nil {
		garden = old
		fail(500, apierror.CodeConfigSaveFailed, err)
		return
	}
	if err := saveGarden(); err != nil {
		garden = old
		fail(500, apierror.CodeCareStateSaveFailed, err)
		return
	}
	unlock()
	gardenMaintain()
	getGarden(c)
}
