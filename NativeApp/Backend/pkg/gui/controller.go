package gui

import (
	"context"
	"fmt"
	"github.com/charlie0129/batt/pkg/calibration"
	"github.com/charlie0129/batt/pkg/client"
	"github.com/charlie0129/batt/pkg/compatibility"
	"github.com/charlie0129/batt/pkg/config"
	"github.com/charlie0129/batt/pkg/powerinfo"
	"github.com/charlie0129/batt/pkg/version"
	"github.com/sirupsen/logrus"
	"os"
)

type menuController struct {
	api  *client.Client
	menu *nativeMenu

	calibrationThreshold    int
	calibrationPhase        calibration.Phase
	capabilities            compatibility.Capabilities
	compatibilityKnown      bool
	disableScheduled        bool
	adapterDisableScheduled bool
	adapterEnabled          bool
	adapterKnown            bool
	eventCancel             context.CancelFunc
}

func (c *menuController) onWillOpen() {
	c.refreshOnOpen()
	c.updateTelemetry()
}

func (c *menuController) onTimerTick() {
	c.refreshDisableSchedules()
	c.updateTelemetry()
}

func (c *menuController) refreshCompatibility() {
	logrus.Info("Getting config")
	rawConfig, err := c.api.GetConfig()
	if err != nil {
		logrus.WithError(err).Warn("Failed to get config")
		c.setCompatibility(false, compatibility.Permissive(), false)
		return
	}
	conf := config.NewFileFromConfig(rawConfig, "")
	logrus.WithFields(conf.LogrusFields()).Info("Got config")

	logrus.Info("Getting hardware compatibility")
	capabilities, err := c.api.GetCompatibility()
	c.compatibilityKnown = err == nil
	if err != nil {
		logrus.WithError(err).Warn("Detailed compatibility unavailable; enabling all GUI features")
		fallback := compatibility.Permissive()
		capabilities = &fallback
	}
	logrus.WithField("capabilities", capabilities).Info("Got hardware compatibility")

	logrus.Info("Getting daemon version")
	daemonVersion, err := c.api.GetVersion()
	if err != nil {
		logrus.WithError(err).Warn("Failed to get version")
		c.setCompatibility(true, *capabilities, true)
	} else {
		c.setCompatibility(true, *capabilities, daemonVersion != version.Version)
	}
	logrus.WithFields(logrus.Fields{
		"daemonVersion": daemonVersion,
		"clientVersion": version.Version,
	}).Info("Got daemon")
}

func (c *menuController) refreshOnOpen() {
	rawConfig, err := c.api.GetConfig()
	if err != nil {
		logrus.WithError(err).Error("Failed to get config")
		c.setCompatibility(false, compatibility.Permissive(), false)
		return
	}
	conf := config.NewFileFromConfig(rawConfig, "")
	logrus.WithFields(conf.LogrusFields()).Info("Got config")
	c.updateDisableSchedules(conf)

	capabilities, err := c.api.GetCompatibility()
	c.compatibilityKnown = err == nil
	if err != nil {
		logrus.WithError(err).Warn("Detailed compatibility unavailable; enabling all GUI features")
		fallback := compatibility.Permissive()
		capabilities = &fallback
	}
	daemonVersion, err := c.api.GetVersion()
	if err != nil {
		logrus.WithError(err).Error("Failed to get version")
		c.setCompatibility(true, *capabilities, true)
	} else {
		c.setCompatibility(true, *capabilities, daemonVersion != version.Version)
	}
	logrus.WithFields(logrus.Fields{
		"daemonVersion": daemonVersion,
		"clientVersion": version.Version,
	}).Info("Got daemon")

	isPluggedIn, err := c.api.GetPluggedIn()
	if err != nil {
		c.setStateError("Failed to get plugged in state", err)
		return
	}
	currentCharge, err := c.api.GetCurrentCharge()
	if err != nil {
		c.setStateError("Failed to get current charge", err)
		return
	}
	batteryInfo, err := c.api.GetBatteryInfo()
	if err != nil {
		c.setStateError("Failed to get battery info", err)
		return
	}
	allowsCharging := batteryInfo.State == powerinfo.Charging
	if capabilities.ChargeControlMode == compatibility.ChargeControlLegacy {
		allowsCharging, err = c.api.GetCharging()
		if err != nil {
			c.setStateError("Failed to get charging state", err)
			return
		}
	}

	c.calibrationThreshold = conf.CalibrationDischargeThreshold()
	c.menu.setTitle(itemCurrentLimit, fmt.Sprintf("Current Limit: %d%%", conf.UpperLimit()))
	for _, item := range quickLimitItems {
		c.menu.setChecked(item, quickLimitForItem(item) == conf.UpperLimit())
	}

	state := "Not Charging"
	switch batteryInfo.State {
	case powerinfo.Charging:
		state = "Charging"
	case powerinfo.Discharging:
		if batteryInfo.ChargeRate != 0 {
			state = "Discharging"
		}
	case powerinfo.Full:
		state = "Full"
	}
	if capabilities.ChargeControlMode == compatibility.ChargeControlLegacy && !allowsCharging && isPluggedIn && conf.UpperLimit() < 100 && currentCharge < conf.LowerLimit() {
		state = "Will Charge Soon"
	}
	c.menu.setTitle(itemState, "State: "+state)

	c.updateMagSafeChecks(conf.ControlMagSafeLED())
	c.menu.setChecked(itemPreventIdleSleep, conf.PreventIdleSleep())
	c.menu.setChecked(itemDisableChargingPreSleep, conf.DisableChargingPreSleep())
	c.menu.setChecked(itemPreventSystemSleep, conf.PreventSystemSleep())
	if capabilities.AdapterControl {
		if adapter, err := c.api.GetAdapter(); err == nil {
			c.updateAdapterState(adapter)
		} else {
			logrus.WithError(err).Error("Failed to get adapter")
			if c.compatibilityKnown {
				c.menu.setEnabled(itemForceDischarge, false)
			}
		}
	}
}

func (c *menuController) setStateError(message string, err error) {
	logrus.WithError(err).Error(message)
	c.menu.setTitle(itemState, "State: Error")
}

func (c *menuController) setCompatibility(installed bool, capabilities compatibility.Capabilities, needsUpgrade bool) {
	if value := os.Getenv("BATT_GUI_NO_COMPATIBILITY_CHECK"); value == "1" || value == "true" {
		return
	}
	c.capabilities = capabilities
	c.menu.setStatusIcon(installed, capabilities.ChargingControl, needsUpgrade)

	usable := installed && capabilities.ChargingControl && !needsUpgrade
	c.menu.setHidden(itemPowerFlow, !usable)
	c.menu.setHidden(itemInstall, installed)
	c.menu.setHidden(itemUpgrade, !installed || (!needsUpgrade && capabilities.ChargingControl))
	c.menu.setHidden(itemState, !installed || !capabilities.ChargingControl)
	c.menu.setHidden(itemCurrentLimit, !installed || !capabilities.ChargingControl)
	c.menu.setHidden(itemQuickLimits, !usable)
	for _, item := range quickLimitItems {
		c.menu.setHidden(item, !usable)
	}

	c.menu.setHidden(itemAdvanced, !installed)
	c.menu.setHidden(itemMagSafe, !usable || !capabilities.MagSafeLED)
	c.menu.setHidden(itemPreventIdleSleep, !usable || !capabilities.SleepHooks)
	c.menu.setHidden(itemDisableChargingPreSleep, !usable || !capabilities.SleepHooks)
	c.menu.setHidden(itemPreventSystemSleep, !usable || !capabilities.SleepHooks)
	c.menu.setHidden(itemForceDischarge, !usable || !capabilities.AdapterControl)
	c.menu.setHidden(itemAutoCalibration, !usable || !capabilities.Calibration)
	c.menu.setHidden(itemUninstall, !installed)
	c.menu.setHidden(itemDisableLimit, !usable)
	if installed {
		c.menu.setTooltip(itemQuit, quitTooltipInstalled)
	} else {
		c.menu.setTooltip(itemQuit, quitTooltipNotInstalled)
	}
}

func canStartCalibration(phase calibration.Phase, disableScheduled, adapterDisableScheduled bool) bool {
	return phase == calibration.PhaseIdle && !disableScheduled && !adapterDisableScheduled
}

func canOpenDisableLimitMenu(phase calibration.Phase, disableScheduled bool) bool {
	return phase == calibration.PhaseIdle || disableScheduled
}

func canSetChargeLimit(phase calibration.Phase) bool {
	return phase == calibration.PhaseIdle
}

func canOpenForceDischargeMenu(phase calibration.Phase, adapterDisableScheduled bool) bool {
	return phase == calibration.PhaseIdle || adapterDisableScheduled
}

func (c *menuController) updateMagSafeChecks(mode config.ControlMagSafeMode) {
	c.menu.setChecked(itemMagSafeEnabled, mode == config.ControlMagSafeModeEnabled)
	c.menu.setChecked(itemMagSafeAlwaysOff, mode == config.ControlMagSafeModeAlwaysOff)
	c.menu.setChecked(itemMagSafeDisabled, mode != config.ControlMagSafeModeEnabled && mode != config.ControlMagSafeModeAlwaysOff)
}
