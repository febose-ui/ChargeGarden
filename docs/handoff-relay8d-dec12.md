# ChargeGarden relay8d handoff — 12 Dec 2026

Continues `docs/handoff-relay8c-dec11.md` (R8C-1…R8C-7 complete), `docs/handoff-relay8-dec11.md` (R8-1…R8-24 complete) and `docs/handoff-relay5-dec10.md` (R5/R7 items complete). Those items were not redone. `scripts/check-native.sh` was not run in relay8d because it opens windows and remains the owner's step. No privileged helper install/update, sudo, SMC/charging write, real-window interaction or installed-app replacement was performed.

## R8D-1 — Finish empty, error and unsupported states (C8)

Started by applying the relay8c carry-over exactly: `scripts/offscreen-render/Render.swift` charge-state contact-sheet work plus the six images in `docs/snapshots/relay8c/c8-states/`. Before editing further, the carried renderer rebuilt and a fresh six-state render was bit-for-bit identical to all six carried PNGs (SHA-256 MATCH), with `helper writes attempted: 0 []`.

Audit findings fixed in this item:

- The carried unsupported-firmware fixture used a nonexistent `chargeControlMode: "none"`; the real Go/Swift compatibility contract is `unsupported`, `legacy` or `firmware`. The fixture now uses the real `unsupported` wire value.
- A reachable helper whose compatibility response affirmatively lacks charging control still left Top Up enabled in the charge widget/menu because `topUpBlocker` had no capability input. Top Up is now blocked, and its firmware message correctly says charge control is unavailable rather than incorrectly blaming adapter control. Discharge keeps adapter-control wording; Stop keeps direct-control wording.
- Battery-changing commands now share a central no-battery preflight, and Top Up/Discharge/Stop/Resume availability can represent `noBattery` distinctly from a transient unread battery. A desktop Mac with no smart-battery service is explicit affirmative hardware evidence (`hardwareMissing`), never inferred from an ordinary failed laptop read.
- Unsupported firmware is now a distinct `LimitEnforcement.unsupported` state. Dashboard/popover guidance says charge control is unsupported, what still works (monitoring/insights), what is unavailable, and offers macOS Battery Settings rather than the irrelevant helper-install action. Menu VoiceOver/tooltip and hero/status copy no longer imply the configured limit is being enforced. Unknown capabilities remain permissive so an older helper is not misclassified.
- No-battery hardware gets a calm explicit banner and readout line (`No battery found…`), no retry button, neutral status/icon treatment, unavailable limit detail and disabled charge-limit controls. It does not fabricate 0% or 0 W: percentage/time/health/power values stay unavailable, while real adapter telemetry may still be shown.
- Typed daemon care errors now keep their machine code in `HelperConnectionMessage.helperError(code)` and localize at display time. This fixes a real language leak found in the first dashboard render: the English daemon-error render initially showed a Portuguese detail because the detail had been frozen at poll time. The temperature read error also states recovery (`retry automatically; no action is needed`).
- The renderer now covers ten deterministic states (charging, on battery, full, no data, helper missing, unsupported firmware, no battery hardware, last-known reading with failed refresh, typed daemon error, empty history) in light/dark, English/Portuguese and accessibility size. Its telemetry fixture keeps the synthetic failed read permanent even if a widget-appearance refresh occurs. Full dashboard renders capture the typed daemon-error footer where that state is actually surfaced.

Regression evidence:

- New `hardwareStateRegression` pins older-helper permissive fallback, affirmative unsupported-firmware classification, correct per-action firmware copy, no-battery action blocking and central preflight, neutral no-battery readout, no retry for absent hardware, status/Shortcut truthfulness, unsupported menu copy and dynamic typed-helper-error localization.
- Existing daemon-error wire parity, typed error and localization suites updated for the recovery copy.
- Gate after the final C8 implementation: `scripts/check-headless.sh` passed **1,105,726 checks, 0 failures** plus production compile. Earlier intermediate gate runs caught and fixed the design-token spacing ratchet and exact Portuguese copy expectation.
- Render evidence: `docs/snapshots/relay8d/c8-states/` contains **20 PNGs**: charge-state popover/hero/a11y contact sheets in both themes and both languages, typed-daemon-error dashboard renders in both themes/languages, and empty/unreported-history chart renders in both themes/languages. Both final render passes printed `helper writes attempted: 0 []`.
- Visual inspection of the English/Portuguese daemon-error footers confirmed matching localized recovery copy; the last-known/failed-refresh popover crop shows `Last known`, the failed-refresh line and Retry; no-battery renders show explicit unavailable hardware copy and placeholders rather than fabricated zeros.

Open within C8/C11: no-battery and unsupported-firmware behavior is source/render verified only through synthetic fixtures, as required; real desktop-hardware and firmware-matrix behavior remains owner verification. `scripts/bench-headless.sh`, backend Go tests, website checks and `scripts/build-app.sh` are final C12 gates, not claimed for this item.

## R8D-2 — Split mixed-responsibility Swift/Go seams (C9 first pass)

Measured the largest production files before editing. The largest Swift entries are dominated by intentional single-purpose copy/translation tables or already-split check/render files; `AppTextPortuguese.swift` is a data table, not a mixed-responsibility view. Two real remaining seams were split without changing behavior:

- `NativeApp/PowerFlow.swift` mixed power-flow composition/interaction with reusable node/connector primitives. It shrank **344 → 272 lines**; the extracted primitives are `NativeApp/PowerFlowNodes.swift` (**74 lines**). The small total increase is only the second file's imports.
- `NativeApp/Backend/pkg/daemon/calibration_control.go` mixed runtime pause/resume/cancel/status control with cron schedule mutation/postpone/skip helpers. It shrank **311 → 204 lines**; scheduling is now `calibration_schedule.go` (**118 lines**). The total increase is the new file's license/import header; no function body changed beyond moving and gofmt import cleanup.
- Updated the two source scanners that intentionally assert scaling/accessibility implementation details so they follow `PowerFlowNodes.swift`; this is test-location maintenance, not a weakened assertion.
- No dead or duplicated helper in these seams survived the move, so none was removed. Larger copy tables and chart files were left intact because their contents are already cohesive.

Duplicate/dead-code audit after the split: the apparent Go duplicates in `pkg/gui/actions.go` (`startCalibration`, `pauseCalibration`, `setLimit` and related names) are not duplicated daemon logic. They are client-side menu-controller actions reachable through the legacy `BATT_RUN_GUI`/`batt-gui` command surface in `cmd/batt/main.go`, and they call the daemon through `pkg/client` rather than sharing daemon internals. Removing or merging that reachable CLI/menu surface would be a behavior change, so it was left intact. Swift duplicate names found by the scan are type-local methods with different semantics, not shared-helper duplication. No safely removable dead code was established beyond the two extracted seams above.

Verification: `scripts/check-headless.sh` passed **1,105,726 checks, 0 failures** plus production compile. `scripts/build-backend.sh` passed: **178 backend test results, 0 failures** across apierror/daemon/client/config/smc/events, plus the three 3-second fuzz smoke windows and allocation benchmarks; it rebuilt the generated helper binary, and that generated resource was committed with the split so the bundled executable and source archive remain in step. `scripts/check-native.sh` not run (owner step).

## R8D-3 — Correct and localize website evidence (C10)

Audited `index.html`/`pt.html` against current product behavior rather than treating the site as copy-only polish. Three stale or missing claims were real accuracy defects:

- The platform chip claimed **“Apple silicon & Intel”**. `FEATURES.md` explicitly says this build targets Apple Silicon with macOS 15+ and claims no Intel/older-macOS parity, so both pages now say **“Apple silicon · macOS 15+”**.
- The charge-limiter card implied the whole 20–100% range was always available. The app gates limits below 80% behind the explicit lower-limits setting, so both pages now state the 80–100% default and the opt-in 20% lower range.
- The site did not represent adapter control/discharge and described time estimates only generically. Both pages now include supported-Mac adapter control, a measured time estimate in the menu-bar card, and copy explaining that thin data is shown as rough instead of precise.

Visual evidence was also stale in two ways: the embedded dashboard still showed the pre-C3 `On power / No time estimate` hero state, and the Portuguese page embedded the English dashboard. Fresh synthetic-dashboard renders were produced with `scripts/render-offscreen.sh … docs` (`helper writes attempted: 0 []`), then compressed into content-hashed localized WebP assets. English and Portuguese now use separate localized light/dark dashboard artwork at the established 640×765 site size. The incorrect `height="766"` attribute was corrected to the actual 765 px.

Website render evidence: `docs/snapshots/relay8d/website/` contains four full-page offscreen WebKit screenshots (`en-light.png`, `en-dark.png`, `pt-light.png`, `pt-dark.png`; 960 px CSS width, full page height). Visual review confirms the Portuguese dark hero now shows localized app copy (`Painel`, `A manter a carga`, `Oscilação`) and both languages use the corrected platform chip and adapter-control card. `docs/snapshots/relay8d/website-src/` retains the current English light/dark app-render sources used during asset preparation.

Verification: `npm run check` passes **19 content/localisation/accessibility checks**, **6 local asset checks** and **8 HTTP route checks**. Page weight is **63,754 bytes English / 65,694 bytes Portuguese**, below both the 70,000-byte enforced budget and the prior 67,228-byte measurement. `AGENTS.md` operational check counts were updated for the current headless/backend/website totals. `scripts/check-native.sh` not run (owner step).

## R8D-4 — Keep unknown Low Power Mode support unknown (C11)

Defect found by auditing capability states rather than only the happy path: `lowPowerSupported` defaulted missing `/garden/power` evidence to **true**. A helper that had not yet returned the power endpoint (or an older/partially failed helper response) therefore presented Low Power Mode as supported and enabled the control before ChargeGarden had any affirmative support evidence. High Power Mode already treated missing evidence as unsupported; Low Power Mode was inconsistent.

Fixed without changing the affirmative hardware matrix:

- `lowPowerSupported` is true only for an explicit helper `lowSupported: true` value.
- A missing value is a distinct unknown state. The Power Mode card disables the picker and shows the existing truthful `Checking hardware support…` copy rather than either claiming support or claiming the Mac is unsupported.
- URL/Shortcut/App Intent actions are conservative: unknown support is rejected with `Low Power Mode support is still being checked.`; explicit `false` keeps the existing `isn't available` refusal. Portuguese exact-key copy was added.
- `PowerModeWidget` equality now includes support-known-ness, so a transition from unknown to known redraws the control even when both unsupported and unknown would otherwise share the same disabled boolean.

Regression evidence: `controlWidgetEqualityRegression` now pins that missing evidence is neither support nor presentation-equivalent to affirmative support. `scripts/check-headless.sh` passed **1,105,728 checks, 0 failures** plus production compile. `scripts/check-native.sh` not run (owner step).

## R8D-5 — Final gates and relay closeout (C12)

Final verification at the relay8d tip:

- `scripts/check-headless.sh`: **1,105,728 checks, 0 failures** plus production compile typecheck.
- `scripts/build-backend.sh`: **178 passing test results, 0 failures** — daemon 134, config 25, SMC 8, apierror 4, client 4, events 3. The three fuzz smoke windows passed (`FuzzFileLoadAndReaders`, `FuzzParseControlMagSafeMode`, `FuzzParseEnergyProcesses`) and the four allocation benchmarks passed (`MaintainLoopLegacy`, `GardenSave`, `UnifiedTelemetryEncoding`, `LoopRecorderAdd`). The rebuilt generated `NativeApp/Resources/batt` and backend source archive are committed with this closeout so the bundled executable/source evidence match the final tree.
- `npm run check`: **19 content/localisation/accessibility checks, 6 local asset checks and 8 HTTP route checks**; page weights **63,754 bytes English / 65,694 bytes Portuguese**.
- `scripts/bench-headless.sh`: exit 0. Representative final measurements include realistic worst estimate scan **0.0318 ms**, hostile-history scan **0.0036 ms**, cached estimate scan **0.0000 ms**, menu-bar readout refresh **0.0262 ms**, week chart windows capped at 238–240 plotted points, two-year health at 136 plotted points, and one `/telemetry?power=0` plus one `/config` hit across six visible idle ticks.
- `scripts/build-app.sh`: exit 0; `build/ChargeGarden.app` signed, with successful English and Portuguese App Intents metadata export.
- `scripts/check-native.sh`: **not run**, as required, because it opens windows/status items and remains the owner's interactive step.

No privileged helper install/update, sudo, SMC/charging write, hardware-changing flow, installed-app replacement, real-window interaction or force-push was performed. All UI evidence came from synthetic/headless/offscreen renders.

