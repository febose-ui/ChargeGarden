package config

import (
	"bytes"
	"encoding/json"
	"fmt"
	"io"
	"os"
	"path/filepath"
	"strings"
	"sync"
	"time"

	pkgerrors "github.com/pkg/errors"
	"github.com/sirupsen/logrus"

	"github.com/charlie0129/batt/pkg/utils/ptr"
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
// The config file is loaded tolerantly (see Load) and can contain values the strict setters
// reject: an out-of-range limit, or a delta that would put the lower limit above the upper
// one. Both reach SetUpperLimit/SetLimits from inside the maintain loop, whose panic would
// kill the helper and crash-loop it under launchd. Every reader — including that loop — goes
// through this method, so the values are clamped once here: 0 <= upper <= 100 and
// 0 <= delta <= upper. A hand-repaired file re-normalizes on the next Save.
func (f *File) limitsLocked() (upper, delta int) {
	if f.c.Limit != nil {
		upper = *f.c.Limit
	} else {
		upper = *defaultFileConfig.Limit
	}
	if f.c.LowerLimitDelta != nil {
		delta = *f.c.LowerLimitDelta
	} else {
		delta = *defaultFileConfig.LowerLimitDelta
	}
	if upper < 0 {
		upper = 0
	}
	if upper > 100 {
		upper = 100
	}
	if delta < 0 {
		delta = 0
	}
	if delta > upper {
		delta = upper
	}
	return upper, delta
}

func (f *File) UpperLimit() int {
	if f.c == nil {
		panic("config is nil")
	}

	f.mu.RLock()
	defer f.mu.RUnlock()

	upper, _ := f.limitsLocked()
	return upper
}

func (f *File) LowerLimit() int {
	if f.c == nil {
		panic("config is nil")
	}

	f.mu.RLock()
	defer f.mu.RUnlock()

	upper, delta := f.limitsLocked()
	return upper - delta
}

func (f *File) PreventIdleSleep() bool {
	if f.c == nil {
		panic("config is nil")
	}

	f.mu.RLock()
	defer f.mu.RUnlock()

	var preventIdleSleep bool

	if f.c.PreventIdleSleep != nil {
		preventIdleSleep = *f.c.PreventIdleSleep
	} else {
		preventIdleSleep = *defaultFileConfig.PreventIdleSleep
	}

	return preventIdleSleep
}

func (f *File) DisableChargingPreSleep() bool {
	if f.c == nil {
		panic("config is nil")
	}

	f.mu.RLock()
	defer f.mu.RUnlock()

	var disableChargingPreSleep bool

	if f.c.DisableChargingPreSleep != nil {
		disableChargingPreSleep = *f.c.DisableChargingPreSleep
	} else {
		disableChargingPreSleep = *defaultFileConfig.DisableChargingPreSleep
	}

	return disableChargingPreSleep
}

func (f *File) PreventSystemSleep() bool {
	if f.c == nil {
		panic("config is nil")
	}

	f.mu.RLock()
	defer f.mu.RUnlock()

	var preventSystemSleep bool

	if f.c.PreventSystemSleep != nil {
		preventSystemSleep = *f.c.PreventSystemSleep
	} else {
		preventSystemSleep = *defaultFileConfig.PreventSystemSleep
	}

	return preventSystemSleep
}

func (f *File) AllowNonRootAccess() bool {
	if f.c == nil {
		panic("config is nil")
	}

	f.mu.RLock()
	defer f.mu.RUnlock()

	var allowNonRootAccess bool

	if f.c.AllowNonRootAccess != nil {
		allowNonRootAccess = *f.c.AllowNonRootAccess
	} else {
		allowNonRootAccess = *defaultFileConfig.AllowNonRootAccess
	}

	return allowNonRootAccess
}

func (f *File) ControlMagSafeLED() ControlMagSafeMode {
	if f.c == nil {
		panic("config is nil")
	}

	f.mu.RLock()
	defer f.mu.RUnlock()

	var ControlMagSafeLED ControlMagSafeMode

	if f.c.ControlMagSafeLED != nil {
		ControlMagSafeLED = *f.c.ControlMagSafeLED
	} else {
		ControlMagSafeLED = *defaultFileConfig.ControlMagSafeLED
	}

	return ControlMagSafeLED
}

// CalibrationDischargeThreshold returns the discharge threshold percentage (< this value ends discharge phase).
// Default 15 if not set or invalid (<10 or > 50). We clamp to [10,50] to avoid pathological values.
func (f *File) CalibrationDischargeThreshold() int {
	if f.c == nil {
		panic("config is nil")
	}

	f.mu.RLock()
	defer f.mu.RUnlock()

	if f.c.CalibrationDischargeThreshold == nil {
		return 15
	}
	val := *f.c.CalibrationDischargeThreshold
	if val < 10 {
		return 10
	}
	if val > 50 { // upper sanity bound; calibration below 50% is reasonable
		return 50
	}
	return val
}

// CalibrationHoldDurationMinutes returns duration minutes to hold at full charge.
// Default 120 if not set or invalid (< 0 or > 1440).
func (f *File) CalibrationHoldDurationMinutes() int {
	if f.c == nil {
		panic("config is nil")
	}

	f.mu.RLock()
	defer f.mu.RUnlock()

	if f.c.CalibrationHoldDurationMinutes == nil {
		return 120
	}
	val := *f.c.CalibrationHoldDurationMinutes
	if val < 0 || val > 24*60 { // cap at 24h
		return 120
	}
	return val
}

// SetLimits writes the upper and lower charge limits together. Equal limits are valid: the 20 %
// floor with sailing disabled is represented as lower == upper. Setting them separately made
// intermediate states invalid (and panicked) when lowering both at once.
func (f *File) SetLimits(upper, lower int) {
	if f.c == nil {
		panic("config is nil")
	}
	if upper < 0 || upper > 100 || lower < 0 || lower > upper {
		panic("charge limits must satisfy 0 <= lower <= upper <= 100")
	}

	f.mu.Lock()
	defer f.mu.Unlock()
	f.c.Limit = &upper
	delta := upper - lower
	f.c.LowerLimitDelta = &delta
}

func (f *File) SetUpperLimit(i int) {
	if f.c == nil {
		panic("config is nil")
	}
	f.mu.RLock()
	_, delta := f.limitsLocked()
	f.mu.RUnlock()
	f.SetLimits(i, i-delta)
}

func (f *File) SetLowerLimit(i int) {
	if f.c == nil {
		panic("config is nil")
	}
	f.SetLimits(f.UpperLimit(), i)
}

func (f *File) SetPreventIdleSleep(b bool) {
	if f.c == nil {
		panic("config is nil")
	}

	f.mu.Lock()
	defer f.mu.Unlock()
	f.c.PreventIdleSleep = &b
}

func (f *File) SetDisableChargingPreSleep(b bool) {
	if f.c == nil {
		panic("config is nil")
	}

	f.mu.Lock()
	defer f.mu.Unlock()
	f.c.DisableChargingPreSleep = &b
}

func (f *File) SetPreventSystemSleep(b bool) {
	if f.c == nil {
		panic("config is nil")
	}

	f.mu.Lock()
	defer f.mu.Unlock()
	f.c.PreventSystemSleep = &b
}

func (f *File) SetAllowNonRootAccess(b bool) {
	if f.c == nil {
		panic("config is nil")
	}

	f.mu.Lock()
	defer f.mu.Unlock()

	f.c.AllowNonRootAccess = &b
}

func (f *File) SetControlMagSafeLED(mode ControlMagSafeMode) {
	if f.c == nil {
		panic("config is nil")
	}

	f.mu.Lock()
	defer f.mu.Unlock()

	f.c.ControlMagSafeLED = ptr.To(mode)
}

func (f *File) Cron() string {
	if f.c == nil {
		panic("config is nil")
	}

	f.mu.RLock()
	defer f.mu.RUnlock()

	var cron string

	if f.c.Cron != nil {
		cron = *f.c.Cron
	}

	return cron
}

func (f *File) SetCron(cron string) {
	if f.c == nil {
		panic("config is nil")
	}

	f.mu.Lock()
	defer f.mu.Unlock()

	f.c.Cron = ptr.To(cron)
}

func (f *File) SetCalibrationDischargeThreshold(i int) {
	if f.c == nil {
		panic("config is nil")
	}

	f.mu.Lock()
	defer f.mu.Unlock()

	f.c.CalibrationDischargeThreshold = &i
}

func (f *File) SetCalibrationHoldDurationMinutes(i int) {
	if f.c == nil {
		panic("config is nil")
	}

	f.mu.Lock()
	defer f.mu.Unlock()

	f.c.CalibrationHoldDurationMinutes = &i
}

func (f *File) DisableUntil() time.Time {
	if f.c == nil {
		panic("config is nil")
	}

	f.mu.RLock()
	defer f.mu.RUnlock()

	if f.c.DisableUntil == nil {
		return time.Time{}
	}

	return *f.c.DisableUntil
}

func (f *File) PreDisableLimit() int {
	if f.c == nil {
		panic("config is nil")
	}

	f.mu.RLock()
	defer f.mu.RUnlock()

	if f.c.PreDisableLimit == nil {
		return 0
	}

	return *f.c.PreDisableLimit
}

// SetDisableTimer records that the upper limit must be restored to prevLimit
// at the given time. Use ClearDisableTimer to drop it.
func (f *File) SetDisableTimer(until time.Time, prevLimit int) {
	if f.c == nil {
		panic("config is nil")
	}

	if until.IsZero() {
		panic("disable deadline must not be zero")
	}

	if prevLimit < 10 || prevLimit > 100 {
		panic("limit to restore must be between 10 and 100")
	}

	f.mu.Lock()
	defer f.mu.Unlock()

	f.c.DisableUntil = ptr.To(until)
	f.c.PreDisableLimit = ptr.To(prevLimit)
}

func (f *File) ClearDisableTimer() {
	if f.c == nil {
		panic("config is nil")
	}

	f.mu.Lock()
	defer f.mu.Unlock()

	f.c.DisableUntil = nil
	f.c.PreDisableLimit = nil
}

func (f *File) AdapterDisableUntil() time.Time {
	if f.c == nil {
		panic("config is nil")
	}

	f.mu.RLock()
	defer f.mu.RUnlock()

	if f.c.AdapterDisableUntil == nil {
		return time.Time{}
	}

	return *f.c.AdapterDisableUntil
}

// SetAdapterDisableTimer records when a temporarily disabled power adapter
// must be enabled again. Use ClearAdapterDisableTimer to drop it.
func (f *File) SetAdapterDisableTimer(until time.Time) {
	if f.c == nil {
		panic("config is nil")
	}
	if until.IsZero() {
		panic("adapter disable deadline must not be zero")
	}

	f.mu.Lock()
	defer f.mu.Unlock()
	f.c.AdapterDisableUntil = ptr.To(until)
}

func (f *File) ClearAdapterDisableTimer() {
	if f.c == nil {
		panic("config is nil")
	}

	f.mu.Lock()
	defer f.mu.Unlock()
	f.c.AdapterDisableUntil = nil
}

func (f *File) Load() error {
	f.mu.Lock()
	defer f.mu.Unlock()

	fp, err := os.Open(f.filepath)
	if err != nil {
		if os.IsNotExist(err) {
			// If the file does not exist, return the empty config.
			// Do not make f.c a nil.
			f.c = &RawFileConfig{}
			return nil
		}
		return pkgerrors.Wrapf(err, "failed to open file %s", f.filepath)
	}
	defer func(fp *os.File) {
		err := fp.Close()
		if err != nil {
			logrus.Warnf("failed to close file %s", f.filepath)
		}
	}(fp)

	// Since we want to tell if the file is empty, using json.Decoder will
	// not work.
	b, err := io.ReadAll(fp)
	if err != nil {
		return pkgerrors.Wrapf(err, "failed to read file %s", f.filepath)
	}
	configString := string(b)

	if strings.TrimSpace(configString) == "" {
		// If the file is empty, return the empty config.
		// Do not make f.c a nil.
		f.c = &RawFileConfig{}
		return nil
	}

	conf := RawFileConfig{}
	err = json.Unmarshal(b, &conf)
	if err != nil {
		return pkgerrors.Wrapf(err, "failed to unmarshal config from file %s", f.filepath)
	}
	f.c = &conf

	return nil
}

func (f *File) Save() error {
	f.mu.RLock()
	defer f.mu.RUnlock()

	if f.c == nil {
		return pkgerrors.New("config is nil")
	}

	var buf bytes.Buffer
	enc := json.NewEncoder(&buf)
	enc.SetIndent("", "  ")
	if err := enc.Encode(f.c); err != nil {
		return pkgerrors.Wrapf(err, "failed to encode config for %s", f.filepath)
	}

	// Write to a temporary file in the same directory and rename it into place. A crash or a
	// full disk while writing used to truncate /etc/batt.json, losing every charging setting.
	tmp, err := os.CreateTemp(filepath.Dir(f.filepath), ".batt-*.tmp")
	if err != nil {
		return pkgerrors.Wrapf(err, "failed to create temporary config for %s", f.filepath)
	}
	tmpName := tmp.Name()
	defer os.Remove(tmpName) // harmless after a successful rename
	if err := tmp.Chmod(0644); err != nil {
		tmp.Close()
		return pkgerrors.Wrap(err, "failed to set config permissions")
	}
	if _, err := tmp.Write(buf.Bytes()); err != nil {
		tmp.Close()
		return pkgerrors.Wrap(err, "failed to write config")
	}
	if err := tmp.Sync(); err != nil {
		tmp.Close()
		return pkgerrors.Wrap(err, "failed to flush config")
	}
	if err := tmp.Close(); err != nil {
		return pkgerrors.Wrap(err, "failed to close config")
	}
	if err := os.Rename(tmpName, f.filepath); err != nil {
		return pkgerrors.Wrapf(err, "failed to replace config %s", f.filepath)
	}
	return nil
}

func (f *File) LogrusFields() logrus.Fields {
	if f.c == nil {
		panic("config is nil")
	}

	return logrus.Fields{
		"upperLimit":              f.UpperLimit(),
		"lowerLimit":              f.LowerLimit(),
		"preventIdleSleep":        f.PreventIdleSleep(),
		"disableChargingPreSleep": f.DisableChargingPreSleep(),
		"preventSystemSleep":      f.PreventSystemSleep(),
		"allowNonRootAccess":      f.AllowNonRootAccess(),
		"controlMagsafeLed":       f.ControlMagSafeLED(),
	}
}
