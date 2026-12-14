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

## Cross-cutting integration work

The baseline audit found four gate/artifact defects that no single lane owned. They were fixed in separate integration commits:

1. `0365e92 integrate: close backend gate blind spots`
   - `scripts/build-backend.sh` now runs `go test -json ./...` instead of an explicit package subset. On the same tree the subset reported 204 named passing results in 6 packages, while the complete backend suite reports **242 passing test results, 0 failures, plus 9 passing package results**. The newly covered packages include `cmd/batt`, `pkg/gui`, and `pkg/utils/atomicfile` (the packages themselves are compiled either way; their tests were previously outside the gate).
   - The script now smokes the strict IPC decoder fuzz target as a fourth fuzz job (`FuzzDecodeJSONDocument`) alongside the config-loader, MagSafe and energy-plist targets.
   - `BenchmarkMaintainLoopLegacy` now seeds the recorder with a steady continuous-loop history before `ResetTimer`. Before this, the 100-iteration smoke included first-start missed-loop logging and reported 6 allocs/op; after the fix it reports the intended steady-state **3 allocs/op** and the benchmark log contains no missed-loop startup lines.
   - The helper build uses `-buildvcs=false`. Go's default VCS stamping embedded the prior commit hash, build time and dirty bit, so a committed helper could never reproducibly match the commit containing it. Inspection found no production consumer of those VCS fields; the explicit `0.8.0-chargegarden.4.5` version remains in the binary. Two consecutive rebuilds produced the same SHA-256, and later rebuilds continued to match it.
   - Extra verification for this item: `bash -n scripts/build-backend.sh`, `go vet ./...`, and `go test -race ./...` all exit 0. The race log includes linker deployment-target warnings from the host toolchain but no test failures.

2. `495d793 integrate: cache unchanged benchmark builds`
   - `scripts/bench-headless.sh` now caches the optimized benchmark binary only when an exact fingerprint matches. The fingerprint covers every compiled Swift source's path and bytes, `Bench.swift`, the script itself, `BENCH_FLAGS`, `swiftc --version`, `xcodebuild -version`, and the SDK version/build/path. Compilation writes a temporary binary and moves it into place only after success, so a failed compile cannot destroy the last good binary.
   - This is the same kind of repeat-gate optimization already used by the headless incremental compiler, but conservative: changing any input, flag or toolchain component forces a full recompile. It does not weaken or skip execution; the benchmark binary still runs on every gate.
   - Repeated uncached baseline measurements of the whole script (compile plus execution): **133.13 s** (load start/end 6.32 6.97 6.73 / 11.33 8.77 7.48), **165.52 s** (6.75 6.24 6.52 / 16.88 11.73 8.78), **102.88 s** (16.88 11.73 8.78 / 8.42 10.53 8.67); median **133.13 s**. After the one cold-cache compile (**90.47 s**, load 5.79 9.09 8.28 / 5.13 8.02 7.95), three warm-cache full gate runs measured **12.27 s**, **12.36 s**, and **12.15 s** (median **12.27 s**); respective starting loads were 5.04 7.95 7.93, 4.80 7.81 7.87, and 5.03 7.72 7.84, with ending loads 4.80 7.81 7.87, 5.03 7.72 7.84, and 4.79 7.58 7.79. The remaining warm time is benchmark execution, not compilation; the fingerprint step itself measured 0.29 s in isolation.

3. `c49d00e integrate: report backend gate totals`
   - The backend gate now prints its own JSON-derived result line instead of requiring a later manual parse: `backend gate: 242 passing test results, 0 failing test results, 9 passing package results, 0 failing package results`.

4. `bdf3ab6 integrate: deduplicate the backend source archive`
   - The final generated-artifact audit exposed a hidden defect in `scripts/build-app.sh`: `find Backend | tar -T -` already named every file, but tar's default recursive treatment of directory entries added those files again at each directory depth. The supposedly deterministic 1,264,394-byte archive therefore contained 698 entries for only 184 unique paths; `Backend/pkg/daemon/benchmark_test.go` appeared four times.
   - The archive build now passes `--no-recursion`. The unique file list before and after the fix is byte-identical, while the archive now has exactly 184 entries for 184 unique paths and is 271,454 bytes. Two consecutive full `scripts/build-app.sh` runs produced the same SHA-256, and `codesign --verify --deep --strict` still exits 0.

A manual cross-lane IPC audit also compared every Swift `backend.request`/`rawRequest` payload shape with the newly strict daemon decoder schemas (`/garden`, `/garden/power`, `/garden/sleep`, scalar boolean/string/int endpoints, calibration endpoints and MagSafe mode). No unknown-key or method mismatch was found, so no compatibility shim was added.

## Generated artifacts

The final helper executable is reproducible under the host's Go 1.27.4 toolchain at SHA-256 **`158f4f5562233858015c600b00b631ae154ddd1297560522bf1dcce7485bce2e`**. `go version -m` confirms that the explicit helper release `0.8.0-chargegarden.4.5` remains and that no `vcs.revision`, `vcs.time` or `vcs.modified` stamp is embedded.

The final deterministic Go-source archive is SHA-256 **`2641ff81a8322717799885e6208c4a52313d63877cb236e48047b5a44b532086`**. It contains each of the 184 backend source paths exactly once (184 entries, 184 unique paths, 271,454 bytes) and is committed because both the backend benchmark source and the archive construction changed during integration. `scripts/build-app.sh` copied the same helper and archive into only this worktree's `build/ChargeGarden.app`; `~/Applications/ChargeGarden.app` was not replaced.

## Final integration gate

Run sequentially on the final source tree after every cross-cutting fix, including the archive deduplication. Logs are under `/tmp/swarm-integrate2-logs/` and use the `final2-*.log` names. The shared host was heavily loaded: load average was 7.75 5.64 6.47 when the driver started and 19.32 13.46 9.68 when it finished.

- `scripts/check-headless.sh`: **exit 0; 1,115,452 checks, 0 failures; production compile typecheck passed**.
- `scripts/build-backend.sh`: **exit 0; 242 passing test results, 0 failing test results, 9 passing package results, 0 failing package results**. All four 3-second fuzz smoke windows passed: config loader 317 execs, energy plist 35,947 execs, strict IPC decoder 18,816 execs, MagSafe decoder 178,668 execs in this loaded-host run. Allocation smoke: `MaintainLoopLegacy` **64 B/op, 3 allocs/op** with no startup missed-loop log lines; `GardenSave` 2,920 B/op, 9 allocs/op; `UnifiedTelemetryEncoding` 469 B/op, 9 allocs/op; `LoopRecorderAdd` 65 B/op, 0 allocs/op.
- `npm run check`: **exit 0; 28 content/localisation/accessibility checks, 6 local asset checks, 8 HTTP route checks; page weights 64,290/66,166 bytes**, below the 70,000-byte budget.
- `scripts/bench-headless.sh`: **exit 0 within budgets**, with a cache hit because no benchmark input changed.
- `scripts/build-app.sh`: **exit 0**; English and Portuguese App Intents metadata generation succeeded and the build copy was ad-hoc signed in this worktree. Independent `codesign --verify --deep --strict build/ChargeGarden.app`: **exit 0**. The regenerated helper SHA-256 remained `158f4f5562233858015c600b00b631ae154ddd1297560522bf1dcce7485bce2e`; the deduplicated source archive SHA-256 remained `2641ff81a8322717799885e6208c4a52313d63877cb236e48047b5a44b532086`.
- `scripts/check-native.sh`: **not run** (owner step; it opens windows).

## Integration commits and delivery

- `2eedd89 integrate: record relay9 swarm chain verification` — initial chain audit, shared handoff, AGENTS.md count refresh, active board claim, and the first regenerated helper executable. This was pushed to PR #9 as a fast-forward before cross-cutting work.
- `0365e92 integrate: close backend gate blind spots` — complete backend package/fuzz coverage, steady-state benchmark warm-up, and reproducible helper build.
- `495d793 integrate: cache unchanged benchmark builds` — exact-input benchmark build cache.
- `c49d00e integrate: report backend gate totals` — self-describing backend gate output.
- `cd25d71 integrate: finalize relay9 swarm handoff` — initial final handoff/count update before the archive audit exposed the duplication defect.
- `bdf3ab6 integrate: deduplicate the backend source archive` — exact-once deterministic archive construction and regenerated archive.
- The final documentation commit contains this corrected handoff and the board handoff/claim release.

## Remaining follow-ups for the next relay

- M4 future-version `state.json` compatibility remains open: unknown keys can be dropped by a later `SavedState` re-encode, and incompatible enum values can make the whole state unreadable/refuse saves. This still needs the dedicated failing-first design requested by the model/telemetry lane; it was not rushed during integration.
- The queued but never launched `harness`, `settings-intents`, and `charts` lanes remain future swarm work; no branch or handoff exists for them in this chain.
- `scripts/check-native.sh` remains an owner step because it opens windows. Hosted-view accessibility-tree verification likewise remains impossible in the pure headless gates.
- Hardware writes, full calibration, reboot/lid behavior, MagSafe behavior and the privileged helper install remain unverified by this integration, as required. No real charging state was changed.
