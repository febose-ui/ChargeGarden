# Live test log — ChargeGarden (17 Nov 2026)

All tests are run by the lead, one hardware action at a time, against the real helper at
`/var/run/batt.sock` and real battery readings from `ioreg`. No subagent runs hardware actions.
After every test the state is restored to: limit **80**, lower limit **75** (delta 5), adapter
enabled, no discharge/top-up/calibration active. macOS's own Charge Limit is **never** changed.

## Starting state (08:12, before any action)

| Item | Reading |
|---|---|
| ChargeGarden limit / lower | 80 / 75 (lowerLimitDelta 5) |
| Adapter / active modes | enabled; paused=false, ownsAdapter=false, no top-up/discharge/calibration |
| Installed helper | 0.8.0-chargegarden.3.2 (garden v3) — v4.1 is bundled but NOT installed |
| macOS Charge Limit | 80%, reason `manualChargeLimit`, current boot session (not modified) |
| Battery | 73% macOS (raw 2643/3651 = 72.4%), plugged in, charging (+931 mA), 666 cycles |
| Temperature | raw 3077 → 30.8 °C (below the 40 °C abort threshold) |
| HIDIdleTime | 0.21 s (owner actively using the Mac → sleep test skipped) |

## Results

_(filled in below, one test at a time)_

### Test 1 — Discharge with adapter connected — **PASS** (08:48–09:09)

- **Before (08:48:18):** 74%, +1027 mA, IsCharging=Yes, plugged in, limit 80/75, temp 30.8 °C.
- **Blocked first attempt:** Heat Protection held charging (`heatHeld=true`, `heatUntil` re-armed 08:52→08:57→09:02 even though ioreg showed 30.9 °C), so `ownsAdapter` stayed false and current 0 mA. Restored limit 80 immediately and retried.
- **Retry (08:59:00):** temporarily set `heatEnabled=false` (test-only; restored at 09:08:22 to true / 35 °C), then `PUT /garden {"action":"target","target":70,"discharge":true}`.
- **During (08:59–09:07):** helper `ownsAdapter=true`, status "Discharging to 70%", `pmset` "Now drawing from 'Battery Power' … discharging", raw Amperage `18446744073709550535` = **−2081 mA**, 74%→73%. Very low system load meant ~8 min per 1%, so stopped after 1 point rather than wait 30+ min for 70.
- **Stop (09:07:45):** `PUT /garden {"action":"target","target":80}` → `dischargeTarget=0`, `ownsAdapter=false`, adapter flags back to Yes, log "Battery charge is below lower limit, enabling charging".
- **After (09:09):** 73%, **+1260 mA**, IsCharging=Yes, plugged in, limit **80**, lower **75**, heat protection restored (true/35 °C), status "Maintaining charge limit". Clean return to starting control state (battery 1 point lower, expected from the test).

### Test 2 — Calibration start / first phase / cancel — **PASS** (09:09–09:11)

- **Before (09:09:26):** 73%, +1043 mA after Test 1 restore, limit 80/75, calibration Phase=Idle.
- **Start (09:09:27):** `batt calibration start` → "Calibration started. batt will prevent idle sleep…".
- **First phase (09:09:27):** `batt calibration status` → `Phase: InitialChargeToFull`, Charge 73%, Plugged In true, Paused false, Can Pause/Cancel true; `/telemetry?power=0` reports the same phase with `startedAt`, `canCancel=true`.
- **UI state:** offscreen snapshot rendered from the live helper state shows the "Calibrating" chip, the "macOS is limiting charging to 80%" banner with its explanation, a Calibration Mode card ("Charging until full", Pause/Stop), and the Charge Limit card disabled with "Calibration · Charging until full". Correct.
- **Cancel (09:11:01):** `batt calibration cancel` → "Calibration canceled and state restored." Phase Idle, limit 80/75, status "Maintaining charge limit", ownsAdapter=false, paused=false, topUp=false, dischargeTarget=0, heat protection intact.
- **After:** 73%, **+1043 mA**, IsCharging=Yes, plugged in, temp 30.8 °C. Clean return.
- Note: the snapshot showed 34.6 °C while charging, so the earlier Heat Protection hold was legitimate (near the 35 °C threshold), not a spurious sensor reading.

### Test 3 — Top Up and macOS 80% cap — _in progress_

### Test 3 — Top Up and the macOS 80% cap — **PARTIAL / FOUND BUG** (09:11–10:17)

- **Before (09:11:25):** 73%, +1043 mA, limit 80/75, no active modes.
- **Start (09:11:25):** `PUT /garden {"action":"topup"}` → `topUp=true`, `restoreLimit=80`, helper limit 100, status "Top Up · hold at 100% until unplugged". UI (offscreen render) correctly showed "Cancel Top Up", "Holding at 100% until unplugged; then restoring 80%", and the macOS-limit banner claiming Top Up "will stop at 80%".
- **Heat Protection blocked charging** (09:13–09:24): 0 mA, battery flat at 73%, `heatHeld=true`. Temporarily disabled heat (test-only) at 09:26 to observe the cap.
- **Charging 09:27→09:43:** 73% → exactly **80%** at 09:43:13, temp 30.8 °C throughout.
- **BUG FOUND:** charging did **not** stop at the macOS cap. It continued 80% → 81% → **82%** (09:47) with +1.2–1.7 A, despite the powerd policy being `manualChargeLimit=80`, current boot, `terminated=false`. The helper's direct SMC charging control overrides macOS's policy, so the UI claim that macOS stops Top Up/Calibration at 80% is false on this Mac.
- **Stop:** cancelled Top Up at 09:47:00; helper logged "Battery charge is above upper limit, disabling charging" and current reached 0 by 09:48:23. Status string stayed stale ("Top Up · hold at 100%…") for a short while after `topUp=false`, then corrected.
- **Restore:** because the test left the battery at 82% (above the 80% cap), discharged back to 73% (09:48–10:16), then set limit 80 / delta 5 and restored `heatEnabled=true`, `maxTemperature=35`.
- **After (10:16:59):** 73%, **+1144 mA**, IsCharging=Yes, plugged in, limit **80**, lower **75**, no active modes, heat protection intact, helper still 3.2. Clean return.
- **Follow-up:** correct the macOS-cap copy so it does not promise a stop that the helper can override (Guidance.swift `MacOSPolicyStatus` and the over-limit notice).

### Test 4 — Sleep/wake with limit active — **SKIPPED (owner active)**

At 10:20, `HIDIdleTime` was 91,929,416 ns ≈ **0.1 s** (and 0.21 s at the session start), far below the required 5 minutes. Running `pmset sleepnow` would interrupt the owner, so per the safety rule it was skipped. No `pmset sleepnow` was executed. Sleep/wake behaviour remains a manual Owner check.

### Test 5 — Helper 4.1 features — **SKIPPED (helper not installed)**

Installed CLI/daemon are still `0.8.0-chargegarden.3.2`, garden v3. MagSafe LED rules/override, resume-after-wake and the v4 info-level logging/rotation are therefore inactive on this Mac. Requires Owner to run Update helper… with the administrator password. No MagSafe cable was detected (the app reports MagSafe LED unavailable), so the LED test would have been N/A regardless.

### Test 6 — Clamshell discharge — **CODE PATH ONLY**

No external display is attached and the lid is open, so no live clamshell test was run and the owner was not asked to close the lid. Verified in source: `keepAwakeDuringDischarge` is persisted in `/garden` and the helper's sleep assertion is automatic in clamshell mode (`garden.go`, `sleepassertion.go`); unit tests cover the snapshot/restore path. Live verification remains open.

### Test 7 — macOS calibration interrupting internal calibration — **FIXED + REGRESSION TEST**

Reproduced in Go simulation (no hardware): a system override froze an internal calibration; the "continue" follow-up re-entered `startCalibration` and got `ErrCalibrationInProgress`, surfaced as an error. Fix: `startCalibration` now resumes a paused interrupted session or treats a running one as already continuing (`calibration.go:196`), with a lock-safe `resumeCalibrationLocked`. A second gap — `observeGardenSystemCalibration` dropped the automatic "continue" follow-up while the interrupted session owned the charge limit — was fixed by narrowing that guard (`garden_system.go:64`). Table-driven regression test `TestCalibrationContinueAfterMacOSOverrideInterruption` covers paused-charge, paused-discharge and running cases, and asserts the automatic continuation happened. Verified the test fails without the guard fix ("automatic continuation was dropped: interrupted session is still paused").

### Test 8 — In-app helper removal — **NOT RUN LIVE (by design)**

Confirmed it hands charging back to macOS and needs the admin password to reinstall, so it was not executed. Dry-run coverage: `TestRemoveHelperConfig` and `TestUninstallCommandWiring` in `NativeApp/Backend/cmd/batt/install_test.go` pass; the Swift flow (`HelperRemoval.swift`) is a confirmed osascript wrapper with a plist-ownership guard. No helper was removed or reinstalled.

### Test 9 — Hover / drag / press-and-hold / status bar — **BLOCKED (permissions), scripts fixed**

Wrote reusable `scripts/ui-automation.{applescript,sh}` and `scripts/UI_AUTOMATION_NOTES.md`. Found and fixed two bugs in the generated AppleScript: `argv` indices were off by one (`item 3` → `item 2`) and `key` is a reserved AppleScript identifier (renamed to `wantedKey`). Live results (10:20):
- `probe`: Accessibility **PASS** for process enumeration, Screen Recording **BLOCKED**.
- AX access to ChargeGarden's UI tree: **BLOCKED**, error `-25211` "osascript is not allowed assistive access".
- `popover`, `hold`: `RESULT: PRECOND | Accessibility tree unavailable … (-25211)`.
- `hover`, `drag`: dashboard not open (can't open it via AX) → `PRECOND`.
- `shot`: `BLOCKED | … Screen Recording permission likely missing`.

No screenshots or interaction results could be captured. These interactions remain manual until the owner grants Accessibility and Screen Recording to `osascript`.
