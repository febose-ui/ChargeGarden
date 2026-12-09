package daemon

import (
	"sync"
	"sync/atomic"
	"time"

	"github.com/sirupsen/logrus"

	"github.com/charlie0129/batt/pkg/compatibility"
)

var (
	// Written by the maintain loop, read by the C sleep callbacks on another goroutine.
	maintainedChargingInProgress atomic.Bool
	maintainLoopInnerLock        = &sync.Mutex{}
	// wg is used to skip several loops when system woke up or before sleep
	wg                      = &sync.WaitGroup{}
	loopInterval            = time.Duration(10) * time.Second
	loopRecorder            = NewTimeSeriesRecorder(60)
	continuousLoopThreshold = 1*time.Minute + 20*time.Second // add 20s to be sure
)

// infiniteLoop runs forever and maintains the battery charge,
// which is called by the daemon.
func infiniteLoop() {
	for {
		now := time.Now()
		observeGardenSystemCalibration()
		if restoreDisabledLimit(conf, now) {
			maintainLoopForced()
		}
		if capabilities.AdapterControl {
			maintainAdapterDisable(conf, now)
		}
		maintainLoop()
		time.Sleep(loopInterval)
	}
}

// maintainLoop maintains the battery charge. It has the logic to
// prevent parallel runs. So if one maintain loop is already running,
// the next one will need to wait until the first one finishes.
func maintainLoop() bool {
	if capabilities.ChargeControlMode != compatibility.ChargeControlLegacy {
		return maintainLoopForced()
	}

	defer loopRecorder.AddRecordNow()

	if conf.PreventSystemSleep() {
		// No need to keep track missed loops and wait post/before sleep delays, since
		// prevent-system-sleep would prevent unexpected sleep during charging.
		return maintainLoopInner(true)
	}

	// See wg.Add() in sleepcallback.go for why we need to wait.
	tsBeforeWait := time.Now()
	wg.Wait()
	tsAfterWait := time.Now()
	if tsAfterWait.Sub(tsBeforeWait) > time.Second*1 {
		logrus.Debugf("this maintain loop waited %d seconds after being initiated, now ready to execute", int(tsAfterWait.Sub(tsBeforeWait).Seconds()))
	}

	// just log status, not doing anything, yet
	_ = checkMissedMaintainLoops(true)

	// Missed-loop protection is the fallback for sleep transitions where macOS
	// did not deliver a sleep notification. Disabling charging in that case is
	// part of DisableChargingPreSleep's behavior, so honor the user's choice to
	// let charging continue while the system is asleep.
	return maintainLoopInner(!conf.DisableChargingPreSleep())
}

// maintainLoopForced maintains the battery charge. It runs without waiting
// for post/pre sleep delays, but yet has logic to prevent parallel runs.
// It is mainly called by the HTTP APIs.
func maintainLoopForced() bool {
	return maintainLoopInner(true)
}

func maintainLoopInner(ignoreMissedLoops bool) bool {
	maintainLoopInnerLock.Lock()
	defer maintainLoopInnerLock.Unlock()
	defer applyGardenLED()
	if gardenSystemOverride() {
		return true
	}

	if applyGardenCare() {
		return true
	}
	switch capabilities.ChargeControlMode {
	case compatibility.ChargeControlFirmware:
		return maintainFirmwareChargeLimit()
	case compatibility.ChargeControlLegacy:
		return maintainLegacyCharging(ignoreMissedLoops)
	default:
		maintainedChargingInProgress.Store(false)
		return false
	}
}
