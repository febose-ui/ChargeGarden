# ChargeGarden 3

Native macOS battery-care app, built against the installed AlDente 1.40.1 feature inventory. See [FEATURES.md](FEATURES.md) for coverage, observed evidence, differences and remaining hardware checks.

## Run

Open `~/Applications/ChargeGarden.app`. Builds are also available in `build/ChargeGarden.app`.

Quit AlDente before using **Install helper** inside ChargeGarden and completing macOS administrator authorization. The installer refuses to activate another charging controller while AlDente is running. An unrelated batt installation is also left untouched. No administrator credentials are collected or stored by ChargeGarden.

Setup installs the bundled locally built helper under `/Library/Application Support/ChargeGarden/batt`, registers its launch daemon, and permits local non-root clients to access the Unix socket. User accounts can therefore control system-wide charging settings through it. The app's new care protocol requires helper protocol version 3; the app offers an upgrade for the earlier helper.

Charge control, heat protection, automatic/manual discharge, sailing, top-up and calibration are maintained by the helper. GUI schedules run while the app and Mac are awake; catch-up is optional. Audio/lock/display options require the app to run. Top Up now matches the reference: hold at 100% until unplugged, then restore the saved target.

This is an Apple Silicon/macOS 15+ build, tested locally on macOS 26.6.1. It is ad-hoc signed, not notarized for public distribution. Firmware capabilities determine which hardware controls can be enabled.

## Interface

The sidebar separates Dashboard, Charge Control, Sleep Behavior, Energy Use, Schedule, Shortcuts, Popover, Menu Bar and Other. The dashboard supports graph/specification widgets, a live power-flow diagram and widget reordering. The menu bar supports ordered metrics, per-item icons, spacing, live state styles, update intervals and right-click actions. General settings provide login, backups, restoration and debug export.

All 12 individual actions in the reference app's Shortcuts definition are implemented, alongside generic Control Battery. App Intents metadata is extracted into the bundle. Validated URL actions are also supported, for example `chargegarden://action?name=setLimit&target=80`.

## Source and build

- `NativeApp/ReferenceLayout.swift`: sidebar and settings pages.
- `NativeApp/Widgets.swift`, `Telemetry.swift`, `StatusBar.swift`: dashboard, history, graphs, popover/menu, sleep audio/lock integration.
- `NativeApp/Model.swift`, `Core.swift`, `Services.swift`: state, commands, schedule engine, persistence, telemetry and process transport.
- `NativeApp/Intents.swift`: individual and generic Shortcuts actions.
- `NativeApp/Backend/`: modified GPL batt helper source.

Run `scripts/build-app.sh` to compile Swift, extract App Intents metadata, bundle source/licenses and sign the application. Run `scripts/check-native.sh` for **60 native checks** and signature verification.

Run `scripts/build-backend.sh` with Go 1.24.5+ to run **94 backend cases** and rebuild the helper. Set `CHARGEGARDEN_GO=/absolute/path/to/go` when needed. Rebuild the app after changing helper source, so the bundled executable and source archive agree. Backend JSON test output is in `build/backend-checks.jsonl`; the latest race-test run is in `build/backend-race-v3.1.log`.

Automated checks cover behavior using fake hardware and read-only live telemetry. They do not establish that hardware-changing flows have run. Consult FEATURES.md before claiming live calibration, SMC, lid/reboot, MagSafe, audio or screen-lock integration is verified.

## Storage and removal

User preferences, schedules and the latest 100 action-history records are saved atomically in `~/Library/Application Support/ChargeGarden/state.json`. Version-2 preferences migrate without resetting selected metrics or hidden widgets. Graph history is stored in `telemetry.json` in the same directory and retained for 24 hours.

Helper configuration is `/etc/batt.json`; care state is `/etc/batt.json.garden.json`. Sleep prevention snapshots the original system setting before changing it and keeps the snapshot until restoration succeeds. Schedules advance an occurrence before executing it to avoid duplicate hardware actions after a crash; a crash in that narrow window may skip an occurrence.

Remove the helper with `sudo '/Library/Application Support/ChargeGarden/batt' uninstall`, then remove the app through Finder. Merely quitting leaves the charge target and persistent helper care policies in effect. Normal quit ends an active manual sleep session and restores GUI-owned audio/display state.

## Attribution and evidence

The helper is a modified [batt 0.8.0](https://github.com/charlie0129/batt/releases/tag/v0.8.0) under the included GPL-2.0 license. Its full modified source is in `NativeApp/Backend` and bundled as `chargegarden-backend-source.tar.gz`. The original source archive, license and release checksum are also included; the original checksum describes upstream's archive, not the modified binary.

`audit/aldente-resource-evidence.json` retains REA's read-only reference-resource evidence. `audit/reference-inventory.json` records the installed version/settings inventory. No AlDente executable is redistributed in ChargeGarden.

The earlier website copy remains at `index.html` and `assets/`. `npm run dev` serves it; `npm run check` verifies 3 page-content and 83 local-asset checks.

Previous live audit (3.0.1): **47 native checks + 92 backend cases**, selected Go race checks, signature verification and **13 real charging/system-policy checks** passed. The helper is installed on this Mac; ChargeGarden’s target is restored to 80%. macOS’s independent limit is now 100%, with Optimized Battery Charging off, so ChargeGarden can manage Top Up and Calibration. See `FEATURES.md` and `audit/charging-integration-3.0.1.json` for exact coverage and remaining gaps.

To repeat the live suite deliberately, run `python3 scripts/check-charging-integration.py --exercise-hardware`. It requires the current helper build, a connected adapter, no active care session and a battery above 25%; briefly changes real charging, sleep and power settings; and restores the initial target/policies in `finally`. A full calibration cycle, lid/reboot and MagSafe checks remain separate.

ChargeGarden **3.1.0** is now installed with the longevity profile active: **50% target, 45–50% sailing, 35°C heat protection, Low Power Mode on both sources, normal sleep and forced discharge off**. This replaces the prior 80% target. It lets the level fall naturally and adds no calibration schedule. **60 native checks + 94 backend cases + selected race checks + 14 live profile checks** passed. `audit/longevity-live-3.1.0.json` records the actual state; `python3 scripts/check-longevity-profile.py` verifies it without writing hardware settings. This is a longevity preference with reduced portable runtime/performance, not a promise of maximum possible health or a repair of existing wear.

## Pro feature audit update (3.1.1)

Audited the official feature inventory and the installed app on 2026-11-05. Fixed missing main-widget Pause/Resume and Stop Discharge controls (Stop also disables automatic discharge atomically); Energy Use now always displays its power controls even with compact widgets enabled. Heat and sailing editors follow newly received helper readings rather than retaining startup defaults. Added an AlDente conflict warning and searchable All Features navigation with hardware/helper availability.

Verified: **60 native checks**, **8 read-only helper endpoint checks**, **13 exported Shortcuts**, installed signature, and native UI navigation/search plus compact-mode settings visibility (preference restored). ChargeGarden 3.1.1 is installed and running. Backend source/binary unchanged; backend tests were not rerun. Current saved/live limit is 80%, heat threshold35°C, sailing5%; the earlier 50% profile was subsequently changed and was not reapplied. AlDente was quit.

This Mac reports High Power Mode unsupported. No charger was connected, so charging transitions were not retested. Long calibration/lid/reboot/MagSafe/audio/lock checks and historical full-charge/cable-firmware gaps remain as documented above. No complete parity claim. Evidence: `audit/pro-audit-3.1.1.json`.
