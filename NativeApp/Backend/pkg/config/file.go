package config

import (
	"encoding/json"
	"fmt"
	"github.com/charlie0129/batt/pkg/utils/ptr"
	pkgerrors "github.com/pkg/errors"
	"github.com/sirupsen/logrus"
	"sync"
	"time"
)

const (
	ctrlMagSafeModeEnabledStr   = "enabled"
	ctrlMagSafeModeDisabledStr  = "disabled"
	ctrlMagSafeModeAlwaysOffStr = "always-off"
)

type ControlMagSafeMode string

const (
	ControlMagSafeModeEnabled   ControlMagSafeMode = ctrlMagSafeModeEnabledStr
	ControlMagSafeModeDisabled  ControlMagSafeMode = ctrlMagSafeModeDisabledStr
	ControlMagSafeModeAlwaysOff ControlMagSafeMode = ctrlMagSafeModeAlwaysOffStr
)

var (
	defaultFileConfig = &RawFileConfig{
		Limit:                   ptr.To(80),
		PreventIdleSleep:        ptr.To(true),
		DisableChargingPreSleep: ptr.To(true),
		PreventSystemSleep:      ptr.To(false),
		AllowNonRootAccess:      ptr.To(false),
		LowerLimitDelta:         ptr.To(2),

		CalibrationDischargeThreshold:  ptr.To(10),
		CalibrationHoldDurationMinutes: ptr.To(0),

		// There are Macs without MagSafe LED. We only do checks when the user
		// explicitly enables this feature. In the future, we might add a check
		// that disables this feature if the Mac does not have a MagSafe LED.
		ControlMagSafeLED: ptr.To(ControlMagSafeModeDisabled),
	}
)

var _ Config = &File{}

type File struct {
	c        *RawFileConfig
	mu       *sync.RWMutex
	filepath string
}

func NewFile(configPath string) (*File, error) {
	f := &File{
		filepath: configPath,
		mu:       &sync.RWMutex{},
	}
	err := f.Load()
	if err != nil {
		return nil, err
	}

	return f, nil
}

func NewFileFromConfig(c *RawFileConfig, configPath string) *File {
	if c == nil {
		c = defaultFileConfig
	}

	f := &File{
		c:        c,
		mu:       &sync.RWMutex{},
		filepath: configPath,
	}

	return f
}

func (c *ControlMagSafeMode) UnmarshalJSON(data []byte) error {
	var s string
	if err := json.Unmarshal(data, &s); err == nil {
		switch s {
		case ctrlMagSafeModeEnabledStr:
			*c = ControlMagSafeModeEnabled
		case ctrlMagSafeModeDisabledStr:
			*c = ControlMagSafeModeDisabled
		case ctrlMagSafeModeAlwaysOffStr:
			*c = ControlMagSafeModeAlwaysOff
		default:
			logrus.Warnf("invalid ControlMagSafeMode %q, falling back to %q", s, ControlMagSafeModeDisabled)
			*c = ControlMagSafeModeDisabled
		}
		return nil
	}
	var b bool
	if err := json.Unmarshal(data, &b); err == nil {
		if b {
			*c = ControlMagSafeModeEnabled
		} else {
			*c = ControlMagSafeModeDisabled
		}
		return nil
	}
	// Loading /etc/batt.json must never fail on this field: a fatal config error at start-up
	// makes launchd restart the helper forever with no charge control at all. Requests are
	// validated strictly by ParseControlMagSafeMode instead.
	logrus.Warnf("invalid ControlMagSafeMode %s, falling back to %q", string(data), ControlMagSafeModeDisabled)
	*c = ControlMagSafeModeDisabled
	return nil
}

// ParseControlMagSafeMode strictly validates an API request body: one of the three mode strings
// or a JSON boolean. Unlike UnmarshalJSON it rejects unknown values instead of falling back.
func ParseControlMagSafeMode(data []byte) (ControlMagSafeMode, error) {
	var s string
	if err := json.Unmarshal(data, &s); err == nil {
		switch s {
		case ctrlMagSafeModeEnabledStr:
			return ControlMagSafeModeEnabled, nil
		case ctrlMagSafeModeDisabledStr:
			return ControlMagSafeModeDisabled, nil
		case ctrlMagSafeModeAlwaysOffStr:
			return ControlMagSafeModeAlwaysOff, nil
		}
		return ControlMagSafeModeDisabled, fmt.Errorf("invalid MagSafe LED mode %q (want %q, %q or %q)", s, ctrlMagSafeModeEnabledStr, ctrlMagSafeModeDisabledStr, ctrlMagSafeModeAlwaysOffStr)
	}
	var b bool
	if err := json.Unmarshal(data, &b); err == nil {
		if b {
			return ControlMagSafeModeEnabled, nil
		}
		return ControlMagSafeModeDisabled, nil
	}
	return ControlMagSafeModeDisabled, fmt.Errorf("invalid MagSafe LED mode %s", string(data))
}

type RawFileConfig struct {
	Limit                   *int                `json:"limit,omitempty"`
	PreventIdleSleep        *bool               `json:"preventIdleSleep,omitempty"`
	DisableChargingPreSleep *bool               `json:"disableChargingPreSleep,omitempty"`
	PreventSystemSleep      *bool               `json:"preventSystemSleep,omitempty"`
	AllowNonRootAccess      *bool               `json:"allowNonRootAccess,omitempty"`
	LowerLimitDelta         *int                `json:"lowerLimitDelta,omitempty"`
	ControlMagSafeLED       *ControlMagSafeMode `json:"controlMagSafeLED,omitempty"`

	CalibrationDischargeThreshold  *int    `json:"calibrationDischargeThreshold,omitempty"`
	CalibrationHoldDurationMinutes *int    `json:"calibrationHoldDurationMinutes,omitempty"`
	Cron                           *string `json:"cron,omitempty"`

	DisableUntil    *time.Time `json:"disableUntil,omitempty"`
	PreDisableLimit *int       `json:"preDisableLimit,omitempty"`

	AdapterDisableUntil *time.Time `json:"adapterDisableUntil,omitempty"`
}

func NewRawFileConfigFromConfig(c Config) (*RawFileConfig, error) {
	if c == nil {
		return nil, pkgerrors.New("config is nil")
	}

	rawConfig := &RawFileConfig{
		Limit:                   ptr.To(c.UpperLimit()),
		PreventIdleSleep:        ptr.To(c.PreventIdleSleep()),
		DisableChargingPreSleep: ptr.To(c.DisableChargingPreSleep()),
		PreventSystemSleep:      ptr.To(c.PreventSystemSleep()),
		AllowNonRootAccess:      ptr.To(c.AllowNonRootAccess()),
		LowerLimitDelta:         ptr.To(c.UpperLimit() - c.LowerLimit()),
		ControlMagSafeLED:       ptr.To(c.ControlMagSafeLED()),
		Cron:                    ptr.To(c.Cron()),
	}

	if until := c.DisableUntil(); !until.IsZero() {
		rawConfig.DisableUntil = ptr.To(until)
		rawConfig.PreDisableLimit = ptr.To(c.PreDisableLimit())
	}
	if until := c.AdapterDisableUntil(); !until.IsZero() {
		rawConfig.AdapterDisableUntil = ptr.To(until)
	}

	return rawConfig, nil
}

// limitsLocked reads the upper limit and its sailing delta. The caller must hold f.mu.
// Reading both together avoids the recursive RLock that UpperLimit() inside LowerLimit() used
// to take: Go blocks a nested RLock whenever a writer is waiting, which can freeze the daemon.
//
