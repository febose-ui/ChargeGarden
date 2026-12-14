package daemon

import (
	"testing"
	"time"

	"github.com/charlie0129/batt/pkg/calibration"
	"github.com/charlie0129/batt/pkg/compatibility"
	"github.com/charlie0129/batt/pkg/smc"
	"github.com/charlie0129/gosmc"
)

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
