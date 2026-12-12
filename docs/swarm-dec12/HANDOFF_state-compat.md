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

- Change: `SavedState` now carries non-user-facing preservation metadata outside the encoded typed model. `StateStore` declares `schemaVersion` 1 on current writes; keeps a newer positive integer version instead of downgrading it; migrates legacy/current preferences field by field; classifies repo-obsolete keys separately from unknown future keys; preserves unknown root and preference keys, unknown fields inside readable schedule/history rows, and complete rows hidden only because their enum/type shape is future or malformed; and re-emits hidden rows in their original array positions on save.
- Change: unreadable JSON is still rejected as a readable document, but a normal save now writes a byte-exact `<name>.corrupt-<timestamp>-<id>` keep-aside copy before atomically replacing it with valid state. If the copy cannot be written, the save still refuses to touch the original. Reset/restore backup behavior remains explicit.
- Change: state writes now use a same-directory temporary file, permission preservation, file fsync, atomic `rename`, directory fsync and temporary-file cleanup through `DurableAtomicWriter`; `PersistenceRecovery.quarantine` uses the same writer.
- Evidence after: `scripts/check-headless.sh` exit 0, **1,115,763 checks / 0 failures**, production compile passed (`/tmp/swarm-state-compat-logs/state-compat-m1-green.log`). The previously red contract is green, including newer schema retention, nested unknown-key preservation, hidden future enum row preservation, byte-exact truncated-file keep-aside and no temporary-file leftovers.
- Files: `NativeApp/StateStore.swift`, `NativeApp/ChecksPolicy.swift`, `scripts/headless-checks/HarnessAutomation.swift`, `scripts/headless-checks/HarnessRawCopy.swift`.
- Cross-lane note: `HarnessRawCopy.swift` only classifies the internal `.tmp-` filename marker as machine bytes; `ChecksPolicy.swift` updates the owner-run native regression to the new keep-aside semantics. `scripts/check-native.sh` was not run.
