package daemon

import (
	"testing"

	"github.com/charlie0129/batt/pkg/compatibility"
)

func TestPowerOnFirmwareModeStillRunsWakeRecovery(t *testing.T) {
	previousCapabilities, previousConf, previousScheduler := capabilities, conf, scheduler
	previousSleeping, previousPaused := gardenSleeping, gardenSleepPaused
	t.Cleanup(func() {
		capabilities, conf, scheduler = previousCapabilities, previousConf, previousScheduler
		gardenSleeping, gardenSleepPaused = previousSleeping, previousPaused
	})

	capabilities = compatibility.Capabilities{ChargeControlMode: compatibility.ChargeControlFirmware}
	conf = &mockConf{upper: 100, lower: 98}
	gardenSleeping = true
	gardenSleepPaused = false
	s := NewScheduler(func() error { return nil }, nil, nil, nil)
	s.running = true // no worker needed: HandleWakeUp only has to queue the control
	scheduler = s

	systemHasPoweredOnCallback()

	if gardenSleeping {
		t.Fatal("firmware-mode wake left the garden in sleeping state")
	}
	if got := len(s.controls.pending); got != 1 {
		t.Fatalf("firmware-mode wake queued %d scheduler wake controls, want 1", got)
	}
}
