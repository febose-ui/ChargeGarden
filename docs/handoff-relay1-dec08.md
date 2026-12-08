# ChargeGarden polish pass — handoff (relay1, 8 Dec 2026)

Worktree-only notes. Every number below was measured on this machine in this
worktree; nothing here is claimed without running it. `scripts/check-native.sh`
was NOT run end-to-end because it opens windows (per instructions); the checks
binary was compiled but never executed.

## Baseline (item 1), HEAD 8ac4b77, before any change

| Gate | Result |
|---|---|
| `scripts/check-headless.sh` | All harness checks passed (**1,098,021** checks), 21 groups, 0 failures |
| `scripts/build-backend.sh` | **164 results** (95 tests + 65 subtests + 4 packages), 0 failures; helper `0.8.0-chargegarden.4.5` |
| `npm run check` (website) | 3 content + 83 asset + 6 HTTP, all pass |
| `scripts/build-app.sh` | success, zero warnings, ad-hoc signed; 16 intent structs + Control Battery action |
| `scripts/bench-headless.sh` | see bench table below |
| Offscreen renders | 35 snapshots in `docs/snapshots/relay1/before/`; helper writes attempted: 0 |

Bench baseline (ms unless noted):
- gapStartIndices 1440 realistic 0.0316; 8640 gap-heavy 0.1933
- boundedBreakPoints 1440 realistic 0.0395; 8640 alternating 0.1577; 8640 gap-heavy 0.4946
- plotSegments 240 sampled 0.0386; headlineState 0.0001; chartNote 8640 0.3749
- JSON decode 8640 pts 59.96; encode 61.46 (one raw day encodes to 1299 KiB)
- InsightsMath.sessions 8640 1.074; exposure 2.587; measuredChargeRate 0.626
- points(in:) 8640 alternating 0.6199; gap-heavy 0.9112
- TelemetryHistory.compact 8640 1.8013; firstIndex(atOrAfter) 0.0004

## Item status

### 1. Baseline — done
Numbers above, recorded before any edit.

### 2. Split Checks.swift — done (commit 52eaf11)
3,824-line `NativeApp/Checks.swift` became 15 per-group files + `ChecksSupport.swift`
(shared fixtures + new `NativeCheckContext`) + a 27-line `Checks.swift` entry point.
Behavior-preserving mechanical transform; evidence:
- textual reconstruction vs `HEAD`: all 3,612 moved lines identical modulo 27
  documented glue edits (26 dropped `let`/`var` keywords on hoisted declarations,
  1 explicit `self.` in a closure capture); fixture block verbatim
- 761 `check(` call sites before and after; precondition sites identical
- clean compile (zero warnings) of `build/native-checks` (compiled, not run)
- headless gate unchanged: 1,098,021 checks pass
- compile-exclusion globs updated in `check-headless.sh`, `bench-headless.sh`,
  `render-offscreen.sh` (`NativeApp/Checks*.swift`)

### 3. Split Widgets.swift — done (commit 1d6a5c0)
1,803-line `Widgets.swift` became `WidgetsCore`, `WidgetCharge`,
`WidgetSpecifications`, `WidgetsCharts` (TelemetryGraph/TelemetryChart/ChartSample/
inspection bar/runtime-estimate copy), `WidgetPowerMode`, `WidgetEnergy`,
`WidgetManualSleep`, `WidgetCalibration`, `WidgetMenuMetrics`. Verbatim regrouping
of already-independent top-level types; ordered concatenation reproduces the
original byte stream exactly; typecheck clean; headless gate unchanged.

