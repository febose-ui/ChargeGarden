# Swarm lane handoff — model-telemetry

- Lane: model-telemetry (model, telemetry and estimate correctness)
- Branch: relay9/chargegarden-model-telemetry-seq-dec12
- Base commit: 72fe6b8b9bd95f20b2db081db335a849c2bb2180 (backend lane tip; includes relay8d plus SW01 backend work)
- Start time: 2026-12-12 13:41 WET
- Scope: `NativeApp/Model*.swift`, `Telemetry*.swift`, `Insights*.swift` logic, `BatteryTimeCalculation.swift`, `BatteryMilestones.swift`, `Longevity.swift`, `Policy.swift`, `Readout*.swift`, `SoCPower.swift`, `StateStore.swift`, `Services*.swift`, `Core.swift`, and new `NativeApp/ChecksSwarmModel*.swift` regression files. Headless verification only; no privileged helper install/update, sudo, SMC/charging writes, hardware-changing flows, installed-app changes, real-window interaction or `scripts/check-native.sh`.

## Starting state

- Carry-over directory `/Users/ops/.prompts/20261212/swarm/carry/chargegarden/` contained no patch or untracked archive outside `applied/`; nothing had to be applied.
- Read before starting: `docs/handoff-relay8d-dec12.md`, `docs/handoff-relay8c-dec11.md`, `docs/handoff-relay8-dec11.md`, `docs/swarm-dec12/HANDOFF_backend.md`, `FEATURES.md`, and `SECURITY_MODEL.md`. Completed R8/R8C/R8D/SW01 items are not being redone.
- Host load at start (`uptime`): 4.87 6.72 10.24.
- The generated helper binary will be restored rather than committed if backend rebuilds regenerate it in this lane.

## Items

### SW02-1 Clock ordering, duplicate chronology and DST windows

Evidence before: the new `swarmModelTimeChecks` failing-first run at 13:50 had **7 failures** in 1,105,739 checks (host load 3.10 4.08 7.09): a backwards wall-clock correction made a later successful battery read look older and be rejected; freshness could remain current from a negative wall-clock age; a wake transition after a backwards correction was dropped; telemetry stopped sampling until wall time caught up; duplicated/out-of-order history survived recovery and counted twice in the measured-rate window; and an out-of-order plug sequence could produce a session ending before it started.

Changes:
- Battery readout ordering and freshness now use the model's monotonic clock for event/read ordering and age, while wall timestamps remain display data. Read flights carry their monotonic start time, so a slow response remains ordered from when the read began.
- Transitions are accepted in real notification order even if a wall-clock correction gives the newer transition an earlier display timestamp.
- Telemetry writer cadence uses monotonic elapsed time. Live samples are upserted in timestamp order, and exact duplicate timestamps are replaced by the newer row rather than double-counted.
- Saved/imported telemetry is normalized to one row per timestamp in timestamp order; measured-rate windows also collapse duplicate timestamps defensively.
- Insights exposure/session/charge-rate inputs normalize out-of-order evidence before derivation, so no negative-duration session or exposure is manufactured.
- Daily health windows are calendar-day windows in the caller's calendar instead of fixed multiples of 86,400 seconds. Strict `yyyy-MM-dd` day-key parsing is calendar-aware; this keeps the Europe/Lisbon 25-hour autumn-back boundary day inside the window.
- Existing cross-surface readout fixtures now advance a paired fake monotonic clock and explicitly date simulated old responses; this is test-seam maintenance for the corrected ordering invariant.

Evidence after:
- `scripts/check-headless.sh`: exit 0, **1,115,377 checks, 0 failures**, plus production compile typecheck. Host load at the run start: 8.38 8.63 8.07. (The count rose because source scanners inspect the added regression file.)
- The new regression set covers backward clock reads/freshness/transitions, monotonic telemetry sampling and ordering, duplicate/out-of-order recovery and estimate de-duplication, non-negative out-of-order sessions/exposure, and the Lisbon autumn-back window boundary.
- Cross-lane note: `scripts/check-headless.sh`, `scripts/headless-checks/Harness.swift`, `HarnessCrossSurface.swift` and `HarnessRegressions.swift` received the smallest registration/test-clock changes needed because pure headless regression registration lives there. No script behavior outside test registration changed.

### SW02-2 Monotonic persistence cadence and future milestone suppression

Evidence before: the continuation failing-first run at 14:02 had **2 failures** in 1,115,379 checks (host load 7.95 8.24 7.98): after a backwards wall-clock correction ten real minutes did not trigger telemetry persistence, and a persisted future full-charge milestone was presented as an observed future event.

Changes:
- Telemetry save/prune cadence now uses the same monotonic clock domain as sample spacing; wall timestamps still decide the 24-hour presentation/history window, but elapsed writer policy no longer stops when wall time moves backwards.
- A persisted or in-memory full-charge milestone more than 60 seconds in the future is treated as uncertain clock-jump evidence and hidden (`Not observed yet`) rather than displayed as fact. The file is not rewritten merely to erase it.

Evidence after: `scripts/check-headless.sh` exit 0, **1,115,379 checks, 0 failures**, plus production compile typecheck. Host load at run start: 7.10 7.94 7.89.

### SW02-3 Battery-extreme derivations

Evidence before: the new `swarmModelExtremeChecks` failing-first run at 14:07 had **4 failures** in 1,115,385 checks (host load 7.25 8.78 8.33): a charging battery at a real 0% could not get a time-to-limit estimate; a tiny adapter under a heavier measured load fell through to neutral “not charging” copy when the battery contributed less than 0.5 W; a positive raw maximum that rounded to 0% health on an extremely worn battery was treated as missing health; and a missing nominal-capacity key discarded an otherwise valid estimate even when raw maximum capacity was present.

Changes:
- The measured estimate accepts 0% as a real state for charging-to-limit calculations. Runtime at 0% still remains unknown rather than fake precision.
- Charger-capacity evidence now wins once signed battery drain exceeds the shared 0.1 W measurement floor, instead of requiring the coarser 0.5 W generic-discharge threshold.
- Positive raw/design capacity operands are affirmative health evidence even when their rounded ratio is 0%. Missing operands still produce unavailable health.
- Time estimates use nominal full-charge capacity when present and measured raw maximum capacity as the fallback, never zero as a real capacity.
- A boundary matrix pins zero-power 0%/100% behavior to `nil` rather than a fabricated estimate.

Evidence after: `scripts/check-headless.sh` exit 0, **1,115,385 checks, 0 failures**, plus production compile typecheck. Host load at run start: 4.17 7.57 7.91. The first post-fix compile exposed that the new file had copied the wrong compile gate; it was corrected to `#if SELF_TEST` before the green run, so the production compile verifies the checks compile away.

### SW02-4 Corruption quarantine for persisted model history

Evidence before: the new `swarmModelPersistenceChecks` meaningful failing-first run at 14:10 had **3 failures** in 1,115,389 checks (host load 2.29 5.77 7.15): truncated telemetry recovered no complete rows together with a forensic copy, a wrong-typed daily-history row was not skipped while quarantining the multi-year original, and malformed milestone bytes could be replaced by the next observation without preservation. (An earlier run only found test-code compile errors; the quoted run is the behavioral red run.)

Changes:
- Added `PersistenceRecovery.quarantine`: exact original bytes are written atomically beside the live file as `<name>.corrupt-<timestamp>-<id>` before recovered operation can rewrite the live file. The damaged source itself is never edited in place.
- Telemetry recovery now reports whether strict decoding failed even when tail repair succeeds; damaged input is quarantined while complete rows are still recovered.
- Daily history recovery distinguishes a clean strict decode from tail repair or per-row salvage. Corrupt typed rows are dropped individually and valid neighbouring rows load, with the original multi-year file quarantined.
- Malformed milestone files are quarantined before the next genuine saturation atomically replaces the live file.
- The raw-copy audit now explicitly classifies the `.corrupt-` filename marker as machine bytes, not user prose.

Evidence after: `scripts/check-headless.sh` exit 0, **1,115,389 checks, 0 failures**, plus production compile typecheck. Host load at run start: 2.48 4.71 6.54. Existing atomic writes were already in place for telemetry, daily rows, state and milestones; this item adds preservation and recovery evidence rather than changing write semantics.


M4 remains open after SW02-4: corruption quarantine is fixed for telemetry/daily/milestones, but future-version `state.json` compatibility still needs a dedicated failing-first design. In particular, unknown keys can be dropped by a later `SavedState` re-encode, while incompatible enum values currently make the whole state unreadable and cause saves to be refused. Do not mark M4 complete until that trade-off is fixed and tested.
