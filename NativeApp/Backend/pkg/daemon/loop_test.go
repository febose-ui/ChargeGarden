package daemon

import (
	"fmt"
	"os"
	"path/filepath"
	"sync"
	"testing"
	"time"

	"github.com/charlie0129/gosmc"

	"github.com/charlie0129/batt/pkg/calibration"
	"github.com/charlie0129/batt/pkg/compatibility"
	"github.com/charlie0129/batt/pkg/config"
	"github.com/charlie0129/batt/pkg/smc"
)

func TestMaintainLoopRecorder_GetRecordsIn(t *testing.T) {
	type fields struct {
		MaxRecordCount        int
		LastMaintainLoopTimes []time.Time
		mu                    *sync.Mutex
	}
	type args struct {
		last time.Duration
	}
	tests := []struct {
		name   string
		fields fields
		args   args
		want   int
	}{
		{
			name: "test noncontinuous records",
			fields: fields{
				MaxRecordCount: 10,
				LastMaintainLoopTimes: []time.Time{
					time.Now().Add(-time.Second * 31).Add(-10 * time.Millisecond),
					time.Now().Add(-time.Second * 20).Add(-10 * time.Millisecond),
					time.Now().Add(-time.Second * 10).Add(-10 * time.Millisecond),
				},
				mu: &sync.Mutex{},
			},
			args: args{
				last: time.Second * 40,
			},
			want: 2,
		},
		{
			name: "test continuous records",
			fields: fields{
				MaxRecordCount: 10,
				LastMaintainLoopTimes: []time.Time{
					time.Now().Add(-time.Second * 70).Add(-10 * time.Millisecond),
					time.Now().Add(-time.Second * 60).Add(-10 * time.Millisecond),
					time.Now().Add(-time.Second * 40).Add(-10 * time.Millisecond),
					time.Now().Add(-time.Second * 30).Add(-10 * time.Millisecond),
					time.Now().Add(-time.Second * 20).Add(-10 * time.Millisecond),
					time.Now().Add(-time.Second * 10).Add(-10 * time.Millisecond),
				},
				mu: &sync.Mutex{},
			},
			args: args{
				last: time.Second * 50,
			},
			want: 4,
		},
		{
			name: "test continuous records 2",
			fields: fields{
				MaxRecordCount: 10,
				LastMaintainLoopTimes: []time.Time{
					time.Now().Add(-time.Second * 70).Add(-10 * time.Millisecond),
					time.Now().Add(-time.Second * 60).Add(-10 * time.Millisecond),
					time.Now().Add(-time.Second * 40).Add(-10 * time.Millisecond),
					time.Now().Add(-time.Second * 30).Add(-10 * time.Millisecond),
					time.Now().Add(-time.Second * 20).Add(-10 * time.Millisecond),
					time.Now().Add(-time.Second * 15).Add(-10 * time.Millisecond),
				},
				mu: &sync.Mutex{},
			},
			args: args{
				last: time.Second * 50,
			},
			want: 0,
		},
	}
	for _, tt := range tests {
		loopInterval = time.Second * 10
		t.Run(tt.name, func(t *testing.T) {
			r := &TimeSeriesRecorder{
				MaxRecordCount:        tt.fields.MaxRecordCount,
				LastMaintainLoopTimes: tt.fields.LastMaintainLoopTimes,
				mu:                    tt.fields.mu,
			}
			if got := r.GetRecordsIn(tt.args.last); got != tt.want {
				t.Errorf("GetRecordsIn() = %v, want %v", got, tt.want)
			}
		})
	}
}

func TestMaintainLoopHonorsDisabledPreSleepChargingProtection(t *testing.T) {
	value := func(key string, dataType gosmc.DataType, data ...byte) gosmc.Value {
		v, err := gosmc.NewValue(key, dataType, data)
		if err != nil {
			t.Fatal(err)
		}
		return v
	}

	mock := smc.NewMockValues(
		value(smc.ChargingKey1, gosmc.TypeUInt8, 0),
		value(smc.ChargingKey2, gosmc.TypeUInt8, 0),
		value(smc.BatteryChargeKey, gosmc.TypeUInt8, 71),
		value(smc.ACPowerKey, gosmc.TypeUInt8, 1),
	)
	if err := mock.Open(); err != nil {
		t.Fatal(err)
	}
	t.Cleanup(func() { _ = mock.Close() })

	previousSMC, previousConf, previousCapabilities := smcConn, conf, capabilities
	previousRecorder := loopRecorder
	t.Cleanup(func() {
		smcConn, conf, capabilities = previousSMC, previousConf, previousCapabilities
		loopRecorder = previousRecorder
	})
	smcConn = mock
	conf = &mockConf{
		upper: 80,
		lower: 75,
	}
	capabilities = compatibility.Capabilities{
		ChargingControl:   true,
		ChargeControlMode: compatibility.ChargeControlLegacy,
	}
	// No records represents the first maintain loop after a sleep interruption.
	loopRecorder = NewTimeSeriesRecorder(60)

	if !maintainLoop() {
		t.Fatal("legacy maintain loop failed")
	}
	charging, err := mock.IsChargingEnabled()
	if err != nil {
		t.Fatal(err)
	}
	if !charging {
		t.Fatal("charging was disabled after missed loops despite disable-charging-pre-sleep being disabled")
	}
}

func TestRestoreDisabledLimit(t *testing.T) {
	now := time.Now()
	tests := []struct {
		name             string
		disableUntil     time.Time
		preDisableLimit  int
		calibrationPhase calibration.Phase
		want             bool
		wantUpper        int
		wantTimer        bool
	}{
		{
			name:      "no timer set",
			want:      false,
			wantUpper: 100,
			wantTimer: false,
		},
		{
			name:            "deadline not reached",
			disableUntil:    now.Add(time.Hour),
			preDisableLimit: 80,
			want:            false,
			wantUpper:       100,
			wantTimer:       true,
		},
		{
			name:            "deadline reached",
			disableUntil:    now.Add(-time.Second),
			preDisableLimit: 80,
			want:            true,
			wantUpper:       80,
			wantTimer:       false,
		},
		{
			name:            "deadline elapsed while daemon was down",
			disableUntil:    now.Add(-48 * time.Hour),
			preDisableLimit: 75,
			want:            true,
			wantUpper:       75,
			wantTimer:       false,
		},
		{
			name:            "invalid saved limit",
			disableUntil:    now.Add(-time.Second),
			preDisableLimit: 0,
			want:            false,
			wantUpper:       100,
			wantTimer:       false,
		},
		{
			// Calibration force-writes the upper limit it snapshotted, so
			// restoring now would be silently undone. Wait for it to finish.
			name:             "deadline reached during calibration",
			disableUntil:     now.Add(-time.Second),
			preDisableLimit:  80,
			calibrationPhase: calibration.PhaseCharge,
			want:             false,
			wantUpper:        100,
			wantTimer:        true,
		},
		{
			// A failed calibration still holds its snapshot until it is
			// cancelled, and cancelling force-writes the limit.
			name:             "deadline reached after a failed calibration",
			disableUntil:     now.Add(-time.Second),
			preDisableLimit:  80,
			calibrationPhase: calibration.PhaseError,
			want:             false,
			wantUpper:        100,
			wantTimer:        true,
		},
	}

	for _, tt := range tests {
		t.Run(tt.name, func(t *testing.T) {
			phase := tt.calibrationPhase
			if phase == "" {
				phase = calibration.PhaseIdle
			}
			calibrationState = &calibration.State{Phase: phase}
			t.Cleanup(func() {
				calibrationState = &calibration.State{Phase: calibration.PhaseIdle}
			})

			c := &mockConf{
				upper:           100,
				lower:           98,
				disableUntil:    tt.disableUntil,
				preDisableLimit: tt.preDisableLimit,
			}

			if got := restoreDisabledLimit(c, now); got != tt.want {
				t.Errorf("restoreDisabledLimit() = %v, want %v", got, tt.want)
			}
			if c.upper != tt.wantUpper {
				t.Errorf("upper limit = %d, want %d", c.upper, tt.wantUpper)
			}
			if gotTimer := !c.disableUntil.IsZero(); gotTimer != tt.wantTimer {
				t.Errorf("timer set = %v, want %v", gotTimer, tt.wantTimer)
			}
		})
	}
}

func TestRestoreDisabledLimitWaitsForPersistedCalibration(t *testing.T) {
	previousState := calibrationState
	t.Cleanup(func() { calibrationState = previousState })

	now := time.Now()
	configured := &mockConf{
		upper:           100,
		lower:           78,
		disableUntil:    now.Add(-time.Hour),
		preDisableLimit: 80,
	}
	calibrationState = &calibration.State{Phase: calibration.PhaseCharge}

	if restoreDisabledLimit(configured, now) {
		t.Fatal("temporary disable restored while calibration owned the charge limit")
	}
	if configured.disableUntil.IsZero() {
		t.Fatal("temporary disable timer was cleared while calibration was active")
	}

	calibrationState = &calibration.State{Phase: calibration.PhaseIdle}
	if !restoreDisabledLimit(configured, now) {
		t.Fatal("temporary disable was not restored after calibration finished")
	}
	if configured.upper != 80 || !configured.disableUntil.IsZero() {
		t.Fatalf("restored config = %+v, want upper 80 with no timer", configured)
	}
}

func TestMaintainAdapterDisable(t *testing.T) {
	now := time.Now()
	tests := []struct {
		name             string
		until            time.Time
		adapterEnabled   bool
		calibrationPhase calibration.Phase
		wantRestored     bool
		wantEnabled      bool
		wantTimer        bool
	}{
		{name: "no schedule", adapterEnabled: true, wantEnabled: true},
		{
			name:           "future schedule is enforced after restart",
			until:          now.Add(time.Hour),
			adapterEnabled: true,
			wantEnabled:    false,
			wantTimer:      true,
		},
		{
			name:           "future schedule already enforced",
			until:          now.Add(time.Hour),
			adapterEnabled: false,
			wantEnabled:    false,
			wantTimer:      true,
		},
		{
			name:           "expired schedule enables adapter",
			until:          now.Add(-time.Second),
			adapterEnabled: false,
			wantRestored:   true,
			wantEnabled:    true,
		},
		{
			name:             "calibration keeps expired schedule pending",
			until:            now.Add(-time.Second),
			adapterEnabled:   false,
			calibrationPhase: calibration.PhaseCharge,
			wantEnabled:      false,
			wantTimer:        true,
		},
	}

	for _, tt := range tests {
		t.Run(tt.name, func(t *testing.T) {
			previousState := calibrationState
			previousIsEnabled := smcIsAdapterEnabled
			previousEnable := smcEnableAdapter
			previousDisable := smcDisableAdapter
			t.Cleanup(func() {
				calibrationState = previousState
				smcIsAdapterEnabled = previousIsEnabled
				smcEnableAdapter = previousEnable
				smcDisableAdapter = previousDisable
			})

			phase := tt.calibrationPhase
			if phase == "" {
				phase = calibration.PhaseIdle
			}
			calibrationState = &calibration.State{Phase: phase}
			enabled := tt.adapterEnabled
			smcIsAdapterEnabled = func() (bool, error) { return enabled, nil }
			smcEnableAdapter = func() error { enabled = true; return nil }
			smcDisableAdapter = func() error { enabled = false; return nil }
			configured := &mockConf{
				upper:               80,
				lower:               78,
				adapterDisableUntil: tt.until,
			}

			if got := maintainAdapterDisable(configured, now); got != tt.wantRestored {
				t.Errorf("maintainAdapterDisable() = %v, want %v", got, tt.wantRestored)
			}
			if enabled != tt.wantEnabled {
				t.Errorf("adapter enabled = %v, want %v", enabled, tt.wantEnabled)
			}
			if gotTimer := !configured.adapterDisableUntil.IsZero(); gotTimer != tt.wantTimer {
				t.Errorf("timer set = %v, want %v", gotTimer, tt.wantTimer)
			}
		})
	}
}

func TestTemporaryDisableDoesNotCancelRestartedCalibration(t *testing.T) {
	previousConf, previousState := conf, calibrationState
	t.Cleanup(func() { conf, calibrationState = previousConf, previousState })

	conf = &mockConf{
		upper:           100,
		lower:           78,
		disableUntil:    time.Now().Add(time.Hour),
		preDisableLimit: 80,
	}
	calibrationState = &calibration.State{Phase: calibration.PhaseCharge, Paused: true}

	cancelCalibrationForPermanentDisable()
	if calibrationState.Phase != calibration.PhaseCharge || !calibrationState.Paused {
		t.Fatalf("persisted calibration was unexpectedly cancelled: %+v", calibrationState)
	}
}

func TestMaintainFirmwareChargeLimitWithoutLegacyPolling(t *testing.T) {
	value := func(key string, dataType gosmc.DataType, data ...byte) gosmc.Value {
		v, err := gosmc.NewValue(key, dataType, data)
		if err != nil {
			t.Fatal(err)
		}
		return v
	}

	mock := smc.NewMockValues(
		value(smc.FirmwareChargeLimitActivationKey, gosmc.TypeUInt8, 0),
		value(smc.FirmwareChargeLimitUpperKey, gosmc.TypeUInt32, 0, 0, 0, 0),
		value(smc.FirmwareChargeLimitLowerKey, gosmc.TypeUInt32, 0, 0, 0, 0),
	)
	if err := mock.Open(); err != nil {
		t.Fatal(err)
	}
	t.Cleanup(func() { _ = mock.Close() })

	previousSMC, previousConf, previousCapabilities := smcConn, conf, capabilities
	t.Cleanup(func() {
		smcConn, conf, capabilities = previousSMC, previousConf, previousCapabilities
	})
	smcConn = mock
	conf = &mockConf{upper: 80, lower: 78}
	capabilities = compatibility.Capabilities{
		ChargingControl:   true,
		ChargeControlMode: compatibility.ChargeControlFirmware,
	}

	if !maintainLoopForced() {
		t.Fatal("firmware maintain loop failed")
	}
	state, err := mock.GetFirmwareChargeLimit()
	if err != nil {
		t.Fatal(err)
	}
	if !state.Active || state.Lower != 78 || state.Upper != 80 {
		t.Fatalf("unexpected firmware state: %+v", state)
	}

	conf.SetUpperLimit(100)
	if !maintainLoopForced() {
		t.Fatal("firmware disable loop failed")
	}
	state, err = mock.GetFirmwareChargeLimit()
	if err != nil {
		t.Fatal(err)
	}
	if state.Active {
		t.Fatal("firmware charge limit should be inactive at 100%")
	}
}

// A hand-edited or corrupt batt.json can carry limits the strict setters reject (a negative
// sailing delta puts the lower limit above the upper one). restoreDisabledLimit runs at the top
// of every maintain-loop tick while a temporary disable is pending, so without clamped reads it
// would panic the daemon into a launchd crash-loop after every restart.
func TestRestoreDisabledLimitSurvivesCorruptConfig(t *testing.T) {
	previousState := calibrationState
	t.Cleanup(func() { calibrationState = previousState })
	calibrationState = &calibration.State{Phase: calibration.PhaseIdle}

	path := filepath.Join(t.TempDir(), "batt.json")
	body := fmt.Sprintf(`{"limit": 60, "lowerLimitDelta": -20, "disableUntil": %q, "preDisableLimit": 80}`,
		time.Now().Add(-time.Minute).UTC().Format(time.RFC3339))
	if err := os.WriteFile(path, []byte(body), 0o600); err != nil {
		t.Fatal(err)
	}
	real, err := config.NewFile(path)
	if err != nil {
		t.Fatalf("corrupt config failed to load: %v", err)
	}

	if !restoreDisabledLimit(real, time.Now()) {
		t.Fatal("elapsed disable timer was not restored")
	}
	if real.UpperLimit() != 80 || real.LowerLimit() != 80 {
		t.Fatalf("restored limits = %d/%d, want 80/80 (corrupt delta clamped)", real.UpperLimit(), real.LowerLimit())
	}
	if !real.DisableUntil().IsZero() {
		t.Fatal("disable timer was not cleared")
	}
}

// The sailing delta is validated against the upper limit in force when it is set. A temporary
// disable raises that to 100, so a delta accepted during the window (90, leaving lower 10)
// can exceed the saved limit the timer restores. The restore must clamp — SetUpperLimit with
// that delta panics inside the maintain loop and crash-loops the helper under launchd.
func TestRestoreDisabledLimitClampsOversizedDelta(t *testing.T) {
	previousState := calibrationState
	t.Cleanup(func() { calibrationState = previousState })
	calibrationState = &calibration.State{Phase: calibration.PhaseIdle}

	path := filepath.Join(t.TempDir(), "batt.json")
	real, err := config.NewFile(path)
	if err != nil {
		t.Fatalf("NewFile: %v", err)
	}
	// The exact sequence the CLI allows: disable for an hour (upper 100, saved limit 80),
	// then a 90-point sailing delta (the handler floor check passes: 100-90 = 10).
	real.SetLimits(100, 10)
	real.SetDisableTimer(time.Now().Add(-time.Minute), 80)

	if !restoreDisabledLimit(real, time.Now()) {
		t.Fatal("elapsed disable timer was not restored")
	}
	if real.UpperLimit() != 80 {
		t.Fatalf("upper limit = %d, want 80", real.UpperLimit())
	}
	if real.LowerLimit() != 10 {
		t.Fatalf("lower limit = %d, want 10 (delta clamped to limit-10)", real.LowerLimit())
	}
	if !real.DisableUntil().IsZero() {
		t.Fatal("disable timer was not cleared")
	}
}

func TestFirmwareLimitRange(t *testing.T) {
	for _, tc := range []struct {
		name                         string
		lower, upper, wantLo, wantHi int
	}{
		{"sailing disabled degrades to a one-percent window", 80, 80, 79, 80},
		{"inverted input is repaired", 90, 80, 79, 80},
		{"a normal range is untouched", 75, 80, 75, 80},
		{"zero stays zero", 0, 0, 0, 0},
	} {
		t.Run(tc.name, func(t *testing.T) {
			lo, hi := firmwareLimitRange(tc.lower, tc.upper)
			if lo != tc.wantLo || hi != tc.wantHi {
				t.Fatalf("firmwareLimitRange(%d, %d) = %d/%d, want %d/%d", tc.lower, tc.upper, lo, hi, tc.wantLo, tc.wantHi)
			}
		})
	}
}

// Sailing disabled (lower == upper) is a valid configuration the whole codebase produces;
// the firmware reconciler must program the narrowest window below the limit, not fail every
// tick and leave the battery charging to 100% while the app claims a limit.
func TestMaintainFirmwareChargeLimitWithSailingDisabled(t *testing.T) {
	value := func(key string, dataType gosmc.DataType, data ...byte) gosmc.Value {
		v, err := gosmc.NewValue(key, dataType, data)
		if err != nil {
			t.Fatal(err)
		}
		return v
	}

	mock := smc.NewMockValues(
		value(smc.FirmwareChargeLimitActivationKey, gosmc.TypeUInt8, 0),
		value(smc.FirmwareChargeLimitUpperKey, gosmc.TypeUInt32, 0, 0, 0, 0),
		value(smc.FirmwareChargeLimitLowerKey, gosmc.TypeUInt32, 0, 0, 0, 0),
	)
	if err := mock.Open(); err != nil {
		t.Fatal(err)
	}
	t.Cleanup(func() { _ = mock.Close() })

	previousSMC, previousConf, previousCapabilities := smcConn, conf, capabilities
	t.Cleanup(func() {
		smcConn, conf, capabilities = previousSMC, previousConf, previousCapabilities
	})
	smcConn = mock
	conf = &mockConf{upper: 80, lower: 80} // sailing disabled
	capabilities = compatibility.Capabilities{
		ChargingControl:   true,
		ChargeControlMode: compatibility.ChargeControlFirmware,
	}

	if !maintainLoopForced() {
		t.Fatal("firmware maintain loop failed with sailing disabled")
	}
	state, err := mock.GetFirmwareChargeLimit()
	if err != nil {
		t.Fatal(err)
	}
	if !state.Active || state.Lower != 79 || state.Upper != 80 {
		t.Fatalf("unexpected firmware state: %+v, want active 79/80", state)
	}
}
