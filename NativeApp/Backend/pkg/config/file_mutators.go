package config

import (
	"bytes"
	"encoding/json"
	"github.com/charlie0129/batt/pkg/utils/ptr"
	pkgerrors "github.com/pkg/errors"
	"github.com/sirupsen/logrus"
	"io"
	"os"
	"path/filepath"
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
