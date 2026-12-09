package gui

import (
	"fmt"
	"github.com/charlie0129/batt/pkg/calibration"
	"github.com/charlie0129/batt/pkg/config"
	"github.com/sirupsen/logrus"
	"time"
)

func (c *menuController) refreshDisableSchedules() {
	rawConfig, err := c.api.GetConfig()
	if err != nil {
		logrus.WithError(err).Debug("Failed to refresh temporary disable schedule")
		return
	}
	c.updateDisableSchedules(config.NewFileFromConfig(rawConfig, ""))
	if c.capabilities.AdapterControl {
		if adapter, err := c.api.GetAdapter(); err == nil {
			c.updateAdapterState(adapter)
		}
	}
}

func (c *menuController) updateDisableSchedules(conf config.Config) {
	c.updateDisableSchedule(conf)
	c.updateAdapterDisableSchedule(conf)
}

func (c *menuController) updateDisableSchedule(conf config.Config) {
	until := conf.DisableUntil()
	scheduled := !until.IsZero()
	c.disableScheduled = scheduled
	for _, item := range disableLimitActionItems {
		c.menu.setEnabled(item, !scheduled)
	}
	c.menu.setHidden(itemDisableLimitCountdown, !scheduled)

	if !scheduled {
		c.menu.setTooltip(itemDisableLimit, disableLimitTooltip)
		return
	}

	c.menu.setEnabled(itemCalibrationStart, false)
	c.menu.setEnabled(itemDisableLimit, true)
	c.menu.setTitle(
		itemDisableLimitCountdown,
		temporaryDisableCountdownTitle(conf.PreDisableLimit(), time.Until(until)),
	)
	c.menu.setTooltip(itemDisableLimit, disableLimitScheduledTooltip)
	c.menu.setTooltip(itemDisableLimitCountdown, disableLimitScheduledTooltip)
}

func (c *menuController) updateAdapterDisableSchedule(conf config.Config) {
	until := conf.AdapterDisableUntil()
	c.adapterDisableScheduled = !until.IsZero()
	c.menu.setHidden(itemForceDischargeCountdown, !c.adapterDisableScheduled)

	if !c.adapterDisableScheduled {
		c.menu.setTooltip(itemForceDischarge, forceDischargeTooltip)
		c.updateForceDischargeControls()
		return
	}

	c.menu.setEnabled(itemCalibrationStart, false)
	c.menu.setTitle(itemForceDischargeCountdown, temporaryAdapterDisableCountdownTitle(time.Until(until)))
	c.menu.setTooltip(itemForceDischarge, forceDischargeScheduledTooltip)
	c.menu.setTooltip(itemForceDischargeCountdown, forceDischargeScheduledTooltip)
	c.updateForceDischargeControls()
}

func (c *menuController) updateAdapterState(enabled bool) {
	c.adapterEnabled = enabled
	c.adapterKnown = true
	c.updateForceDischargeControls()
}

func (c *menuController) updateForceDischargeControls() {
	canControl := c.adapterKnown && c.calibrationPhase == calibration.PhaseIdle
	for _, item := range forceDischargeActionItems {
		c.menu.setEnabled(item, canControl && c.adapterEnabled && !c.adapterDisableScheduled)
	}
	c.menu.setEnabled(itemForceDischargeStop, canControl && (!c.adapterEnabled || c.adapterDisableScheduled))
	c.menu.setEnabled(itemForceDischarge, c.adapterKnown && canOpenForceDischargeMenu(c.calibrationPhase, c.adapterDisableScheduled))
}

func (c *menuController) updateTelemetry() {
	telemetry, err := c.api.GetTelemetry(true, true)
	if err != nil || telemetry == nil {
		if err != nil {
			logrus.WithError(err).Debug("GetTelemetry failed")
		}
		return
	}
	if telemetry.Power != nil {
		calculations := telemetry.Power.Calculations
		c.menu.setPower(itemPowerSystem, "System", calculations.SystemPower)
		c.menu.setPower(itemPowerAdapter, "Adapter", calculations.ACPower)
		c.menu.setPower(itemPowerBattery, "Battery", calculations.BatteryPower)
	}
	if telemetry.Calibration != nil {
		c.updateCalibration(telemetry.Calibration)
	}
}

func (c *menuController) updateCalibration(status *calibration.Status) {
	c.calibrationPhase = status.Phase
	isIdle := status.Phase == calibration.PhaseIdle
	switch {
	case isIdle:
		c.menu.setTitle(itemAutoCalibration, "Auto Calibration (Experimental)...")
	case status.Paused:
		c.menu.setTitle(itemAutoCalibration, "Auto Calibration (Experimental) Paused...")
	default:
		c.menu.setTitle(itemAutoCalibration, "Auto Calibration (Experimental) In Progress...")
	}

	c.menu.setEnabled(itemCalibrationStart, canStartCalibration(status.Phase, c.disableScheduled, c.adapterDisableScheduled))
	c.menu.setEnabled(itemCalibrationCancel, !isIdle)
	c.menu.setEnabled(itemCalibrationPause, !isIdle && !status.Paused)
	c.menu.setEnabled(itemCalibrationResume, status.Paused)
	if title, ok := c.calibrationStatusTitle(status); ok {
		c.menu.setTitle(itemCalibrationStatus, title)
	}

	settingsEnabled := isIdle || status.Phase == calibration.PhaseError || status.Paused
	for _, item := range []menuItem{
		itemUninstall,
	} {
		c.menu.setEnabled(item, settingsEnabled)
	}
	for _, item := range quickLimitItems {
		c.menu.setEnabled(item, canSetChargeLimit(status.Phase))
	}
	// A persisted conflict may contain both states after a restart. Keep the
	// submenu openable only to show its countdown; its actions remain disabled.
	c.menu.setEnabled(itemDisableLimit, canOpenDisableLimitMenu(status.Phase, c.disableScheduled))
	c.updateForceDischargeControls()
}

func (c *menuController) calibrationStatusTitle(status *calibration.Status) (string, bool) {
	switch status.Phase {
	case calibration.PhaseIdle:
		return "Status: Idle", true
	case calibration.PhaseDischarge:
		return fmt.Sprintf("Status: Discharging (%d%% → %d%%)", status.ChargePercent, c.calibrationThreshold), true
	case calibration.PhaseCharge:
		return fmt.Sprintf("Status: Charging (%d%% → 100%%)", status.ChargePercent), true
	case calibration.PhaseHold:
		hours := status.RemainingHoldSecs / 3600
		minutes := (status.RemainingHoldSecs % 3600) / 60
		seconds := status.RemainingHoldSecs % 60
		return fmt.Sprintf("Status: Holding (%02d:%02d:%02d left)", hours, minutes, seconds), true
	case calibration.PhasePostHold:
		if status.TargetPercent > 0 {
			return fmt.Sprintf("Status: Discharging (%d%% → %d%%)", status.ChargePercent, status.TargetPercent), true
		}
		return "Status: Discharging to previous limit...", true
	case calibration.PhaseRestore:
		return "Status: Restoring settings...", true
	case calibration.PhaseError:
		if status.Message != "" {
			return "Status: Error - " + status.Message, true
		}
		return "Status: Error", true
	default:
		return "", false
	}
}
