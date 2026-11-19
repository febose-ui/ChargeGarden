# ChargeGarden 3.2.7 feature coverage

Objective: independently implement equivalent battery-care capabilities, following the user’s clarification; preserve ChargeGarden’s own identity rather than pursue literal visual or commercial-service replication.

Reference: installed AlDente **1.40.1**, checked against its public [feature descriptions](https://apphousekitchen.com/aldente-overview/features/), shipped interface resources, and the accessible running interface. The source evidence and 817-string settings inventory are in `audit/`. Presence in an interface is distinct from observing its locked Pro behavior. This document records implementation coverage, not certification of identical behavior on every supported Mac.

| Reference feature | ChargeGarden 3 implementation |
|---|---|
| Charge limiter | Slider, editable percentage and 20–100% target, with an optional below-80% gate. |
| Discharge | Helper disconnects adapter power to the target, then restores it. |
| Automatic discharge | Persistent helper policy; manual Discharge button is hidden while enabled. |
| Clamshell discharge | Optional system sleep suppression with a persisted snapshot of the original sleep policy; restores that snapshot when discharge ends/cancels or the helper exits. |
| Sailing | Starts a charging session at the lower boundary, charges to the upper target, pauses after reconnecting inside the sailing range, and bypasses sailing below 20%. |
| Heat protection | Adjustable threshold; five-minute cooling hold and minimum five-minute resumed-charge window. Sensor failure pauses charging. Calibration takes priority. |
| Top Up | Holds at 100% until the power adapter is unplugged, then restores the saved target, matching the installed 1.40.1 help text. |
| Calibration | Initial full charge → discharge to threshold → full recharge → discharge to original target → restore settings. Both full-charge phases require saturation, not only rounded 100%. Default threshold is 10%, with no fixed hold; legacy custom holds remain supported by the helper. |
| macOS calibration | Observes the system ChargingOverride field when available, yields charging control, blocks interruptions, and exposes discharge/continue choices afterward. Uses a private macOS API and is version-dependent. |
| Sleep behavior | Continue, stop charging before sleep, or prevent system sleep until target where supported. |
| Manual sleep | Helper-owned session with a configurable battery cutoff, expiry, and re-enable-on-unplug. Original sleep policy is restored; quit requests end the manual session. |
| Advanced sleep | Keep display awake, mute while the display sleeps, restore the prior mute state, and lock on lid-close during sleep prevention. Audio/lock options require the GUI to run; screen locking uses a version-dependent private macOS symbol. |
| Stop charging on app close | Optional normal-quit charging pause. Forced termination cannot execute the GUI quit hook. |
| MagSafe | System, charge-limit indication, always-off, blink during discharge, and off during sleep where supported. |
| Low/High Power Mode | Per-source Automatic/Low/High selections. High Power Mode is capability-gated. Four-way Always/Never/Battery/Adapter policies are available through Shortcuts. |
| Significant energy usage | Measured process energy impact from the macOS `powermetrics` sampler, rather than the earlier CPU-percentage approximation. Thresholds, optional background processes and graceful app quit. The sampling window/aggregation can differ from AlDente's implementation. |
| Scheduling | Set limit, top-up, pause/resume, discharge, calibration and low/high power actions; once/daily/weekdays/selected weekly days/fortnightly/monthly/yearly; next-run display, catch-up, edit/delete/history, monthly and biweekly templates. |
| Shortcuts | All 12 individual actions in the shipped reference definition, plus a generic Control Battery action. Native metadata is extracted into the bundle. |
| Menu bar | Live status/battery/leaf/colored/compact styles, hide icon, ordered metric catalog, optional item icons, spacing, update interval, low-power tint and right-click action/quick menu. Artwork remains ChargeGarden's. |
| Hardware percentage | Separate raw-capacity reading alongside macOS percentage. |
| Dashboard | Battery/electrical/health/adapter specifications, configurable specification fields, level/cycles/temperature/power/maximum-capacity graphs and persisted 24-hour history. |
| Power flow | Live adapter/system/battery readings and proportional ribbons. Battery-only runtime estimates support current consumption or 15-minute/1-hour averages. Missing readings stay unavailable. |
| Popover | Native menu-bar popover, optional animation, widget add/hide and drag-to-reorder, configurable graph window, compact mode and full/compact energy widget. |
| Appearance | Dock visibility, light/dark/system, accent, Fahrenheit, transparency option, window-layout restoration, startup visibility and background dashboard updates. |
| User switching/login | System-wide helper, optional per-account saved limit on session activation, native login-item registration. |
| Longevity profile | One-click 50% target, 5% sailing, 35 °C heat protection, Low Power Mode on both sources and normal sleep. No forced discharge. Snapshots and restores hardware settings if an operation or preference save fails; verifies all settings before persisting. |
| Full-charge record | Persists observed saturation events, with an explicit “observed” label; no unknown historical date is fabricated. Adapter firmware is displayed separately from cable firmware. |
| Local support tools | Settings backup/restore, debug export and helper install/update, with source and licenses bundled. |

## Latest audit fixes

Version 3.0.1 uses physical adapter presence for discharge/top-up and manual-sleep policies, restores sleep/adapter state after unplug, keeps paused calibration in control, restores charging on resume and restores the saved target/adapter on calibration errors. Charge-target changes now use one helper transaction with validation and configuration rollback. Ending Top Up with a different target preserves the original sailing width. The individual Start Discharge shortcut uses the current target and validates its preconditions; Get State returns reference-style mode names. Helper setup waits for readiness and preserves useful error messages. Mock SMC controllers use fixture battery levels rather than live host telemetry.

## Verified (current build — 3.2.7, 19 Nov 2026)

- **236 native checks**, including separate menu bar item layout (⌘-drag removal now respected), migration, telemetry units, runtime estimates, schedules, URL actions and their confirmation gate, profile verification/rollback (sleep-flag drift included), saturation milestones, backend failure handling, widget order, the Health Gauge, honest adapter/sailing-band values and the full Battery Insights math (exposure, sessions, trends, planner, CSV, daily record).
- **131 backend results** (127 tests + 4 package results) across daemon, client, config and SMC packages, plus the `cmd/batt` uninstall tests, including charge saturation, sailing, top-up holding until unplugged, heat timing, manual sleep escape conditions, energy plist parsing, validated power commands, clamped corrupt config limits, clamped disable-window sailing deltas, a read-only `schedule show` endpoint, firmware-mode sailing-disabled limits, scheduler postpone/wake correctness and calibration post-hold adapter recovery.
- `go test -race` on daemon/config/client passes. `go vet ./...` is clean.
- App Intents export contains **13 discoverable actions**: the reference's 12 individual actions plus Control Battery. They call the model directly and are never subject to the URL-confirmation gate.
- The full UI was rendered offscreen in light and dark into `docs/snapshots/` (31 images: every page, popover, onboarding and status icons) and reviewed. Hover, drag and press-and-hold interactions cannot be captured offscreen and remain manual checks.
- Idle app CPU is ~0.07% attributable to ChargeGarden over a 600 s sample, footprint stays flat at ~63–64 MB, and popover `show() returned` is ~60–95 ms. See `.agents/board.md` for the measurement detail.

Earlier 3.0.1/3.1.1 live-hardware results below are historical evidence, not claims about the current build.

## Live hardware verification (3.0.1 baseline)

The helper is installed on this Mac. **13 live checks passed** using `scripts/check-charging-integration.py --exercise-hardware`: pause, sustained discharge, Top Up during discharge, actual positive charging current, calibration start/pause/resume/cancel, heat hold/release, manual sleep prevention/restoration, and adapter Low Power Mode/restoration. The energy sampler returned 138 measured process rows. Evidence is in `audit/charging-integration-3.0.1.json`.

macOS had a separate 80% charge ceiling. It was set to 100% (Optimized Battery Charging was already off), and the user physically reconnected the charger. That test restored ChargeGarden’s **80% target**; the newer longevity profile below now sets it to **50%**. Original sailing, sleep and power-mode settings were restored. The original AlDente remains quit to prevent competing controllers.

## Still requires longer hardware validation

For a fresh installation, quit other charging controllers and complete ChargeGarden’s administrator setup. Set macOS’s separate charge limit to 100% and disable Optimized Battery Charging so it does not block Top Up or Calibration.

Complete calibration cycles, physical unplug policy release, closed-lid behavior, reboot recovery, actual MagSafe lights, muted-audio restoration and screen locking have not been exercised on this Mac. Automated regression checks use fake transports; the separate live suite performs real hardware and system-policy changes. High Power Mode cannot be exercised on Macs that do not support it. Private macOS API behavior can change.

Schedules and graphical/audio/lock controls require ChargeGarden to run; helper policies continue independently. There is no claim of Intel/older-macOS parity: this build targets Apple Silicon with macOS 15+.

## Boundaries of a 1:1 claim

ChargeGarden is an independent implementation. Its branding, private energy sampling/aggregation and some UI details differ. AppHouseKitchen's licensing/billing, premium email support, analytics service and automatic-update infrastructure are not cloned. New backend versions require rebuilding/installing this app, rather than following the vendor's update feed. These boundaries and the unverified hardware paths mean **complete 1:1 parity is not yet established**.

Reference diagnostics still not matched exactly: historical full-charge dates from before ChargeGarden was monitoring, and MagSafe cable firmware. ChargeGarden now records observed saturation events and reads genuine power-adapter firmware; these are not misrepresented as historical records or MagSafe cable firmware.

## Longevity update (3.1.0)

Added a longevity profile and regression checks for rollback on command failure and failed settings persistence; observed full-charge records survive restarts and reject rounded 100% while still charging. Fixed disabled charging sleep prevention retaining its IOPM assertion; assertion lifecycle is synchronized and failed releases remain retryable. The profile uses a conservative 50% target for desk use, lets the battery fall naturally, keeps forced discharge off, and enables Low Power Mode. This is a practical preference, not a scientifically established universal optimum or a repair for worn cells. Apple’s approximately 50% advice applies specifically to storage; its heat guidance and Low Power Mode documentation support avoiding heat and unnecessary energy use.

Sources: [Apple battery guidance](https://www.apple.com/batteries/maximizing-performance/), [Apple Power Modes](https://support.apple.com/en-us/101613), [AlDente’s feature discussion](https://apphousekitchen.com/aldente-overview/features/). No automatic deep-discharge/calibration schedule was added for longevity.

The 3.1.0 longevity profile is installed and active on this Mac. **14 live profile checks passed**, including the matching helper build, target/sailing/heat/power/sleep settings, saved preferences, visible charge controls and actual charging stopped above the new target. The cable remains powered; forced discharge and calibration are off. Live evidence: `audit/longevity-live-3.1.0.json`. The battery was 81% when applied and will fall toward the new range through normal use. Native/backend/race results are 60/94/passed. MagSafe cable firmware analysis was blocked by macOS Automation permission to Hopper; no permissions were changed and no firmware value was invented.

## Pro feature audit update (3.1.1)

Audited the official feature inventory and the installed app on 2026-11-05. Fixed missing main-widget Pause/Resume and Stop Discharge controls (Stop also disables automatic discharge atomically); Energy Use now always displays its power controls even with compact widgets enabled. Heat and sailing editors follow newly received helper readings rather than retaining startup defaults. Added an AlDente conflict warning and searchable All Features navigation with hardware/helper availability.

Verified: **60 native checks**, **8 read-only helper endpoint checks**, **13 exported Shortcuts**, installed signature, and native UI navigation/search plus compact-mode settings visibility (preference restored). ChargeGarden 3.1.1 is installed and running. Backend source/binary unchanged; backend tests were not rerun. Current saved/live limit is 80%, heat threshold35°C, sailing5%; the earlier 50% profile was subsequently changed and was not reapplied. AlDente was quit.

This Mac reports High Power Mode unsupported. No charger was connected, so charging transitions were not retested. Long calibration/lid/reboot/MagSafe/audio/lock checks and historical full-charge/cable-firmware gaps remain as documented above. No complete parity claim. Evidence: `audit/pro-audit-3.1.1.json`.

## Power Flow chip breakdown and efficiency pass (3.1.1 build, 2026-11-13)

Matches the Power Flow additions in AlDente 1.38 (SoC, display power readings) as far as this Mac exposes them. Power Flow now lists average chip power by block — CPU, GPU, Neural Engine, memory, display engine, media engines and other chip — from Apple silicon's IOReport "Energy Model" counters (`NativeApp/SoCPower.swift`; private, run-time-resolved framework, no administrator rights), plus charger conversion loss from the battery's `AdapterEfficiencyLoss` telemetry. Only top-level IOReport blocks are summed, so per-core/SRAM sub-channels are not double-counted. "Display engine" is the display pipeline, not panel backlight; no USB power reading was found on this M4/macOS 26.6.1, so none is shown. Sampling runs only while the Power Flow card is on screen.

Verified: **63 native checks** (adds chip-channel mapping, conversion-loss gating and a live plausibility check). Live reading on this Mac: chip ≈0.9 W within 14.5 W system load; conversion loss 0.83 W while charging. MagSafe 3 cable firmware remains unmatched (no data source found).

The same build removes the app's battery drain: helper requests go over the Unix socket in-process instead of spawning curl, polling is visibility-aware (10 s default on screen, 60 s otherwise, instant IOKit notifications for percent/plug), `powermetrics` runs only while its widget is visible, hidden windows are not re-rendered, and telemetry history is thinned beyond one hour. Measured app CPU: 5.75 s per 2 min before, 0.05–0.43 s per 3 min after. Details are in `.agents/board.md`.

## AlDente parity gaps closed (3.1.1 build, 2026-11-14)

Checked against all 817 AlDente 1.40.1 interface strings in `audit/reference-inventory.json`, not only the public feature page. Added in `NativeApp/Guidance.swift` (wired into Model, Widgets, ReferenceLayout, SettingsViews, App):

- **macOS Charge Limit / Optimized Charging detection** — reads powerd's active policies from `/Library/Preferences/com.apple.powerd.charging.plist` (world-readable, current boot only). Shown in Charge Control and onboarding; a banner appears when macOS's cap is below the ChargeGarden limit, Top Up or Calibration. Optimized Battery Charging is only visible while it is actively holding the battery.
- **"Your Mac charged above the limit"** notice shortly after launch (≥2 points over the limit, not during Top Up/calibration), with a Discharge button and a notification.
- **"Reconnect your charging cable"** banner and one notification per episode while macOS forced calibration charges past the limit.
- **Blocked-action notifications** (macOS notifications, toggle in General): Top Up / Discharge / Calibration Not Possible while unplugged, Top Up during calibration, Charge Limit Too High for Discharge, Prevent Sleep while unplugged with "Re-enable Sleep when Unplugged". Also "Helper Installed".
- **Onboarding + Quick Setup Survey** — welcome, helper install, macOS charging check, usage (Mostly Home 60% / A Bit of Both 75% / On the Go 90%, sailing and 35 °C heat protection), popover style, summary with Apply. Existing settings files skip it; rerun from General → Setup.
- **Reset Settings** (confirmation, backup to `state.json.before-reset`, optional Show Onboarding After Reset). Keeps the charge limit, schedules and history; helper-side settings are not changed.
- **Clear Task History** with confirmation.
- **Popover presets**: Same as Dashboard, Minimalist, Health Focused, Power User (popover only).

Closed since: **in-app helper removal** now exists under General → Setup (confirmation, keeps config by default, optional "also delete helper settings"), and the helper's `uninstall` command gained an opt-in `--also-remove-config` flag. **Stop charging while powered off is not implementable on this Apple-silicon target**: no software runs when the Mac is off and the firmware resets the limit, so the battery can charge to 100% until macOS boots and ChargeGarden reapplies the saved limit. (Apple silicon cannot keep the limit in hardware while off; Intel Macs can.) This is stated plainly in the UI rather than faked.

Still unmatched: Power Flow USB reading and MagSafe 3 cable firmware (no data source on this Mac), "Autocooker" (meaning unknown). Helper v4 is built and unit-tested but still requires the owner's administrator password to install.

## Battery Insights (3.2.6, 19 Nov 2026)

A new **Insights** page (sidebar → Battery Care) built from data the app already records, plus one small new per-day row it starts collecting now. Nothing is invented — "not enough data yet" is a displayed state, not a guess.

- **Charging Today** — time plugged in, on battery, and at or above the limit (the exposure that actually ages cells), the average level, and how much wall-clock the numbers cover: recording gaps are excluded, not assumed. Below it, the day's charging sessions with duration, gained % and average charge watts; a session still open shows "–now". Legacy samples without the new plugged flag infer plug state from charge power, and 0 W stays unknown.
- **Battery Health Trend** — a per-day record of max capacity, health and cycles (`daily-stats.json`, one row per day, two years kept) with a capacity chart, a decline-based estimate of when the battery reaches 80% of design, and a cycle-rate projection of the next 100-cycle milestone. Both refuse to extrapolate on a short (<14/21 days) or flat record and say so.
- **Charge Before…** — pick a deadline within 48 h; using the charge rate measured from the last 3 hours of real charging (watts → %/hour via live capacity and voltage), it computes when a one-shot Top Up must start to reach 100% by then (20-minute safety margin) and schedules it through the existing one-shot schedule system. A deadline that even starting now would miss is scheduled immediately and says so; without a measured rate it asks you to plug in first. The Top Up holds 100% until you unplug, then your limit returns.
- **Export** — the last day of telemetry and the daily history as plain CSV, via a standard save panel.

All of it is app-side and works against the installed helper. Unit coverage: 22 new checks (exposure step-sampling and gap exclusion, session splitting including honest gap-splitting, plug-state inference, trend gating for short/flat records, rate conversion, plan start math for feasible/late/no-rate/full cases, CSV shape, and the one-row-per-day record with persistence).

### Insights polish (3.2.7, same day)

A full read-through of the new module found and fixed three things before shipping: the CSV export now pins a POSIX locale for its numbers (`String(format:)` follows the user's locale for `%f`, which would have corrupted fields with comma decimals on many non-English systems); the measured charge rate now scans the whole promised 3-hour window instead of the last 300 samples (only ~50 minutes at the visible sampling rate); and the page observes `TelemetryHistory` and `DailyStatsStore` directly (`@ObservedObject`, the `TelemetryGraph` pattern) so new samples and daily rows re-render it even when nothing else on the model changed. A planner deadline left open past its time now says to pick a new one instead of showing nothing, and the daily record survives a clock moving backwards (in-place day update + calendar re-sort, pinned by two new checks — 238 native checks total).
