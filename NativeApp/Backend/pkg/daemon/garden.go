// ChargeGarden extensions to batt, distributed under batt's GPL-2.0 license.
package daemon

import (
	"encoding/json"
	"fmt"
	"os"
	"os/exec"
	"regexp"
	"strings"
	"sync"
	"time"

	"github.com/charlie0129/batt/pkg/compatibility"
	"github.com/gin-gonic/gin"
	"github.com/peterneutron/powerkit-go/pkg/powerkit"
)

type GardenCare struct {
	SystemOverride           bool      `json:"systemOverride"`
	AfterMacOSCalibration    string    `json:"afterMacOSCalibration"`
	ManualSleep              bool      `json:"manualSleep"`
	ManualThreshold          int       `json:"manualThreshold"`
	ManualOnUnplug           bool      `json:"manualOnUnplug"`
	ManualUntil              time.Time `json:"manualUntil"`
	BlinkDuringDischarge     bool      `json:"blinkDuringDischarge"`
	MagSafeOffDuringSleep    bool      `json:"magSafeOffDuringSleep"`
	KeepAwakeDuringDischarge bool      `json:"keepAwakeDuringDischarge"`
	SleepSnapshot            *int      `json:"sleepSnapshot,omitempty"`
	// LEDOverride is a colour set by the "Set MagSafe LED" shortcut ("green",
	// "orange", "blink", "off"); it lasts until the automatic colour changes.
	LEDOverride string `json:"ledOverride"`
	// ExternalDisplay is reported by the app; Discharge keeps the Mac awake in
	// clamshell mode so it continues with the lid closed.
	ExternalDisplay bool `json:"externalDisplay"`
	// LogLevel is "info" unless debug logging was turned on in the app.
	LogLevel           string    `json:"logLevel"`
	Version            int       `json:"version"`
	HeatEnabled        bool      `json:"heatEnabled"`
	MaxTemperature     float64   `json:"maxTemperature"`
	AutomaticDischarge bool      `json:"automaticDischarge"`
	DischargeTarget    int       `json:"dischargeTarget"`
	TopUp              bool      `json:"topUp"`
	RestoreLimit       int       `json:"restoreLimit"`
	Paused             bool      `json:"paused"`
	HeatHeld           bool      `json:"heatHeld"`
	HeatUntil          time.Time `json:"heatUntil"`
	OwnsAdapter        bool      `json:"ownsAdapter"`
	Status             string    `json:"status"`
	LastError          string    `json:"lastError"`
}

var gardenMaintain = maintainLoopForced
var gardenMu sync.Mutex
var garden = GardenCare{Version: 4, MaxTemperature: 35, LogLevel: "info"}
var gardenPath string
var gardenShuttingDown bool
var gardenTemperature = readGardenTemperature
var gardenPluggedIn = readPhysicalAdapter

func initGarden(path string) {
	gardenPath = path
	if data, err := os.ReadFile(path); err == nil {
		var loaded GardenCare
		if json.Unmarshal(data, &loaded) == nil && loaded.MaxTemperature >= 25 && loaded.MaxTemperature <= 45 {
			garden = loaded
		}
	}
	garden.Version = 4
	if garden.LogLevel != "debug" {
		garden.LogLevel = "info"
	}
	applyGardenLogLevel(garden.LogLevel)
	if garden.AfterMacOSCalibration == "" {
		garden.AfterMacOSCalibration = "discharge"
	}
	if garden.ManualThreshold == 0 {
		garden.ManualThreshold = 20
		garden.ManualOnUnplug = true
	}
}
func saveGarden() error {
	if gardenPath == "" {
		return nil
	}
	data, err := json.MarshalIndent(garden, "", "  ")
	if err != nil {
		return err
	}
	if err = os.WriteFile(gardenPath+".tmp", data, 0644); err != nil {
		return err
	}
	return os.Rename(gardenPath+".tmp", gardenPath)
}
func getGarden(c *gin.Context) { gardenMu.Lock(); defer gardenMu.Unlock(); c.JSON(200, garden) }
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
		c.JSON(400, gin.H{"error": err.Error()})
		return
	}
	if (request.BlinkDuringDischarge != nil && *request.BlinkDuringDischarge || request.MagSafeOffDuringSleep != nil && *request.MagSafeOffDuringSleep) && !capabilities.MagSafeLED {
		c.JSON(409, gin.H{"error": "MagSafe LED control unavailable"})
		return
	}
	if request.LEDOverride != nil {
		switch *request.LEDOverride {
		case "", "green", "orange", "blink", "off":
		default:
			c.JSON(400, gin.H{"error": "LED colour must be green, orange, blink or off"})
			return
		}
		if *request.LEDOverride != "" && !capabilities.MagSafeLED {
			c.JSON(409, gin.H{"error": "MagSafe LED control unavailable"})
			return
		}
	}
	if request.LogLevel != nil && *request.LogLevel != "info" && *request.LogLevel != "debug" {
		c.JSON(400, gin.H{"error": "log level must be info or debug"})
		return
	}
	if request.AfterMacOSCalibration != nil && *request.AfterMacOSCalibration != "discharge" && *request.AfterMacOSCalibration != "continue" {
		c.JSON(400, gin.H{"error": "invalid calibration continuation"})
		return
	}
	if request.Action != "" && request.Action != "configure" && gardenSystemOverride() {
		c.JSON(409, gin.H{"error": "macOS owns charging during automatic calibration"})
		return
	}
	if request.MaxTemperature != nil && (*request.MaxTemperature < 25 || *request.MaxTemperature > 45) {
		c.JSON(400, gin.H{"error": "Temperature must be 25–45 °C"})
		return
	}
	if request.HeatEnabled != nil && *request.HeatEnabled && capabilities.ChargeControlMode != compatibility.ChargeControlLegacy {
		c.JSON(409, gin.H{"error": "Heat pause requires direct charging control on this firmware"})
		return
	}
	if request.AutomaticDischarge != nil && *request.AutomaticDischarge && !capabilities.AdapterControl {
		c.JSON(409, gin.H{"error": "Adapter control is unavailable"})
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
	fail := func(code int, err error) {
		garden = old
		conf.SetLimits(oldUpper, oldLower)
		if oldUntil.IsZero() {
			conf.ClearDisableTimer()
		} else {
			conf.SetDisableTimer(oldUntil, oldPreLimit)
		}
		_ = conf.Save()
		unlock()
		c.JSON(code, gin.H{"error": err.Error()})
	}
	if calibrationOwnsChargeLimit() && request.Action != "" {
		fail(409, fmt.Errorf("cancel calibration before changing care modes"))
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
		if !capabilities.ChargingControl || request.Target < 20 || request.Target > 100 {
			fail(400, fmt.Errorf("charge target must be 20–100 on supported hardware"))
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
				fail(500, err)
				return
			}
			garden.OwnsAdapter = false
		}
		if request.Discharge {
			connected, err := gardenPluggedIn()
			if err != nil {
				fail(503, err)
				return
			}
			current, err := smcGetBatteryCharge()
			if err != nil {
				fail(503, err)
				return
			}
			if connected && current > request.Target {
				if !capabilities.AdapterControl {
					fail(409, fmt.Errorf("adapter control unavailable"))
					return
				}
				garden.DischargeTarget = request.Target
			}
		}
	case "topup":
		connected, err := gardenPluggedIn()
		if err != nil {
			fail(503, err)
			return
		}
		if !connected {
			fail(409, fmt.Errorf("Top Up requires the power adapter to be connected"))
			return
		}
		if garden.OwnsAdapter {
			if err := smcEnableAdapter(); err != nil {
				fail(500, err)
				return
			}
			garden.OwnsAdapter = false
		}
		if !capabilities.ChargingControl {
			fail(409, fmt.Errorf("charging control unavailable"))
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
		if !capabilities.AdapterControl || request.Target < 20 || request.Target > 100 {
			fail(400, fmt.Errorf("adapter control and target 20–100 required"))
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
			fail(409, fmt.Errorf("direct charging pause unavailable"))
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
					fail(500, err)
					return
				}
			}
		}
		if garden.OwnsAdapter {
			if err := smcEnableAdapter(); err != nil {
				garden = old
				fail(500, err)
				return
			}
			garden.OwnsAdapter = false
		}
	default:
		garden = old
		fail(400, fmt.Errorf("unknown care action"))
		return
	}
	if err := conf.Save(); err != nil {
		garden = old
		fail(500, err)
		return
	}
	if err := saveGarden(); err != nil {
		garden = old
		fail(500, err)
		return
	}
	unlock()
	gardenMaintain()
	getGarden(c)
}

// restoreTopUpLimit puts back the limit saved when Top Up began. A missing or corrupt saved value
// (garden.json from an older helper, hand edits) must not reach SetUpperLimit, which panics on an
// out-of-range limit; inside the maintain loop that panic would crash the helper. Falls back to 80.
func restoreTopUpLimit() {
	limit := garden.RestoreLimit
	if limit < 20 || limit > 100 {
		limit = 80
	}
	delta := conf.UpperLimit() - conf.LowerLimit()
	if delta < 0 {
		delta = 0
	}
	if delta > limit-20 {
		delta = limit - 20
	}
	conf.SetLimits(limit, limit-delta)
}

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
			garden.LastError = err.Error()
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
				garden.LastError = err.Error()
			}
		}
	}()
	if calibrationOwnsChargeLimit() {
		if err := gardenDischargeSleep(false); err != nil {
			garden.LastError = err.Error()
		}
		garden.Status = "Calibration owns charging"
		return false
	}
	current, err := smcGetBatteryCharge()
	if err != nil {
		garden.LastError = err.Error()
		return false
	}
	garden.LastError = ""
	connected, connectionError := gardenPluggedIn()
	if connectionError != nil {
		garden.LastError = connectionError.Error()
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
			garden.LastError = err.Error()
			return true
		}
		garden.OwnsAdapter = false
		garden.DischargeTarget = 0
		if err := gardenDischargeSleep(false); err != nil {
			garden.LastError = err.Error()
		}
	}
	if garden.TopUp {
		if connected, err := gardenPluggedIn(); err == nil && !connected {
			restoreTopUpLimit()
			if err = conf.Save(); err != nil {
				garden.LastError = err.Error()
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
			garden.LastError = err.Error()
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
				garden.LastError = err.Error()
			}
		}
		if err := smcDisableCharging(); err != nil {
			garden.LastError = err.Error()
		} else {
			garden.Status = "Charging paused"
			if garden.HeatHeld {
				garden.Status = "Heat protection · cooling down"
			}
		}
		if err := gardenDischargeSleep(false); err != nil {
			garden.LastError = err.Error()
		}
		maintainedChargingInProgress.Store(false)
		return true
	}
	if wasHeld && !garden.HeatHeld && current < conf.UpperLimit() {
		if err := smcEnableCharging(); err != nil {
			garden.LastError = err.Error()
		}
	}
	target := garden.DischargeTarget
	if target == 0 && garden.AutomaticDischarge && !garden.TopUp {
		target = conf.UpperLimit()
	}
	if connected && target > 0 && current > target && capabilities.AdapterControl {
		if err := gardenDischargeSleep(true); err != nil {
			garden.LastError = err.Error()
			return false
		}
		if err := smcDisableAdapter(); err != nil {
			garden.LastError = err.Error()
		} else {
			garden.OwnsAdapter = true
			garden.Status = fmt.Sprintf("Discharging to %d%%", target)
		}
	} else if garden.OwnsAdapter {
		if err := smcEnableAdapter(); err != nil {
			garden.LastError = err.Error()
		} else {
			garden.OwnsAdapter = false
			garden.DischargeTarget = 0
		}
	} else if target > 0 && current <= target {
		garden.DischargeTarget = 0
	}
	if !garden.OwnsAdapter {
		if err := gardenDischargeSleep(false); err != nil {
			garden.LastError = err.Error()
		}
	}
	return false
}

// Power changes accept only fixed, validated pmset arguments.
func setGardenPower(c *gin.Context) {
	var r struct {
		Source  string `json:"source"`
		Mode    string `json:"mode"`
		Enabled bool   `json:"enabled"`
	}
	if err := c.ShouldBindJSON(&r); err != nil {
		c.JSON(400, gin.H{"error": err.Error()})
		return
	}
	if r.Mode == "" {
		r.Mode = "automatic"
		if r.Enabled {
			r.Mode = "low"
		}
	}
	caps, err := gardenPowerCaps()
	if err != nil {
		c.JSON(503, gin.H{"error": err.Error()})
		return
	}
	args, err := powerArguments(r.Source, r.Mode, strings.Contains(strings.ToLower(string(caps)), "highpowermode"))
	if err != nil {
		c.JSON(400, gin.H{"error": err.Error()})
		return
	}
	output, err := gardenPowerCommand(args...)
	if err != nil {
		c.JSON(500, gin.H{"error": string(output) + err.Error()})
		return
	}
	c.JSON(200, gin.H{"ok": true})
}

var readGardenSleep = func() (int, error) {
	output, err := exec.Command("/usr/bin/pmset", "-g").Output()
	if err != nil {
		return 0, err
	}
	match := regexp.MustCompile(`SleepDisabled\s+([01])`).FindSubmatch(output)
	if len(match) < 2 {
		return 0, fmt.Errorf("cannot snapshot current sleep policy")
	}
	if string(match[1]) == "1" {
		return 1, nil
	}
	return 0, nil
}
var writeGardenSleep = func(value int) error {
	output, err := exec.Command("/usr/bin/pmset", "-a", "disablesleep", fmt.Sprint(value)).CombinedOutput()
	if err != nil {
		return fmt.Errorf("restore sleep policy: %s: %w", output, err)
	}
	return nil
}

// Persist the previous system policy before changing it, and preserve it until
// restoration succeeds. This survives helper restarts and failed writes.
func gardenDischargeSleep(active bool) error {
	if garden.ManualSleep || active && dischargeKeepsAwake(garden.KeepAwakeDuringDischarge, garden.ExternalDisplay) {
		return ensureGardenSleep()
	}
	return restoreGardenSleep()
}
func shutdownGarden() {
	gardenMu.Lock()
	defer gardenMu.Unlock()
	gardenShuttingDown = true
	garden.ManualSleep = false
	if err := gardenDischargeSleep(false); err != nil {
		garden.LastError = err.Error()
		_ = saveGarden()
	}
}

// dischargeKeepsAwake: Discharge disables sleep when the user allows discharge
// with the lid closed, and always in clamshell mode (external display), where
// a sleeping Mac would stop discharging (spec: "Why sleep is disabled in
// clamshell mode").
func dischargeKeepsAwake(lidClosedOption, externalDisplay bool) bool {
	return lidClosedOption || externalDisplay
}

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
