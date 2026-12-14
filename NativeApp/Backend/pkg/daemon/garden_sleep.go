// ChargeGarden extensions to batt, distributed under batt's GPL-2.0 license.
package daemon

import (
	"fmt"

	"github.com/charlie0129/batt/pkg/apierror"
	"os/exec"
	"regexp"
)

var readGardenSleep = func() (int, error) {
	output, err := exec.Command("/usr/bin/pmset", "-g").Output()
	if err != nil {
		return 0, err
	}
	match := regexp.MustCompile(`SleepDisabled\s+([01])`).FindSubmatch(output)
	if len(match) < 2 {
		return 0, fmt.Errorf("cannot snapshot current sleep policy")
	}
	if string(match[1]) == "1" {
		return 1, nil
	}
	return 0, nil
}
var writeGardenSleep = func(value int) error {
	output, err := exec.Command("/usr/bin/pmset", "-a", "disablesleep", fmt.Sprint(value)).CombinedOutput()
	if err != nil {
		return fmt.Errorf("restore sleep policy: %s: %w", output, err)
	}
	return nil
}

// Persist the previous system policy before changing it, and preserve it until
// restoration succeeds. This survives helper restarts and failed writes.
func gardenDischargeSleep(active bool) error {
	if garden.ManualSleep || active && dischargeKeepsAwake(garden.KeepAwakeDuringDischarge, garden.ExternalDisplay) {
		return ensureGardenSleep()
	}
	return restoreGardenSleep()
}
func shutdownGarden() {
	gardenMu.Lock()
	defer gardenMu.Unlock()
	gardenShuttingDown = true
	garden.ManualSleep = false
	if err := gardenDischargeSleep(false); err != nil {
		setGardenLastErrorLocked(apierror.CodeSleepControlWriteFailed, err)
		_ = saveGarden()
	}
}

// dischargeKeepsAwake: Discharge disables sleep when the user allows discharge
// with the lid closed, and always in clamshell mode (external display), where
// a sleeping Mac would stop discharging (spec: "Why sleep is disabled in
// clamshell mode").
func dischargeKeepsAwake(lidClosedOption, externalDisplay bool) bool {
	return lidClosedOption || externalDisplay
}
