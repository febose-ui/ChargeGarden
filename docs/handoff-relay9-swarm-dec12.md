# ChargeGarden relay9 swarm integration handoff — 12 Dec 2026

This is the integration record for the 12 Dec ChargeGarden swarm. The swarm ran in sequential-chain mode: each finished `-seq` lane branched from the previous lane tip, so the integration base already contains the finished lanes in order. `scripts/check-native.sh` was **not run** because it opens windows and remains the owner's step. No sudo, privileged-helper install/update, SMC write, charging/calibration/discharge change, real-window interaction, full-screen capture, or installed-app replacement was performed.

## Chain and merge audit

- Seed/base: `c759eaf` (`relay8d/chargegarden-dec12`, also `origin/relay4/chargegarden-dec09` when first fetched).
- Integration branch: `relay9/chargegarden-integrate-final-dec12` in this worktree only.
- Carry-over: `/Users/ops/.prompts/20261212/swarm/carry/chargegarden/` contained no unapplied patch or untracked archive; nothing had to be applied or moved into `applied/`.
- Ready finished lanes, in chain order:
  1. `relay9/chargegarden-backend-seq-dec12` at `72fe6b8` — already an ancestor of HEAD.
  2. `relay9/chargegarden-model-telemetry-seq-dec12` at `31b8aa3` — already an ancestor of HEAD.
  3. `relay9/chargegarden-ui-a11y-seq-dec12` at `010ea2b` — already an ancestor of HEAD.
  4. `relay9/chargegarden-localisation-site-seq-dec12` at `f3398d9` — same commit as the integration starting HEAD.
- Because all four ready lane branches were already ancestors, no merge commit was required and there were no merge conflicts. The logical lane order remains backend → model/telemetry → UI accessibility → localisation/site.
- The non-`-seq` branches `relay9/chargegarden-backend-dec12`, `relay9/chargegarden-model-telemetry-dec12`, and `relay9/chargegarden-ui-a11y-dec12` were inspected and are empty interrupted stubs: each has only a handoff-start commit touching its own handoff file. They were not merged, as required.
- `harness`, `settings-intents`, and `charts` remained queued in the manifest and have no local `-seq` branches. They are not part of the completed chain and are listed as follow-ups below.
- No other `origin/relay9/*` branches existed when checked.

## Merged lane summary

### SW01 backend — `72fe6b8`

Key delivered work, with details in `docs/swarm-dec12/HANDOFF_backend.md`:

- Hardened daemon/client IPC: bounded strict JSON decoding, rejection of unknown fields/trailing documents/null scalar bodies, daemon read deadlines, client response bounds/timeouts, and context-aware SSE reconnect cancellation.
- Hardened persistence: field-by-field config salvage, forward-compatible unknown config keys, malformed-startup fallback, shared atomic file writes with file and directory fsync, and validation of persisted calibration phase/threshold/limit state before trusting it.
- Fixed recorder backing-slice exposure by returning a copy, with race-detector coverage.
- Fixed firmware-mode wake recovery so garden sleep state and the calibration scheduler are notified while keeping legacy-only maintain-loop delay logic in legacy mode.
- Added strict IPC request-decoder fuzzing; all four 60-second local fuzz windows passed with no crashes.
- Reduced maintain-loop hot-path steady-state allocations from the lane baseline of 62 allocs/op to 3 allocs/op in the lane's 10,000-iteration measurements by making disabled logging lazy and avoiding unnecessary LED charging-state reads.
- Preserved typed `invalid_duration` validation for nonpositive schedule postponement.

Lane final evidence: `scripts/build-backend.sh` exit 0 with 204 named passing test results and 0 failures in the script's six explicit packages; race/vet passed manually across all packages; headless then measured 1,105,728/0 before later lanes added checks.

### SW02 model/telemetry — `31b8aa3`

Key delivered work, with details in `docs/swarm-dec12/HANDOFF_model-telemetry.md`:

- Read ordering, freshness, transition ordering, telemetry write cadence and persistence cadence now use the model's monotonic clock where ordering/elapsed time is required; wall timestamps remain display data.
- Telemetry rows are normalized in timestamp order with one row per timestamp, duplicate estimate inputs are collapsed, and insights math normalizes out-of-order evidence before deriving exposure, sessions or charge rate.
- Daily health windows are calendar-aware rather than fixed 86,400-second windows, covering DST boundaries correctly.
- Future full-charge milestones caused by clock jumps are hidden as uncertain rather than displayed as observed facts.
- Battery-extreme defects fixed: real 0% charge-to-limit input is accepted without fabricating runtime, charger-capacity evidence uses the correct measurement floor, extremely low positive health is still evidence, and raw maximum capacity is a valid fallback.
- Damaged telemetry, daily-history and milestone files are quarantined byte-for-byte as `.corrupt-*` before recovered operation can replace live state; valid neighbouring rows are retained where possible.

Lane final evidence: `scripts/check-headless.sh` exit 0 at 1,115,389 checks/0 failures. M4 remains open for a future-version `state.json` compatibility design; it was not silently marked complete.

### SW03 UI accessibility — `010ea2b`

Key delivered work, with details in `docs/swarm-dec12/HANDOFF_ui-a11y.md`:

- Status/menu state transitions are announced once through AppKit accessibility announcements, with freshness and latest-refresh-failure context; identical repeated states do not spam VoiceOver.
- Separate menu-bar metric items expose label, live value and live tooltip instead of raw unlabelled text and a frozen tooltip.
- Edit/Done keyboard focus is restored deliberately, the press-and-hold edit strip leaves the focus chain while editing, and energy quit controls are keyboard/VoiceOver reachable without becoming click hazards while invisible.
- Reduce Motion and Reduce Transparency rendering seams now exercise production gates; charge-ring glow/tick clipping fixed; expanded Power Flow copy wraps; small caption ink was strengthened.
- `WidgetCharge.swift` was split at the action seam into 305 lines plus `WidgetChargeActions.swift` (99 lines), with behavior unchanged.
- The committed evidence matrix in `docs/snapshots/swarm-dec12/ui-a11y/` contains 18 contact-sheet PNGs covering production cards/widgets/popover surfaces in English, light/dark, default/accessibility-5 type, Reduce Motion, Reduce Transparency, Increase Contrast and combined modes; render logs report zero helper writes.

Lane final evidence: `scripts/check-headless.sh` exit 0 at 1,115,423 checks/0 failures. Pixel samples cited in the lane handoff are at or above WCAG AA normal-text contrast for the measured captions.

### SW04 localisation/site — `f3398d9`

Key delivered work, with details in `docs/swarm-dec12/HANDOFF_localisation-site.md` and the enforced glossary in `docs/swarm-dec12/glossary.md`:

- Added a machine-enforced pt-PT terminology contract; corrected the Portuguese table's process names, Apple terminology, power-source copy, backup/sleep/goal terms, semantic mistranslations and unit spacing. Forbidden-term count after correction: 0.
- `DisplayFormat` now uses non-breaking spacing for units and compact durations, with VoiceOver/menu stripping updated for the separator.
- Portuguese render-driven copy was shortened where evidence showed clipping, without a layout redesign: onboarding actions, Low Power, onboarding/setup terminology and survey terminology.
- Website accessibility was strengthened in both languages: one named main landmark, skip link, named sections, explicit language-link names, visible keyboard focus and heading-order assertions.
- Portuguese site terminology now follows the app glossary and corrects the health-direction and power-source wording.
- Dynamic numeric copy now routes maximum temperature (including Fahrenheit), capacity deltas, manual-sleep durations and notification percentages through locale-aware formatters rather than raw interpolation.
- Website assertions increased from 19 to 28 content/localisation/accessibility checks while keeping exact-copy checks; localized page weights remain below budget.

Lane final evidence: `scripts/check-headless.sh` exit 0 at 1,115,452 checks/0 failures; `npm run check` exit 0 at 28+6+8 with page weights 64,290/66,166 bytes; `scripts/bench-headless.sh`, `scripts/build-backend.sh`, and `scripts/build-app.sh` all exit 0.

## Integration baseline gate on the unchanged chain

All commands were run in this worktree before any integration commit. Logs are under `/tmp/swarm-integrate2-logs/` on this host.

- `scripts/check-headless.sh`: **exit 0; 1,115,452 checks, 0 failures; production compile typecheck passed**. Load average at start 3.83 7.63 6.92; at end 3.29 6.66 6.61. Log: `/tmp/swarm-integrate2-logs/base-check-headless.log`.
- `scripts/build-backend.sh`: **exit 0; 204 named passing test results, 0 failing test results, plus 6 passing package results** in the script's explicit package list. The three 3-second fuzz smoke windows passed: config 349 execs, energy 224,272 execs, MagSafe 603,461 execs in these loaded-host smoke runs. Allocation benchmark smoke passed; at the script's very short 100-iteration setting `MaintainLoopLegacy` still showed 6 allocs/op because startup missed-loop log paths are included in the first iterations, while the other benchmarks remained 9/9/0 allocs/op. Load average at start 3.10 6.57 6.58; at end 6.92 7.28 6.83. Logs: `base-build-backend.log`, `build/backend-checks.jsonl`, `build/backend-fuzz-*.log`, `build/backend-benchmarks.txt`.
- `npm run check`: **exit 0; 28 content/localisation/accessibility checks, 6 local asset checks, 8 HTTP route checks; page weights 64,290/66,166 bytes**, below the 70,000-byte budget. Log: `/tmp/swarm-integrate2-logs/base-npm-check.log`.
- `scripts/bench-headless.sh`: **exit 0 within budgets**. Load average at start 6.32 6.97 6.73; at end 11.33 8.77 7.48. Log: `/tmp/swarm-integrate2-logs/base-bench-headless.log`.
- `scripts/build-app.sh`: **exit 0**; it built only `build/ChargeGarden.app` in this worktree, completed App Intents metadata generation for English and Portuguese, and replaced the build copy's ad-hoc signature successfully. It did not replace `~/Applications/ChargeGarden.app`. Load average at start 13.25 9.34 7.71; at end 11.73 9.68 7.97. Log: `/tmp/swarm-integrate2-logs/base-build-app.log`.
- `scripts/check-native.sh`: **not run** (owner step; opens windows).

## Generated artifacts

`scripts/build-backend.sh` regenerated tracked `NativeApp/Resources/batt` from the merged Go sources. SHA-256 changed from the tracked `0d5d6d9b44f29d88eb48984da0bffaa5bd34b1db1749c79db527dcc5ef50150b` to `cd39d0f0a80a9232f722692e415fabc01407c6a31b3a37195d4f79b6c9980dbf` under the host's Go 1.27.4 toolchain. The deterministic backend source archive regenerated byte-identically at `f31f101da402d2e3999e03c25541156e3b547938a080ca0e391e88421f086812`. Per the integration instruction, the regenerated helper executable is committed once with this integration record.

## Integration audit findings and follow-ups

Found during the baseline audit and queued for integration quality work before the final handoff:

- `scripts/build-backend.sh` uses an explicit package list that omits `cmd/batt`, `pkg/gui`, and `pkg/utils/atomicfile`; a manual `go test -json ./...` on the same tree passed **242 named test results plus 9 package results, 0 failures**, so the gate is greener than the script reports but not as complete as it should be.
- The same script does not smoke the new `FuzzDecodeJSONDocument` target.
- The 100-iteration maintain-loop benchmark includes first-start missed-loop logging, making its short-smoke allocation count misleading even though the lane's long-run steady-state measurement is 3 allocs/op.
- `scripts/bench-headless.sh` recompiles the optimized benchmark binary unconditionally, making it the slowest repeated gate even when no input changed.

Remaining product follow-ups after the completed lanes:

- M4 future-version `state.json` compatibility remains open: unknown keys can be dropped by a later `SavedState` re-encode, and incompatible enum values can make the whole state unreadable/refuse saves. Needs a dedicated failing-first design.
- The queued but never launched `harness`, `settings-intents`, and `charts` lanes remain future swarm work; no branch or handoff exists for them in this chain.
- `scripts/check-native.sh` remains an owner step because it opens windows.
- Hardware writes, full calibration, reboot/lid behavior, MagSafe behavior and the privileged helper install remain unverified by this integration, as required.
