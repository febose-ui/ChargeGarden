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
