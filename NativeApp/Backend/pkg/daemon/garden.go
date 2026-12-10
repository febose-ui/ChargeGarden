// ChargeGarden extensions to batt, distributed under batt's GPL-2.0 license.
package daemon

import (
	"bytes"
	"encoding/json"
	"os"
	"sync"
	"time"

	"github.com/gin-gonic/gin"
	"github.com/sirupsen/logrus"

	"github.com/charlie0129/batt/pkg/apierror"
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
	LogLevel           string        `json:"logLevel"`
	Version            int           `json:"version"`
	HeatEnabled        bool          `json:"heatEnabled"`
	MaxTemperature     float64       `json:"maxTemperature"`
	AutomaticDischarge bool          `json:"automaticDischarge"`
	DischargeTarget    int           `json:"dischargeTarget"`
	TopUp              bool          `json:"topUp"`
	RestoreLimit       int           `json:"restoreLimit"`
	Paused             bool          `json:"paused"`
	HeatHeld           bool          `json:"heatHeld"`
	HeatUntil          time.Time     `json:"heatUntil"`
	OwnsAdapter        bool          `json:"ownsAdapter"`
	Status             string        `json:"status"`
	LastError          apierror.Code `json:"lastError"`
}

// setGardenLastErrorLocked stores only the machine code in state that the UI
// consumes. The underlying diagnostic is logged once per code transition and
// never serialized as user-facing copy. gardenMu must already be held.
func setGardenLastErrorLocked(code apierror.Code, err error) {
	if garden.LastError != code && err != nil {
		logrus.WithError(err).WithField("code", string(code)).Warn("battery-care operation failed")
	}
	garden.LastError = code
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
	if garden.LastError != "" && !apierror.IsCode(garden.LastError) {
		garden.LastError = apierror.CodeLegacyDaemonError
	}
	garden.Version = 5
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
	// Care state changes rarely while the maintain loop runs. Skip the atomic replace when the
	// file already contains exactly this state; a hand edit or partial write still differs and is
	// replaced normally. This avoids a filesystem write (and SSD wear) for repeated save calls.
	if existing, readErr := os.ReadFile(gardenPath); readErr == nil && bytes.Equal(existing, data) {
		return nil
	}
	if err = os.WriteFile(gardenPath+".tmp", data, 0644); err != nil {
		return err
	}
	return os.Rename(gardenPath+".tmp", gardenPath)
}
func getGarden(c *gin.Context) { gardenMu.Lock(); defer gardenMu.Unlock(); c.JSON(200, garden) }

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
