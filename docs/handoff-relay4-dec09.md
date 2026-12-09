# ChargeGarden relay 4 handoff — 9 Dec 2026

Worktree: `relay4-chargegarden-dec-32cea71502ab5c33`, branch `relay4/chargegarden-dec09`, stacked on `relay3/chargegarden-deep-dec08`. All work stayed in this worktree. No privileged helper was installed, updated or contacted; no SMC/charging state was written; `scripts/check-native.sh` was **not** run because it opens windows. Verification was headless, offscreen, or a build inside `build/` only.

## Final gate evidence

- `scripts/check-headless.sh`: **pass, 1,103,782 checks, 0 failures, 23 groups**; production compile typecheck passed. Baseline was 1,103,653 checks.
- `scripts/build-backend.sh`: **176 pass results, 0 failures**; all three 3-second fuzz smokes passed (`FuzzFileLoadAndReaders`, `FuzzParseControlMagSafeMode`, `FuzzParseEnergyProcesses`). Baseline documented 174 results.
- Backend benchmark gate (`-benchtime=100x -benchmem`): maintain loop **29,316 ns/op, 7,700 B/op, 62 allocs/op**; garden save **51,005 ns/op, 2,940 B/op, 9 allocs/op**; unified telemetry encoding **3,050 ns/op, 469 B/op, 9 allocs/op**; loop recorder add **265.0 ns/op, 65 B/op, 0 allocs/op**. Before the write skip, the same garden benchmark on this machine was **691,833 ns/op, 2,780 B/op, 13 allocs/op**, so an unchanged save is about **13.6× faster** in that measurement (with the usual microbenchmark noise caveat).
- `npm run check`: **pass**, 14 content/localisation/accessibility checks, 4 local asset checks and 8 HTTP route checks; page weights **67,228/67,243 bytes**.
- `scripts/build-app.sh`: an earlier relay4 build passed and produced only `build/ChargeGarden.app`, extracting App Intents metadata and ad-hoc signing it without installing or opening the app. A post-localisation rebuild later timed out before output, so the current bundle must be rebuilt in the final gate before it is treated as fresh evidence.
- `scripts/bench-headless.sh`: **pass**. Peak-preserving derivation now scans each window instead of plain-striding it: one-week windows are 0.3914 ms level, 0.4670 ms power, 0.4308 ms temperature, 0.8713 ms health and 0.9473 ms cycles (previously 0.0055–0.0057 ms and 0.6422/0.7376 ms). Two years of hourly history derive in 0.6893 ms level, 0.7429 ms power and 2.1689 ms health, with output bounded to 238/238/136 plotted points; the derived-series cache hit remains 0.0001 ms.
- Offscreen renders under `docs/snapshots/relay4/`: 35 baseline images, 35 current system/English images, 35 Portuguese images, 35 pseudo-locale images, 14 helper-missing images and 2 exact-search-jump interaction images. Every renderer run printed **helper writes attempted: 0 []**. Key reviewed screens: Insights health windows, Appearance language picker/settings search, Dashboard long text, and the helper-missing dashboard.

## Backlog status

1. **Done — baseline.** `docs/snapshots/relay4/baseline/` and the baseline commit record the starting gates: 1,103,653 headless checks, 174 backend results, website 4+3+6 checks, app build about 60.15 s, benchmark gate about 185.17 s.
2. **Done — salvage flake.** `Telemetry.swift` no longer rejects a truncated array merely because the truncation point is after a nested `]`; the permanent harness loop covers hundreds of disposable-file truncations and boundary positions. Final headless gate passed.
3. **Done — oversized Swift files.** `AppTextCopy.swift` was split into feature-area copy files; backend API/test files were split in item 15; `Popover.swift` was split into catalog/layout, editing and widget files; `WidgetCharge.swift` was split from the hero/dashboard-stat code; chart derivation and presentation were separated; and `Guidance.swift`, `Insights.swift` and `Telemetry.swift` were split at declaration boundaries. The moves were pure unless a file needed imports, and the 1,103,771-check gate passed after the final split.
4. **Done — Portuguese localisation.** There is now a `CopyLanguage` preference (system/English/Portuguese/pseudo), `pt_PT` number/date formatting, English fallback, coverage/empty/identical-copy audits, live-switch regression checks, and a settings picker. Static navigation/feature/widget catalogues were made computed so they follow live switching. High-traffic dynamic power-source/readout/policy/helper-status/specification/time-estimate copy and lower-frequency action, export, helper-install/removal, persistence, longevity, power-policy and Unix-socket failure copy are keyed and translated. Schedule action/repeat/catch-up copy and telemetry-export plural/range states are covered. The exact scanner-style contract is 958 referenced keys / 958 table entries. Obvious machine-translation errors found during review were corrected. Honest limit: this is implementation and contract review, not a replacement for a native-speaker review.
5. **Done — long-text resilience.** Pseudo-locale stretches every `CopyText` string by at least 40%, all 35 documented screens were rendered in pseudo and Portuguese, and reviewed Dashboard/Appearance/Insights/Export/helper-state layouts did not clip or overlap the localised controls. The lower-frequency dynamic action/export/error copy that previously escaped pseudo coverage is now routed through the same copy system. Honest limit: evidence is offscreen review plus layout/accessibility contracts, not a universal pixel-diff proof for every transient error.
6. **Done — popover/charge-control states.** Charging, on-battery, full, no-data and helper-unavailable states now have deterministic before/after contact sheets in `docs/snapshots/relay4/chargestates-before/` and `docs/snapshots/relay4/chargestates-after/`: compact popover, dashboard hero, light/dark and accessibility-size popover variants. The normal-state hierarchy, spacing, contrast and type scale were reviewed against those renders; the one clipping defect found (the numeric target field at 100%) is fixed by an adaptive three-digit width, with a permanent layout contract. Small/accessibility layouts stack the slider and target controls rather than squeezing them. Renderer output reported zero helper writes.
7. **Done — helper missing/unreachable.** The helper-unavailable card is now a calm neutral state instead of an orange warning: it says the charge limit is paused, explains that macOS will charge normally, separates what still works (battery level, health, power use, history and insights) from what needs the helper, and keeps exactly one confirmed Install Helper step. Compact popovers use the shorter same-meaning summary; the dashboard fact rows wrap rather than compressing. The copy is Portuguese/localisation-covered and live-switch tested. The offscreen fixture now uses a deterministic missing backend, so later view-triggered refreshes cannot accidentally reconnect it; renderer output reported zero helper writes.
8. **Done — Guidance/Insights/Telemetry splits.** `Guidance.swift` now holds policy/setup/model logic while `GuidanceViews.swift` holds banner/status/onboarding views; `Insights.swift` keeps the main page while `InsightsExportCard.swift` owns the export card; `Telemetry.swift` keeps measurement/estimate logic while `TelemetryHistory.swift` owns persistence/history. Post-split sizes are 217/201, 378/58 and 167/230 lines respectively, and the 1,103,771-check gate passed.
9. **Done — design tokens.** The raw-layout audit was expanded beyond numeric padding to stack spacing, corner radii and direct font sizes. Before migration the scan found 96 numeric stack-spacing arguments; 45 exactly matched the 0/2/4/8/12/16/24/32-token scale and were migrated to `DS.Space` across 25 view files without changing their values. Numeric padding, corner-radius and direct-font-size usage were already zero and are now explicit failures if reintroduced. The remaining 51 component-specific non-scale spacings (1/3/3.5/5/6/7/10/13/14/18/20) are recorded as the audited inventory and pinned exactly, so the inventory cannot grow silently and exact token matches cannot regress.
10. **Done — chart pass.** Downsampling is now min/max peak-preserving within the fixed chart budget, aligned to absolute history indices and still honest at recording/missing-data gaps. Narrow one-sample spikes/troughs survive at exact raw indices; non-zero history slices remain bounded; every metric owns a distinct stroke rhythm so colour is not the only series distinction; existing calm empty/gap states and gap notes remain intact. Focused light/dark evidence is in `docs/snapshots/relay4/chartpeak/`; renderer reported `helper writes attempted: 0 []`. The cost is an intentional linear scan (numbers above), memoized by the existing derived-series cache. The chart implementation is split between derivation, presentation, runtime copy and chart view files.
11. **Not done — menu-bar variants.** No new narrow/notch render matrix beyond inherited coverage.
12. **Not done — enhancements consistency pass.**
13. **Done — battery health trend windows.** Insights now shows 30/90/365-day capacity-change tiles using measured daily capacity/design rows only. It reports capacity delta, measured-day count and insufficient/low/medium/high confidence. Harness cases cover empty, short, noisy, step-change and year-long histories. Renders: `docs/snapshots/relay4/english/light-page-insights.png` and Portuguese/pseudo equivalents.
14. **Done — settings search.** The sidebar has a keyboard-reachable search field; ranking covers exact/prefix/help-text matches in both English and Portuguese and English queries still work while Portuguese is active. Results now carry a language-independent `SettingsSearchTarget`; the window uses `ScrollViewReader` to centre the exact annotated control, clears pending jumps on manual navigation, and the harness proves every catalog entry has a real canonical page plus a source anchor. Offscreen interaction evidence: `docs/snapshots/relay4/searchjump/light-searchjump-calibration.png` (scrolled down to the calibration control) and `light-searchjump-notifications.png` (macOS notifications toggle centred), both with zero helper writes.
15. **Done — backend structure.** `pkg/client/apis.go` split into power/telemetry/schedule files; large daemon tests split by behaviour with shared fixtures/helpers. Backend result count rose to 176 with no failures.
16. **Done — backend speed/storage.** Benchmarks and fuzz smokes are permanent in `scripts/build-backend.sh`. Loop-recorder multi-year-equivalent growth is bounded. Garden state writes now skip the atomic replace when the file already contains exactly the same bytes, while still replacing hand-edited or partial content; helper binary and GPL source archive were rebuilt and committed together.
17. **Not done — fourth accessibility pass.** Existing contrast/chart/focus-oriented checks passed, but no new hosted-view focus-order or reduce-motion/transparency/increased-contrast matrix was added.
18. **Partly done — error paths.** Existing helper-missing, corrupt-settings and history-repair coverage passed; no comprehensive new export-failure pass was added.
19. **Done — website.** Added `pt.html`, Portuguese/hreflang/headings/alt/meta checks and a social card generated from ChargeGarden's own icon (`assets/fa7804fed92f.png`). No other battery app is mentioned on the website. Weight remains about 67 KB per page.
20. **Partly done — gate speed.** Separate Swift module-cache directories were added for production typecheck and harness compilation, removing the cold-compile stall found during the run. A clean before/after wall-clock comparison is not claimed because final runs overlapped other compile jobs.
21. **Partly done — dead code.** Dead copy/preference audits pass after the split. No broader fourth sweep of unused types/assets/docs was completed.
22. **Done — docs.** `AGENTS.md`, `README.md` and `FEATURES.md` now record relay4 features, known localisation gaps and current gate counts.
23. **Partly done — second pass.** Changed files were reviewed as they were committed and the final gates rerun. A full line-by-line second pass over every file was not completed.

## Commits on this branch

- `420c07f` Record relay4 baseline gates and board claim
- `26b7eb9` Harden truncation salvage at JSON row boundaries
- `ec808d2` Add Portuguese website and social metadata
- `e7ef16f` Benchmark backend loop, telemetry, and bounded storage
- `82899a7` Split backend API and regression tests by behaviour
- `31698f0` Repair truncated telemetry arrays ending inside nested values
- `eae0ccc` Split copy tables and add Portuguese localisation
- `1e886c6` Add health-window trends and settings search
- `cfe284c` Avoid unchanged garden state writes
- `9d129c8` Keep catalogues live when the copy language changes
- `f69e430` Add relay4 localisation and helper-missing render evidence
- `98170fc` Write relay4 handoff and update verification docs
- `858fc16` Localise dynamic status, readout and specification copy
- `e566e7d` Scroll settings search results to exact controls
- `eb7d5d7` Preserve chart peaks and distinguish series without colour
- `855c536` Split oversized popover, charge and chart sources
- `826b5d2` Localise action, export and failure copy
- `82a7dd8` Split guidance, insights and telemetry sources
- docs/handoff commit following this file

## Owner follow-up / next relay priorities

1. Perform the pending popover/helper-state, design-token, menu-bar, enhancements, accessibility/focus-order and error-path passes.
2. Run `scripts/check-native.sh` deliberately when opened windows are acceptable; it was intentionally not run here.
3. Have a native European Portuguese speaker review the translations now that the copy contract is complete.

No secrets were read or written. No other checkout or worktree was edited. No PR or branch was merged or force-pushed.
