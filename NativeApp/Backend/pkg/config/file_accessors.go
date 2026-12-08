package config

import (
	"github.com/charlie0129/batt/pkg/utils/ptr"
)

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
