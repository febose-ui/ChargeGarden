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

## Part B — Current status

Updated as fixes land; see the end of this file.
