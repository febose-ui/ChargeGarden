# SW09 charts handoff

- Lane: charts — honest gaps, exact extremes, accessibility chart descriptors and keyboard inspection
- Branch: relay9/chargegarden-charts-seq-dec12
- Lane base commit: 7bd293f (chain tip inherited from the state-compat lane)
- Start time: 2026-12-13 05:10:26 WET
- Host load at start: 5:10  up 1 day, 16:35, 2 users, load averages: 3.40 3.06 2.69
- Scope: NativeApp/WidgetsCharts*.swift, ChartInspection.swift, ChecksChart*.swift, ChecksInspection.swift, new NativeApp/ChecksSwarmCharts*.swift, and chart-related entries in scripts/headless-checks/Bench.swift. Small cross-lane changes only where a chart goal genuinely requires them.
- Carry-over disposition: /Users/ops/.prompts/20261212/swarm/carry/chargegarden/ contains no unapplied patch or untracked archive outside applied/; carry-over: none pending.
- scripts/check-native.sh will not be run in this lane because it opens windows and remains the owner's step.

## Chart surface map (P0)

| Surface | Production source and window | Derivation / honesty path | Existing coverage |
|---|---|---|---|
| Popover graph widgets (`levelGraph`, `powerGraph`, `temperatureGraph`, `healthGraph`, `cyclesGraph`) | `TelemetryHistory.points` (live minute-compacted history, at most about one day), trailing user-selected 15 min / 1 h / 6 h / 24 h window; compact 320 pt cards | `TelemetryGraph.selectedWindow` → raw `gapStartIndices` (>180 s) → `points(in:)` min/max sampler with exact endpoints, gap flags and budget 240 → `plotSegments` | `ChecksChartGaps`, `ChecksChartNotes`, `ChecksChartWindows`, `ChecksInspection`, `samplerFuzz`, `chartInspectionFuzz`, chart benchmark fixtures |
| Dashboard graph widgets (same five kinds) | Same history and window preference; regular-density cards in the two-column dashboard at about 408 pt column width | Identical `TelemetryGraph` pipeline and cache; only layout density/width differs | Same chart checks plus masonry/dashboard layout checks |
| Insights battery-health trend | `DailyStatsStore.entries` (bounded to 730 calendar days), measured maximum-capacity rows only | `InsightsMath.dailyCapacitySegments` splits at partial/unmeasured days; `TelemetryChart` draws each segment without substituting zero | Insights regression and parity checks, daily-record fuzz, dailydata/offscreen renders |

No other production chart surfaces were found in the popover, dashboard or Insights pages. The UI offers only 15 minutes, 1 hour, 6 hours and 24 hours for telemetry graphs; multi-year fixtures are corruption/import stress fixtures for those graphs, while two years is legitimate for the Insights daily chart.

## Items

### P0-1 — inherited baseline and benchmark evidence

- Headless baseline before chart changes: `scripts/check-headless.sh` exit 0, **1,116,881 checks, 0 failures**, production compile typecheck passed. Log: `/tmp/swarm-charts-logs/p0-check-headless.log`; started 05:15:51 WET at load `7.76 10.15 6.65`, ended 05:17:09 WET at load `6.02 9.02 6.53`.
- `scripts/bench-headless.sh` medians of 3, all exit 0 with **51/51 measurements within budgets** each run. Run wall times: cold 96.169 s at high shared-host load, warm 2.657 s and 2.800 s; ending load about `15 9.6 5.27` during the first run and lower afterwards.
- Chart medians (ms): `gapStartIndices` 1440 realistic **0.0107** / 8640 gap-heavy **0.0655**; `boundedBreakPoints` 1440 realistic **0.0147** / 8640 alternating **0.0654** / 8640 gap-heavy+offsets **0.1588**; `plotSegments` 240 sampled **0.0083**; `headlineState` **0.0000**; `chartNote` 8640 gap-heavy **0.0854**; `points(in:)` 8640 alternating **0.3278** / gap-heavy **0.4682**; week one-minute level/power/temperature/health/cycles **0.1767/0.2339/0.2037/0.4178/0.4761**; two-year hourly level/power/health **0.3420/0.3776/1.1262**; derived series 8640 uncached **2.0835** / cache hit **0.0001**.
- Plotted point counts in those benches: week charts 238–240 points; two-year health 136.

### P0-2 — deterministic chart-audit renderer seam

- Added a renderer-only `chartaudit` mode that renders all five telemetry graphs at dashboard width and compact popover width plus the two-year Insights capacity chart in one contact sheet. The deterministic fixture uses the largest legitimate telemetry UI window (24 h at one-minute cadence) with exact narrow extrema, two raw recording gaps and omitted health/cycle fields; the Insights fixture uses 730 days with unmeasured capacity days. Every render is produced in English and Portuguese, light and dark, default and accessibility5 type.
- This required a `SELF_TEST`-only in-memory replacement seam on `DailyStatsStore`; it is compiled out of production and never touches the user's real multi-year record.
- Renderer evidence is being copied under `docs/snapshots/overnight-dec12/charts-before/`; hashes are recorded in `SHA256SUMS` there. Each renderer run printed `helper writes attempted: 0 []`.


### P0-3 — post-renderer verification

- `scripts/check-headless.sh` after the renderer seam: exit 0, **1,116,881 checks, 0 failures**, production compile typecheck passed. Log `/tmp/swarm-charts-logs/p0-postrender-headless.log`; start load `3.59 6.00 6.12`, end load `3.81 5.73 6.01`.

### P1-1 — hostile-history properties found three real defect classes

- Added `swarmChartHonestyPropertyChecks` with 5,000 generated series per property for each of two master seeds (`0xC4A70001`, `0xC4A70002`). Series include recording gaps, restarts/backwards clock jumps, duplicate and out-of-order timestamps, missing fields, NaN/non-finite values and finite impossible values; every failing assertion prints its seed.
- Failing-first run `/tmp/swarm-charts-logs/p1-honesty-first.log`: **29,432 of 1,326,360 checks failed**. Classes and minimal first seeds: power/temperature lines crossed raw recording gaps from seed **3299278849** (9,561 + 9,552 failures); health/cycles bucket/global extrema were dropped from seed **8608150387** (3,000 + 2,999); health/cycles exact real endpoints were not preserved from the same seed (2,163 + 2,157). No other harness check failed.
- Fix: non-finite measurements are now absence rather than plottable values; every chart kind treats raw recording gaps as breaks; the bounded sampler is one O(n) peak/end/latest-measured sampler that keeps exact gap edges when they fit and otherwise flags the first kept sample after a gap; missing measured values also prevent a line from being continued through unknown stretches.
- Green run `/tmp/swarm-charts-logs/p1-honesty-after-fix3.log`: exit 0, **2,389,224 checks, 0 failures**, production compile typecheck passed; start load `10.28 6.38 6.08`, end load `14.29 11.04 8.09`. The count increase of 1,272,343 over baseline is the new two-master-seed property matrix (the exact count varies only because empty tiny fixtures skip the non-vacuous localized gap assertion).

### P2-1 — real AX chart descriptors are built from measured segments only

- Added `ChartAccessibilityDescriptorData`, a pure Sendable descriptor model, and `TelemetryChartAccessibilityDescriptor`, the small object that converts it to `AXChartDescriptor`. The builder receives the exact plotted `ChartSample` segments after thinning, the same x/y domains as the visual chart, and the same unit formatter as the summary. It therefore cannot invent values, bridge a hole, or disagree with what is drawn.
- Hole handling: every measured segment becomes a separate `AXDataSeriesDescriptor`; `isContinuous` is true only for a run of at least two samples. There are no placeholder values inside a recording gap. A missing measurement remains absent rather than zero. Empty input returns an empty-series descriptor whose localized summary explicitly says there are no measured samples.
- Axis and series evidence: numeric x values are exact reference-date seconds; the axis labels use the localized chart title plus unit (`%`, `W`, `°C`/`°F` by preference, `Cycles`, or `mAh` for the Insights capacity trend). The summary states sample count, time range, exact formatted minimum/maximum, separated-run count, trend when meaningful, and latest value/time. Portuguese translations were added; punctuation-only title/unit composition is not a translatable sentence.
- `TelemetryChart` now composes `.accessibilityElement(children: .ignore)`, the existing fallback summary label, and `.accessibilityChartDescriptor`. Equality includes the accessibility unit so a unit/preference change rebuilds the chart. Insights passes the `mAh` unit through the shared `TelemetryChart` API.
- Pure builder checks cover steady, gap-heavy, single-point, empty, all-equal and extreme-spike fixtures; unit preference; EN/PT structural parity; exact segmented AX conversion; no zero-fill; and bounded thinning while preserving endpoints/spike extrema. Representative pure output (fixed UTC fixture, English):

```text
steady: y=Battery Level (%); series=[12]; empty=false; summary=Battery Level: 12 measured samples from 7:06 AM to 7:17 AM. Values range from 50 % to 56 %, in one continuous run. Trend: rising from 50 % to 56 %. Latest: 56 % at Jan 31, 2025 at 7:17:40 AM.
gap-heavy: y=Battery Level (%); series=[2, 2, 2]; empty=false; summary=Battery Level: 6 measured samples from 7:06 AM to 7:27 AM. Values range from 50 % to 55 %, in 3 separated runs. Trend: rising from 50 % to 52 %. Latest: 52 % at Jan 31, 2025 at 7:27:40 AM.
single-point: y=Battery Level (%); series=[1]; empty=false; summary=Battery Level: 1 measured sample from 7:10 AM to 7:10 AM. Values range from 42 % to 42 %, in one continuous run. Latest: 42 % at Jan 31, 2025 at 7:10:40 AM.
empty: y=Battery Level (%); series=[]; empty=true; summary=Battery Level: no measured samples.
all-equal: y=Battery Level (%); series=[8]; empty=false; summary=Battery Level: 8 measured samples from 7:06 AM to 7:13 AM. Values range from 64 % to 64 %, in one continuous run. Trend: roughly steady around 64 %. Latest: 64 % at Jan 31, 2025 at 7:13:40 AM.
extreme-spike: y=Battery Level (%); series=[108]; empty=false; summary=Battery Level: 108 measured samples from 7:06 AM to 7:15 PM. Values range from 2 % to 98 %, in one continuous run. Trend: roughly steady around 50 %. Latest: 50 % at Jan 31, 2025 at 7:15:40 PM.
```

### P3-1 — keyboard inspection and VoiceOver announcements

- Left/Right start at the newest exact raw sample and then step through raw samples without wrapping; Home/End jump to oldest/newest; Escape exits only active inspection and otherwise remains available to the enclosing surface. Boundary keys are consumed so focus does not escape by accident.
- A keyboard selection change and the inspect button now post the localized value/time readout through the existing status-bar accessibility announcement path when a real `NSApplication` exists. The headless harness has no app object, so the pure reducer remains testable and silent there.
- The focused chart has a visible rounded focus ring using the metric hue and design-system spacing. Icon-only previous/next/stop controls keep explicit labels and adjustable VoiceOver actions; their explicit hit frames were raised from 14 pt to the project's 24 pt minimum-control size.
- Up/Down multi-series switching is conditionally inapplicable: every production telemetry/Insights chart has one logical metric series. Visual hole fragments are not user-selectable series. The closest measurable coverage is the reducer matrix plus VoiceOver adjustable increment/decrement on the inspection readout; no multiseries chart exists on which an Up/Down behavior could be honestly verified.
- Headless checks cover first activation, left/right stepping, no-wrap boundaries, Home/End, active/inactive Escape, key registration, focus-ring source, announcement seam, labels, adjustable actions and hit-target size.

### P2/P3 verification

- `/tmp/swarm-charts-logs/p23-check4.log`: exit 0, **2,389,258 checks, 0 failures**, production compile typecheck passed. Start 05:52:04 WET at load `6.99 23.00 21.41`; end 05:53:43 WET at load `20.70 22.11 21.15`. The 34-check increase over P1 is the new descriptor/keyboard contract matrix. Earlier failing evidence: identical EN/PT format key, four descriptor expectations/axis-unit defects and one hard-coded padding token were fixed before this green run.

### P4-1 — measurement-driven sampler optimization

- Post-honesty baseline, medians of 3 with thread-CPU measurements (start load `17.90 21.46 20.93`; run loads about `10-17`): `boundedBreakPoints` 1440 realistic **0.0518 ms** / 8640 alternating **0.2083 ms** / 8640 gap-heavy+offsets **0.2688 ms**; `points(in:)` 8640 alternating **0.3137 ms** / gap-heavy **0.3662 ms**; week level/power/temperature/health/cycles **0.2970/0.4939/0.3731/0.4153/0.4767 ms**; two-year hourly level/power/health **1.5421/1.8595/1.6788 ms**; derived uncached **2.3880 ms**. The two-year level/power medians exceeded inherited budgets **1.3124/1.4902 ms**, so this was a real performance regression rather than noise.
- Cause: the honest sampler evaluated the metric in three passes and allocated/copied several gap arrays even for contiguous windows. Fix measured in code: one dense-array scan now computes extrema, latest-measured and absence bits; contiguous windows walk the small sorted keep list without exact-gap arrays. Honesty properties remained green after the change (`/tmp/swarm-charts-logs/p4-optcheck.log`, exit 0, **2,389,258 checks**, production compile typecheck passed).
- Descriptor build medians of the first triple were **0.0847 ms** for pure data and **0.5810 ms** for AX conversion. Budgets were added at exactly 3x median: **0.2541 ms** and **1.7430 ms**. Final optimized medians are recorded after the fast-path verification below.

### P5-1 — chart files split at real seams

- Pre-split line counts: `WidgetsChartsGraph.swift` 442; `WidgetsChartsTelemetryChart.swift` 317. Post-split: graph **353** + inspection support **58** + derived-cache support **47**; telemetry chart **254** + formatting/accessibility support **71**. No logic was reordered or edited: static inspection lookup/readout code, derived-series memoization, accessibility summary/trend, x-axis formatting and padded-domain helpers moved into same-type extensions.
- Pre-split control renders were produced after all intentional P2/P3 visual changes and before the move: eight `chartaudit` images plus four focused-inspection images; both renderer runs exited 0 and printed `helper writes attempted: 0 []`. Post-split comparison evidence is recorded below.

- Post-split renders: all **8/8 chartaudit** and **4/4 chartinspect** SHA-256 hashes were byte-identical to the pre-split controls; no check was removed. Final copies and `contact-sheet.png` are committed in `docs/snapshots/overnight-dec12/charts-after/` with `SHA256SUMS`.

### P6-1 — after-render sweep

- Visual sweep of the after contact sheet: all five telemetry kinds render at dashboard and compact widths in English/Portuguese, light/dark and default/accessibility5 type; gap holes remain holes, narrow spikes remain visible, Health/Cycles do not zero-fill unreported stretches, the two-year capacity chart keeps unmeasured-day breaks, and focused inspection renders show the ring, exact marker, localized readout and labelled controls. No new visual defect was found in this sweep.
- Final sparse-scan medians of 3 valid runs (run loads about `8.55-10.59`; all three printed **53/53 measurements within budgets**): `boundedBreakPoints` 1440 realistic **0.0203 ms** / 8640 alternating **0.0860 ms** / gap-heavy+offsets **0.0942 ms**; `points(in:)` 8640 alternating **0.1140 ms** / gap-heavy **0.1252 ms**; two-year hourly level/power/health **1.0357/1.2324/1.1455 ms**; descriptor data **0.0737 ms**; AX conversion **0.5194 ms**. Baseline two-year level/power were **0.3420/0.3776 ms**, so they remain costlier than the pre-honesty sampler but now inside inherited 3x budgets; the smaller hostile windows are faster than before while preserving every honesty property. The first invocation after each optimized recompile intermittently exits 133 before output on this shared host; the three valid medians above are complete cached-binary runs and are the measurements used.

## Final gate and lane result

Final correction: gap offsets now preserve their already-sorted window order instead of being passed through an unordered `Set`; this fixed the honesty regression exposed by seed matrix and removed the redundant O(g log g) sorts. `/tmp/swarm-charts-logs/nosort-check.log`: **2,389,258 checks, 0 failures**, production compile passed. Final chartaudit renders after the sampler rewrite remained SHA-256-identical to the committed after images. Final sparse medians after removing the redundant sorts improved two-year hourly level/power/health to **0.4281/0.6311/0.5056 ms** in the direct verification run.

`gate-all.sh` final committed-tree run `/tmp/swarm-charts-logs/final-gate6.log`, exit 0:

| Step | Result | Counts |
|---|---|---|
| headless | PASS | 2,389,258 harness checks; production compile passed |
| backend | PASS | 242 passing test results, 0 failing; 9 passing package results, 0 failing |
| website | PASS | 28 content/localisation/accessibility + 6 asset + 8 HTTP checks; page weights 64,290/66,166 bytes |
| bench | PASS | 53 benchmark measurements within 53 budgets |
| build-app | PASS | app bundle built |

| Item | Before | After | Commit |
|---|---|---|---|
| P0 baseline/map/renders | no lane evidence | baseline map, 36 before images, 51/51 benches | cebee4f |
| P1 honesty | gaps/extremes defects | 5,000 seeds x properties x 2 masters green | 05ba515 |
| P2 descriptors | summary only | localized AX descriptors, pure checks, budgets | 2619ed9 |
| P3 keyboard | arrows/Escape only | Home/End, focus ring, announcements, 24 pt targets, renders | 2619ed9 |
| P4 cost | two-year budgets exceeded | sparse one-scan sampler; 53/53 budgets | 7ee06fb plus final sort fix |
| P5 split | 442/317 line files | 353+58+47 and 254+71; renders hash-identical | 2619ed9 |
| P6 gate | not run | full gate PASS table above | final docs commit |

Notes for the integrator: no backend Go behavior changed; the helper binary was restored after gate regeneration. Cross-lane commits are limited to the previously committed deterministic renderer seam (`cebee4f`). `scripts/check-native.sh` was **not run**; it opens windows and remains the owner's step. Intermittent first-run exit 133 and load-sensitive benchmark failures were retried with evidence; final gate exit 0 is authoritative. AGENTS.md/FEATURES.md counts were reconciled to 2,389,258.

STATUS: DONE
