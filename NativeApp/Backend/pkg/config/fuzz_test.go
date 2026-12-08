package config

import (
	"encoding/binary"
	"os"
	"path/filepath"
	"testing"
	"time"
)

// intAt reads a signed 32-bit value from arbitrary fuzz bytes; past the end it is 0.
func intAt(data []byte, offset int) int {
	if offset >= len(data) {
		return 0
	}
	var b [4]byte
	copy(b[:], data[offset:])
	return int(int32(binary.LittleEndian.Uint32(b[:])))
}

// documentedPanic runs fn and accepts only the listed validation panics (the setters'
// documented contract). Any other panic (nil map, index out of range, deadlock) is
// re-raised so the fuzzer fails on it.
func documentedPanic(fn func(), allowed ...string) (panicked bool) {
	defer func() {
		if r := recover(); r != nil {
			message, ok := r.(string)
			accepted := false
			if ok {
				for _, candidate := range allowed {
					if message == candidate {
						accepted = true
					}
				}
			}
			if !accepted {
				panic(r)
			}
			panicked = true
		}
	}()
	fn()
	return false
}

// FuzzFileLoadAndReaders feeds arbitrary config bytes to the loader and every reader the
// daemon uses, then exercises the limit setters with arbitrary integers. Corrupt or
// hand-edited /etc/batt.json must never panic the maintain loop (it has crash-looped
// launchd in the past), and no setter may deadlock or leave an invalid limit pair.
func FuzzFileLoadAndReaders(f *testing.F) {
	f.Add([]byte(`{"limit": 80, "lowerLimitDelta": 5}`))
	f.Add([]byte(`{"limit": 20, "lowerLimitDelta": 90}`))
	f.Add([]byte(`{"limit": 0, "lowerLimitDelta": -3, "controlMagSafeLED": "always-off"}`))
	f.Add([]byte(`{}`))
	f.Add([]byte(`null`))
	f.Add([]byte(`not json`))
	f.Fuzz(func(t *testing.T, data []byte) {
		dir := t.TempDir()
		path := filepath.Join(dir, "batt.json")
		if err := os.WriteFile(path, data, 0644); err != nil {
			t.Skip()
		}
		file, err := NewFile(path)
		if err != nil {
			return
		}
		_ = file.Load()
		_ = file.UpperLimit()
		_ = file.LowerLimit()
		_ = file.PreventIdleSleep()
		_ = file.DisableChargingPreSleep()
		_ = file.PreventSystemSleep()
		_ = file.AllowNonRootAccess()
		_ = file.ControlMagSafeLED()
		_ = file.CalibrationDischargeThreshold()
		_ = file.CalibrationHoldDurationMinutes()
		_ = file.Cron()
		_ = file.DisableUntil()
		_ = file.PreDisableLimit()
		_ = file.AdapterDisableUntil()

		upper, lower := intAt(data, 0), intAt(data, 4)
		validPair := upper >= 0 && upper <= 100 && lower >= 0 && lower <= upper
		limitPanic := "charge limits must satisfy 0 <= lower <= upper <= 100"
		if panicked := documentedPanic(func() { file.SetLimits(upper, lower) }, limitPanic); panicked == validPair {
			t.Fatalf("SetLimits(%d, %d) panicked=%v, want %v", upper, lower, panicked, !validPair)
		}
		if validPair {
			if u, l := file.UpperLimit(), file.LowerLimit(); u != upper || l != lower {
				t.Fatalf("SetLimits(%d, %d) read back %d/%d", upper, lower, u, l)
			}
		}
		for offset := 8; offset <= 12; offset += 4 {
			value := intAt(data, offset)
			_ = documentedPanic(func() { file.SetUpperLimit(value) }, limitPanic)
			if u, l := file.UpperLimit(), file.LowerLimit(); u < 0 || u > 100 || l < 0 || l > u {
				t.Fatalf("SetUpperLimit(%d) left an invalid pair %d/%d", value, u, l)
			}
			_ = documentedPanic(func() { file.SetLowerLimit(value) }, limitPanic)
			if u, l := file.UpperLimit(), file.LowerLimit(); u < 0 || u > 100 || l < 0 || l > u {
				t.Fatalf("SetLowerLimit(%d) left an invalid pair %d/%d", value, u, l)
			}
		}
		deadline, prevLimit := time.Unix(int64(intAt(data, 16)), 0), intAt(data, 20)
		restorePanic := "limit to restore must be between 10 and 100"
		if panicked := documentedPanic(func() { file.SetDisableTimer(deadline, prevLimit) }, restorePanic); !panicked {
			if file.PreDisableLimit() != prevLimit || !file.DisableUntil().Equal(deadline) {
				t.Fatalf("SetDisableTimer(%v, %d) read back %v/%d", deadline, prevLimit, file.DisableUntil(), file.PreDisableLimit())
			}
		}
		file.ClearDisableTimer()
		file.SetAdapterDisableTimer(deadline)
		if !file.AdapterDisableUntil().Equal(deadline) {
			t.Fatalf("SetAdapterDisableTimer(%v) read back %v", deadline, file.AdapterDisableUntil())
		}
		file.ClearAdapterDisableTimer()
		_ = file.Save()
	})
}

// FuzzParseControlMagSafeMode covers the strict request decoder: arbitrary JSON must be
// rejected with an error, never a panic.
func FuzzParseControlMagSafeMode(f *testing.F) {
	for _, seed := range []string{`"enabled"`, `"disabled"`, `"always-off"`, `true`, `false`, `{}`, `[]`, `null`, `1`} {
		f.Add([]byte(seed))
	}
	f.Fuzz(func(t *testing.T, data []byte) {
		_, _ = ParseControlMagSafeMode(data)
	})
}
