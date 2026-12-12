# Swarm lane handoff — backend

- Lane: backend (Go backend robustness)
- Branch: relay9/chargegarden-backend-seq-dec12
- Base commit: c759eaf
- Start time: 2026-12-12 12:56
- Scope: NativeApp/Backend/** only. No privileged helper install/update, sudo, SMC/charging writes, hardware-changing flows, installed-app changes, real-window interaction or scripts/check-native.sh.


## Baseline

- `go vet ./...`: exit 0.
- `go test ./...`: exit 0, all backend test packages passed.
- `go test -race ./...`: exit 0.
- Allocation baselines (machine heavily loaded during timing runs; allocation counts are the stable values): `BenchmarkMaintainLoopLegacy` 7,693-7,700 B/op, 62 allocs/op; `BenchmarkGardenSave` 2,918-2,940 B/op, 9 allocs/op; `BenchmarkUnifiedTelemetryEncoding` 469 B/op, 9 allocs/op; `BenchmarkLoopRecorderAdd` 65 B/op, 0 allocs/op.

## Items

### SW01-1 Harden daemon/client IPC decoding and lifecycle

Evidence before: newly added malformed-request tests failed pre-fix. Unknown JSON fields and trailing JSON documents were accepted deeply enough to reach handler logic (500s in the focused test harness because test globals were intentionally minimal); a null boolean was accepted as false; bodies had no daemon-side size limit; the daemon server had no read deadlines; the client event reconnect slept for the full retry interval after cancellation; ordinary clients had no default whole-request timeout or response-size bound.

Changes:
- Central daemon JSON decoding now bounds request bodies at 64 KiB and requires exactly one non-null JSON document, with unknown struct fields rejected. The MagSafe raw scalar endpoint uses the same body bound.
- The Unix-socket HTTP server now has 2 s read-header, 5 s read, and 30 s idle deadlines. No write deadline is used because `/event` is intentionally a long-lived SSE stream.
- Go clients created with `NewClient` now have a 15 s default whole-request timeout; explicit timeout construction remains available. Ordinary responses are bounded at 4 MiB and report typed `unexpected_response`.
- SSE reconnect backoff is context-aware and exits promptly after cancellation instead of waiting up to the full retry interval.

Tests/evidence after:
- `go test ./pkg/daemon -run TestJSONHandlers -count=1`: pass.
- `go test ./pkg/daemon -run TestDaemonHTTPServer -count=1`: pass, including a stalled-body socket test using 50 ms test deadlines.
- `go test ./pkg/client -count=1`: pass, including prompt cancellation after 50 ms and oversized-response rejection.
- `go test ./pkg/daemon ./pkg/client -count=1`: pass (`ok` daemon 9.938s, client 0.753s).
- Host load while collecting this evidence: pending.

### SW01-2 Harden config and daemon-state corruption recovery and atomic persistence

Evidence before: `go test ./pkg/config -run 'TestLoadSalvages|TestInitialMalformed' -count=1` failed pre-fix because one wrong-type field made the whole config fail to load, and malformed startup JSON made `NewFile` return an error. `go test ./pkg/daemon -run TestInitCalibrationStateRejects -count=1` failed pre-fix because an unknown persisted calibration phase was loaded as active state. Code inspection showed garden state used a fixed `garden.json.tmp` writer (concurrent writers could rename the same temporary file away), calibration state was written directly without a temporary rename, and neither state write fsynced data before replacement.

Changes:
- Config loading now decodes field-by-field: valid fields survive wrong-type sibling fields, unknown keys remain forward-compatible, and malformed JSON at first startup falls back to defaults instead of restart-looping the daemon. A malformed reload reports an error while preserving the last good in-memory config.
- Added `pkg/utils/atomicfile.WriteFile`: unique same-directory temporary file, chmod, file fsync, atomic rename, directory fsync.
- Config saves, garden state saves, and calibration state saves all use the shared atomic writer. Garden state keeps its unchanged-content fast path.
- Persisted calibration state is validated against known phases, threshold/hold bounds and snapshot-limit consistency before being trusted after restart.

Tests/evidence after:
- `go test ./pkg/utils/atomicfile ./pkg/config -count=1`: pass, including 16 concurrent atomic writers, mode 0644, and no temporary files.
- `go test ./pkg/daemon -run 'TestInitCalibrationStateRejects|TestGarden' -count=1`: pass.
- `go test ./...`: pass; all test-bearing backend packages including cmd/batt, client, config, daemon, events, gui, smc and atomicfile were `ok`.
- Host load while collecting this evidence: 6.02 8.17 11.72.

### SW01-3 Fix recorder backing-slice race exposure

Evidence before: `TimeSeriesRecorder.GetRecords` returned `LastMaintainLoopTimes` itself after releasing its mutex. Callers could mutate recorder state without synchronization and concurrent readers/writers could race on the shared backing array; the pre-fix behavior is pinned by the new copy-independence regression test.

Changes:
- `GetRecords` now copies the bounded slice before returning it.
- Added deterministic copy-independence coverage and a concurrent reader/writer regression test designed for the race detector.

Tests/evidence after:
- `go test -race ./pkg/daemon -run TestTimeSeriesRecorder -count=1`: pass.
- Host load while collecting this evidence: 9.08 8.17 10.98.

### SW01-4 Fix firmware-mode wake state-machine transition

Evidence before: `go test ./pkg/daemon -run TestPowerOnFirmwareModeStillRunsWakeRecovery -count=1` failed pre-fix. `systemHasPoweredOnCallback` returned immediately in firmware charge-control mode, so `gardenSleeping` stayed true forever after a sleep/wake cycle and the calibration scheduler never received its wake/catch-up control. Those subsystems are not legacy-SMC-specific.

Changes:
- Wake recovery now always records the wake time, clears garden sleep state/reapplies LED state, and notifies the scheduler.
- Only the legacy direct-charging maintain-loop delay logic remains behind the legacy-mode branch.

Tests/evidence after:
- New regression test drives wake in firmware mode and verifies both garden sleep recovery and one queued scheduler wake control.
- `go test ./pkg/daemon -run 'TestPowerOnFirmwareModeStillRunsWakeRecovery|TestManualSleepEscape|TestGardenDischargeSleep' -count=1`: pass.
- Existing broader state-machine coverage already includes calibration phase flow, post-hold adapter restoration, interrupted calibration continuation, invalid temporary-disable/calibration combinations, scheduler restart/stale generation/stale postpone/missed wake/DST cases, garden heat/discharge/top-up/sleep transitions, and adapter timer restoration.
- Host load while collecting this evidence: 7.94 7.96 10.85.

### SW01-5 Extend request-decoder fuzzing and run 60-second windows

Changes:
- Added `FuzzDecodeJSONDocument` for the shared strict IPC decoder. It exercises arbitrary bytes against object, integer and string request shapes and checks that one input cannot simultaneously decode as incompatible shapes. Existing fuzz coverage already covered the config loader/readers, strict MagSafe scalar parser and energy plist parser.

60-second local fuzz evidence (all PASS, no panics, no crashing inputs found, so there were no crash regressions to commit):
- `FuzzFileLoadAndReaders`: 1m1s, 5,249 execs, 166 corpus/interesting inputs.
- `FuzzParseControlMagSafeMode`: 1m0s, 8,392,989 execs, 678 corpus/interesting inputs.
- `FuzzParseEnergyProcesses`: 1m1s, 2,393,230 execs, 327 corpus/interesting inputs.
- `FuzzDecodeJSONDocument`: 1m1s, 571,616 execs, 374 corpus/interesting inputs.
- Seed tests: `go test ./pkg/daemon ./pkg/config -run '^Fuzz' -count=1`: pass.
- Host load while collecting this evidence: 26.33 24.50 17.58.

### SW01-6 Reduce maintain-loop hot-path allocations without changing decisions

Profile evidence before: exact allocation profiles showed hot-loop garbage dominated by disabled logrus structured logging (`smc.Read` built two field maps per hardware read even when trace logging was off), unconditional missed-loop history formatting, status field-map construction at disabled debug level, and one extra charging-state SMC read for LED work even on hosts without MagSafe control. Baseline `BenchmarkMaintainLoopLegacy`: about 7,693-7,700 B/op and 62 allocs/op (timings in the baseline were noisy, roughly 17-46 µs/op under load average about 19.9).

Changes:
- SMC trace field maps are constructed only when trace level is enabled; emitted trace output is unchanged when it is enabled.
- Missed-loop relative-time slices are built only on the rare paths that actually emit a status line.
- Status field maps are skipped entirely when debug/trace output is disabled; the status struct comparison now uses direct comparability instead of reflection.
- Garden LED application performs the charging-state read for sleep-pause recovery only when a sleep pause is pending, and otherwise performs it only when MagSafe control exists. Sleep-pause recovery behavior is preserved.

Evidence after:
- `go test ./pkg/daemon ./pkg/smc -count=1`: pass.
- Three consecutive `BenchmarkMaintainLoopLegacy` runs at 10,000 iterations: 7,057 ns/op, 49 B/op, 3 allocs/op (load 22.42 23.73 17.43); 7,147 ns/op, 50 B/op, 3 allocs/op (load 21.90 23.61 17.42); 6,586 ns/op, 50 B/op, 3 allocs/op (load 21.90 23.61 17.42). Medians: 7,057 ns/op, 50 B/op, 3 allocs/op.
- Net hot-path allocation reduction: 62 to 3 allocs/op (-95.2%) and about 7,700 to 50 B/op (-99.4%). The remaining three allocations are the dependency's one byte-slice copy for each of the three required SMC readings (charging enabled, battery charge, plugged in). Timings are not directly comparable because baseline host load differed, but the after median under load about 22 was 7.1 µs/op.
- Companion post-change smoke values: `BenchmarkGardenSave` 2,911 B/op, 9 allocs/op; `BenchmarkUnifiedTelemetryEncoding` 433 B/op, 9 allocs/op; `BenchmarkLoopRecorderAdd` 46 B/op, 0 allocs/op.
- Host load while documenting this item: 10.92 20.25 16.55.

### SW01-7 Preserve typed validation codes for schedule postponement

Evidence before: `go test ./pkg/daemon -run TestPostponeScheduleRejectsNegative -count=1` failed pre-fix: a negative duration was parsed successfully and then surfaced as `schedule_postpone_failed` instead of the typed validation code `invalid_duration`.

Change: nonpositive postpone durations are rejected at the API validation boundary with existing typed code `invalid_duration`; scheduler/state errors still use `schedule_postpone_failed`.

Evidence after: `go test ./pkg/daemon -run 'TestPostponeScheduleRejectsNegative|TestSchedulerControlValidation' -count=1`: pass. Host load: 9.93 16.60 15.54.

## Final gate evidence

All commands were run in this worktree on the final source tree. Headless verification only; `scripts/check-native.sh` was **not run**, as required.

- `go vet ./...`: exit 0, no findings.
- `go test -race ./...`: exit 0. Passing packages included `cmd/batt`, `apierror`, `client`, `config`, `daemon`, `events`, `gui`, `smc`, and `utils/atomicfile`.
- Optional linters: neither `staticcheck` nor `golangci-lint` is installed on this host, so they were not run (per lane instructions, no tools were installed globally).
- `scripts/build-backend.sh`: exit 0. JSON gate evidence: 204 passing test results, 0 failing test results, plus 6 passing package results. The script's three 3-second fuzz smoke windows all passed: config 332 execs, energy 101,625 execs, MagSafe 298,226 execs. Benchmark smoke passed: maintain loop 6 allocs/op at the script's short 100-iteration setting (startup log-path allocations are still visible at that tiny iteration count); garden save 9 allocs/op; telemetry encoding 9 allocs/op; loop recorder 0 allocs/op. The regenerated `NativeApp/Resources/batt` was restored with `git checkout -- NativeApp/Resources/batt` and is intentionally not committed.
- Independent 60-second fuzz windows all passed with no crashes: config loader 5,249 execs; MagSafe parser 8,392,989 execs; energy parser 2,393,230 execs; strict IPC decoder 571,616 execs.
- `scripts/check-headless.sh`: exit 0; exactly 1,105,728 checks, 0 failures; production compile typecheck passed.
- `npm run check`: exit 0; 19 content/localisation/accessibility checks, 6 local asset checks, and 8 HTTP route checks passed. Page weights 63,754/65,694 bytes, under the 70,000-byte budget.
- `scripts/bench-headless.sh`: exit 0 within budgets. Load average immediately before was 6.03 12.75 14.25; immediately after was 3.77 10.45 13.23.
- `scripts/build-app.sh`: exit 0 and built only this worktree's `build/ChargeGarden.app`; the installed app was not replaced. The first archive build exposed a local ignored `daemon.test` profiling artifact inside the deterministic source archive; the artifact was removed and the final clean rebuild passed with a 1.2 MB archive containing no `.test` binary.
- Final host load while writing this section: 4.97 8.87 11.78.

## Notes for the integrator

- Lane commits after base `c759eaf`: `9c08063` IPC hardening, `fa611ea` persistence hardening, `0222f2e` recorder copy fix, `549dbf6` firmware wake transition fix, `102fbd0` strict-decoder fuzz target, `09ac5f5` hot-path allocation reduction, `1909b87` typed postpone validation.
- Cross-lane/generated file: `NativeApp/Resources/chargegarden-backend-source.tar.gz` is committed because it is the tracked deterministic source archive for the changed backend and `build-app.sh` regenerates it. `NativeApp/Resources/batt` is deliberately not committed per the lane instruction; rebuild it once during integration.
- Typed error contract preserved: no new error codes were added. IPC malformed-input paths use existing `invalid_json`; nonpositive postpone uses existing `invalid_duration`; response-size overflow uses existing `unexpected_response`. No raw daemon detail was added to any UI-facing path.
- `scripts/build-backend.sh` is owned outside this lane and was not edited. Audit note: its explicit package list still omits `cmd/batt` and `pkg/gui` (an inherited omission) and now also does not name `pkg/utils/atomicfile` or the new strict-decoder fuzz target. The final manual `go test ./...` and `go test -race ./...` covered all of these, and the new fuzz target received a 60-second local run. Consider updating the script in the integrator/script lane.
- No SMC writes, hardware-changing flows, sudo, privileged-helper installation, real-window automation, or installed-app changes were performed. Hardware paths remain validated only by mocks/headless tests.

STATUS: DONE
