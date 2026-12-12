// ChargeGarden extensions to batt, distributed under batt's GPL-2.0 license.
package daemon

import (
	"github.com/charlie0129/batt/pkg/apierror"
	"github.com/charlie0129/batt/pkg/config"
	"github.com/charlie0129/batt/pkg/smc"
)

// ledInputs is everything the MagSafe LED colour depends on. Keeping the
// decision pure lets every row of the feature spec's LED tables be unit-tested.
type ledInputs struct {
	Mode            config.ControlMagSafeMode // disabled ("System"), enabled ("Indicate Charge Limit"), always-off
	Plugged         bool
	ChargingEnabled bool
	Percent         int
	Upper           int
	Lower           int
	Full            bool // macOS reports the battery fully charged
	HeatHeld        bool
	Paused          bool // Stop Charging / Stop Charging when App Closed
	Discharging     bool // ChargeGarden switched the adapter off (Discharge, Automatic Discharge)
	Blink           bool // Blink Orange during Discharge
	TopUp           bool
	Calibrating     bool
	Sleeping        bool // between the system-will-sleep and has-powered-on notifications
	SleepPaused     bool // charging was running and Stop Charging when Sleeping paused it
	OffDuringSleep  bool
	Override        string // Shortcuts "Set MagSafe LED": green, orange, blink, off
}

// gardenLEDDecision returns the LED state to show and whether ChargeGarden
// should drive the LED at all. manage=false hands the LED back to macOS.
func gardenLEDDecision(in ledInputs) (smc.MagSafeLedState, bool) {
	if !in.Plugged {
		return smc.LEDSystem, false // no cable, no LED
	}
	if in.Mode == config.ControlMagSafeModeAlwaysOff {
		return smc.LEDOff, true
	}
	if in.Sleeping && in.OffDuringSleep {
		return smc.LEDOff, true
	}
	switch in.Override {
	case "green":
		return smc.LEDGreen, true
	case "orange":
		return smc.LEDOrange, true
	case "blink":
		return smc.LEDErrorPermSlow, true
	case "off":
		return smc.LEDOff, true
	}
	if in.Mode != config.ControlMagSafeModeEnabled {
		return smc.LEDSystem, false
	}
	orange := smc.LEDOrange
	switch {
	case in.Calibrating:
		// Green only returns once calibration has finished at the charge limit.
		return orange, true
	case in.Discharging:
		if in.Blink {
			return smc.LEDErrorPermSlow, true
		}
		return orange, true
	case in.TopUp:
		if in.Percent >= 100 || in.Full {
			return smc.LEDGreen, true
		}
		return orange, true
	case in.HeatHeld:
		return orange, true // paused before the limit by Heat Protection
	case in.Percent >= in.Upper:
		return smc.LEDGreen, true // limit reached or above it
	case in.Paused:
		return orange, true // Stop Charging (incl. when the app closed) before the limit
	case in.SleepPaused:
		return orange, true // Stop Charging when Sleeping before the limit
	case in.ChargingEnabled:
		return orange, true // charging toward the limit
	default:
		return smc.LEDGreen, true // sailing: charging paused inside the sailing range
	}
}

// ledOverrideBasis is the automatic colour when a Shortcut set the LED; the
// override lasts until the automatic colour would change.
var ledOverrideBasis smc.MagSafeLedState
var gardenSleeping, gardenSleepPaused bool

func currentLEDInputs(chargingEnabled bool) (ledInputs, bool) {
	in := ledInputs{
		Mode:            conf.ControlMagSafeLED(),
		Upper:           conf.UpperLimit(),
		Lower:           conf.LowerLimit(),
		ChargingEnabled: chargingEnabled,
		HeatHeld:        garden.HeatHeld,
		Paused:          garden.Paused,
		Discharging:     garden.OwnsAdapter,
		Blink:           garden.BlinkDuringDischarge,
		TopUp:           garden.TopUp,
		Calibrating:     calibrationSessionActive(),
		Sleeping:        gardenSleeping,
		SleepPaused:     gardenSleepPaused,
		OffDuringSleep:  garden.MagSafeOffDuringSleep,
		Override:        garden.LEDOverride,
	}
	plugged, err := gardenPluggedIn()
	if err != nil {
		return in, false
	}
	in.Plugged = plugged
	if percent, err := smcGetBatteryCharge(); err == nil {
		in.Percent = percent
	}
	return in, true
}

// applyGardenLEDLocked drives the LED; callers hold gardenMu. Writes happen
// only when the LED differs from the wanted state, so there is no flicker and
// a state macOS resets on replug is restored by the next loop.
func applyGardenLEDLocked() {
	if smcConn == nil {
		return
	}
	charging := false
	chargingKnown := false
	// The sleep pause ends once charging runs again, the limit is reached or
	// the cable is removed. Only read charging state here when this recovery is
	// actually pending; machines without MagSafe control otherwise do not need
	// an extra SMC round trip in every maintain loop.
	if gardenSleepPaused && !gardenSleeping {
		var err error
		charging, err = smcConn.IsChargingEnabled()
		if err != nil {
			return
		}
		chargingKnown = true
		plugged, perr := gardenPluggedIn()
		percent, cerr := smcGetBatteryCharge()
		if charging || perr == nil && !plugged || cerr == nil && percent >= conf.UpperLimit() {
			gardenSleepPaused = false
		}
	}
	if !capabilities.MagSafeLED || !smcConn.CheckMagSafeExistence() {
		return
	}
	if !chargingKnown {
		var err error
		charging, err = smcConn.IsChargingEnabled()
		if err != nil {
			return
		}
	}
	in, ok := currentLEDInputs(charging)
	if !ok {
		return
	}
	if in.Override != "" {
		auto := in
		auto.Override = ""
		basis, _ := gardenLEDDecision(auto)
		if basis != ledOverrideBasis {
			garden.LEDOverride = ""
			in.Override = ""
			_ = saveGarden()
		}
	}
	want, manage := gardenLEDDecision(in)
	if !manage {
		if lastGardenLEDManaged {
			lastGardenLEDManaged = false
			_ = smcConn.SetMagSafeLedState(smc.LEDSystem)
		}
		return
	}
	lastGardenLEDManaged = true
	current, err := smcConn.GetMagSafeLedState()
	if err == nil && current == want {
		return
	}
	if err := smcConn.SetMagSafeLedState(want); err != nil {
		setGardenLastErrorLocked(apierror.CodeMagSafeWriteFailed, err)
	}
}

var lastGardenLEDManaged bool

// gardenResumeAfterSleep: charging was paused only because the Mac went to
// sleep, so the next loop after wake turns it back on (spec: Stop Charging
// when Sleeping, example 2).
func gardenResumeAfterSleep() bool {
	gardenMu.Lock()
	defer gardenMu.Unlock()
	return gardenSleepPaused && !gardenSleeping
}

// gardenManagesLED reports whether upstream batt's own LED writes must be
// skipped because ChargeGarden decides the colour.
func gardenManagesLED() bool {
	gardenMu.Lock()
	defer gardenMu.Unlock()
	return conf.ControlMagSafeLED() == config.ControlMagSafeModeEnabled || garden.LEDOverride != "" || gardenSleeping && garden.MagSafeOffDuringSleep
}
