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
