# Live test log — ChargeGarden (17 Nov 2026)

All tests are run by the lead, one hardware action at a time, against the real helper at
`/var/run/batt.sock` and real battery readings from `ioreg`. No subagent runs hardware actions.
After every test the state is restored to: limit **80**, lower limit **75** (delta 5), adapter
enabled, no discharge/top-up/calibration active. macOS's own Charge Limit is **never** changed.


> **Correction (21:20).** The temperatures in this log were first written as raw `Temperature ÷ 100`
> (e.g. 3077 → 30.8 °C). On this Mac the raw value is in tenths of a kelvin (3077 → 307.7 K − 273.15 =
> **34.6 °C**). That is how the app (`BatterySnapshot.temperatureCelsius`, pinned by a native check) and the
> helper (powerkit) read it. Evidence: at 21:18, raw 2994 gave 26.25 °C in tenths of a kelvin, versus
> `VirtualTemperature` 2619 = 26.19 °C; ÷100 would have given 29.94 °C. Readings below are corrected in place.
> Every reading stayed under the 40 °C abort line. The highest was ≈35.9 °C, during the Test 1 heat hold.

## Starting state (08:12, before any action)

| Item | Reading |
|---|---|
| ChargeGarden limit / lower | 80 / 75 (lowerLimitDelta 5) |
| Adapter / active modes | enabled; paused=false, ownsAdapter=false, no top-up/discharge/calibration |
| Installed helper | 0.8.0-chargegarden.3.2 (garden v3) — v4.1 is bundled but NOT installed |
| macOS Charge Limit | 80%, reason `manualChargeLimit`, current boot session (not modified) |
| Battery | 73% macOS (raw 2643/3651 = 72.4%), plugged in, charging (+931 mA), 666 cycles |
| Temperature | raw 3077 → **34.6 °C** (below the 40 °C abort threshold; first logged as 30.8 °C, see the correction above) |
| HIDIdleTime | 0.21 s (owner actively using the Mac → sleep test skipped) |

## Results

_(filled in below, one test at a time)_

### Test 1 — Discharge with adapter connected — **PASS** (08:48–09:09)

- **Before (08:48:18):** 74%, +1027 mA, IsCharging=Yes, plugged in, limit 80/75, temp 34.6 °C (raw 3077).
- **Blocked first attempt:** Heat Protection held charging (`heatHeld=true`, `heatUntil` re-armed 08:52→08:57→09:02; ioreg raw ≈3090 = 35.9 °C, above the 35 °C threshold, so the hold was correct; first logged as 30.9 °C), so `ownsAdapter` stayed false and current 0 mA. Restored limit 80 immediately and retried.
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
- **After:** 73%, **+1043 mA**, IsCharging=Yes, plugged in, temp 34.6 °C (raw 3077). Clean return.
- Note: the snapshot showed 34.6 °C while charging. That is the same raw 3077 reading, correctly converted (see the correction above), so the earlier Heat Protection hold was legitimate.

### Test 3 — Top Up and the macOS 80% cap — **PARTIAL / FOUND BUG** (09:11–10:17)

- **Before (09:11:25):** 73%, +1043 mA, limit 80/75, no active modes.
- **Start (09:11:25):** `PUT /garden {"action":"topup"}` → `topUp=true`, `restoreLimit=80`, helper limit 100, status "Top Up · hold at 100% until unplugged". UI (offscreen render) correctly showed "Cancel Top Up", "Holding at 100% until unplugged; then restoring 80%", and the macOS-limit banner claiming Top Up "will stop at 80%".
- **Heat Protection blocked charging** (09:13–09:24): 0 mA, battery flat at 73%, `heatHeld=true`. Temporarily disabled heat (test-only) at 09:26 to observe the cap.
- **Charging 09:27→09:43:** 73% → exactly **80%** at 09:43:13, temp ≈34.6 °C throughout (raw ≈3077; first logged as 30.8 °C).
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

## Re-check session (17 Nov 2026, 21:10–21:30)

| Item | Reading |
|---|---|
| Installed app before | 3.2.2, built 10:31:43. It differs from a fresh master (b94d5ef) build only by 32 bytes (build UUID + signature), so it was current |
| Installed app after | **3.2.3** (master with separate menu bar items). Old app backed up to `build/backups/ChargeGarden-3.2.2-20261117-212749.app`, quit through `NSRunningApplication.terminate()` (normal quit path), installed with `scripts/install-local.sh` |
| Helper | still `0.8.0-chargegarden.3.2` (CLI and daemon); bundled 4.1 not installed; daemon still `--log-level=debug` |
| Limits after install | `batt status` Upper **80%**, Lower **75%**; `/garden` paused=false, ownsAdapter=false, topUp=false, dischargeTarget=0, heat on / 35 °C, "Maintaining charge limit" |
| Battery | 21:16: 68%, unplugged, −14 W, 26.2 °C (raw 2993). 21:28: 63%, plugged in by the owner, charging toward 80% |
| Checks on master | `check-native.sh` **196 passed** before the change, **203 passed** after it (+ signature). `build-backend.sh`: **110 tests passed, 0 failed** in 4 packages (the "114" used elsewhere counts the 4 package results too). `go test -race` daemon/config/client ok, `go vet ./...` clean, `go test ./cmd/batt` ok. `build-app.sh`: 0 warnings |
| App after launch | 61 MB RSS, 0.0 % CPU, no error-level log lines from ChargeGarden in the first 2 minutes |

- **Test 4 sleep/wake: SKIPPED again.** HIDIdleTime was 168 s at 21:16 and 0.1 s at 21:28 (the owner plugged in). Both are under the required 5 minutes, so `pmset sleepnow` was not run.
- **Test 5 helper 4.1: SKIPPED again.** The daemon is still 3.2. Needs the owner's Update helper….
- **Test 9 UI automation: still BLOCKED.** `probe` at 21:16: Accessibility for process listing PASS, Screen Recording BLOCKED ("could not create image from display"). Access to ChargeGarden's AX tree was still refused (`-25211`, and `-1719` for menu bar items). `popover` gave PRECOND (-25211) and `hold` gave PRECOND (bottom edge not found). The popover opened by the probe was closed again with `chargegarden://popover?state=closed`.
- **Temperature units:** the earlier log divided by 100 instead of converting from tenths of a kelvin. Corrected above. No code change was needed.
- **Power Flow Display/USB (parity row 15):** looked for a source, read-only. IOReport `Energy Model` has `DISP`/`DISPEXT` (the display *engine* inside the SoC, already counted in SoC). IOReport `backlight report` gives the panel backlight current (`MicroAmps value`), and the `AppleARMBacklight` node has calibration tables, but no LED voltage is exposed anywhere, so panel watts would be a guess. No USB port exposes a power-out reading: the port controllers report negotiation state only, and `PowerTelemetryData` holds system-level totals. Row 15 stays PARTIAL.

## Bug-fix session (19 Nov 2026, 09:00–10:45, app 3.2.4 / bundled helper 4.2)

Read-only baseline plus a code-fix pass; no hardware-changing action was run, and the helper
update stayed off (the administrator password was declined), so the daemon below is unchanged.

| Item | Reading |
|---|---|
| Starting state | working tree clean at `639776f` (app 3.2.3 installed); limit 80/75, adapter enabled, at the limit (80%, 0 mA, not charging), 35 °C heat protection on |
| Baseline gate (before any edit) | build-backend **114** pass / 0 fail; build-app 0 warnings; check-native **203** + signature — everything green |
| Review | independent read-only bug-hunt of the newest and least-exercised code paths (separate menu bar items, helper removal, URL gate, scheduler/calibration/config); 10 findings — 9 fixed outright, the 10th's real half (cross-generation control-message stealing) fixed and its theoretical ≥5-in-microseconds overflow left documented as practically unreachable |
| Fixes | config limits clamped on read (maintain-loop crash-loop on corrupt `/etc/batt.json`); `--also-remove-config` now also deletes `batt.state.json`; calibration post-hold re-disables the adapter; scheduler postpone validated + lead-window correct + per-run control channel; ⌘-drag removal of menu bar items respected; stale `Helper: …` footer clears; helper-disconnect clears published state; SIGKILL escalation; no force-unwrapped helper path |
| Regression proof | `TestRestoreDisabledLimitSurvivesCorruptConfig` and `TestFileClampsCorruptLimitsOnRead` were run against the un-clamped code and **panicked exactly as reported** ("charge limits must satisfy 0 <= lower <= upper <= 100"), then passed with the fix; the scheduler/calibration/removal tests target the new paths and are pinned by `TestSchedulerPostponeDuringLeadWindow`, `TestSchedulerDropsStalePostpone`, `TestCalibrationPostHoldReDisablesAdapter` and the extended `TestRemoveHelperConfig` |
| Final gate | build-backend **123** pass / 0 fail (119 tests + 4 packages), `go test -race` daemon/config/client ok (it first caught a real race in the new control-channel snapshot, fixed by taking it under the mutex), `go vet` clean, build-app 0 warnings, check-native **208** + signature |
| Install | `scripts/install-local.sh` → **3.2.4** at `~/Applications/ChargeGarden.app`, old copy trashed, binary SHA `af2b4082…` matches `build/`, app running (PID 97468) |
| Smoke (read-only) | 15 s after relaunch: process alive, limit still 80/75, adapter enabled, zero errors in `log show --last 2m --predicate 'process == "ChargeGarden"'`; battery 80% / 31.45 °C at the check |
| Not done | helper 4.2 NOT installed (password declined → daemon remains 0.8.0-chargegarden.3.2, debug logging, no v4 LED rules); no discharge/calibration/sleep/lid actions; no interactive UI inspection (no Accessibility/Screen Recording permission) |

## Round-2 bug-fix session (19 Nov 2026, 11:00–12:00, app 3.2.5 / bundled helper 4.3)

Second review pass over the files round 1 did not cover (Widgets, Policy, Guidance, Longevity,
Milestones, Intents, Core, SoCPower, ReferenceLayout/SettingsViews, Popover/PowerFlow, and the Go
packages outside the daemon fixes). Read-only; no hardware action; helper update still declined.

| Item | Reading |
|---|---|
| Findings | 3 real bugs + 5 honesty nits; one suspicion judged a dead-value mismatch only (defaultFileConfig calibration fields are never read on a daemon path) |
| `batt schedule show` | used the mutating PUT whose empty cron means "disable" — it silently deleted the saved schedule. New read-only `GET /schedule` (`showSchedule`), client `ScheduleShow()`, CLI prints the cron + next runs. Regression: `TestShowScheduleEndpointIsReadOnly` (route absent pre-fix). Live against the still-installed v3 daemon: readable `failed to read schedule: 404 not found`, config untouched |
| Disable-window delta | `batt disable --for 1h` (upper→100) then `batt lower-limit-delta 90` (valid: 100−90=10) left a delta the timer restore couldn't apply — `SetUpperLimit(80)` → `SetLimits(80, −10)` panic → launchd crash-loop. Regression: `TestRestoreDisabledLimitClampsOversizedDelta` reproduced the panic verbatim pre-fix |
| Firmware sailing-off | `lower == upper` (sailing disabled, a state the app itself sends via `lower-limit-delta 0`) was rejected by `EnsureFirmwareChargeLimit`, so firmware-mode Macs enforced no limit and logged an error every 10 s; paused calibration firmware path passed `(target, target)` with the same defect. `firmwareLimitRange` degrades to `upper−1…upper`. Regressions: `TestFirmwareLimitRange` + `TestMaintainFirmwareChargeLimitWithSailingDisabled` (failed pre-fix with `invalid firmware charge limits 80/80`) |
| Honesty nits | onboarding sailing copy reports the actual range; longevity predicate includes `preventIdleSleep`; adapter V/A menu items hide while unplugged; degenerate sailing band draws nothing (graph, slider, Charge Ring); sailing stepper clamps a CLI-set display value |
| Final gate | build-backend **131 pass / 0 fail** (127 tests + 4 pkgs), `go test -race` daemon/config/client ok, `go vet` clean, build-app 0 warnings, check-native **214** + signature |
| Perf | idle re-measurement of the fixes build: **0.23 s CPU / 600 s = 0.04%**, footprint 21 samples 64.3–66.1 MB flat (`docs/perf/3.2.4-idle-600s.txt`); baseline was 0.06% |
| Install | `scripts/install-local.sh` → **3.2.5** (old copy trashed, binary SHA `8922cc8f…` matches build/, PID 69342); smoke: alive, limit 80/75 unchanged, zero `log show` errors; website `npm run check` 3+83 pass |
| Not done | helper 4.3 NOT installed (password card declined a third time — not asked again); no discharge/calibration/sleep/lid actions; no interactive UI inspection |

## Battery Insights feature session (19 Nov 2026, 12:20–13:10, app 3.2.6)

New functionality, app-side only; no helper change, no hardware action; helper update still declined.

| Item | Reading |
|---|---|
| Feature | Insights page (sidebar → Battery Care): Charging Today (plug/battery/at-limit exposure, sessions), Battery Health Trend (new per-day record), Charge Before… planner (one-shot Top Up timed by the measured rate), CSV export |
| Gate | build-app 0 warnings; check-native **236** + signature (22 new checks: exposure step-sampling + gap exclusion, session splitting incl. gap-split, plug-state inference, trend gating, rate conversion, plan start math, CSV shape, one-row-per-day persistence). Backend unchanged: **131 results**, race/vet clean from round 2 |
| Fix-ups during development | exposure originally clamped every interval to 15 min instead of skipping unknown gaps (caught by its own new check); two check fixtures used spacing/gaps outside the functions' honest thresholds — the checks caught those too, which is what they are for |
| Snapshots | `docs/snapshots/` regenerated (33 files incl. `light/dark-page-insights.png`, 156–162 KB renders reviewed for size/success; no visual inspection available in this session) |
| Install + live smoke | installed **3.2.6** (old copy trashed, binary SHA `772328b0…` matches build/, PID 3009); zero `log show` errors; limit 80/75 unchanged; **`daily-stats.json` created immediately with a real row** — health 81%, max capacity 3743 mAh, 669 cycles, design 4629 (2026-11-19) |
| Honest limits | trend projections stay in "Collecting — N of 21 days" state until the record grows (by design); planner rate needs real charging samples from the last 3 h; legacy telemetry samples (pre-plugged-flag) infer plug state from watts, 0 W unknown |

| Insights polish (3.2.7) | full self-review of the new module found three real issues, fixed before shipping: CSV numbers pinned to a POSIX locale (`String(format:)` follows the user locale — comma-decimal systems would have corrupted the fields), the measured rate uses the full 3-hour window (the 300-sample suffix covered only ~50 min at visible sampling), and the page now `@ObservedObject`s the telemetry/daily stores directly (the `TelemetryGraph` pattern) instead of waiting for model republication; planner past-deadline branch added; daily record made clock-robust (2 new checks → **238**). Installed 3.2.7 (PID 29726, 0 log errors, limit unchanged). Live-data cross-check: exposure recomputed independently from telemetry.json (plugged 1.01 h / battery 6.00 h / at-limit 4.25 h over 7.00 recorded) matches the app's math; sessions list reproduces the real morning charge (64→80% at 22.7 W) |

## 20 November 2026 — headless re-check, installed 3.2.7

- Running app at `~/Applications/ChargeGarden.app`, with the existing code signature
  verified and the same executable as the 3.2.7 baseline build. Bundled helper
  `0.8.0-chargegarden.4.3`. The live endpoint `GET /version` returned `0.8.0-chargegarden.3.2`.
- Helper returned **80/75**, adapter enabled, no Top Up/discharge/manual pause, idle
  calibration, and heat protection enabled. Battery was 79% / 26.75 °C at baseline
  and 74% after the idle sample, physically unplugged.
- A separate headless test sent limits 66%, 67%, then 66% to the live helper when
  the battery was 66% at 30.85 °C and unplugged. Each accepted target retained a
  five-point sailing gap. The final read verified 80/75, enabled adapter and idle
  modes. The test exercised config transitions through the live socket.
- Read-only power policy returned battery Low and adapter Automatic. High Power
  Mode is unsupported here. The live energy sampler returned 234 measured process rows.
- Sleep/wake skipped, with initial HID idle probes under one second and the
  final probe at about 45 seconds. Top Up unplug recovery, full calibration, MagSafe, real clamshell,
  fast user switching, mute/lock and helper update remain open. This session's 50%
  floor also precludes the full calibration cycle.
- No ChargeGarden or batt crash report was found. Console showed 12 macOS
  status-item scene errors earlier that morning while the process remained alive.
  Actual menu bar behavior, popover/Settings gestures, notification delivery,
  login startup and Shortcuts discovery remain pending under the headless rule.
- CPU over 600 s was **0.183%** for the app (RSS **37.22–80.20 MiB**) and **0.068%**
  for the helper (RSS **8.81–17.89 MiB**). Both ended below initial RSS.
  Raw results are in [the performance log](perf/2026-11-20-idle-600s.txt).
- The staged app has 17 extracted App Intents and a matching bundled 4.5 helper.
  Strict verification requires signing. The installed verified copy remains in service.
  See [the bug hunt](BUG_HUNT_2026-11-20.md) for baseline warnings and coverage.
- After AC returned, the live daemon and IOKit agreed that an equal target of
  **52%** stopped real charging. Current went from **2,151 mA** to **−45 mA**.
  Restoring **80/75** enabled real charging again, initially **+37 mA** at
  **29.05 °C**. The adapter subsequently unplugged and the limit stayed 80/75.
  The heat test then failed its physical adapter precondition before any
  writes. Final heat settings were enabled at 35 °C with no heat hold.
- The staged app's read-only render used the live daemon and produced 33 valid
  images. Reviewed popover, Settings, and Insights offscreen. Settings showed
  **Update helper…**. No startup setting, schedule, or charging mode was
  changed by the render. Live CSV file selection and window gestures remain open.
- Two final runs each passed **252 native**, **167 full Go** plus **167 race**,
  and **92 website/HTTP** checks. Go vet passed. In each round the helper build
  gate separately passed **130 Go tests across four packages**. Installation of
  the staged app is pending owner signing. Helper upgrade to 4.5 after that
  requires owner administrator approval.
