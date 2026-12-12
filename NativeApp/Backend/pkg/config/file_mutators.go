package config

import (
	"bytes"
	"encoding/json"
	"github.com/charlie0129/batt/pkg/utils/atomicfile"
	"github.com/charlie0129/batt/pkg/utils/ptr"
	pkgerrors "github.com/pkg/errors"
	"github.com/sirupsen/logrus"
	"io"
	"os"
	"strings"
	"time"
)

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

// decodeRawConfig decodes a configuration object field by field. A single
// wrong-type hand edit must not make the whole file unreadable: dropping every
// setting because one field is corrupt can unexpectedly re-enable charging or
// sleep behavior. Unknown keys remain ignored for forward compatibility.
func decodeRawConfig(b []byte) (*RawFileConfig, error) {
	decoder := json.NewDecoder(bytes.NewReader(b))
	var fields map[string]json.RawMessage
	if err := decoder.Decode(&fields); err != nil {
		return nil, err
	}
	var extra any
	if err := decoder.Decode(&extra); err != io.EOF {
		if err == nil {
			return nil, pkgerrors.New("config contains more than one JSON value")
		}
		return nil, err
	}
	if fields == nil {
		return &RawFileConfig{}, nil
	}

	conf := &RawFileConfig{}
	invalidFields := make([]string, 0)
	decode := func(name string, target any) bool {
		raw, ok := fields[name]
		if !ok || bytes.Equal(bytes.TrimSpace(raw), []byte("null")) {
			return false
		}
		if err := json.Unmarshal(raw, target); err != nil {
			invalidFields = append(invalidFields, name)
			return false
		}
		return true
	}

	var limit int
	if decode("limit", &limit) {
		conf.Limit = ptr.To(limit)
	}
	var preventIdleSleep bool
	if decode("preventIdleSleep", &preventIdleSleep) {
		conf.PreventIdleSleep = ptr.To(preventIdleSleep)
	}
	var disableChargingPreSleep bool
	if decode("disableChargingPreSleep", &disableChargingPreSleep) {
		conf.DisableChargingPreSleep = ptr.To(disableChargingPreSleep)
	}
	var preventSystemSleep bool
	if decode("preventSystemSleep", &preventSystemSleep) {
		conf.PreventSystemSleep = ptr.To(preventSystemSleep)
	}
	var allowNonRootAccess bool
	if decode("allowNonRootAccess", &allowNonRootAccess) {
		conf.AllowNonRootAccess = ptr.To(allowNonRootAccess)
	}
	var lowerLimitDelta int
	if decode("lowerLimitDelta", &lowerLimitDelta) {
		conf.LowerLimitDelta = ptr.To(lowerLimitDelta)
	}
	var controlMagSafe ControlMagSafeMode
	if decode("controlMagSafeLED", &controlMagSafe) {
		conf.ControlMagSafeLED = ptr.To(controlMagSafe)
	}
	var threshold int
	if decode("calibrationDischargeThreshold", &threshold) {
		conf.CalibrationDischargeThreshold = ptr.To(threshold)
	}
	var holdMinutes int
	if decode("calibrationHoldDurationMinutes", &holdMinutes) {
		conf.CalibrationHoldDurationMinutes = ptr.To(holdMinutes)
	}
	var cron string
	if decode("cron", &cron) {
		conf.Cron = ptr.To(cron)
	}
	var disableUntil time.Time
	if decode("disableUntil", &disableUntil) {
		conf.DisableUntil = ptr.To(disableUntil)
	}
	var preDisableLimit int
	if decode("preDisableLimit", &preDisableLimit) {
		conf.PreDisableLimit = ptr.To(preDisableLimit)
	}
	var adapterDisableUntil time.Time
	if decode("adapterDisableUntil", &adapterDisableUntil) {
		conf.AdapterDisableUntil = ptr.To(adapterDisableUntil)
	}

	if len(invalidFields) > 0 {
		logrus.WithField("fields", invalidFields).Warn("discarding corrupt config fields while preserving valid fields")
	}
	return conf, nil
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

	conf, err := decodeRawConfig(b)
	if err != nil {
		wrapped := pkgerrors.Wrapf(err, "failed to unmarshal config from file %s", f.filepath)
		if f.c != nil {
			// SIGHUP reloads happen while charge control is active. Never replace a
			// working in-memory configuration with defaults merely because the file
			// was caught mid-edit or became malformed.
			logrus.WithError(wrapped).Warn("keeping last good in-memory config after malformed reload")
			return wrapped
		}
		// At daemon startup a fatal parse error makes launchd restart the helper
		// forever with no charge control at all. Start with defaults instead; the
		// next successful save rewrites the malformed file atomically.
		logrus.WithError(wrapped).Warn("starting with default config because initial config is malformed")
		f.c = &RawFileConfig{}
		return nil
	}
	f.c = conf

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
	if err := atomicfile.WriteFile(f.filepath, buf.Bytes(), 0644); err != nil {
		return pkgerrors.Wrapf(err, "failed to save config %s", f.filepath)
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
