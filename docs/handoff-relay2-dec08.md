# ChargeGarden relay2 handoff — 9 December 2026

Branch: `relay2/chargegarden-polish-dec08-retry2`, stacked on `relay2/chargegarden-polish-dec08-retry1` / PR #6. Work is in PR #7. This pass deliberately did **not** run `scripts/check-native.sh`: that script opens windows, and every verification here was headless or offscreen. It did not install/update the privileged helper, use sudo, write SMC/charging/calibration/discharge state, replace `~/Applications/ChargeGarden.app`, or quit the running app.

## Final gates

- `scripts/check-headless.sh`: **1,103,640 checks, 0 failures**. No NSApplication, window or status item is created.
- `scripts/build-backend.sh`: **170 passing results = 100 tests + 65 subtests + 5 package results**, across daemon/client/config/SMC/events. No duplicate `-lobjc` or mixed deployment-target linker warnings in the final log.
- Brief backend fuzz runs, 4 s each: `FuzzFileLoadAndReaders` 2,698 execs, `FuzzParseControlMagSafeMode` 271,976 execs, `FuzzParseEnergyProcesses` 149,498 execs; all passed.
- `npm run check`: **3 content + 83 asset + 6 HTTP route checks passed**.
- `scripts/build-app.sh`: succeeded into `build/ChargeGarden.app` only.
- `scripts/bench-headless.sh`: passed. Selected final timings: menu-bar three-value redraw key **0.0009 ms**; telemetry compaction **0.5217 ms**; uncached 8,640-point chart derivation **0.1550 ms**, cache hit **0.0001 ms**; week health graph derivation **0.4801 ms** with the bounded 240-point shape.
- Offscreen renders: 40 images in `docs/snapshots/relay2/item12-formatting` and 40 in `docs/snapshots/relay2/item15-dashboard`; both runs printed `helper writes attempted: 0`. `item15-before-dashboard` holds the four direct before images for the dashboard change.

## Item status

1–8. **Done in retry1/base branch** and retained here.
9. **Done.** Retry2 finished the Go split in `7848d37`: `garden.go` and `loop.go` are small orchestration files, with behavior-preserving handler/care/lifecycle/power/sleep and timer/charge/firmware/status files. A line-multiset comparison found no meaningful missing or extra lines.
10. **Done in retry1/base branch** and retained here.
11. **Done.** `43d7c7e` hardened IORegistry/power parsing for wrong boolean types, negative/huge/non-finite cycle counts, voltages, currents, telemetry, adapter values and capacity sentinels. Negative current remains a genuine discharge reading; invalid values are absent rather than zero.

   Check-count note: the initial retry2 capture was 1,103,744. After item 11 it was 1,103,615 even though deterministic edge checks were added. The harness count is dynamic: several fuzz expectations only run when a parsed optional value exists. The stricter parser correctly rejects more random invalid values, so fewer conditional expectations execute. This is a coverage-quality improvement, not a loss of fixed loops; item 12–19 additions then raised the fixed total to 1,103,640.
12. **Partly done.** `879f037` added `Localisation.swift` with cached locale-aware number/percent/unit/duration/date formatting plus central `AppText` chrome copy. High-traffic formatting in metrics, readouts, power flow, charts, insights, popover and menu tooltip now uses it; exports remain POSIX/machine-stable. Explicit en_US/de_DE checks cover percent, watts, volts, amps, temperature, grouping, duration and time. Navigation and popover copy are centralised. Not every explanatory string in every view has been moved yet; that remaining mechanical migration is the honest leftover.
13. **Done, small.** Proven dead code removed in `115509e`: obsolete persisted `menuItemIcons` preference (legacy migration still reads the raw old key), three unused font-helper wrappers, and one then-unused time helper — **7 lines removed**. Asset audit found the two initially suspect PNGs still referenced by archived CSS, so no assets were removed.
14. **Done.** `f06ac4e` added deterministic scheduler validation and calibration-event hub tests, included `pkg/events` in the gate, aligned the legacy GUI cgo target and Makefile with the app's macOS 15 floor, and suppressed the toolchain-generated duplicate `-lobjc` warning. Rebuilt helper reports `minos 15.0`.
15. **Done.** `9f3f58d` re-read the hero and made `Top Up` the one dominant action by calming `Stop Charging` to a neutral secondary pill. Before/after offscreen dashboard images are under the snapshot directories above.
16. **Done.** `466cdd0` made chart VoiceOver summaries use the same unit-aware, localized values as chart readouts rather than raw unitless doubles; localized compact times are covered by checks. Existing honest behavior is retained: real zeros are measured, missing fields say what was not reported, gaps never borrow values, and Health/Cycles use last-known labels only inside the selected window.
17. **Done.** `b80291d` extracted exact menu-bar redraw keys and uses them before assigning attributed titles. Headless checks pin unchanged/changed text, icon and spacing behavior; benchmark above shows sub-microsecond key construction.
18. **Done.** `1604340` extracted `FeatureCatalog`, added Dashboard and Feature Finder entries, and pinned coverage of every canonical page/sub-page plus older `care`/`other`/`automation` tab canonicalisation. Exported diagnostics now redact secret-looking JSON values and private home paths.
19. **Done.** `2139f04` added disposable-file backup checks: corrupt backup rejected without byte changes, corrupt existing settings are not overwritten, and valid migrated backups round-trip. Existing restore logic also copies the live file aside before replacement.
20. **Done.** `AGENTS.md`, `README.md` and `FEATURES.md` now carry the current file-layout/count information.
21. **Done.** Final gates above were rerun after the item commits; this file is the handoff.

## Owner-only verification still required

Because this pass was forbidden from touching hardware or opening windows, the owner should later run the interactive native check and, only if desired, verify helper installation/update, real SMC writes, calibration/discharge, lid/sleep behavior, MagSafe LED, login-item behavior and the installed app. Do not treat those hardware paths as live-verified by this handoff.

## Generated artifacts

`NativeApp/Resources/batt` and `NativeApp/Resources/chargegarden-backend-source.tar.gz` were rebuilt so the bundled executable and source archive match the backend source. The helper binary can differ in embedded VCS metadata even when source content is unchanged.
