package daemon

import (
	"fmt"
	"github.com/gin-gonic/gin"

	"github.com/charlie0129/batt/pkg/apierror"
	"time"
)

// Manual sessions persist in the helper. Their expiry and low-battery cutoff
// are checked independently of the GUI, so a closed window cannot leave an
// indefinite user session without its configured escape conditions.
func setGardenManualSleep(c *gin.Context) {
	var r struct {
		Enabled   bool `json:"enabled"`
		Threshold int  `json:"threshold"`
		OnUnplug  bool `json:"onUnplug"`
		Minutes   int  `json:"minutes"`
	}
	if err := c.ShouldBindJSON(&r); err != nil {
		writeAPIError(c, 400, apierror.CodeInvalidJSON, err)
		return
	}
	if r.Threshold < 5 || r.Threshold > 95 || r.Minutes < 0 || r.Minutes > 1440 {
		writeAPIError(c, 400, apierror.CodeInvalidManualSleepLimits, nil)
		return
	}
	maintainLoopInnerLock.Lock()
	defer maintainLoopInnerLock.Unlock()
	gardenMu.Lock()
	defer gardenMu.Unlock()
	if r.Enabled && r.OnUnplug {
		plugged, err := gardenPluggedIn()
		if err != nil || !plugged {
			writeAPIError(c, 409, apierror.CodeManualSleepRequiresAdapter, nil)
			return
		}
	}
	garden.ManualSleep = r.Enabled
	garden.ManualThreshold = r.Threshold
	garden.ManualOnUnplug = r.OnUnplug
	garden.ManualUntil = time.Time{}
	if r.Minutes > 0 {
		garden.ManualUntil = time.Now().Add(time.Duration(r.Minutes) * time.Minute)
	}
	if err := saveGarden(); err != nil {
		writeAPIError(c, 500, apierror.CodeCareStateSaveFailed, err)
		return
	}
	if err := updateManualSleep(); err != nil {
		writeAPIError(c, 500, apierror.CodeManualSleepUpdateFailed, err)
		return
	}
	c.JSON(200, garden)
}
func manualSleepContinues(enabled bool, percent, threshold int, onUnplug, plugged bool, now, until time.Time) bool {
	return enabled && percent > threshold && (!onUnplug || plugged) && (until.IsZero() || now.Before(until))
}
func updateManualSleep() error {
	if garden.ManualSleep {
		charge, err := smcGetBatteryCharge()
		if err != nil {
			return err
		}
		plugged, err := gardenPluggedIn()
		if err != nil {
			return err
		}
		if !manualSleepContinues(true, charge, garden.ManualThreshold, garden.ManualOnUnplug, plugged, time.Now(), garden.ManualUntil) {
			garden.ManualSleep = false
			if err = saveGarden(); err != nil {
				return err
			}
		}
	}
	active := garden.ManualSleep || dischargeKeepsAwake(garden.KeepAwakeDuringDischarge, garden.ExternalDisplay) && garden.OwnsAdapter
	if active {
		return ensureGardenSleep()
	}
	return restoreGardenSleep()
}
func ensureGardenSleep() error {
	if garden.SleepSnapshot == nil {
		previous, err := readGardenSleep()
		if err != nil {
			return err
		}
		garden.SleepSnapshot = &previous
		if err = saveGarden(); err != nil {
			garden.SleepSnapshot = nil
			return err
		}
	}
	return writeGardenSleep(1)
}
func restoreGardenSleep() error {
	if garden.SleepSnapshot == nil {
		return nil
	}
	if err := writeGardenSleep(*garden.SleepSnapshot); err != nil {
		return fmt.Errorf("sleep restoration: %w", err)
	}
	garden.SleepSnapshot = nil
	return saveGarden()
}
