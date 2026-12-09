package daemon

import (
	"testing"

	"github.com/charlie0129/batt/pkg/compatibility"
	"github.com/charlie0129/batt/pkg/smc"
	"github.com/charlie0129/gosmc"
)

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
