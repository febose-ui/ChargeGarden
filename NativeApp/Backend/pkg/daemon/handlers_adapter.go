package daemon

import (
	"bytes"
	"errors"
	"fmt"
	"github.com/charlie0129/batt/pkg/apierror"
	"github.com/charlie0129/batt/pkg/compatibility"
	"github.com/charlie0129/batt/pkg/config"
	"github.com/charlie0129/batt/pkg/powerinfo"
	"github.com/gin-gonic/gin"
	"github.com/peterneutron/powerkit-go/pkg/powerkit"
	"github.com/sirupsen/logrus"
	"io"
	"math"
	"net/http"
	"time"
)

func setPreventSystemSleep(c *gin.Context) {
	if !requireCapability(c, compatibility.FeatureSleepHooks) {
		return
	}
	var p bool
	if !bindJSON(c, &p) {
		return
	}

	maintainLoopInnerLock.Lock()
	defer maintainLoopInnerLock.Unlock()
	conf.SetPreventSystemSleep(p)
	if !saveConfig(c) {
		return
	}

	if !p {
		if err := releaseChargeSleep(); err != nil {
			writeAPIError(c, http.StatusServiceUnavailable, apierror.CodeSleepAssertionReleaseFailed, err)
			return
		}
	}
	logrus.Infof("set prevent system sleep to %t", p)

	c.IndentedJSON(http.StatusCreated, "ok")
}

func setAdapter(c *gin.Context) {
	if !requireCapability(c, compatibility.FeatureAdapterControl) {
		return
	}
	var d bool
	if !bindJSON(c, &d) {
		return
	}

	chargeControlTransitionMu.Lock()
	defer chargeControlTransitionMu.Unlock()

	if calibrationOwnsChargeLimit() {
		err := ErrCalibrationControlsAdapter
		abortWithStatus(c, http.StatusBadRequest, apierror.CodeCalibrationControlsAdapter, err)
		return
	}

	if d {
		if err := smcEnableAdapter(); err != nil {
			logrus.Errorf("enablePowerAdapter failed: %v", err)
			abortWithStatus(c, http.StatusInternalServerError, apierror.CodeAdapterWriteFailed, err)
			return
		}
		logrus.Infof("enabled power adapter")
	} else {
		if err := smcDisableAdapter(); err != nil {
			logrus.Errorf("disablePowerAdapter failed: %v", err)
			abortWithStatus(c, http.StatusInternalServerError, apierror.CodeAdapterWriteFailed, err)
			return
		}
		logrus.Infof("disabled power adapter")
	}

	// An explicit adapter change overrides any pending scheduled enable.
	conf.ClearAdapterDisableTimer()
	if !saveConfig(c) {
		return
	}

	c.IndentedJSON(http.StatusCreated, "ok")
}

func setAdapterDisableFor(c *gin.Context) {
	if !requireCapability(c, compatibility.FeatureAdapterControl) {
		return
	}
	var raw string
	if !shouldBindJSON(c, &raw) {
		return
	}

	d, err := time.ParseDuration(raw)
	if err != nil {
		abortWithStatus(c, http.StatusBadRequest, apierror.CodeInvalidDuration, err)
		return
	}
	if d <= 0 {
		err := fmt.Errorf("duration must be positive, got %s", d)
		badRequest(c, apierror.CodeInvalidDuration, err)
		return
	}

	chargeControlTransitionMu.Lock()
	defer chargeControlTransitionMu.Unlock()

	if calibrationOwnsChargeLimit() {
		err := ErrCalibrationControlsAdapter
		abortWithStatus(c, http.StatusBadRequest, apierror.CodeCalibrationControlsAdapter, err)
		return
	}

	until := time.Now().Add(d).Truncate(time.Second)
	// Persist the recovery deadline before cutting power so a daemon crash
	// cannot leave the adapter disabled without a scheduled enable.
	conf.SetAdapterDisableTimer(until)
	if err := conf.Save(); err != nil {
		conf.ClearAdapterDisableTimer()
		logrus.Errorf("saveConfig failed: %v", err)
		abortWithStatus(c, http.StatusInternalServerError, apierror.CodeConfigSaveFailed, err)
		return
	}
	if err := smcDisableAdapter(); err != nil {
		conf.ClearAdapterDisableTimer()
		if saveErr := conf.Save(); saveErr != nil {
			logrus.Errorf("failed to clear adapter disable timer after SMC error: %v", saveErr)
		}
		logrus.Errorf("disablePowerAdapter failed: %v", err)
		abortWithStatus(c, http.StatusInternalServerError, apierror.CodeAdapterWriteFailed, err)
		return
	}

	logrus.WithField("until", until.Format(time.DateTime)).Info("disabled power adapter temporarily")
	c.IndentedJSON(http.StatusCreated, fmt.Sprintf("power adapter disabled, it will be enabled at %s", until.Format(time.DateTime)))
}

func getAdapter(c *gin.Context) {
	if !requireCapability(c, compatibility.FeatureAdapterControl) {
		return
	}
	enabled, err := smcIsAdapterEnabled()
	if err != nil {
		logrus.Errorf("getAdapter failed: %v", err)
		abortWithStatus(c, http.StatusInternalServerError, apierror.CodeAdapterStateReadFailed, err)
		return
	}

	c.IndentedJSON(http.StatusOK, enabled)
}

func getCharging(c *gin.Context) {
	if capabilities.ChargeControlMode != compatibility.ChargeControlLegacy {
		err := fmt.Errorf("direct charging state is not available in %s charge-control mode", capabilities.ChargeControlMode)
		abortWithStatus(c, http.StatusConflict, apierror.CodeChargingStateUnavailable, err)
		return
	}
	charging, err := smcConn.IsChargingEnabled()
	if err != nil {
		logrus.Errorf("getCharging failed: %v", err)
		abortWithStatus(c, http.StatusInternalServerError, apierror.CodeChargingStateReadFailed, err)
		return
	}

	c.IndentedJSON(http.StatusOK, charging)
}

func getBatteryInfo(c *gin.Context) {
	// Use powerkit-go to retrieve current system info (IOKit only is sufficient here)
	info, err := powerkit.GetSystemInfo(powerkit.FetchOptions{QueryIOKit: true, QuerySMC: false})
	if err != nil || info == nil || info.IOKit == nil {
		if err == nil {
			err = errors.New("no IOKit data available")
		}
		logrus.Errorf("getBatteryInfo failed: %v", err)
		abortWithStatus(c, http.StatusInternalServerError, apierror.CodeBatteryInfoUnavailable, err)
		return
	}

	// Map powerkit-go data to our backwards-compatible Battery structure
	var state powerinfo.BatteryState
	switch {
	case info.IOKit.State.FullyCharged:
		state = powerinfo.Full
	case info.IOKit.State.IsCharging:
		state = powerinfo.Charging
	default:
		state = powerinfo.Discharging
	}

	// Compute charge rate (mW) using native amperage sign from IOKit
	powerW := info.IOKit.Battery.Voltage * info.IOKit.Battery.Amperage
	chargeRateMilliW := int(math.Round(powerW * 1000.0))

	resp := powerinfo.Battery{
		State:          state,
		DesignCapacity: info.IOKit.Battery.DesignCapacity,
		MaxCapacity:    info.IOKit.Battery.MaxCapacity,
		ChargeRate:     chargeRateMilliW,
		DesignVoltage:  info.IOKit.Battery.Voltage,
	}

	c.IndentedJSON(http.StatusOK, resp)
}

func setLowerLimitDelta(c *gin.Context) {
	if !requireCapability(c, compatibility.FeatureChargingControl) {
		return
	}
	var d int
	if !bindJSON(c, &d) {
		return
	}

	if d < 0 {
		err := fmt.Errorf("lower limit delta must be positive, got %d", d)
		badRequest(c, apierror.CodeInvalidLowerLimitDelta, err)
		return
	}

	if conf.UpperLimit()-d < 10 {
		err := fmt.Errorf("lower limit delta must be less than limit - 10, got %d", d)
		badRequest(c, apierror.CodeInvalidLowerLimitDelta, err)
		return
	}

	conf.SetLowerLimit(conf.UpperLimit() - d)
	if !saveConfig(c) {
		return
	}

	ret := fmt.Sprintf("set lower limit delta to %d, current upper/lower limit is %d%%/%d%%", d, conf.UpperLimit(), conf.LowerLimit())
	logrus.Info(ret)
	maintainLoopForced()

	c.IndentedJSON(http.StatusCreated, ret)
}

func setControlMagSafeLED(c *gin.Context) {
	if !requireCapability(c, compatibility.FeatureMagSafeLED) {
		return
	}
	// Check if MasSafe is supported first. If not, return error.
	if !smcConn.CheckMagSafeExistence() {
		logrus.Errorf("setControlMagSafeLED called but there is no MasSafe LED on this device")
		err := fmt.Errorf("there is no MasSafe on this device. You can only enable this setting on a compatible device, e.g. MacBook Pro 14-inch 2021")
		abortWithStatus(c, http.StatusConflict, apierror.CodeMagSafeUnavailable, err)
		return
	}

	body, err := io.ReadAll(c.Request.Body)
	if err != nil {
		abortWithStatus(c, http.StatusBadRequest, apierror.CodeInvalidJSON, err)
		return
	}
	mode, err := config.ParseControlMagSafeMode(bytes.TrimSpace(body))
	if err != nil {
		abortWithStatus(c, http.StatusBadRequest, apierror.CodeInvalidMagSafeMode, err)
		return
	}

	conf.SetControlMagSafeLED(mode)
	if !saveConfig(c) {
		return
	}

	logrus.Infof("set control MagSafe LED to %s", mode)

	c.IndentedJSON(http.StatusCreated, fmt.Sprintf("ControlMagSafeLED set to %s. You should be able to see the effect in a few minutes.", mode))
}
