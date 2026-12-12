# SW08 state-compat handoff

- Lane: state-compat — SavedState, StateStore, ModelPersistence and persistence compatibility
- Branch: relay9/chargegarden-state-compat-dec12
- Lane base commit: 56569f2 (chain tip inherited from the settings-intents lane)
- Start time: 2026-12-12 22:05:02
- Host load at start: 22:05  up 1 day,  9:30, 2 users, load averages: 17.41 13.65 9.51
- Scope: NativeApp/StateStore.swift, NativeApp/ModelPersistence.swift, persistence-related model types, headless persistence checks and harness wiring.
- Carry-over disposition: /Users/ops/.prompts/20261212/swarm/carry/chargegarden/ contains no unapplied patch or untracked archive; only applied/ artifacts are present, so there was nothing to apply.
- scripts/check-native.sh will not be run in this lane because it opens windows and remains the owner's step.

## Items

### SW08-1 — failing-first state-format compatibility contract

- Added `swarmStateFormatCompatibilityChecks` covering a newer schema version, unknown root/preference/row keys, unknown schedule/history enum cases, truncated JSON and temporary-file cleanup. The inherited SW07 expectation was corrected because preserving unknown preference keys is the required forward-compatible behavior, not a defect.
- Red evidence: `scripts/check-headless.sh` exited 1 with exactly **12 failures in 1,115,758 checks** (`/tmp/swarm-state-compat-logs/state-compat-red.log`; host load recorded in `/tmp/swarm-state-compat-logs/red-load.txt`). Eleven failures are lost future data or the missing schema marker; the twelfth is the unreadable-file save refusal thrown before the keep-aside assertions could run.
- No production code changed in this item, so the red failures isolate the missing compatibility design rather than a regression in current valid files.

### SW08-2 — forward-compatible `state.json` persistence

- Change: `SavedState` now carries non-user-facing preservation metadata outside the encoded typed model. `StateStore` declares `schemaVersion` 1 on current writes; keeps a newer positive integer version instead of downgrading it; migrates legacy/current preferences field by field; retires only the security-sensitive URL-action allowlist while treating other repo-obsolete keys as downgrade data; preserves unknown root and preference keys, unknown fields inside readable schedule/history rows, and complete rows hidden only because their enum/type shape is future or malformed; and re-emits hidden rows in their original array positions on save.
- Change: unreadable JSON is still rejected as a readable document, but a normal save now writes a byte-exact `<name>.corrupt-<timestamp>-<id>` keep-aside copy before atomically replacing it with valid state. If the copy cannot be written, the save still refuses to touch the original. Reset/restore backup behavior remains explicit.
- Change: state writes now use a same-directory temporary file, permission preservation, file fsync, atomic `rename`, directory fsync and temporary-file cleanup through `DurableAtomicWriter`; `PersistenceRecovery.quarantine` uses the same writer.
- Evidence after: `scripts/check-headless.sh` exit 0, **1,115,763 checks / 0 failures**, production compile passed (`/tmp/swarm-state-compat-logs/state-compat-m1-green.log`). The previously red contract is green, including newer schema retention, nested unknown-key preservation, hidden future enum row preservation, byte-exact truncated-file keep-aside and no temporary-file leftovers.
- Files: `NativeApp/StateStore.swift`, `NativeApp/ChecksPolicy.swift`, `scripts/headless-checks/HarnessAutomation.swift`, `scripts/headless-checks/HarnessRawCopy.swift`.
- Cross-lane note: `HarnessRawCopy.swift` only classifies the internal `.tmp-` filename marker as machine bytes; `ChecksPolicy.swift` updates the owner-run native regression to the new keep-aside semantics. `scripts/check-native.sh` was not run.

### SW08-3 — evidence-based migration matrix for every historical preference format

- Mined `Preferences` signatures from repository history rather than guessing fixtures. There are exactly **12 unique formats** across both the first-parent chain and all refs; representative commits `3ee91cd`, `f7578df`, `4d2246f`, `af2fd1f`, `e3f087e`, `b2d7d1f`, `14c1b32`, `db1eba1`, `29b62da`, `115509e`, `59d9c50` and `eae0ccc` are pinned in the test. The matrix also pins the three historical `CareAction` case sets (baseline, `stopCharging`, then MagSafe LED actions) and legacy history rows without `titleOrigin`.
- Red evidence: after adding the matrix but before changing migration behavior, `scripts/check-headless.sh` exited 1 with exactly **96 failures in 1,116,863 checks** (`/tmp/swarm-state-compat-logs/state-migration-red.log`). Every failure was silent loss of legacy preference bytes (`compact`, `keepAwake`, `activityThreshold`, menu booleans/icon keys or `popoverPreset`) after an otherwise successful migration; no current setting, schedule action or history row was lost.
- Change: all non-security legacy keys now round-trip as preserved preference data for downgrade compatibility. The single deliberate exception is `urlActionAllowlist`: its exact persisted shape was `{ "alwaysAllowedActions": [CareAction raw values] }` in the historical source, and it is still not written back because retaining it would preserve a confirmation bypass removed for security.
- Green evidence: `scripts/check-headless.sh` exit 0, **1,116,863 checks / 0 failures**, production compile passed (`/tmp/swarm-state-compat-logs/state-migration-green-attempt.log`). The matrix verifies every current setting value that existed in each historical format, migration-only derivations such as `healthGauge` insertion, every era-appropriate schedule action, legacy provenance-free history and preservation of all non-security original preference keys after save.
- Files: `NativeApp/ChecksSwarmStateCompat.swift`, `NativeApp/StateStore.swift`, `scripts/headless-checks/Harness.swift`, `scripts/headless-checks/HarnessAutomation.swift`.

### SW08-4 — audit: incompatible value and container preservation

- Added failing-first edge checks for wrongly typed known preference values, future non-array `schedules`/`history` containers, a non-dictionary `preferences` container, duplicate row identifiers with conflicting unknown fields, malformed schema markers and a zero-byte damaged file.
- Red evidence: `scripts/check-headless.sh` exited 1 with exactly **6 failures in 1,116,874 checks** (`/tmp/swarm-state-compat-logs/state-audit-red.log`): the original incompatible value/container shapes were normalized away on save, duplicate row identities merged their unknown fields, and an empty damaged file had no byte-exact keep-aside artifact.
- Change: preservation metadata now records incompatible known preference values and incompatible section containers together with the migrated baseline. Unchanged future/wrongly typed values are re-emitted byte-for-byte while the running model uses safe defaults; once the user replaces a value or section, the explicit current edit wins. Duplicate row unknown fields are tracked by row identity plus occurrence order rather than merged into one identity. Zero-byte damaged files are quarantined too.
- Green evidence: `scripts/check-headless.sh` exit 0, **1,116,874 checks / 0 failures**, production compile passed (`/tmp/swarm-state-compat-logs/state-audit-green-attempt.log`). Malformed, zero and current schema markers normalize to version 1 while a newer integer marker remains future data.
- Files: `NativeApp/StateStore.swift`, `NativeApp/ChecksSwarmStateCompat.swift`.

### SW08-5 — audit: destructive reset, moved-aside containers and sidecar permissions

- Red evidence: `scripts/check-headless.sh` exited 1 with exactly **4 failures in 1,116,879 checks** (`/tmp/swarm-state-compat-logs/state-reset-permissions-red.log`): editing the readable portion of an incompatible future `preferences`/`schedules` section silently discarded the original container, Reset Settings let preserved preference keys resurrect despite its destructive contract, and a quarantine sidecar could be more permissive than the damaged original.
- Change: when current edits replace an incompatible section container, the original JSON value moves to root-level `chargegardenPreservedContainers` instead of vanishing; unchanged containers still round-trip in their original section. Reset Settings now clears unknown/incompatible preference preservation and any moved-aside preference container (the mandatory `.before-reset` backup retains the bytes). `DurableAtomicWriter` can take a permission source, so quarantine sidecars inherit the damaged file's POSIX mode.
- Green evidence: `scripts/check-headless.sh` exit 0, **1,116,879 checks / 0 failures**, production compile passed (`/tmp/swarm-state-compat-logs/state-reset-permissions-green-attempt.log`). Live atomic replacement also preserves an existing `0600` mode.
- Files: `NativeApp/StateStore.swift`, `NativeApp/Guidance.swift`, `NativeApp/ChecksSwarmStateCompat.swift`.

### SW08-6 — format documentation and count updates

- Added `docs/state-format.md`, a short implementer-facing contract covering the root schema, version normalization/preservation, unknown-data rules, incompatible value/container behavior, legacy migrations, the security exception for URL grants, destructive-reset semantics, damage quarantine and durable-write ordering.
- Broadened schema-marker regression coverage to negative, zero, current, fractional and string markers; all malformed/old markers normalize to version 1 while newer integer versions remain future data. Evidence: `scripts/check-headless.sh` exit 0, **1,116,881 checks / 0 failures**, production compile passed (`/tmp/swarm-state-compat-logs/state-pre-doc-green.log`).
- Updated the recorded headless count in `AGENTS.md` and `FEATURES.md`; the stale backend line in `FEATURES.md` now reflects the inherited 242 passing test results plus 9 package results pending this lane's fresh full-gate measurement.
- Files: `docs/state-format.md`, `AGENTS.md`, `FEATURES.md`, `NativeApp/ChecksSwarmStateCompat.swift`.


### SW08-7 — full gate and closeout

- Full gate command: `scripts/gate-all.sh` on the final code tree. Passing run evidence: `/tmp/swarm-state-compat-logs/final-gate-rerun.log`; start load `2.40 4.30 5.34` at 2026-12-12 22:52:41, end load `9.46 6.08 5.92` at 22:53:56, exit 0.
- Headless: PASS, **1,116,881 harness checks / 0 failures**, production compile passed.
- Backend: PASS, **242 passing test results / 0 failing**, plus **9 passing package results / 0 failing**; fuzz smoke and allocation benchmarks are included by `scripts/build-backend.sh`.
- Website: PASS, **28 content/localisation/accessibility + 6 asset + 8 HTTP checks**; page weights **64,290/66,166 bytes**, under the 70,000-byte budget.
- Benchmarks: PASS, **51 measurements within 51 budgets**.
- Build-app: PASS, exit 0; it built only inside this worktree and did not replace the installed app. The build regenerated `NativeApp/Resources/batt` even though backend source did not change, so that generated binary modification was discarded; the committed binary remains SHA-256 `158f4f5562233858015c600b00b631ae154ddd1297560522bf1dcce7485bce2e`.
- Transparency: the first gate invocation stopped at bench with exit 133 (`Trace/BPT trap`) immediately after a cache-miss optimized compile and before printing measurements. The identical new binary was then run directly and passed all 51 budgets, and the complete gate rerun passed end-to-end. No benchmark or production source was changed to obtain that result.
- `scripts/check-native.sh` was **not run**, as required; it opens windows and remains the owner's interactive step. No privileged helper install/update, sudo, SMC write, charging/calibration/discharge change, real-window interaction or hardware write was performed.

## Notes for the integrator

- Lane commits on `relay9/chargegarden-state-compat-dec12`: `1ccdb9e` handoff start, `54b6b31` failing-first contract, `4d08d36` forward-compatible persistence implementation, `3b94257` historical migration matrix, `2241318` incompatible-shape preservation, `2911f39` reset/container/permission audit fix, `002ae0d` documentation/counts, plus this closeout commit.
- Cross-lane files intentionally touched: `scripts/headless-checks/HarnessRawCopy.swift` (recognizes internal temporary-state filename bytes), `NativeApp/ChecksPolicy.swift` (owner-run native check now expects keep-aside recovery semantics), and `NativeApp/Guidance.swift` (Reset Settings clears preserved preference data after backup). No backend source changed.
- Merge-risk note: persistence semantics deliberately changed from the older bug-hunt invariant. An unreadable live file is no longer preserved by refusing every ordinary save; its exact bytes are quarantined in `.corrupt-*` and operation recovers. Keep that semantic intact when merging older branches.
- Follow-up for the owner, not this lane: run `scripts/check-native.sh` interactively and confirm the updated damaged-settings expectation in `ChecksPolicy.swift`.

STATUS: DONE
