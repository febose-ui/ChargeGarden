# ChargeGarden 3

Native macOS battery-care app, built against the installed AlDente 1.40.1 feature inventory. See [FEATURES.md](FEATURES.md) for coverage, observed evidence, differences and remaining hardware checks.

## Run

Open `~/Applications/ChargeGarden.app`. Use `scripts/install-local.sh` after building to verify the replacement, install it and register the installed app with macOS. The previous app goes to Trash after a successful launch.

When the Dock icon is enabled, use ⌘1 through ⌘7 for the seven sidebar sections, ⌘, for Settings, ⌘R to refresh and ⌘? for Help. The Battery menu and the menu bar item share charging availability checks.

Quit AlDente before using **Install helper** inside ChargeGarden and completing macOS administrator authorization. The installer refuses to activate another charging controller while AlDente is running. An unrelated batt installation is also left untouched. No administrator credentials are collected or stored by ChargeGarden.

Setup installs the bundled locally built helper under `/Library/Application Support/ChargeGarden/batt`, registers its launch daemon, and permits local non-root clients to access the Unix socket. User accounts can therefore control system-wide charging settings through it. The app can read care protocol version 3 and offers an upgrade for older helper releases. ChargeGarden 3.2.8 bundles helper 0.8.0-chargegarden.4.6. Updating the app alone leaves the system helper unchanged.

Charge control, heat protection, automatic/manual discharge, sailing, top-up and calibration are maintained by the helper. GUI schedules run while the app and Mac are awake; catch-up is optional. Audio/lock/display options require the app to run. Top Up now matches the reference: hold at 100% until unplugged, then restore the saved target.

This is an Apple Silicon/macOS 15+ build, tested locally on macOS 26.6.1. It is ad-hoc signed, not notarized for public distribution. Firmware capabilities determine which hardware controls can be enabled.

## Interface

The sidebar has seven sections: Dashboard, Insights, Charging (Charge Control, MagSafe LED), Power & Sleep (Energy, Sleep), Automation (Schedules, Shortcuts & Links), Settings (General, Appearance, Menu Bar, Popover) and Help (Feature Finder, Diagnostics). Sub-pages switch with a segmented control in the page header, and every older page id still opens directly. The Dashboard leads with one hero card (charge ring, plain-words status, limit, time, health, temperature and power tiles, and the charge controls), then a colour-coded power-flow strip and the customizable masonry widget grid with graph/specification widgets, a live power-flow diagram and widget reordering. Colour carries meaning throughout (green charge, blue time, pink health, orange heat, amber power, indigo cycles and sleep, purple insights), and the hero, ring and popover header take the colour of what the battery is doing. The menu bar supports ordered metrics, per-item icons, spacing, live state styles, update intervals and right-click actions. General settings provide login, backups, restoration and debug export.

All 12 individual actions in the reference app's Shortcuts definition are implemented, alongside generic Control Battery. App Intents metadata is extracted into the bundle. Validated URL actions are also supported, for example `chargegarden://action?name=setLimit&target=80`. Each incoming action link requires in-app confirmation.

## Source and build

- `NativeApp/ReferenceLayout.swift`: sidebar and settings pages.
- `NativeApp/WidgetsCore.swift`, `WidgetCharge.swift`, `WidgetSpecifications.swift`, `WidgetsCharts*.swift`, `WidgetPowerMode.swift`, `WidgetEnergy.swift`, `WidgetManualSleep.swift`, `WidgetCalibration.swift`, `WidgetMenuMetrics.swift`, `Telemetry.swift`, `StatusBar*.swift`: dashboard, history, graphs, popover/menu, sleep audio/lock integration.
- `NativeApp/Model.swift` and the `Model*.swift` cluster (persistence, refresh, session, status, actions, energy, readout), `Formatting.swift`, `Localisation.swift`, `Core.swift`, `Services*.swift`: state, commands, schedule engine, persistence, telemetry and process transport.
- `NativeApp/Checks*.swift`: native check groups split by feature area, with shared fixtures in `ChecksSupport.swift`.
- `NativeApp/Intents.swift`: individual and generic Shortcuts actions.
- `NativeApp/Backend/`: modified GPL batt helper source.


Relay 4 adds European Portuguese copy with English fallback and a language override, a pseudo-locale used for offscreen long-text layout evidence, exact-control settings search in the sidebar, battery-health change tiles for 30/90/365 days, and backend write/structure benchmarks. Dynamic model/status copy is not yet fully localised; `docs/snapshots/relay4/` records the current English, Portuguese, pseudo-locale and helper-missing renders.

Run `scripts/build-app.sh` to compile Swift, extract App Intents metadata, bundle source/licenses and sign the application. The app icon is `NativeApp/Resources/ChargeGarden.icns` — regenerate it with `swift scripts/make-icon.swift build/icon-gen/ChargeGarden.iconset build/icon-gen/preview-1024.png` then `iconutil -c icns build/icon-gen/ChargeGarden.iconset -o NativeApp/Resources/ChargeGarden.icns`. Run `scripts/check-native.sh` for native checks and signature verification.

Run `scripts/build-backend.sh` with Go 1.24.5+ to run the backend tests, vet, race checks, fuzz smoke tests and benchmarks and rebuild the helper. `scripts/check-headless.sh` runs the headless property checks including the ChecksSwarm suites without putting anything on screen. Set `CHARGEGARDEN_GO=/absolute/path/to/go` when needed. Rebuild the app after changing helper source, so the bundled executable and source archive agree. Backend JSON test output is in `build/backend-checks.jsonl`; the latest race-test run is in `build/backend-race.log`.

Automated checks cover behavior using fake hardware and read-only live telemetry. They do not establish that hardware-changing flows have run. Consult FEATURES.md before claiming live calibration, SMC, lid/reboot, MagSafe, audio or screen-lock integration is verified.

## Storage and removal

User preferences, schedules and the latest 100 action-history records are saved atomically in `~/Library/Application Support/ChargeGarden/state.json`. Version-2 preferences migrate without resetting selected metrics or hidden widgets. Graph history is stored in `telemetry.json` in the same directory and retained for 24 hours.

Helper configuration is `/etc/batt.json`; care state is `/etc/batt.json.garden.json`. Sleep prevention snapshots the original system setting before changing it and keeps the snapshot until restoration succeeds. Schedules advance an occurrence before executing it to avoid duplicate hardware actions after a crash; a crash in that narrow window may skip an occurrence.

Remove the helper with `sudo '/Library/Application Support/ChargeGarden/batt' uninstall`, then remove the app through Finder. Merely quitting leaves the charge target and persistent helper care policies in effect. Normal quit ends an active manual sleep session and restores GUI-owned audio/display state.

## Attribution and evidence

The helper is a modified [batt 0.8.0](https://github.com/charlie0129/batt/releases/tag/v0.8.0) under the included GPL-2.0 license. Its full modified source is in `NativeApp/Backend` and bundled as `chargegarden-backend-source.tar.gz`. The original source archive, license and release checksum are also included; the original checksum describes upstream's archive, not the modified binary.

`audit/aldente-resource-evidence.json` retains REA's read-only reference-resource evidence. `audit/reference-inventory.json` records the installed version/settings inventory. No AlDente executable is redistributed in ChargeGarden.

The earlier website copy remains at `index.html` and `assets/`. `npm run dev` serves it; `npm run check` verifies 14 content/localisation/accessibility checks, 4 local asset checks and 8 HTTP route checks.

Previous live audit (3.0.1): **47 native checks + 92 backend cases**, selected Go race checks, signature verification and **13 real charging/system-policy checks** passed. The helper is installed on this Mac; ChargeGarden’s target is restored to 80%. macOS’s independent limit is now 100%, with Optimized Battery Charging off, so ChargeGarden can manage Top Up and Calibration. See `FEATURES.md` and `audit/charging-integration-3.0.1.json` for exact coverage and remaining gaps.

To repeat the live suite deliberately, run `python3 scripts/check-charging-integration.py --exercise-hardware`. It requires the current helper build, a connected adapter, no active care session and a battery above 25%; briefly changes real charging, sleep and power settings; and restores the initial target/policies in `finally`. A full calibration cycle, lid/reboot and MagSafe checks remain separate.

ChargeGarden **3.1.0** is now installed with the longevity profile active: **50% target, 45–50% sailing, 35°C heat protection, Low Power Mode on both sources, normal sleep and forced discharge off**. This replaces the prior 80% target. It lets the level fall naturally and adds no calibration schedule. **60 native checks + 94 backend cases + selected race checks + 14 live profile checks** passed. `audit/longevity-live-3.1.0.json` records the actual state; `python3 scripts/check-longevity-profile.py` verifies it without writing hardware settings. This is a longevity preference with reduced portable runtime/performance, not a promise of maximum possible health or a repair of existing wear.

## Pro feature audit update (3.1.1)

Audited the official feature inventory and the installed app on 2026-11-05. Fixed missing main-widget Pause/Resume and Stop Discharge controls (Stop also disables automatic discharge atomically); Energy Use now always displays its power controls even with compact widgets enabled. Heat and sailing editors follow newly received helper readings rather than retaining startup defaults. Added an AlDente conflict warning and searchable All Features navigation with hardware/helper availability.

Verified: **60 native checks**, **8 read-only helper endpoint checks**, **13 exported Shortcuts**, installed signature, and native UI navigation/search plus compact-mode settings visibility (preference restored). ChargeGarden 3.1.1 is installed and running. Backend source/binary unchanged; backend tests were not rerun. Current saved/live limit is 80%, heat threshold35°C, sailing5%; the earlier 50% profile was subsequently changed and was not reapplied. AlDente was quit.

This Mac reports High Power Mode unsupported. No charger was connected, so charging transitions were not retested. Long calibration/lid/reboot/MagSafe/audio/lock checks and historical full-charge/cable-firmware gaps remain as documented above. No complete parity claim. Evidence: `audit/pro-audit-3.1.1.json`.

## Bug-fix pass (2026-11-16)

Verified the in-progress performance pass, then audited the whole app and helper and fixed the confirmed defects. All fixes have regression tests.

**Readings and estimates (Swift):**
- `proc_listallpids` returns a PID count, not a byte count; the performance pass's division by `MemoryLayout<pid_t>.size` scanned only a quarter of running processes and could miss the AlDente helper (`NativeApp/Services.swift`).
- Battery-only runtime estimates and the Power Consumption graph counted charge power as consumption when macOS did not report `SystemLoad`, and an empty averaging window fabricated an estimate from stale data. Both now use one shared `consumptionWatts` rule: measured system load, else discharge power only; untrustworthy rates show `—`. Current uses the latest snapshot's percent/capacity/voltage, while 15-minute/1-hour averages use only samples inside their window and ignore future timestamps (`NativeApp/Telemetry.swift`, `NativeApp/WidgetsCharts.swift`).
- The Level graph's time line and the optional menu metric treated every non-charging reading as time remaining and used the OS `AvgTimeToEmpty` even while plugged and paused, or when source/charging keys were absent. The estimate is now directional (`AvgTimeToFull` only while charging; `AvgTimeToEmpty` only while explicitly unplugged or confirmed discharging), keeps missing facts missing, rejects 65535/0/non-finite sentinels, labels a plugged discharge without implying battery power, and withholds or labels it last-known after wake, source changes and failed reads. Battery-only runtime estimates remain separate (`NativeApp/Services.swift`, `NativeApp/Readout.swift`, `NativeApp/Model.swift`, `NativeApp/WidgetsCharts.swift`).
- Full-charge detection required power within ±0.5 W and missed real saturation during a trickle at 100%; it now follows the helper's `FullyCharged && !IsCharging` signal while still rejecting a rounded 100% while charging or discharging (`NativeApp/BatteryMilestones.swift`).
- A telemetry write failure cleared its dirty bit before the write succeeded, permanently losing that batch; failed writes now stay dirty and are retried (`NativeApp/Telemetry.swift`).

**Helper/daemon (Go):**
- `PUT /garden {"action":"target","target":20}` panicked with the real config validator and left two daemon mutexes locked forever, stopping charging maintenance. Upper/lower limits are now set atomically via `SetLimits`, equal limits are legal, and all handler lock paths are panic-safe (`pkg/config/file.go`, `pkg/daemon/garden.go`).
- `LowerLimit()` took a recursive `RWMutex` read lock that can deadlock the daemon whenever a writer is waiting; it now reads both values under one lock.
- Disabling and re-enabling a calibration schedule left it permanently dead because `Stop()` closed `stopCh` forever; `Start()` now creates a fresh channel and each goroutine captures its own (`pkg/daemon/scheduler.go`).
- Calibration errors re-enabled the adapter unconditionally, overriding an intentionally disabled adapter; restore now respects the saved snapshot. Start-up SMC read errors are fatal instead of silently snapshotting "off", and a battery stuck at an unconfirmable 100% now times out to an error instead of hanging forever (`pkg/daemon/calibration.go`).
- `calibrationState` phase and the cross-thread sleep flags are now read through locked/atomic accessors (`pkg/daemon/calibration.go`, `loop.go`, `sleepcallback.go`).
- The sleep callback acknowledges sleep even when `DisableCharging` fails; MagSafe mode JSON validation rejects invalid types; `GetVersion` no longer panics on a short response (`pkg/daemon/sleepcallback.go`, `pkg/config/file.go`, `pkg/client/apis.go`).
- A second pass found three more: helper config writes are now atomic (a crash or full disk no longer truncates `/etc/batt.json`), a failed second helper call in a per-source Low/High Power policy now rolls both sources back, and the cached `pmset -g cap` result was reviewed for staleness (left cached, as it is only used to pick the command flag and is stable across this Mac's power sources).
- A third pass (Claude, 2026-11-16 10:24) found five more: disabling and immediately re-enabling the calibration schedule could leave no scheduler running, because `Stop()` only cleared `running` once its goroutine exited (`pkg/daemon/scheduler.go`); a corrupt or missing saved Top Up limit made unplugging or Discharge panic inside the maintain loop — all three restore paths now share a validated `restoreTopUpLimit` (`pkg/daemon/garden.go`); the stricter MagSafe mode decoder made a malformed `controlMagSafeLED` in `/etc/batt.json` a fatal start-up error (helper crash-loop) — loading is tolerant again and `PUT` requests are validated by `config.ParseControlMagSafeMode` (`pkg/config/file.go`, `pkg/daemon/handlers.go`); a failed telemetry write re-encoded and rewrote the full day of history on every sample, now retried at the normal 10-minute interval (`NativeApp/Telemetry.swift`); and with the Dock icon shown, the app menu's Settings… (⌘,) opened a blank window — it now opens the Dashboard's General page (`NativeApp/App.swift`).

## AlDente Pro polish (2026-11-16)

Added the missing visible polish without touching hardware logic:

- **Health Gauge widget** — an animated circular maximum-capacity gauge with a cycle-aware health grade, condition and last observed full charge. Available on the dashboard and in the popover in a health-first layout (`NativeApp/Enhancements.swift`).
- **Quick charge presets** — one-tap 50% / 80% / 100% limits (Storage / Everyday / Travel) with an animated selected state, respecting the below-80% gate.
- **Motion system** — one place for the app's animation vocabulary: springy button press feedback, animated sidebar selection and sliding page transitions, hover highlights on cards, sliding conflict banners and animated onboarding steps. All presets respect the system Reduce Motion setting and only run on user actions or value changes, so idle CPU is unchanged.
- **Live level indicator** — the Charge Limit card now shows the current battery level against the target with an animated marker, and the Power Flow ribbons have a slow flowing dash that pauses whenever no ChargeGarden window is visible. Energy-use rows gained subtle animated impact bars (`NativeApp/WidgetsCharts.swift`, `NativeApp/PowerFlow.swift`).
- **Active-mode status chips** — active modes (Calibration, Heat Protection, Top Up, Discharge, Sailing, Paused, Low Power) appear as coloured pills at the top of the dashboard and popover, with priority ordering. The Battery Level graph shades the Sailing band between its lower boundary and the target (`NativeApp/Enhancements.swift`, `NativeApp/WidgetsCharts.swift`).

A follow-up refinement hardened the same polish: the charge-limit level indicator and the energy-impact bars now share one reusable, accessible `LevelBar` whose fill and target marker animate together from a single value (instead of two stacked `animation` modifiers); the Health Gauge sweeps in on appear with a gradient ring, shows an honest `— / No health data` when a battery reading is missing instead of a false `0% / Poor`, and carries a spoken accessibility label; selected quick presets and the active-mode strip expose their state to VoiceOver. All motion still honours Reduce Motion and only runs on changes. A follow-up closed three gaps in that promise: conflict banners now cross-fade instead of sliding when Reduce Motion is on, the Power Flow expand/collapse goes through the shared `Motion.run`, and the button press animation is disabled under Reduce Motion.

Checks: `scripts/build-app.sh` + `scripts/check-native.sh` (**196 native checks**, signature verified), `scripts/build-backend.sh` (**114 backend cases**) and `go test -race` on daemon/config/client all pass with no build warnings. Helper v4 remains uninstalled on this Mac (installed daemon is `0.8.0-chargegarden.3.2`), so helper-v4 behaviors are built and unit-tested but not live here. The former "continue" edge case (macOS calibration interrupting an internal calibration) is fixed and covered by `TestCalibrationContinueAfterMacOSOverrideInterruption`; the fix is unit-verified, not live-hardware-verified. See `docs/LIVE_TESTS.md` for the 17 Nov live results, including the finding that Top Up can charge past macOS's own 80% cap because the helper controls charging directly.

## Finish pass (17 Nov 2026, app 3.2.1 / helper 4.1)

Five lanes closed the remaining gaps on top of the polish work:

- **URL-scheme safety** — `chargegarden://action` links can no longer change charging from a web page without an in-app Allow confirmation (with an optional per-action "don't ask again" grant). Popover links and read-only paths stay prompt-free; Shortcuts and App Intents never enter the gate. Seven regression checks cover it (`NativeApp/URLActionGate.swift`, `App.swift`, `Core.swift`).
- **Helper removal** — General → Setup now has a confirmed "Remove charging helper…" action that reuses the helper's own `uninstall` command, keeps its config by default (opt-in deletion via a new `--also-remove-config` flag), refuses to touch another app's installation, and never deletes app backups. The install/update buttons now explain what helper v4 adds before asking for the administrator password (`NativeApp/HelperRemoval.swift`, `Backend/cmd/batt/install.go`, `ReferenceLayout.swift`, `Guidance.swift`).
- **Honest UI + full snapshots** — every page, the popover, onboarding and the status icons were rendered in light and dark into `docs/snapshots/` (31 images). Fixed: adapter rows showed fake zero readings while unplugged (now `—` with an explanation); the energy card told connected users to install a helper (now "Update the helper…"); the Health Gauge now labels the macOS condition distinctly; light-mode AppKit controls had no effective appearance offscreen; onboarding snapshots were blank. All motion, including static transitions, now honours Reduce Motion globally (`NativeApp/Motion` in `Enhancements.swift`).
- **Performance/reliability** — idle app CPU attributable to ChargeGarden is ~0.07% over 600 s, footprint is flat at ~63–64 MB, popover `show()` returns in ~60–95 ms, and `go test -race` passes on daemon/config/client. The launch-time Apple-framework and linkd messages were investigated and are harmless ad-hoc-signing/XPC noise; App Intents register successfully. Two safer perf scripts were added (`scripts/measure-footprint.sh`, `measure-popover.sh`).
- **Packaging/docs** — logical commits for backend, app and docs; bundle version bumped to 3.2.1 with a `CFBundleVersion` key, helper version string to `0.8.0-chargegarden.4.1`; stale check counts and claims in FEATURES/README/parity docs corrected.

"Stop charging while powered off" is **not implemented**: on Apple silicon no software runs while the Mac is off and firmware resets the limit, so the battery can reach 100% until macOS boots and ChargeGarden reapplies the saved 80% limit. This is stated plainly in the UI instead of being faked. Helper 4.1 is built and unit-tested but still needs the owner's administrator password to install; live hardware-changing paths were not exercised.

## Closer-to-reference UI pass (17 Nov 2026, app 3.2.2)

Added a **Charge Ring** to the Charge Limit card: an animated circular reading of the current battery
level with a tick for the target and a dashed arc for the sailing band, with the target still editable
beside it. It follows the Health Gauge's visual language, respects Reduce Motion, and has a spoken
accessibility label. This is the largest remaining visual gap that can be closed without a helper
update: MagSafe LED rules, clamshell discharge and info-level rotation still need the owner to install
helper 4.1, USB/display power and MagSafe cable firmware have no data source on this Mac, and hover/drag
checks need Accessibility permission. All 31 reference snapshots were regenerated in light and dark.

## Bug-fix pass (19 Nov 2026, app 3.2.4 / helper 0.8.0-chargegarden.4.2)

An independent read-only code review found ten issues; nine are fixed outright and each carries a
regression test that was confirmed to fail against the old code (or is exercised by a check that pins the
new behavior). The tenth — control messages dropped only when five or more schedule changes queue within
the microseconds the scheduler takes to drain them, one HTTP round-trip apart — is judged practically
unreachable; its real half, an exiting goroutine stealing a message meant for its successor, is among the
fixes below:

- **Corrupt/hand-edited `/etc/batt.json` could crash-loop the daemon.** The file is loaded tolerantly but
  the values were read raw: a limit outside 0–100 or a sailing delta below zero reached the strict setters
  through the maintain loop (`restoreDisabledLimit`, Top-Up unplug restore, calibration's `SetUpperLimit`),
  and the panic restarted under launchd on every tick. Limits are now clamped once where every reader
  goes (`limitsLocked`), the Top-Up restore gained the same negative-delta guard its sibling action already
  had, and `TestRestoreDisabledLimitSurvivesCorruptConfig` + `TestFileClampsCorruptLimitsOnRead` reproduce
  the old panic verbatim.
- **`uninstall --also-remove-config` left the calibration session behind** (`/etc/batt.state.json`), so a
  reinstall could resume a paused calibration nobody started — a paused phase re-applies adapter/charging
  control on its own every tick. The state file is now deleted with the rest of the helper's config.
- **Calibration could hang at 100%**: the hold→post-hold transition disables the adapter once and only
  logged a failure; the phase now re-checks and re-disables every tick like the discharge phase does
  (`TestCalibrationPostHoldReDisablesAdapter`).
- **Scheduler postpone defects**: postponing before the lead notification ran the task ~20 s late with no
  lead notice, and a postpone message consumed after its occurrence had already run produced a phantom
  notification (and, with the first fix done naively, an early run). Postpones now carry the occurrence
  they target and re-arm the whole lead window; stale ones are dropped (`TestSchedulerPostponeDuringLeadWindow`,
  `TestSchedulerDropsStalePostpone`). The control channel is also re-created per scheduler run, so an
  exiting goroutine can no longer swallow a wake/skip meant for its successor.
- **Menu bar items could not be ⌘-dragged out** — every tick forced them visible again, un-doing macOS's
  standard removal gesture. Items now hide when their value empties and re-show only when content that
  went away returns or Settings re-adds it; a removal persisted by autosave survives relaunch
  (`StatusItemVisibility`, 5 new parity checks).
- **A one-off helper error stayed in the status footer forever** even after the helper cleared it; the
  recovery branch now also matches the `Helper: …` text it prints.
- **Helper disconnects left stale published state** (calibration phase, config toggles, power modes, cached
  diagnostics) until the next successful poll; one `clearHelperReadings()` path now covers the disconnect
  catch and the in-app removal flow.
- **Hardening**: `execute()` escalates to SIGKILL after a grace period so a SIGTERM-immune child can never
  wedge the `busy`-holding install/remove flows; the bundled-helper path no longer force-unwraps a missing
  resource into a launch crash.

Checks: `scripts/build-app.sh` + `scripts/check-native.sh` (**208 native checks**, signature verified),
`scripts/build-backend.sh` (**123 backend results**), `go test -race` and `go vet` clean, 0 build warnings.
Installed as 3.2.4 to `~/Applications/ChargeGarden.app` (binary SHA matches the build) and smoke-tested
against the live daemon. Helper **4.2 is bundled but not installed** (the owner declined the administrator
password this session), so the installed daemon still runs 0.8.0-chargegarden.3.2 with debug logging: use
*Update helper…* in the dashboard whenever you want the v4 feature set active.

### Round 2 (same day, app 3.2.5 / helper 0.8.0-chargegarden.4.3)

A second review pass covered every file the first one did not (widgets, policy, guidance, longevity,
intents, persistence, SoC power, popover/Power Flow, and the Go packages outside the daemon fixes).
Three more real bugs, each with a regression test proven to fail against the old code:

- **`batt schedule show` deleted the calibration schedule.** The read command reused the mutating
  `PUT /schedule`, whose empty cron means "disable" — checking your next runs silently wiped the saved
  cron and stopped the scheduler. A read-only `GET /schedule` endpoint now backs `schedule show` (and
  bare `batt schedule`), reporting the cron expression and its next runs; against an old daemon it
  returns a readable 404-style error instead of deleting anything.
- **A second maintain-loop crash path.** The sailing delta is validated against the upper limit in
  force when it is set; a temporary disable raises that to 100, so a delta accepted during the window
  (e.g. 90) could exceed the saved limit the timer restores — `batt disable --for 1h` then
  `batt lower-limit-delta 90` panicked the helper into a launchd crash-loop when the timer elapsed.
  The restore now clamps the delta to keep the lower limit at or above 10 (the same floor the delta
  setter enforces).
- **Firmware-mode Macs enforced no charge limit at all with sailing disabled.** `lower == upper` is
  the codebase's own representation of "sailing off", but the firmware reconciler rejected it, so
  firmware-limited Macs charged to 100% while the app claimed a limit, logging an error every tick.
  The narrowest representable window (`upper-1…upper`) is programmed instead; the paused-calibration
  firmware path had the same defect and is fixed by the same helper.

Honesty nits also fixed: the onboarding summary reported the sailing *width* as if it were the range
(now "Sailing range set to 55–60%"); the Longevity profile claim now drops if any applied sleep flag
drifts via the CLI; adapter voltage/current menu bar items hide while unplugged instead of showing
live-looking zeros; a degenerate sailing band (CLI limit below 20) draws nothing instead of inverted
geometry in the graph, slider and Charge Ring; and the sailing stepper displays a CLI-set value
outside its own bounds clamped.

Checks after both rounds: **214 native checks** + signature, **131 backend results**,
`go test -race` and `go vet` clean, 0 build warnings. Idle CPU of the shipped build re-measured at
**0.23 s / 600 s (0.04%)** with a flat 64.3–66.1 MB footprint (`docs/perf/3.2.4-idle-600s.txt`).
Installed as 3.2.5 and smoke-tested against the live daemon. Helper **4.3 is bundled but not
installed** (administrator password declined again this session): use *Update helper…* in the
dashboard whenever you want the v4 feature set active.

## Battery Insights (19 Nov 2026, app 3.2.6)

A new **Insights** page (sidebar → Battery Care) — the first features ChargeGarden has that the reference app
doesn't, all derived from recorded data:

- **Charging Today**: hours plugged in / on battery / at or above the limit with an honest "of X h recorded"
  (gaps while the app was closed or the Mac asleep are excluded, never assumed), the average level, and the
  day's charging sessions with duration, gained % and average charge watts.
- **Battery Health Trend**: a new per-day record (one row per day of max capacity, health, cycles) with a
  capacity chart, a decline-rate estimate of when the battery reaches 80% of design, and a cycle-rate
  projection to the next 100-cycle milestone. Short (<3 weeks) or flat records are reported as
  "Collecting — N of 21 days" instead of being extrapolated to invented dates.
- **Charge Before…**: "be fully charged by 08:00" — measures your real charging rate from the last 3 hours,
  computes the one-shot Top Up start time (plus a 20-minute margin), and schedules it through the existing
  one-shot schedule system. Impossible deadlines start immediately and say so; no measured rate asks you to
  plug in first.
- **Export**: raw telemetry for the last 15 minutes, 1 hour, 6 hours or 24 hours, plus the daily history, as plain CSV. The telemetry range is captured once when Export is invoked; the CSV contains every raw sample in that interval (no chart thinning), and the card previews the row count or says when the range is empty.

All app-side, no helper update needed, hardware-untouched. 22 new native checks cover the math
(exposure step-sampling and gap exclusion, session splitting, trend gating, rate conversion, plan start
times, CSV shape, one-row-per-day persistence) — **1302 native checks** total, 158 backend results
(unchanged), race/vet clean, 0 build warnings. Offscreen snapshots of the new page are in `docs/snapshots/`
(light and dark). The daily record starts collecting the moment the app runs; trend projections appear as
the record grows.

### Insights polish (same day, app 3.2.7)

A final self-review of the new module caught three issues before they could ever bite: the CSV export now
pins a POSIX locale (Swift's `String(format:)` follows the user's locale, which would corrupt the export
with comma decimals on non-English systems), the charge rate uses the full promised 3-hour window instead
of the last 300 samples, and the page observes the telemetry and daily stores directly so it re-renders on
new data. A planner whose deadline passed says so instead of going blank, and the daily record handles a
backwards clock. **238 native checks** + signature, 0 warnings; installed and smoke-tested.
