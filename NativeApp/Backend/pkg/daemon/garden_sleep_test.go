package daemon

import (
	"fmt"
	"net/http/httptest"
	"strings"
	"testing"
)

func TestGardenDischargeSleepRestoresSnapshot(t *testing.T) {
	current, _, _ := setupGardenTest(t)
	oldRead, oldWrite := readGardenSleep, writeGardenSleep
	t.Cleanup(func() { readGardenSleep, writeGardenSleep = oldRead, oldWrite })
	writes := []int{}
	readGardenSleep = func() (int, error) { return 0, nil }
	writeGardenSleep = func(value int) error { writes = append(writes, value); return nil }
	garden.KeepAwakeDuringDischarge = true
	garden.DischargeTarget = 80
	*current = 90
	applyGardenCare()
	if garden.SleepSnapshot == nil || len(writes) != 1 || writes[0] != 1 {
		t.Fatal("must snapshot sleep policy before disabling it")
	}
	*current = 80
	applyGardenCare()
	if garden.SleepSnapshot != nil || writes[len(writes)-1] != 0 {
		t.Fatal("must restore original sleep policy after reaching target")
	}
}

func TestGardenFailedSleepRestoreKeepsSnapshot(t *testing.T) {
	setupGardenTest(t)
	previous := 1
	garden.SleepSnapshot = &previous
	oldWrite := writeGardenSleep
	t.Cleanup(func() { writeGardenSleep = oldWrite })
	writeGardenSleep = func(value int) error { return fmt.Errorf("injected failure") }
	if gardenDischargeSleep(false) == nil || garden.SleepSnapshot == nil {
		t.Fatal("failed restore must retain snapshot for retry")
	}
}

func TestDisablingChargeSleepPreventionReleasesAssertion(t *testing.T) {
	setupGardenTest(t)
	capabilities.SleepHooks = true
	old := releaseChargeSleep
	t.Cleanup(func() { releaseChargeSleep = old })
	calls := 0
	releaseChargeSleep = func() error { calls++; return nil }
	request := httptest.NewRequest("PUT", "/prevent-system-sleep", strings.NewReader("false"))
	request.Header.Set("Content-Type", "application/json")
	response := httptest.NewRecorder()
	setupRoutes().ServeHTTP(response, request)
	if response.Code != 201 || calls != 1 {
		t.Fatalf("HTTP %d, assertion releases %d", response.Code, calls)
	}
}

func TestSleepAssertionReleaseFailureIsReported(t *testing.T) {
	setupGardenTest(t)
	capabilities.SleepHooks = true
	old := releaseChargeSleep
	t.Cleanup(func() { releaseChargeSleep = old })
	releaseChargeSleep = func() error { return fmt.Errorf("injected IOPM error") }
	request := httptest.NewRequest("PUT", "/prevent-system-sleep", strings.NewReader("false"))
	request.Header.Set("Content-Type", "application/json")
	response := httptest.NewRecorder()
	setupRoutes().ServeHTTP(response, request)
	if response.Code != 503 {
		t.Fatalf("release failure reported as HTTP %d", response.Code)
	}
}
