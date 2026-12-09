package daemon

import (
	"testing"
	"time"

	"github.com/charlie0129/batt/pkg/calibration"
	"github.com/charlie0129/batt/pkg/compatibility"
	"github.com/charlie0129/batt/pkg/smc"
	"github.com/charlie0129/gosmc"
)

func TestCalibrationFlowWithFirmwareChargeControl(t *testing.T) {
	sleepCalls := stubCalibrationSleep(t)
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
		value(smc.AdapterKey1, gosmc.TypeUInt8, 0),
	)
	if err := mock.Open(); err != nil {
		t.Fatal(err)
	}
	t.Cleanup(func() { _ = mock.Close() })
	if _, err := mock.EnsureFirmwareChargeLimit(78, 80); err != nil {
		t.Fatal(err)
	}

	previousSMC, previousConf, previousCapabilities := smcConn, conf, capabilities
	previousState, previousStatePath := calibrationState, calibrationStatePath
	previousIsAdapter := smcIsAdapterEnabled
	previousEnableAdapter, previousDisableAdapter := smcEnableAdapter, smcDisableAdapter
	t.Cleanup(func() {
		smcConn, conf, capabilities = previousSMC, previousConf, previousCapabilities
		calibrationState, calibrationStatePath = previousState, previousStatePath
		smcIsAdapterEnabled = previousIsAdapter
		smcEnableAdapter, smcDisableAdapter = previousEnableAdapter, previousDisableAdapter
	})
	smcConn = mock
	conf = &mockConf{upper: 80, lower: 78}
	capabilities = compatibility.Capabilities{
		ChargingControl:   true,
		ChargeControlMode: compatibility.ChargeControlFirmware,
		AdapterControl:    true,
		Calibration:       true,
	}
	calibrationState = &calibration.State{Phase: calibration.PhaseIdle}
	calibrationStatePath = ""
	smcIsAdapterEnabled = func() (bool, error) { return mock.IsAdapterEnabled() }
	smcEnableAdapter = func() error { return mock.EnableAdapter() }
	smcDisableAdapter = func() error { return mock.DisableAdapter() }

	if err := startCalibration(15, 10); err != nil {
		t.Fatal(err)
	}
	oldFull := calibrationBatteryFull
	t.Cleanup(func() { calibrationBatteryFull = oldFull })
	calibrationBatteryFull = func() bool { return true }
	applyCalibrationWithinLoop(100)
	applyCalibrationWithinLoop(40)
	adapterEnabled, err := mock.IsAdapterEnabled()
	if err != nil {
		t.Fatal(err)
	}
	if adapterEnabled {
		t.Fatal("adapter should be disabled during discharge")
	}

	applyCalibrationWithinLoop(14)
	if calibrationState.Phase != calibration.PhaseCharge {
		t.Fatalf("phase = %s, want charge", calibrationState.Phase)
	}
	firmwareState, err := mock.GetFirmwareChargeLimit()
	if err != nil {
		t.Fatal(err)
	}
	if firmwareState.Active {
		t.Fatal("firmware charge limit should be inactive while charging to full")
	}

	applyCalibrationWithinLoop(100)
	calibrationState.HoldEndTime = time.Now().Add(-time.Second)
	applyCalibrationWithinLoop(100)
	applyCalibrationWithinLoop(80)
	applyCalibrationWithinLoop(80)
	if calibrationState.Phase != calibration.PhaseIdle {
		t.Fatalf("phase = %s, want idle", calibrationState.Phase)
	}
	firmwareState, err = mock.GetFirmwareChargeLimit()
	if err != nil {
		t.Fatal(err)
	}
	if !firmwareState.Active || firmwareState.Lower != 78 || firmwareState.Upper != 80 {
		t.Fatalf("firmware charge limit was not restored: %+v", firmwareState)
	}
	if sleepCalls.prevent != 1 || sleepCalls.allow != 1 {
		t.Fatalf("sleep assertion calls = prevent:%d allow:%d, want 1/1", sleepCalls.prevent, sleepCalls.allow)
	}
}
func TestCalibrationPostHoldReDisablesAdapter(t *testing.T) {
	stubCalibrationSleep(t)
	previousConf, previousState, previousStatePath := conf, calibrationState, calibrationStatePath
	t.Cleanup(func() { conf, calibrationState, calibrationStatePath = previousConf, previousState, previousStatePath })

	fake := newFakeSMC(100, 0, true) // adapter left enabled, as a failed transition leaves it
	fake.inject()
	conf = &mockConf{upper: 80, lower: 78}
	calibrationStatePath = "" // disable persistence
	calibrationState = &calibration.State{Phase: calibration.PhasePostHold, SnapshotUpperLimit: 80}

	applyCalibrationWithinLoop(fake.charge)
	if calibrationState.Phase != calibration.PhasePostHold {
		t.Fatalf("post-hold must continue until the battery drains to the snapshot limit, got %s", calibrationState.Phase)
	}
	if fake.adapter {
		t.Fatal("post-hold must re-disable an adapter the failed transition left enabled")
	}

	// Draining to the snapshot limit must still start the restore phase.
	fake.charge = 80
	applyCalibrationWithinLoop(fake.charge)
	if calibrationState.Phase != calibration.PhaseRestore {
		t.Fatalf("draining to the snapshot limit must start the restore phase, got %s", calibrationState.Phase)
	}
}
