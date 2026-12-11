# ChargeGarden relay 8c handoff — 11 Dec 2026

Worktree: `relay8c-chargegarden-de-85b02f8d4f629779`, branch `relay8c/chargegarden-dec11b`, created from the relay8b tip b225740 (level with PR #9). Read `docs/handoff-relay8-dec11.md` first: R8-1 through R8-24 are complete and must not be redone. Read `docs/handoff-relay5-dec10.md` for R5-1 through R5-10 and R7-1 through R7-51, also complete. This file only records relay8c items, numbered R8C-1 onward.

Rules kept: no privileged helper install/update/contact, no SMC or charging writes, no sudo; `scripts/check-native.sh` is **not** run because it opens windows (owner step). Verification is headless gates plus offscreen renders. No other worktree is edited.

## Starting state

- Carry-over check: `/Users/ops/.t3/worktrees/ChargeGarden/relay8b-chargegarden-de-2449c6f9ad091ca1` was clean (`git status --short` empty), so there was nothing to carry.
- Start tip: b225740 (`Record R8-24 chart-time handoff`), level with `origin/relay4/chargegarden-dec09`.
- Known inherited gates at b225740: `scripts/check-headless.sh` **1,105,650 checks, 0 failures**, production compile passed; `scripts/build-app.sh` builds and signs `build/ChargeGarden.app`.
- `scripts/check-native.sh`: not run (opens windows), per relay rules.

## Items

### R8C-1 — Full-surface UI deslop audit and targeted cleanup

Audit evidence being assembled under `docs/snapshots/relay8c/`:

- `c1-before/`: 120 images from the inherited audit matrix — every navigation page/settings tab plus the default popover, in light/dark × English/Portuguese × default/accessibility-5. Render log: `helper writes attempted: 0 []`.
- `c1-after/`: 148 images in the expanded matrix — every navigation page/settings tab, all three popover presets, onboarding and language-specific clipped menu-bar item variants, in light/dark × English/Portuguese × default/accessibility-5 where Dynamic Type applies. Final render log: `helper writes attempted: 0 []`.
- `c1-contact/`: contact sheets used for page-by-page visual inspection.

Per-surface audit result:

| Surface | Finding | Disposition |
|---|---|---|
| Dashboard / hero | At the 920 pt minimum width the fixed five-stat row truncated Portuguese labels/details (`Potência do…`, `se estiver desligado…`, heat-limit detail); the preset row only fit side-by-side by squeezing `Armazenamento` into an ellipsis. | Fixed: stat tiles are adaptive and translated label/detail copy wraps; the hero presets move below the slider unless they have at least 320 pt. Before/after: `c1-before/light-audit-dashboard-pt.png` vs `c1-after/light-audit-dashboard-pt.png`. |
| Dashboard widgets, Power Flow, charts | No truncating or overlapping copy found in the inspected default/accessibility light/dark English/Portuguese renders; dense but aligned. | No code change. |
| Insights | Hierarchy and spacing held; no truncation found in the audit matrix. The fixture intentionally includes a missed deadline to expose the warning state. | No code change. |
| Charge Control | Copy and controls remained aligned. Native switches draw in the inactive/offscreen style because captures are non-key borderless windows; this is a renderer artifact, not evidence that the real control lost its active tint. | No app code change. |
| MagSafe LED | Sparse but complete; no truncation or misleading copy. | No code change. |
| Power & Sleep — Energy | The card title `Low Power Mode` was repeated verbatim as the only picker label. | Fixed: picker label is now `Low Power Mode policy` / `Política do modo de baixo consumo`. |
| Power & Sleep — Sleep | Controls and advanced disclosure remained reachable and aligned, including accessibility-5 Portuguese. | No code change. |
| Automation — Schedules | Rows wrapped correctly at accessibility-5 Portuguese; task-result sentences remain in the language in which they were recorded (a localisation issue for C6, not a layout defect). | No C1 code change. |
| Automation — Shortcuts | URL/action controls fit; no truncation found. | No code change. |
| Menu Bar settings | Catalogue wraps rather than truncates in Portuguese and accessibility sizes. | No code change. |
| Popover settings | Style rows and widget controls fit; no truncation found. | No code change. |
| Appearance | `Dashboard Layout` was filler copy with no action. | Fixed: the card now has `Open Dashboard Layout Editor`, which switches to the dashboard and enables the real edit mode. |
| General settings | Long explanations wrapped in both languages; no layout truncation found. | No code change. |
| Feature Finder | Every usable row repeated `Available`, and the final row had a trailing divider. | Fixed: availability copy appears only for exceptions such as unsupported hardware/helper states; the trailing divider is gone. Before/after: `c1-before/light-audit-features.png` vs `c1-after/light-audit-features.png`. |
| Diagnostics | Compact and readable; no layout defect found. | No code change. |
| Popover — minimalist/health/power | The inherited matrix covered only the default style. | Renderer coverage added for all three styles in every theme/language/type-size combination. No production layout defect found in inspected captures. |
| Onboarding | The inherited matrix did not cover onboarding. accessibility-5 Portuguese wraps the welcome title and actions without clipping. Inline battery-bar labels intentionally step out at very large text rather than clipping; the accessibility label retains the values. | Renderer coverage added; no production code change. |
| Menu-bar item | The inherited matrix did not cover it. The first new renderer pass accidentally reused the last Portuguese locale for the nominal English capture. | Renderer fixed to emit language-suffixed English and Portuguese menu-bar evidence. |

Structural regression coverage: `uiDeslopRegression` pins the adaptive stat grid, wrapping tile copy, minimum preset width, Feature Finder exception-only availability/trailing divider, distinct Low Power policy label, and shared dashboard-layout editing state. `fullPageAuditMatrixRegression` now requires the popover styles, onboarding and menu-bar audit coverage.

Verification: `scripts/check-headless.sh` passed **1,105,663 checks, 0 failures** and production compile after all C1 source and renderer changes. `scripts/check-native.sh` was not run, per relay rules.

### R8C-2 — Measured-value truthfulness sweep

Source-key audit. “Correct” means the displayed quantity is the named source measurement (or a clearly labelled ratio/derived value), converted with the units below, and unavailable keys never become measured zeros.

| Displayed value / surface | Source key(s) | Unit conversion / derivation | Audit result |
|---|---|---|---|
| Battery Percentage (menu/popover/dashboard/specs) | `CurrentCapacity` | integer percent, 0…100 | Correct; unavailable reading remains `—%`. |
| Hardware Percentage | `AppleRawCurrentCapacity / AppleRawMaxCapacity` | ratio ×100, floored for display | Correct; distinct from macOS percentage and unavailable as `--`. |
| Charging / power-source state | `IsCharging`, `ExternalConnected`, `AppleRawExternalConnected` | booleans only when the keys exist | Correct; missing keys remain unknown rather than false. |
| Cycle Count | `CycleCount` | count | Correct; explicit availability distinguishes a real zero from absence. |
| Design Capacity | `DesignCapacity` | mAh | Correct. |
| Maximum Capacity / Health | `AppleRawMaxCapacity`, ratio over `DesignCapacity` | mAh and percent | Correct; the same maximum-capacity ratio feeds menu/spec/health surfaces. |
| macOS Capacity | `NominalChargeCapacity` | mAh | Correct; not mixed with maximum capacity. |
| macOS Condition | `BatteryHealth` / IOPS condition | enum-like OS text, translated only when recognised | Correct. |
| Temperature | `Temperature` | deci-kelvin → °C (`raw/10 − 273.15`), optional °F display conversion | Correct. |
| Battery Voltage | `Voltage` | mV → V | **Defect fixed:** a missing/implausible key previously rendered as `0.00 V`; now unavailable. |
| Battery Current | `Amperage` | signed mA → A | **Defect fixed:** the UI derived current back out of watts/voltage, so a valid −1,000 mA reading with invalid/missing voltage became `+0.00 A`. The signed key is now stored directly; fixture renders `-1.00 A`. |
| Battery Power | `Voltage × Amperage` | mV×mA → signed W | **Defect fixed:** missing operands previously became a fabricated idle `0 W` in metrics and Power Flow; now unavailable. A real measured zero remains zero. |
| Power Flow adapter/battery/Mac paths | `SystemPowerIn`, signed battery power, `SystemLoad` | mW→W; conservation fallback only when battery power really exists | **Defect fixed:** absent battery operands no longer infer an adapter-only Mac load or suppress the “battery power isn't reported” explanation. |
| Adapter Power | `PowerTelemetryData.SystemPowerIn` (fallback V×A only when both live telemetry fields exist) | mW → W | Correct. |
| Adapter Voltage / Current | `PowerTelemetryData.SystemVoltageIn` / `.SystemCurrentIn` | mV→V, mA→A | Correct; `AdapterDetails` contract ceilings are not presented as live draw. |
| Adapter Rated Power | `AdapterDetails.Watts` | contract ceiling W | Correct; labelled rated power and not mixed with live power. |
| System Load / Mac power | `PowerTelemetryData.SystemLoad` | mW → W | Correct; unavailable telemetry remains a dash. |
| Adapter conversion loss | `PowerTelemetryData.AdapterEfficiencyLoss` | mW → W | Correct internally; only accepted when adapter input exists. |
| OS time estimate | `AvgTimeToFull` / `AvgTimeToEmpty` | minutes, direction gated by charging/source facts | Correct after R8-22/R8-24; re-audited here with no new unit defect. |
| History battery power | live `Voltage × Amperage` | signed W stored beside explicit availability | **Defect fixed:** history/export previously wrote `0.00` when operands were absent. New rows write an availability flag; CSV exports blank for absent operands and `0.00` only for a real measured zero. Legacy nonzero values remain measurements; ambiguous legacy zero is treated conservatively as unavailable. |
| History system power | live `PowerTelemetryData.SystemLoad` | W | Correct; optional and blank/unavailable when absent. |

Regression evidence:

- `metricFormattingProperties` pins the exact zero-voltage/valid-current fixture (`Voltage: 0`, `Amperage: -1000` → `-1.00 A`), absent-current/absent-voltage dashes, measured-idle zero, Power Flow missing-operand behaviour, the cross-surface availability invariant, and history CSV blank-vs-zero export.
- `ChecksPowerSources.swift` also pins the missing-battery Power Flow copy for the GUI check suite.
- `scripts/offscreen-render/Render.swift` now gives the normal fixture an explicit measured zero current and adds a focused `missingpower` render mode covering dashboard, popover and menu-bar metric text in light/dark × English/Portuguese.
- Render evidence: `docs/snapshots/relay8c/c2-missingpower/` contains 12 images (dashboard, popover and menu-bar metric text in light/dark × English/Portuguese). Example: `light-missingpower-dashboard.png` shows Battery Voltage `—`, Power Flow Battery `—`, and honest `On power / No time estimate` while independently reported adapter/system power remains visible; `light-missingpower-menubar.png` shows dashes rather than invented zeros. Render log: `helper writes attempted: 0 []`.
- Verification: `scripts/check-headless.sh` passed **1,105,677 checks, 0 failures** and production compile.
### R8C-3 — Unified measured time estimates with smoothing and confidence

Surface audit:

| Surface | Before | After |
|---|---|---|
| Dashboard hero Time tile | Instantaneous `BatteryTimeCalculation`, with the macOS directional estimate still used as a fallback value. | Uses `BatteryModel.measuredTimeEstimate`, the shared measured calculation with the configured averaging window. No macOS estimate is substituted when measured power is missing. |
| Battery Level chart caption | Used the measured calculation only when live, but otherwise fell back to the OS directional sentence, so the chart could disagree with the hero. | Uses the same measured estimate. Missing data says `No measured time estimate`; stale data is prefixed as last known; post-wake/power-source transitions remain paused. |
| Menu-bar `remaining` / Battery Specifications row | Showed the OS `AvgTimeToFull`/`AvgTimeToEmpty` compact value, a different oracle from the hero/chart. | Shows compact text generated from the same measured estimate (`↑` charging-to-limit, `↓` runtime), and withholds it unless the underlying battery readout is live. |
| Popover | No independent estimate implementation; it hosts the same dashboard widgets. | Inherits the unified hero/chart behavior. |
| Power chart runtime line | Already a distinct, explicitly labelled battery-only current/historical-average estimate. | Left semantically distinct rather than falsely collapsed into the directional hero estimate; it shares the same measured-consumption rules and is labelled `Battery-only` / average. |
| Notifications, Shortcuts/App Intents results, history rows | Audit found no time-estimate value to route. | No code change. |
| Website copy | Deferred to C10 because site accuracy is its own relay item. | No C3 change. |

Implementation and defects fixed:

- Added `BatteryTimeCalculation.rates` to average measured consumption/charge power inside the existing `remainingAverageMinutes` window. A positive charge rate comes only from measured positive battery watts; consumption continues to use the C2 `MeasuredConsumption` rule. Missing battery operands never contribute a zero-rate sample.
- `BatteryModel.measuredTimeEstimate` is now the single model entry point used by the hero, Level chart and menu/specification metric. Current-only mode (`0`) remains explicitly instantaneous. In an averaging window with fewer than three power-bearing samples, the estimate is still shown but marked low-confidence rather than jumping around as if it were a stable average.
- Low-confidence copy is consistent: full text uses `roughly …` / `cerca de …`; compact menu text prefixes `~`; the hero detail adds `rough estimate` / `estimativa aproximada`.
- Stale data is no longer presented as live: the hero detail appends `last known` or `last known · failed`; the Level chart uses explicit last-known/out-of-date/paused copy; the menu strip remains `—` until a live post-transition read exists.
- Offscreen menu-bar fixtures no longer hand-assemble an OS estimate with `BatterySystemTimeEstimateCopy`; they call the same `model.measuredTimeEstimate` path as production.

Regression evidence:

- `HarnessInsights` pins charging-to-limit, plugged-idle runtime, on-battery runtime, missing measured consumption, smoothed-window averaging, spike resistance, missing-data copy and compact direction/confidence menu text.
- `telemetryEstimateEqualityRegression` now also pins cross-surface consistency: the model estimate, Level chart and menu metric agree in current mode (`Time Remaining: 2h 20m` / `↓2h20`), and an undersampled 15 minute average is consistently marked (`Time Remaining: roughly 2h 20m` / `~↓2h20`).
- `ChecksEstimates` was updated so the GUI suite expects measured menu/chart values while retaining the OS parser/freshness diagnostics tests.
- Render evidence: `docs/snapshots/relay8c/c3-time/` contains 11 images. `light-charttime.png` and `light-charttime-pt.png` show the hero and Level chart agreeing (`2h 50m`) in English and Portuguese; accessibility-5 variants wrap without truncation; `light-menubar-variants.png` and `dark-menubar-variants.png` show the compact measured menu estimate. Both render passes logged `helper writes attempted: 0 []`.
- Verification after the production, renderer and native-check updates: `scripts/check-headless.sh` passed **1,105,683 checks, 0 failures** and production compile. `scripts/check-native.sh` was not run, per relay rules.
### R8C-4 — Long-history memory, disk and redraw bounds

Measurement first: `scripts/bench-headless.sh` did not compile because its derived-cache benchmark still constructed `TelemetryGraph.DerivedKey` without the copy-language and temperature-unit fields added to production cache keys. That meant the existing long-history performance guard could not run at all. Fixed the benchmark key; no production behavior changed.

Measured results after repair (`/tmp/relay8c-c4-bench-final.log`):

- Worst realistic writer cadence, one sample/second for 24 h: raw input **86,400 points / 11,826 KiB JSON**; production compaction (last hour dense, prior 23 h at one minute) bounds it to **4,981 points / 700 KiB JSON / 428 KiB array stride**. Compaction itself costs **2.28 ms** for that adversarial one-second day and runs at most once per minute.
- Two-year hourly hostile/imported chart input (17,568 rows) remains downsampled to the chart budget: level **238 plotted points / 0.38–0.43 ms**, power **238 / 0.37–0.43 ms**, health **136 / 1.12–1.24 ms** across the two measurement runs. Uncached 8,640-point derived series cost **0.58–0.70 ms**; memoized redraw cost is **0.0001 ms**.
- Production chart windows are limited to at most 24 h and use binary search for the lower bound, so older history outside the window is not scanned on every redraw. Long-term health history lives in the daily store, not as two years of second-resolution telemetry.

Acceptance disposition: telemetry memory/disk were already bounded by the existing compaction and 24 h persisted-history policy, so no new production downsampler was needed. Added deterministic bench guards that fail if the one-second compacted shape exceeds **5,100 points**, **800 KiB JSON**, or **500 KiB array stride**; the existing chart-point budget remains unchanged. No bench budget was loosened.

Regression evidence: `HarnessInsights` already pins bounded/fast large-history loading, truncated-tail salvage and export scale; the repaired bench now executes the week/two-year chart budget guards again. `scripts/bench-headless.sh` passes with the numbers above. Verification: `scripts/check-headless.sh` passed **1,105,683 checks, 0 failures** and production compile. `scripts/check-native.sh` was not run, per relay rules.
### R8C-5 — Popover/menu-bar cost audit and estimate-window scan reduction

Measurement and audit first. The hosted optimized offscreen perf mode (`scripts/render-offscreen.sh … perf` with `RENDER_FLAGS=-O`) reports main-thread CPU for host/update/layout separately from non-representative software rasterisation. On the inherited implementation the 2,101-point fixture measured: popover cold host+update+layout median **89.49 ms** (min 78.70), popover live battery update median **19.46 ms**, dashboard cold median **1,465.36 ms**, dashboard live update median **91.35 ms**. A later focused run measured cold popover host+update+layout at **60.67 ms** and reattaching the already-warm hosted view to a fresh cold window at **59.24 ms**. Those two runs are not a before/after performance claim (loop methodology and machine load differed); their useful result is diagnostic: warm SwiftUI view reuse does not materially reduce the cost when a new AppKit window still has to be attached and laid out, so the remaining open cost is dominated by window/layout work rather than telemetry arithmetic. Production already retains the real popover for 30 s, reuses it while warm, then releases the hosting controller and trims icon/image caches; the existing lifecycle regressions still pin that behavior.

Idle menu-bar memory was inspected read-only with `scripts/measure-footprint.sh` against the installed running copy. Over a one-minute sample it stayed flat: **7 samples, 164.5–167.8 MB footprint, 3,360 KB spread**, and `ps` sampled **0.0% CPU**. This is not a controlled build of this branch and does not prove absence of a longer-term leak, but it found no idle growth during the audit window.

The controllable per-tick defect was in the C3 unified measured estimate: the hero, Level chart and menu-bar `remaining` metric could each rescan the whole telemetry array for the same averaging window. Fixed it in two layers:

- `BatteryTimeCalculation.rates` now binary-searches the time-ordered history to the exact averaging window instead of filtering every historical point. Boundary behavior is unchanged: both window endpoints are included and future samples are excluded.
- `TelemetryHistory.timeEstimateRates` memoizes that window by telemetry content revision, averaging-window minutes, and a five-second time bucket. Multiple surfaces in one refresh share one scan, while a new sample, compaction/restoration or bucket rollover still invalidates it.

Same-binary benchmark evidence (`build/bench-headless`, rerun after the final compile; log `/tmp/relay8c-c5-bench-rerun.log`):

| Workload | Legacy all-history scan | Binary-searched scan | Shared-cache hit |
|---|---:|---:|---:|
| 4,981-point realistic worst shape (one-second compaction bound) | **0.0806 ms** | **0.0340 ms** | **0.0000 ms** |
| 8,640-point hostile long history | **0.0600 ms** | **0.0038 ms** | **0.0000 ms** |

Guards added in the headless gate: exact window-boundary expectations, a recomputation-count regression proving two same-bucket callers share one scan, bucket rollover recomputes, and telemetry-content mutation invalidates the cache. The benchmark also keeps a consumed legacy comparator so the before/after numbers cannot be optimized away. No timing budget was loosened.

Verification: `scripts/check-headless.sh` passed **1,105,687 checks, 0 failures** and production compile; `scripts/bench-headless.sh` passed with the measurements above. `scripts/check-native.sh` was not run, per relay rules.
### R8C-6 — Portuguese/localisation leak sweep, stored history copy and live status language

Audit method: OCR'd all 19 light Portuguese images from the expanded C1 audit matrix with `tesseract`, then compared the output against the 935 multiword English keys in `PortugueseCopy.table` and manually inspected the remaining hits. Exact hits were classified rather than blindly treated as defects: `35W USB-C Power Adapter` is the adapter's hardware product name, and `Morning top-up` / `Monthly calibration` in the schedule rows are user-editable task names that must not be machine-translated. Three real defects remained:

1. The task-history renderer fixture contained hand-written legacy English result sentences that production did not even use, and the real persisted-history design kept rendered app copy frozen in the language active when the event happened. After a language switch, Portuguese history could still show English completion, missed-run and error sentences.
2. Generated history titles had the same problem, but schedule titles are user-editable names, so blindly translating every matching string would corrupt user data.
3. The footer helper status was stored as rendered text. A live switch to Portuguese could leave `Charging helper connected` in English until the next helper poll. OCR also exposed one translation-table leak: the Portuguese sentence for re-enabling sleep embedded the English feature name `Sleep Control`.

Fixes:

- Added `StoredCopyLocalization`: exact English/Portuguese matches and `{placeholder}` templates are re-rendered in the active copy language in either direction, recursively localizing template values when they are themselves known copy. Arbitrary user/error detail is preserved rather than guessed at. This covers legacy persisted rows without requiring destructive migration.
- Added `TaskHistory.titleOrigin` for new rows. Schedule-run titles are `.user` because `task.name` is editable user data; application events such as Shortcut runs, longevity, lock-screen and app-close resume messages are `.application`. Legacy rows without provenance are conservative: only unambiguous generated shapes (`Shortcut · …` and named system-event titles) are remapped, while names such as `Monthly calibration` remain exactly as saved.
- Task-history rows now display through `displayTitle`/`displayResult`; the offscreen fixture uses real production history copy rather than invented legacy sentences and includes both user schedule names and a generated Shortcut title.
- Added `BatteryModel.displayMessage`: connection-status footer text is generated from `helperMessageKind` at display time, so it follows a live language switch immediately. Transient action/error messages still remain event copy.
- Corrected `Sleep Control` inside the Portuguese translation to `Controlo de suspensão`, made the advanced-sleep sentence use the same translated feature name, and added `Sleep Control` to the embedded-English feature-name scanner ratchet.

Regression evidence:

- `HarnessLocalisation` now pins exact and template reverse translation in both directions, preservation of arbitrary user task names, provenance-aware generated Shortcut titles (`Shortcut · Set charge limit` → `Atalho · Definir limite de carga`), conservative legacy system titles, the raw persisted-row display path, pseudo-render coverage, and helper-status live switching (`message` remains the old event string while `displayMessage` is immediately Portuguese).
- Existing source scanners remain green: every referenced `CopyText` key has exactly one Portuguese entry, placeholders match, raw prose/unit literals are scanned across production sources, and Portuguese values cannot embed the expanded list of English feature names.
- Render evidence: `docs/snapshots/relay8c/c6-l10n/` contains six focused task-history images (light/dark × English/Portuguese/pseudo). The Portuguese image shows `Concluído`, `Não foi possível retomar a carga`, `Ocorrência perdida ignorada…`, `Atalho · Definir limite de carga` and footer `Auxiliar de carregamento ligado`; user-supplied schedule names remain unchanged. The pseudo image stretches those app-generated history sentences. `docs/snapshots/relay8c/c6-sleep/` contains light/dark Portuguese sleep renders with `Controlo de suspensão`, no embedded `Sleep Control`. Both render passes logged `helper writes attempted: 0 []`.

Verification: `scripts/check-headless.sh` passed **1,105,700 checks, 0 failures** and production compile. `scripts/check-native.sh` was not run, per relay rules.
### R8C-7 — accessibility fourth pass: chart trends plus ratchet audit

Audit table:

| class | evidence audited | result |
|---|---|---|
| Chart VoiceOver | `TelemetryChart.accessibilitySummary` and every chart call site | **Defect fixed.** Summaries already counted samples, range, min/max and gaps, but did not say the direction of the data. They now append localized overall trend copy: rising/falling endpoint movement or a roughly-steady mean. A 5%-of-visible-spread deadband avoids turning endpoint noise into a false trend. |
| Reduce Motion | every `.animation`, `withAnimation`, `.transition` and continuous `TimelineView` candidate in `NativeApp` | No new defect. Shared `Motion` animations collapse to zero-duration under the system setting; power-flow, battery-bar, charge-ring and status-pulse continuous timelines are explicitly paused by Reduce Motion/low-power/hidden-state inputs. |
| Increase Contrast | `DS.strokeOpacity`/`DS.hairline` implementation and all production source uses | No new defect. Faint hairlines strengthen to at least 0.5 opacity, strong strokes are unchanged, and raw Material remains banned. |
| Keyboard reachability | action-bearing gestures, icon-only buttons, popover edit handle, chart inspection, settings search and menu-bar ordering controls | No new defect. The scanner still forbids action-bearing `.onTapGesture`; the popover handle is focusable and Space/Return-operable; charts inspect with arrows/Escape; settings results wrap/clamp with Up/Down and open with Return. |
| Exact-control jump | `SettingsSearchCatalog` entries, anchor presence and `scrollToSettingsTarget` | No new defect. Every catalog entry has an exact anchor; jumps use an unanimated scroll under Reduce Motion. |
| Focus order / onboarding | `GuidanceViews` and settings control construction | No new visual-order defect found. Onboarding uses native controls in reading order and now has a permanent regression pinning the primary Continue action's `.keyboardShortcut(.defaultAction)`. |

Implementation: `accessibilityTrend(samples:valueText:)` sorts chart samples by time, compares first and last values with the deadband, and returns one of three localized sentences. Examples now covered by tests: `Trend: rising from 75.0 to 80.0.`, `Trend: falling from 80.0 to 75.0.`, and `Trend: roughly steady around …`. Portuguese translations are `Tendência: a subir…`, `a descer…` and `aproximadamente estável…`; placeholders are checked by the localisation scanner.

Regression evidence: `chartAccessibilitySummaryChecks` now covers rising, falling and noisy-steady data; existing `accessibilityPass4Checks`, `popoverKeyboardAccessRegression`, `settingsSearchChecks`, exact-anchor catalog checks and onboarding VoiceOver/layout regressions remain green, and the onboarding default-action shortcut is now pinned.

Verification: `scripts/check-headless.sh` passed **1,105,704 checks, 0 failures** and production compile. `scripts/check-native.sh` was not run, per relay rules.
