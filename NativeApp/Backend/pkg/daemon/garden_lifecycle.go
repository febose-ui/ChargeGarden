// ChargeGarden extensions to batt, distributed under batt's GPL-2.0 license.
package daemon

func applyGardenLED() {
	gardenMu.Lock()
	defer gardenMu.Unlock()
	applyGardenLEDLocked()
}

// gardenBeforeSleep records whether sleep is what pauses charging, then shows
// the sleep colour (off with "Off During Sleep", orange when paused below the
// limit, otherwise the normal colour).
func gardenBeforeSleep() {
	gardenMu.Lock()
	defer gardenMu.Unlock()
	gardenSleeping = true
	gardenSleepPaused = false
	if conf.DisableChargingPreSleep() && conf.UpperLimit() < 100 && smcConn != nil {
		if charging, err := smcConn.IsChargingEnabled(); err == nil && charging {
			if percent, err := smcGetBatteryCharge(); err == nil && percent < conf.UpperLimit() {
				gardenSleepPaused = true
			}
		}
	}
	applyGardenLEDLocked()
}

func gardenAfterWake() {
	gardenMu.Lock()
	defer gardenMu.Unlock()
	gardenSleeping = false
	applyGardenLEDLocked()
}
