# ChargeGarden ↔ AlDente feature parity

Spec: [`docs/aldente_features.md`](aldente_features.md) (copy of the official AlDente features page, saved 14 Nov 2026).
Target Mac: MacBook Air 13" M4 (Mac16,12), macOS 26.6.1, MagSafe 3, 35 W USB‑C adapter, charge control mode `legacy`.

Status values: **WORKS** · **PARTIAL** · **MISSING** · **NOT POSSIBLE ON THIS MAC**.
"Evidence" names the code path and how it was checked. *Code* = read in source only; *Unit* = covered by an automated check; *Live* = observed on this Mac with `batt status` / `pmset` / `ioreg` / logs.

Helper = the root daemon `batt` (`NativeApp/Backend`, GPL); App = the Swift menu bar app (`NativeApp/*.swift`).

---

## Part A — Baseline audit (14 Nov 2026 20:47–21:30, before any change)

Filled in from a full read of the app and helper source plus a live read of `batt status`, `/config`, `/garden`, `pmset`, `ioreg`. Nothing was changed before this table was written.

| # | Feature / sub-option | Before | Evidence |
|---|---|---|---|
| 1 | Apps Using Significant Energy — list on Dashboard | WORKS | Helper `garden_energy.go` runs `powermetrics` (root) for real energy impact; App `EnergyWidget`. Code. |
| 1 | — popover widget | WORKS | Same widget id `activity` in the popover list. Code. |
| 1 | — Show Apps Above Low/Medium/High | PARTIAL | `EnergyWidget.rows` thresholds 0.1/1/10 energy-impact units; "Medium (macOS default)" not tied to anything macOS uses. Code. |
| 1 | — Include Background Processes | WORKS | Filters on `activationPolicy == .regular`. Code. |
| 1 | — Quit on hover | PARTIAL | A "Quit…" button is always visible (no hover), plus a confirmation alert. Code. |
| 2 | Automatic Discharge — discharges when limit < current while plugged | WORKS | Helper `applyGardenCare`: `target = conf.UpperLimit()` when `AutomaticDischarge`, disables adapter. Code + Go unit tests. |
| 2 | — hides the Discharge button | WORKS | `ChargeWidget` hides Discharge when `automaticDischarge`. Code. |
| 2 | — paused during Calibration | WORKS | `applyGardenCare` returns early when `calibrationOwnsChargeLimit()`. Code. |
| 2 | — stops when limit ≥ current | WORKS | Adapter re-enabled once `current <= target`. Code. |
| 3 | Calibration — 4 phases (charge full → 10 % plugged → full → back to limit) | WORKS | Helper `calibration.go`: InitialCharge → Discharge(threshold 10) → Charge → (Hold 0 min) → PostHold → Restore; "full" = 100 % **and** `calibrationBatteryFull()`. Code + Go tests. Never run live (safety rule). |
| 3 | — pause / resume / cancel | WORKS | `batt calibration pause|resume|cancel` from `CalibrationWidget`. Code. |
| 3 | — Heat Protection paused during calibration | WORKS | Same early return in `applyGardenCare`. Code. |
| 3 | — After macOS Calibration: Discharge to Limit / Continue | WORKS | `garden_system.go observeGardenSystemCalibration` reads powerd `ChargingOverride`; continue → `startCalibration(10,0)`, discharge → `DischargeTarget = limit`. Code. |
| 3 | — "macOS is forcing a battery calibration" lock | WORKS | `perform` refuses while `systemOverride`; banner in `ChargeWidget`. Code. |
| 3 | — Scheduled calibration + Monthly / Biweekly templates | WORKS | `AutomationSettings` templates, `CareAction.calibration`. Code. |
| 3 | — Calibration widget appears automatically in the popover while running | MISSING | Widget only shows if the user added it. Code. |
| 4 | Charge Limiter — slider + typed % | WORKS | `ChargeWidget` slider + TextField → `/garden action=target`. Live: limit 80 % shown in `batt status`. |
| 4 | — above limit → pause at current level | WORKS | Upstream batt loop disables charging when `charge >= upper`. Live: 76 %, "not charging" at limit 80/lower 75 is sailing; code. |
| 5 | MagSafe LED — Indicate Charge Limit (green at limit, orange charging) | PARTIAL | Upstream `updateMagSafeLed(isChargingEnabled)` only. Helper config shows `controlMagSafeLED: disabled` because the app setting is "System" (never turned on) — **not a bug**; the ✘ in `batt status` matches the setting. Live. |
| 5 | — edge case: Sailing → green | WORKS | Charging disabled in sailing → green. Code. |
| 5 | — edge case: Heat Protection → orange | MISSING | Heat path returns before any LED write; LED keeps its previous colour (green at limit). Code. |
| 5 | — edge case: Stop Charging when Sleeping before limit → orange | MISSING | Pre-sleep handler disables charging; next loop shows green. Code. |
| 5 | — edge case: Stop Charging when App Closed before limit → orange | MISSING | Paused path skips LED update. Code. |
| 5 | — edge case: Top Up → green at 100 % | WORKS | `handleNoMaintain` hands LED to macOS (orange → green when full). Code. |
| 5 | — edge case: Calibration → green only when done and at limit | PARTIAL | Calibration path uses charging flag only (green during the discharge phases). Code. |
| 5 | — steady orange during Discharge | MISSING | No LED write while the helper owns the adapter (unless blink is on). Code. |
| 5 | — Blink Orange during Discharge | WORKS | `applyGardenLED` → `LEDErrorPermSlow` while `OwnsAdapter`. Code. |
| 5 | — Always Off | WORKS | `ControlMagSafeModeAlwaysOff`. Code. |
| 5 | — Off During Sleep | PARTIAL | `gardenBeforeSleep` turns it off but nothing turns it back on after wake when mode is "System". Code. |
| 5 | — MagSafe 2 behaviour (alternating during discharge) | NOT POSSIBLE ON THIS MAC | MagSafe 3 Mac; Intel MagSafe 2 Macs aren't supported by the helper build (arm64 only). |
| 6 | Disable Sleep until Charge Limit | WORKS | batt `preventSystemSleep` → `PreventSleepOnAC()` (PreventSystemSleep assertion) while charging, released at limit / on battery. Code. |
| 6 | — independent of Stop Charging when Sleeping | PARTIAL | UI is a 3-way picker, so both can't be on together. Code. |
| 6 | — Allow Display Sleep: Follow macOS / Never | PARTIAL | "Keep Display Awake while Sleep Disabled" toggle; only re-evaluated on each refresh (up to 60 s late). Code. |
| 6 | — Mute when display off and sleep disabled | PARTIAL | `SleepExtras`; observers exist but the "sleep disabled" input is only refreshed every poll. Code. |
| 6 | — Lock screen on lid close, plugged in, no external display | PARTIAL | Lid state polled every 15 s, so the lock can come up to 15 s late; doesn't check "plugged in". Code. |
| 7 | Discharge (adapter off while plugged, back on at target) | WORKS | Helper `DischargeTarget` + `smcDisableAdapter`. Code; live in earlier 3.0.1 run (`audit/charging-integration-3.0.1.json`). |
| 7 | — sleep disabled in clamshell mode during discharge | PARTIAL | Only when the user turns on "Allow Discharge with Lid Closed"; no automatic clamshell detection. Code. |
| 8 | Fast User Switching — re-apply my limit when switching to my account | PARTIAL | `sessionDidBecomeActive` → setLimit, but the setting is **off by default** (spec: on by default). Code. |
| 8 | — features only active for the logged-in user | MISSING | An inactive user's ChargeGarden keeps running schedules and refreshes. Code. |
| 8 | — other user doesn't run the app | WORKS (better) | Root helper keeps enforcing the last limit, so no charge to 100 %. Code. |
| 9 | Hardware Battery Percentage — menu bar item | PARTIAL | `metric("hardware")` shows "76.6%" (spec: whole %, `--` when unreadable; ChargeGarden shows "—"). Code. |
| 9 | — popover Specifications row | WORKS | `specificationFields` contains `hardware`. Code. |
| 9 | — features use the macOS % | WORKS | Helper `smc.GetBatteryCharge` reads IOKit `CurrentCharge` (macOS %). Code. |
| 10 | Heat Protection — Max. Temp | WORKS | `/garden heatEnabled,maxTemperature` (25–45 °C). Live: `heatEnabled: true, maxTemperature: 35`. |
| 10 | — 5-minute hysteresis both directions | WORKS | `heatDecision` (pure) + Go tests. Code. |
| 10 | — disabled during calibration | WORKS | Early return. Code. |
| 11 | Live Status Icons — 4 states as default icon style | PARTIAL | "status" style exists but maps *unplugged* to a pause icon and *plugged & discharging* is indistinguishable from discharge-in-progress; default style is "battery", not status. Code. |
| 12 | Low Power Mode — Always Off / Always On / Only on Battery / Only on Adapter | WORKS | Per-source pickers → helper `pmset -b/-c lowpowermode`. Equivalent combinations; wording differs. Code. |
| 12 | — popover Power Mode widget Full / Compact | WORKS | `PowerModeWidget` + `compactPowerMode`. Code. |
| 12 | — High Power Mode | NOT POSSIBLE ON THIS MAC | MacBook Air M4: `pmset -g cap` has no `highpowermode`. Live. |
| 13 | Menu bar — main icon styles incl. no icon | PARTIAL | Styles: none/leaf/status/battery/colored/"ios"; "Compact Battery" (ios) renders exactly like Battery → fake option. Code. |
| 13 | — Show Percentage | WORKS | Item `percentage`. Code. |
| 13 | — Low Power Mode Tint | WORKS | Yellow tint when LPM on for the current source. Code. |
| 13 | — Battery Health / Specs / Adapter / Status items | PARTIAL | All values exist; "Sailing" status item shows whenever sailing is configured, not only while sailing. Code. |
| 13 | — each item its own menu bar item | PARTIAL | All values are concatenated into one status item's title. Code. |
| 13 | — drag to reorder | WORKS | `MenuBarSettings` drag/drop. Code. |
| 13 | — click item to hide its icon | PARTIAL | Inverted: icons are off by default and a checkbox turns them on. Code. |
| 13 | — spacing 0–20 | PARTIAL | Inserts `spacing/2` space characters (0 and 1 look identical). Code. |
| 13 | — update interval 2–20 s | WORKS | Slider; timer uses it while UI visible; IOPS notifications otherwise. Code. |
| 13 | — right-click: Do Nothing / Start-Stop Charging / LPM On-Off / Like Left Click / Open Dashboard | PARTIAL | Has Like Left Click, Quick Actions, Top Up, Pause, Open Dashboard; missing Do Nothing, Start/Stop toggle, LPM toggle. Code. |
| 13 | — Reset | PARTIAL | Doesn't restore Low Power Mode Tint. Code. |
| 13 | — Clear All | MISSING | Code. |
| 13 | — "Don't Show" + no % → Dock icon **and Show on Startup** on | PARTIAL | Only the Dock icon is forced on. Code. |
| 14 | Popover — edit mode button | WORKS | "Edit layout" in popover/dashboard. Code. |
| 14 | — press and hold the bottom edge to enter edit mode | MISSING | Code. |
| 14 | — add widgets / graphs, remove, drag to reorder | PARTIAL | Works, but the popover shares the dashboard list and a preset disables editing entirely. Code. |
| 14 | — choose Specifications rows in edit mode | PARTIAL | Only in Settings → Popover. Code. |
| 14 | — graphs: Battery Level, Temperature, Power Consumption, Max Capacity, Cycle Count | WORKS | `TelemetryGraph` kinds. Code. |
| 14 | — Status widget (plain-words "what is happening") | MISSING | Code. |
| 14 | — presets Minimalist / Health Focused / Power User | PARTIAL | Exist with different contents from the spec; they lock the popover. Code. |
| 14 | — Show Percentage (popover) | MISSING | Code. |
| 14 | — Show on Startup | PARTIAL | Shows the dashboard window, not the popover. Code. |
| 15 | Power Flow — adapter → battery → Mac diagram | PARTIAL | Ribbon from adapter/battery to Mac; no explicit 4-case layout. Code. |
| 15 | — SoC / Display / USB / Other breakdown | PARTIAL | IOReport chip rows only; no Display/USB/Other split. Code. |
| 15 | — click Mac to show/hide details, stream-count badge | MISSING | Code. |
| 15 | — Dashboard bar with arrow to full diagram | MISSING | Code. |
| 15 | — streams < 1 W hidden | MISSING | Filter at 0.05 W. Code. |
| 16 | Sailing Mode — interval, examples 1–3 | WORKS | Helper `gardenSailing.hold` + Go tests. Live: 80/75 in `batt status`. |
| 16 | — off during Top Up / Calibration | WORKS | Top Up sets upper=100 (no maintain); calibration owns loop. Code. |
| 16 | — dashed sailing range on the slider | MISSING | Code. |
| 17 | Schedule — Set Charge Limit / Top Up / Start Calibration / Enable & Disable LPM | WORKS | `runDueSchedules` → `perform`. Code. |
| 17 | — Pause Charging = set limit to current % | PARTIAL | Uses a helper "paused" flag that is never released. Code. |
| 17 | — Discharge to (charges if target above current) | PARTIAL | Throws "Charge Limit Too High" instead of charging. Code. |
| 17 | — repeat Daily/Weekdays/Weekly(days)/Every 2 Weeks/Monthly(last day)/Yearly/Don't Repeat | WORKS | `ScheduledTask.next(after:)`. Code; untested. |
| 17 | — catch up on missed tasks | PARTIAL | Works, but saving a task whose start time is already past marks it missed immediately. Code. |
| 17 | — next run shown, templates, task history | WORKS | Code. |
| 18 | Shortcuts — Enable/Disable Low Power Mode | PARTIAL | One "Set Low Power Mode" intent with a policy parameter instead of Enable/Disable actions. Code. |
| 18 | — Enable/Disable High Power Mode | NOT POSSIBLE ON THIS MAC | No High Power Mode hardware. |
| 18 | — Get Battery Percentage / Charge Limit / Temperature | WORKS | Intents. Code. |
| 18 | — Get State (Charging, Pause, Sailing, Discharging, Topup, HeatProtect, Calibration, Exit) | PARTIAL | No "Exit"; plugged-in sailing guessed from config. Code. |
| 18 | — Pause Charging | PARTIAL | Same flag issue as schedule. Code. |
| 18 | — Set Charge Limit / Start Calibration / Start Discharge / Top Up | WORKS | Intents. Code. |
| 18 | — Set MagSafe LED Green / Orange / Orange blinking / Off | PARTIAL | Offers System / Indicate / Always Off only. Code. |
| 18 | — URL actions | PARTIAL | `chargegarden://action?name=` for actions only (no LED, no LPM toggle names from spec). Code. |
| 19 | Sleep Control — Prevent with 30 min / 1 h / 3 h / ∞ / custom | PARTIAL | Widget has one "Prevent" button using a Settings duration. Code. |
| 19 | — "Preventing Sleep" + remaining time, Stop | PARTIAL | No remaining time. Code. |
| 19 | — Re-enable Sleep at % (5–95, default 20) | WORKS | Helper `ManualThreshold` + app check. Code. |
| 19 | — Re-enable when unplugged (default off), can't start on battery | PARTIAL | Works, but defaults to on. Code. |
| 20 | Stop Charging when App Closed | **BROKEN** | `applicationShouldTerminate` pauses charging, and nothing un-pauses on the next launch, so charging stays paused indefinitely after a quit/relaunch. Code. |
| 21 | Stop Charging when Sleeping — example 1 (at limit) | WORKS | batt `disableChargingPreSleep`. Live: setting on in `batt status`. |
| 21 | — example 2 (mid-charge, resumes after wake) | WORKS | Pre-sleep disable, post-wake loop re-enables below lower limit. Code. |
| 22 | Top Up — 100 % once, hold while plugged, off on unplug, old limit back | WORKS | Helper `topup` + unplug restore in `applyGardenCare`. Code + Go tests. |
| — | Helper log level | PARTIAL | LaunchDaemon runs `--log-level=debug`, `/tmp/batt.log` never rotated (157 KB now). Live. |

Baseline counts (sub-option rows): WORKS 46 · PARTIAL 39 · MISSING 14 · NOT POSSIBLE 3 · BROKEN 1.

---

## Part B — Current status (14 Nov 2026 22:10, app 3.2.2; row 13/15 updated 17 Nov 2026, app 3.2.3; version re-checked 19 Nov 2026, app 3.2.7)

**Read this first.** The app (3.2.2) is installed and running. The root helper that is *running* is still
the old one (`0.8.0-chargegarden.3.2`, garden v3): installing the new helper (`…chargegarden.4.3`, garden v4,
bundled inside the app) needs an administrator password, which was not available during this run. Every row
that depends on helper v4 is marked **NEEDS HELPER UPDATE**: the code is built and unit-tested, but it is not
doing anything on this Mac yet. One click fixes all of them: Dashboard → *Update helper…* → password.

Evidence words: *Live* = observed on this Mac; *Unit* = automated check (see AGENTS.md for the
current Swift and Go case counts); *Code* = implemented, read, not exercised. Historical live runs
are recorded in `.agents/board.md` and `audit/`; this table records feature coverage, not a single night's run.
Layout was reviewed from offscreen renders (Part C2); interactions (hover, drag, press-and-hold) were not seen.

| # | Feature / sub-option | Now | Evidence |
|---|---|---|---|
| 1 | Apps Using Significant Energy — dashboard + popover widget | WORKS | Helper `powermetrics` sampler → `EnergyWidget`. Live in the 3.0.1 run (138 rows); sampler only runs while the widget is on screen. Not re-watched on screen tonight. |
| 1 | — Low / Medium / High | WORKS | Thresholds 5 / 20 / 100 energy impact, helpers grouped under their app, averaged. Unit (7 checks). |
| 1 | — Include Background Processes | WORKS | Unit. |
| 1 | — Quit on hover | WORKS | Hover shows Quit, acts at once, never offered for background services. Unit for the rule; hover itself unseen. |
| 2 | Automatic Discharge (all four rows) | WORKS | Go `TestGardenAutomaticDischarge`, `TestGardenCalibrationTakesPriority`. Not run live tonight (charger was unplugged for most of the run, battery ≤ 71 %). |
| 3 | Calibration — 4 phases, pause/resume/cancel, heat paused, After macOS Calibration, lock, schedule templates | WORKS | Go `TestCalibrationWaitsForRealFullCharge`, `TestPausedCalibrationRetainsControl`, `TestCalibrationResumeRestoresCharging`, `TestCalibrationErrorRestoresAdapterAndTarget`, `TestMacOSOverrideRejectsModeChange`. **Never run for real** (safety rule) → owner checklist. |
| 3 | — Calibration widget appears by itself in the popover | WORKS | Unit "Calibration widget appears only while calibrating". |
| 4 | Charge Limiter | WORKS | **Live**: `chargegarden://action?name=setLimit&target=78` → `batt status` "Upper limit: 78%", lower 73; back to 80 → 80/75. |
| 5 | MagSafe LED — Indicate Charge Limit and every edge-case row (sailing, heat, sleep pause, app-closed pause, Top Up, calibration, steady orange in discharge, blink, Always Off, Off During Sleep + back on after wake) | NEEDS HELPER UPDATE | Go `TestGardenLEDDecisionSpecTables` (27 cases, one per spec row). Running helper v3 only does the old green/orange. The setting itself is currently **off** on this Mac (`controlMagSafeLED: disabled`), which is why `batt status` shows ✘ — that was never a bug. |
| 5 | — MagSafe 2 behaviour | NOT POSSIBLE ON THIS MAC | MagSafe 3 Mac, arm64-only helper. |
| 6 | Disable Sleep until Charge Limit | WORKS | Upstream batt assertion; Go `TestDisablingChargeSleepPreventionReleasesAssertion`. Not watched live tonight. |
| 6 | — independent of Stop Charging when Sleeping | WORKS | Two toggles. Code. |
| 6 | — Display sleep Follow macOS / Never; mute; lock on lid close | WORKS | Event-driven (IOKit clamshell + display notifications). Unit (5 checks) for the rules; the physical lid/display part is on the owner checklist. |
| 7 | Discharge | WORKS | Go tests; **Live in the 3.0.1 run** (`audit/charging-integration-3.0.1.json`), not repeated tonight: unplugged / below 72 %. |
| 7 | — sleep disabled in clamshell mode during discharge | NEEDS HELPER UPDATE | Go `TestDischargeKeepsAwake`; app reports the external display to helper v4. |
| 8 | Fast User Switching — re-apply my limit (on by default), schedules wait while inactive | WORKS | Unit (5 checks). Real user switch → owner checklist. |
| 8 | — other user doesn't run the app | WORKS | Root helper keeps the last limit. Code. |
| 9 | Hardware Battery Percentage — menu bar item (whole %, `--`), popover row, features use macOS % | WORKS | Unit "Hardware percentage: whole percent, -- when unreadable". |
| 10 | Heat Protection — Max. Temp + 5-minute hysteresis | WORKS | **Live**: threshold 25 °C at 30.7 °C → `heatHeld: true`, current 1261 mA → 0 mA within 15 s; threshold back to 35 °C → released exactly after the 5-minute window (21:48:27 → 21:53:59). Go `TestGardenHeatHysteresis`. |
| 10 | — disabled during Calibration | WORKS | Go `TestGardenCalibrationTakesPriority`. |
| 11 | Live Status Icons — four states (+ heat / Top Up / calibration badges), default style | WORKS | Unit (5 state checks). Default for new installs; **this Mac keeps its saved "Leaf" style** — pick *Live Status* in Settings → Menu Bar to see it. Glyphs unseen. |
| 12 | Low Power Mode — Always Off / Always On / Only on Battery / Only on Power Adapter | WORKS | **Live**: `lowPowerOn` → `pmset -g custom` both sources 1; `lowPowerOff` → both 0; restored to battery 1 / AC 0 (what it was). Unit for the four-choice mapping. |
| 12 | — popover widget Full / Compact | WORKS | Code. |
| 12 | — High Power Mode | NOT POSSIBLE ON THIS MAC | MacBook Air M4; actions refuse with a clear message (Unit). |
| 13 | Menu bar — icon styles incl. none, Show Percentage, LPM tint, Health/Specs/Adapter/Status items, reorder, hide icon per item, spacing 0–20 pt, interval 2–20 s, right-click choices, Reset, Clear All, Don't Show rule | WORKS | Unit (6 checks) + Code. The fake "Compact Battery" style is gone. |
| 13 | — each value as its own menu bar item | WORKS (opt-in) | Settings → Menu Bar → Fine-tune → *Separate Menu Bar Items* (3.2.3, off by default). Each value except the percentage gets its own status item with an autosave name, so it can be ⌘-dragged and stays put after a relaunch. Changing the list in Settings lines the items up in list order again. Status-only items hide while inactive. Unit (12 parity checks for the split, position rules, default and the ⌘-drag-removal policy). **Not seen on screen**: no Screen Recording/AX access, and this Mac's menu bar shows only the percentage, so owner check 11b. The shared item stays the default because it redraws the least. |
| 14 | Popover — edit mode (button + press-and-hold bottom edge), add/remove/drag, Specifications row picker, five graphs, Status widget, three presets, Show Percentage, Show on Startup | WORKS | Unit (6 checks: presets match the spec, every catalog entry renders a real widget). Gestures and drag unseen → owner checklist. |
| 15 | Power Flow — four-case diagram, click Mac for breakdown, stream badge, < 1 W hidden, dashboard bar | WORKS | Unit (7 checks). |
| 15 | — SoC / Display / USB / Other | PARTIAL | SoC (IOReport) and Other are real. **Display and USB rows only appear if macOS reports them; this Mac reports neither**, so here the breakdown is SoC + Other. No data source found. Re-checked 17 Nov 21:20 (read-only): IOReport `backlight report` gives the backlight current in µA, but no LED voltage is exposed, so watts would be a guess. `Energy Model` `DISP`/`DISPEXT` is the display engine inside the SoC. No USB port reports power out. See `docs/LIVE_TESTS.md` re-check session. |
| 16 | Sailing Mode — interval, examples, off during Top Up/Calibration, dashed range on the slider | WORKS | Live: 80/75 in `batt status`; Go `TestSailingRangeAndReconnection`; Unit (5 checks). Dashed line unseen. |
| 17 | Schedule — all actions, repeats, catch-up, history | WORKS | Unit (schedule checks in `Checks.swift` + 6 parity checks). No real task was left to fire tonight. |
| 18 | Shortcuts — 17 actions exported (Top Up, Pause Charging, Set Charge Limit, Start Calibration, Start Discharge, Get State / Percentage / Temperature / Charge Limit, Enable/Disable Low Power Mode, …) | WORKS (not opened in Shortcuts) | Metadata lists all 17. **Live**: the system App Intents daemon logs `Registering "local.chargegarden.app" in the metadata store` and `✓ Completed indexing transaction for local.chargegarden.app` at every install, so the actions are registered with macOS. The logic behind each is the `perform` path tested live via URLs. The in-app connection errors at launch concern Siri phrase updates only. Not opened in the Shortcuts app itself → owner checklist. |
| 18 | — Set MagSafe LED Green / Orange / Orange blinking / Off | NEEDS HELPER UPDATE | Refuses with "needs the updated helper" on v3 (Unit). |
| 18 | — Enable/Disable High Power Mode | NOT POSSIBLE ON THIS MAC | |
| 18 | — URL actions | WORKS | **Live**: setLimit, stopCharging, resume, topUp, lowPowerOn/Off all changed real state (see rows 4, 12, 20, 22). |
| 19 | Sleep Control — durations, remaining time, Stop, re-enable at %, re-enable when unplugged | WORKS | **Live**: helper `/garden/sleep` on → `pmset -g` `SleepDisabled 1`; off → `0`. Go `TestManualSleepEscapeConditions`. Default for "when unplugged" is now off; **this Mac keeps its saved "on"**. |
| 20 | Stop Charging when App Closed | WORKS | Was BROKEN (stayed paused forever). Unit (5 checks). **Live** for the pause itself: 1675 mA → 0 mA within 60 s, resume → 1261 mA. The quit/relaunch path was not exercised live (setting is off on this Mac) → owner checklist. |
| 21 | Stop Charging when Sleeping — example 1 | WORKS | Setting on in `batt status`. Real sleep → owner checklist. |
| 21 | — example 2 (resume after wake) | NEEDS HELPER UPDATE | Explicit resume added in helper v4; v3 relies on the next loop. |
| 22 | Top Up | WORKS | **Live**: `topUp` → limit 100, status "Top Up · hold at 100% until unplugged", `restoreLimit 80`; cancel → `Upper limit: 80%`. Unplug-restore: Go `TestGardenTopUpHoldsUntilUnplugged`; physical unplug → owner checklist. |
| — | Helper log level info by default, debug toggle, log rotation at 2 MB | NEEDS HELPER UPDATE | Go `TestRotateLogFile`, `TestApplyGardenLogLevel`. Running daemon is still `--log-level=debug`, `/tmp/batt.log` 158 KB unrotated. |

### Still not right (honest list)

1. **Helper v4 is not installed.** MagSafe LED rules, LED shortcut, clamshell discharge, resume-after-wake and info-level rotated logs are all waiting on it.
2. **Shortcuts app not opened by hand** (macOS confirms the 17 actions are registered); Apple-framework error lines remain at launch.
3. ~~Menu bar values share one status item~~ (row 13). Fixed in 3.2.3 as an opt-in setting, not yet seen on screen.
4. **Power Flow has no Display / USB numbers on this Mac** (row 15).
5. **Interaction was not seen.** Layout, icons and the popover were reviewed from offscreen renders (`docs/snapshots/`); hover, drag, press-and-hold and the real menu bar were not.
6. Discharge and Automatic Discharge were not re-run live tonight; the last live discharge evidence is from 4 Nov.

---

## Part C — Performance (14 Nov 2026, popover and dashboard closed)

| Measure | Before (3.1.1, 20:56) | First pass (22:05) | Now (3.2.0, 22:35–22:45) | Target | Met |
|---|---|---|---|---|---|
| App idle CPU | 0.06 s / 120 s = 0.05 % | 0.30 % | 0.11 s / 120 s = 0.09 %; 0.36 s / 600 s = 0.06 % | < 0.5 % | yes |
| Helper idle CPU | 0.06 % | 0.07 % | 0.45 s / 600 s = 0.08 % | near 0 | yes |
| App memory footprint | 67 MB | 71 MB | **59 MB** after popover close (Dashboard created lazily on open and torn down on close; 84 MB while Dashboard open) | < ~80 MB, no growth | yes |
| Popover: click → view built and handed to macOS | ~165 ms | ~50 ms (but the hidden view kept re-rendering) | **79.5–104.1 ms** (1st click **88.7 ms**) | < 150 ms | yes |
| Popover: click → macOS open animation finished | ~700 ms | ~560 ms | ~650–690 ms with the animation on (this Mac's setting); 30–65 ms measured with it off in the first pass | < 150 ms | **only with the animation off** |
| Memory after 10 URL/Shortcut actions | ~200 MB (a hidden dashboard window per action) | fixed | 0 extra windows | — | fixed |
| Build warnings | 0 | 0 | 0 | 0 | yes |
| Errors in `log show` for ChargeGarden | — | — | 0 from ChargeGarden's code; ~14 lines per launch from Apple frameworks (App Intents in-process connection, Siri eligibility, ViewBridge) | 0 | **no** — these need a real Developer ID signature, not code changes |

What changed between the first pass and now: the first-pass 0.30 % came from keeping the closed popover's view
alive inside its hidden window, where SwiftUI kept re-rendering it (the energy list alone was 12 of 40 s samples).
The view is now built once, prewarmed at 440×720, kept, and taken out of the window while the popover is closed.
In addition, `WindowGroup("ChargeGarden")` was replaced with an on-demand `DashboardWindowController` that creates the
Dashboard window lazily and tears down its `NSHostingController` on close; `popoverShown` and `details` no longer trigger
whole-tree `@Published` invalidations; `BatteryModel.refresh()` reuses `/garden/power` instead of spawning `pmset -g custom`;
menu bar metric symbols and `EnergyUsage` app icons are cached; and the Go daemon caches `pmset -g cap` and compiled regexes.

Raw files: `docs/perf/before-idle-120s.txt`, `after-idle-600s.txt` (first pass), `after2-idle-600s.txt` (now).
Tools: `scripts/measure-popover.sh` (uses `chargegarden://popover?state=open|closed`), `scripts/sample-summary.py`.

Not measured: dashboard page-switch time. Helper log level / rotation: done in helper v4, **not active** until the helper is updated.

## Part C2 — What the UI looks like

`ChargeGarden --snapshots <dir>` renders every dashboard page, the popover (normal and edit mode), onboarding and the live
status icons to PNG without showing anything on screen. The current set is in `docs/snapshots/` (31 files: 12 pages in light and dark, popover and edit mode in both themes, onboarding in both themes, and the status-icon sheet).
I looked at all the main ones: popover, popover edit mode, status icons, Dashboard, Charge Control, Menu Bar,
Sleep Behavior, Energy Use, Schedule, General. Found and fixed: graph headlines showed "664.0 Cycles" / "62.0 %";
menu bar slider labels touched their sliders. Everything else rendered as intended with live data (Power Flow
32.4 W → +16.4 W battery / 16.7 W Mac; energy list with three real apps; sailing range dashed under the slider).
Snapshots can't show hover, drag, press-and-hold or the real menu bar, so those stay on the checklist.

**Seen in the snapshot and worth knowing:** macOS's own Charge Limit (System Settings → Battery → Charging) is
set to 80 %. ChargeGarden shows a warning for it: with that setting, **Top Up and Calibration stop at 80 %**
on this Mac. I did not change it (it is yours to change).

## Part D — Needs owner

1. **Update the helper (blocks five rows).** Open the Dashboard → *Update helper…* → enter your password. Then run
   `"/Library/Application Support/ChargeGarden/batt" version` → expect Daemon `0.8.0-chargegarden.4.3`, and
   `batt status` → Upper limit 80 %. `ps aux | grep "batt daemon"` should no longer show `--log-level=debug`.
2. **Shortcuts app.** Open Shortcuts → new shortcut → search "ChargeGarden". Expect 17 actions. Run *Get Charge Limit* → 80.
2b. **macOS Charge Limit.** System Settings → Battery → Charging is set to 80 %. Raise it to 100 % if you want Top Up and Calibration to go past 80 %.
3. **MagSafe LED** (after step 1; Settings → MagSafe LED → Indicate Charge Limit on). At 80 % and plugged in: green within 30 s. Below 75 %: orange. Start Discharge: steady orange, or blinking orange with Blink on. Always Off: dark within 30 s.
4. **Top Up unplug.** Plugged in, press Top Up, then pull the cable. Within 30 s `batt status` shows Upper limit 80 %.
5. **Discharge.** Plugged in above 75 %, set limit 5 % under the current level and press Discharge. Within 60 s `pmset -g batt` says "Battery Power" with the cable still in; it stops at the target and returns to "AC Power". With an external display and the lid closed (after step 1) the Mac must stay awake until it finishes.
6. **Stop Charging when Sleeping.** Plugged in below the limit, close the lid for 5 minutes, open it: the percentage has not risen, and charging resumes within 2 minutes.
7. **Stop Charging when App Closed.** Turn the setting on, quit ChargeGarden while charging: current drops to 0 within 60 s (`ioreg -rn AppleSmartBattery | grep '"Amperage"'`). Relaunch: charging resumes within 60 s.
8. **Lock on lid close / mute / display sleep.** With Disable Sleep until Charge Limit and the three advanced options on, plugged in, no external display: close the lid → screen is locked when reopened; let the display sleep → sound is muted, and unmuted on wake.
9. **Fast User Switching.** Switch to another macOS user and back: `batt status` shows your limit within 10 s of coming back.
10. **Full Calibration.** Start it when you can leave the Mac plugged in for several hours: expect charge to 100 % → discharge to 10 % with the cable in → charge to 100 % → back to 80 %. Never run by me.
11b. **Separate menu bar items** (3.2.3). Settings → Menu Bar: add Temperature and Power, then turn on Fine-tune → *Separate Menu Bar Items*. Expect two new items left of the leaf, reading Temperature then Power. ⌘-drag one elsewhere, quit and relaunch ChargeGarden: it stays where you put it. Turn the setting off and both values return beside the icon.
11. **Try the interactions.** Live Status icon style (Settings → Menu Bar → Main Icon Style), popover edit mode by holding the bottom edge, dragging widgets, hover-Quit in the energy list. Static layout is in `docs/snapshots/`.
