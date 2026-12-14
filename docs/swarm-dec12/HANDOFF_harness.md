# Swarm lane handoff — harness

- Lane: harness (headless harness, renderer and gate tooling)
- Branch: relay9/chargegarden-harness-seq-dec12
- Base commit: 937dfabc1577dcc6763969d6014b67748a6092c1 (relay9 integration tip; includes relay8d plus SW01-SW04 and integration fixes)
- Start time: 2026-12-12 19:00 WET
- Scope: `scripts/**` except `scripts/check-native.sh`, plus existing `NativeApp/Checks*.swift` and `NativeApp/ParityChecks*.swift` for structure/speed only. Headless verification only; no privileged helper install/update, sudo, SMC/charging writes, hardware-changing flows, installed-app changes, real-window interaction or `scripts/check-native.sh`.

## Starting state

- Carry-over directory `/Users/ops/.prompts/20261212/swarm/carry/chargegarden/` contained no patch or untracked archive outside `applied/`; nothing had to be applied.
- Read before starting: `docs/handoff-relay8d-dec12.md`, `docs/handoff-relay8c-dec11.md`, `docs/handoff-relay8-dec11.md`, `docs/handoff-relay9-swarm-dec12.md`, every existing `docs/swarm-dec12/HANDOFF_*.md`, `FEATURES.md`, and `SECURITY_MODEL.md`. Completed R8/R8C/R8D/SW01-SW04 and integration items are not being redone.
- Host load at start (`uptime`): 3.63 3.69 4.05.
- Integration already delivered benchmark build caching, complete backend package/fuzz coverage, backend gate totals, and backend source-archive deduplication; this lane will preserve those fixes.
- The generated helper binary will be restored rather than committed if backend rebuilds regenerate it in this lane unless a backend-source change genuinely requires otherwise (none is planned in this lane).

## Items

### SW05-1 — Split oversized harness and renderer files byte-identically (in progress)

- Harness split committed in `e5bcbb2 test(harness): split oversized regression files`: `HarnessModelRegressions.swift` (794 lines) is now `HarnessModelCharting.swift` (506), `HarnessModelStates.swift` (179), and `HarnessPopoverRegressions.swift` (114); `HarnessVisual.swift` (628) is now `HarnessVisualAccessibility.swift` (339), `HarnessVisualContrast.swift` (198), and `HarnessVisualLayout.swift` (94). No check was removed or renumbered.
- After the split and the renderer-source scan update, `scripts/check-headless.sh` exits 0 with exactly **1,115,452 checks, 0 failures** plus production compile (`/tmp/swarm-harness-logs/check-headless-split2.log`), identical to the integration count. That validation run started at load average 12.39 22.39 26.50 and took 61.13 s wall because the split changed several harness inputs; it is not the warm-cache timing measurement.
- Renderer nondeterminism had to be fixed before a byte-identical split could be proved. The same pre-fix binary differed on repeat runs (`uiaccessibility`: 2/18 PNGs; `narrow`: 4/40 PNGs). Root causes found: wall-clock TimelineView phases, unpinned monotonic model time, visibility-triggered asynchronous refreshes, value/enter animations and repeating symbol effects. The renderer-only copy now pins timeline phases and animation/symbol effects; the fixture uses the deterministic visibility seam and a fixed monotonic clock. Production Swift is unchanged. Repeat validation of the fixed pre-split binary: `uiaccessibility` **18/18 identical** and `narrow` **40/40 identical** (`/tmp/swarm-harness-logs/stability-frozen-summary.txt`).
- Pre-split evidence matrix is complete: **555 PNGs across 23 PNG-producing modes, 0 mode failures** (`/tmp/swarm-harness-logs/render-matrix-before.log`). The post-split matrix is still being captured for hash comparison.



### SW05-2 — Gate speed measurements and improvements (in progress)

- Warm `scripts/check-headless.sh` medians of 3 on the shared host: wall **73.766 s** (runs 59.584/73.766/75.091 s), load averages around **26.76 20.88 23.81** at the median run start. Its logs show the cost is real harness execution (`user` CPU 44.78-50.82 s), not process-launch overhead. Check count stayed **1,115,452**.
- `scripts/build-backend.sh` medians of 3: wall **11.741 s** (33.198/11.741/9.895 s); the first run was slowed by concurrent Swift compilation. Median-run load was about **24.64 20.76 22.61**. No backend change was needed because integration already parallelised the package matrix; the regenerated `NativeApp/Resources/batt` binary was restored and not committed.
- `scripts/bench-headless.sh` now pins `TZ=UTC LANG=C.UTF-8 LC_ALL=C.UTF-8`; synchronous measurements use `CLOCK_THREAD_CPUTIME_ID` so host preemption no longer masquerades as production-code time, while asynchronous measurements deliberately remain wall-clock. The three legacy 3-second idle sleeps were removed after proving the coalesced burst completed synchronously, eliminating nine fixed seconds per run.
- Warm benchmark medians of 3 after that change: wall **9.356 s** (9.356/7.791/10.398 s) at load around **26-27**, versus the integration warm median **12.27 s** before this lane. The same-load improvement is approximately the eliminated 9 sleep seconds; the remaining time is benchmark work plus the exact-input compiler probe.
- `scripts/render-offscreen.sh` now caches compilation by an exact-input SHA-256 over flags, tool/SDK versions, the render script, renderer sources and copied production sources. Validation after seeding the cache: `offscreen-render build cache hit.`, renderer still executed, exit 0, wall **3.068 s** for the two-image `menubar` smoke. A cache miss still compiles exactly as before into a temporary output and atomically publishes only on success.

## Interim final-validation state (2026-12-12 20:06)

- `scripts/gate-all.sh` end-to-end PASS already: headless 1,115,452 checks + production compile; backend 242 tests + 9 packages; website 28+6+8; bench 51 measurements; build-app PASS. Log `/tmp/swarm-harness-logs/final-gate-all.log`.
- Fixed pre/post renderer comparison: `chargestates` is now **16/16 byte-identical** after pinning per-state monotonic clocks. `audit` render is at 119/148 PNGs and still running. `states` initially differed only in the 12 schedule-editor images because the reconstructed pre-split source missed an indentation-specific `task.start` replacement; corrected pre-split renderer is compiling/rerunning in `/tmp/swarm-harness-logs/fixed-pre-states2.log`.
- The original whole-matrix comparison before these final clock fixes had 538/555 byte-identical, 0 missing/extra. All 17 differences were the 12 schedule-editor images plus residual charge/audit nondeterminism now being isolated.
- Important open issue: two concurrent cold-cache `render-offscreen.sh` invocations raced over `build/offscreen-render-src` (`cp: ... No such file`). This is a renderer cache concurrency bug found by the TZ/LANG test; fix or serialize the copy/compile critical section before finalizing if time permits. Sequential cache-hit validation already passed.
- Benchmark TZ/LANG probe reached identical normalized output except both concurrent runs failed the intentionally wall-clock async `Battery readout burst` budget under extreme render/build load (0.2357/0.1658 ms vs 0.1275). Either raise that async budget to a load-tolerant ceiling or document why async scheduling measurements cannot be load-independent. Final gate bench itself passed.
- 20:09 continuation breadcrumb: corrected pre-split `states` compile/run still active; fixed audit comparison at 141/148 PNGs per side. Do not rerun from scratch; inspect `/tmp/swarm-harness-render-fixed-{pre,post}/`, `/tmp/swarm-harness-logs/fixed-pre-states2.*`, and `/tmp/swarm-harness-logs/fixed-render-compare.*` first.
