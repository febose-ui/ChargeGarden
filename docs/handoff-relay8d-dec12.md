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

Verification: `scripts/check-headless.sh` passed **1,105,726 checks, 0 failures** plus production compile. `scripts/build-backend.sh` passed: **178 backend test results, 0 failures** across apierror/daemon/client/config/smc/events, plus the three 3-second fuzz smoke windows and allocation benchmarks; it rebuilt the helper binary, but the generated binary change was not committed because the move is behavior-neutral and final C12 build evidence remains pending. `scripts/check-native.sh` not run (owner step).
