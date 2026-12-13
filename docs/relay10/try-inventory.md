# R2 production `try?` inventory — measured 13 Dec 2026

Command: lexical Python scan of `NativeApp/*.swift` excluding `Checks*.swift` and `ParityChecks*.swift`, using the word-boundary pattern `\btry\?`. The raw substring scan used in the first R0 pass overcounted because type names such as `SettingsSearchEntry?` contain the bytes `try?`; that was a measurement defect, not production error handling. Accurate total: **49 production occurrences**. `try!` in production: **0**. `@unchecked Sendable` in production: **2** (`Localisation.swift`, `SoCPower.swift`).

Classification key:

- **Harmless — cancellation:** `Task.sleep` throws only for cancellation; cancellation is the intended behavior.
- **Harmless — compatibility:** tolerant decode/fallback is an explicit forward/backward compatibility contract and is covered by persistence/parser checks.
- **Harmless — safe absence:** absence or malformedness already maps to an honest unknown/refusal state rather than invented data.
- **Harmless — cleanup:** best-effort removal of a temporary file after the durable operation has finished.
- **Swallowed — fix:** a persistence, decoding or IPC failure can vanish without a log and can leave missing, stale or misleading user-visible state.

| Site | Count | Classification | Reason / required outcome |
|---|---:|---|---|
| `App.swift:104` | 1 | Harmless — cancellation | longevity polling sleep cancellation is intentional |
| `BatteryMilestones.swift:15` | 1 | Swallowed — fix | missing file is normal, but an existing unreadable milestone file is indistinguishable; log non-ENOENT reads |
| `BatteryMilestones.swift:16` | 1 | Harmless — compatibility | malformed bytes are quarantined byte-for-byte through `PersistenceRecovery` |
| `BatteryMilestones.swift:36` | 1 | Swallowed — fix | encode/write failure leaves the milestone unpersisted without a log |
| `Core.swift:219` | 1 | Harmless — compatibility | helper status fields deliberately default individually for old/new helpers |
| `DaemonErrors.swift:82` | 1 | Harmless — safe absence | malformed error JSON honestly means no typed daemon code; the outer failure remains visible |
| `Guidance.swift:22` | 1 | Harmless — safe absence | absent powerd plist means unknown macOS policy, which is displayed as unknown |
| `Guidance.swift:26` | 1 | Harmless — safe absence | malformed plist means unknown macOS policy, not a fabricated policy |
| `Guidance.swift:28` | 1 | Harmless — safe absence | malformed archive means unknown macOS policy, not a fabricated policy |
| `HelperRemoval.swift:25` | 1 | Harmless — safe absence | unreadable launch plist is treated as foreign and removal refuses to touch it |
| `HelperRemoval.swift:26` | 1 | Harmless — safe absence | malformed launch plist is treated as foreign and removal refuses to touch it |
| `InsightsDailyStore.swift:147` | 1 | Swallowed — fix | missing file is normal, but an existing unreadable multi-year history becomes “no data” without a log or honest error state |
| `InsightsDailyStore.swift:167` | 1 | Harmless — compatibility | strict decode success/failure selects recovery; damaged sources are quarantined |
| `InsightsDailyStore.swift:169` | 1 | Harmless — compatibility | repaired-tail decode is the documented recovery path |
| `InsightsDailyStore.swift:180` | 1 | Harmless — compatibility | non-array JSON is damage and follows the quarantine path |
| `InsightsDailyStore.swift:183` | 1 | Harmless — compatibility | per-row re-encoding failure skips only impossible/non-object data during salvage |
| `InsightsDailyStore.swift:184` | 1 | Harmless — compatibility | row-level strict decode drops only the corrupt row while preserving valid rows |
| `Model.swift:233` | 1 | Harmless — safe absence | absent bundled version resource disables comparison and resolves to not-current rather than a false current claim |
| `ModelActions.swift:172` | 1 | Harmless — safe absence | unreadable launch plist is treated as foreign and removal/control refuses to touch it |
| `ModelActions.swift:173` | 1 | Harmless — safe absence | malformed launch plist is treated as foreign and removal/control refuses to touch it |
| `ModelActions.swift:200` | 1 | Harmless — cancellation | action polling sleep cancellation is intentional |
| `ModelReadout.swift:22` | 1 | Harmless — compatibility | regex constants are compile-time implementation inputs; failure returns unmodified text rather than crashing, and redaction is checked |
| `ModelRefresh.swift:93` | 1 | Harmless — cancellation | coalescing delay cancellation is intentional |
| `ModelRefresh.swift:162` | 1 | Swallowed — fix | `/version` IPC failure silently downgrades helper currency; log the reason while retaining conservative user-visible update state |
| `ModelRefresh.swift:163` | 1 | Swallowed — fix | malformed `/version` payload silently downgrades helper currency; log the reason |
| `ModelRefresh.swift:191` | 2 | Swallowed — fix | calibration IPC/JSON failure can leave stale calibration state on screen; log and clear/mark it unavailable |
| `ModelRefresh.swift:225` | 1 | Swallowed — fix | power-mode IPC failure can leave stale Low Power state on screen; log and clear/mark it unavailable |
| `ModelRefresh.swift:226` | 1 | Swallowed — fix | malformed power-mode JSON silently becomes empty; log the reason |
| `Snapshots.swift:17` | 1 | Swallowed — fix | diagnostic snapshot output-directory creation failure is silent |
| `Snapshots.swift:18` | 1 | Harmless — cancellation | snapshot readiness polling sleep cancellation is intentional |
| `Snapshots.swift:20` | 1 | Harmless — cancellation | snapshot settling sleep cancellation is intentional |
| `Snapshots.swift:64` | 1 | Harmless — cancellation | snapshot settling sleep cancellation is intentional |
| `Snapshots.swift:73` | 1 | Swallowed — fix | PNG encode/write failure is silent even though the user asked for artifact files |
| `StateStore.swift:115` | 1 | Harmless — compatibility | encoding the always-encodable default preferences is a migration baseline invariant, not I/O |
| `StateStore.swift:116` | 1 | Harmless — compatibility | baseline dictionary conversion is a migration invariant, not I/O |
| `StateStore.swift:274` | 1 | Harmless — compatibility | invalid preserved objects are rejected as part of the forward-compatibility contract |
| `StateStore.swift:275` | 1 | Harmless — compatibility | incompatible saved state is preserved rather than dropped by design |
| `StateStore.swift:283` | 1 | Harmless — compatibility | invalid row objects are rejected/preserved by design |
| `StateStore.swift:284` | 1 | Harmless — compatibility | incompatible rows are hidden and preserved by design |
| `StateStore.swift:364` | 1 | Harmless — safe absence | unreadable damaged state becomes an explicit thrown user-visible error before replacement |
| `StateStore.swift:386` | 1 | Harmless — cleanup | best-effort temporary-file cleanup after write/rename |
| `StateStore.swift:394` | 1 | Swallowed — fix | failure to read source permissions silently weakens the durable writer's mode-preservation contract |
| `StateStore.swift:395` | 1 | Swallowed — fix | failure to apply source permissions silently violates the mode-preservation contract |
| `TelemetryHistory.swift:89` | 1 | Swallowed — fix | missing file is normal, but an existing unreadable telemetry file becomes “no history” without a log or honest error state |
| `TelemetryHistory.swift:114` | 1 | Harmless — compatibility | strict decode success/failure selects documented recovery; damaged sources are quarantined |
| `TelemetryHistory.swift:118` | 1 | Harmless — compatibility | repaired-tail decode is the documented recovery path |
| `TelemetryHistory.swift:248` | 1 | Swallowed — fix | telemetry encode/write failure is retried but never logged |
| `TelemetryHistory.swift:268` | 1 | Swallowed — fix | telemetry flush encode/write failure is retried but never logged |
| **Total** | **49** | **33 harmless / 16 requiring work** | counts classify occurrences, not only unique lines |

## Failing-first evidence plan

Before each production fix, add a headless check that injects the failure (unreadable file, malformed payload, write/permission failure or fake IPC error) and asserts the missing behavior. The first failing checks must name these outcomes: non-ENOENT persistence reads are logged and surfaced honestly; telemetry/daily write failures are logged while retry remains intact; optional helper endpoint failures are logged and stale calibration/power state is not presented as current; durable atomic writes preserve mode or fail; snapshot artifact errors are reported.
