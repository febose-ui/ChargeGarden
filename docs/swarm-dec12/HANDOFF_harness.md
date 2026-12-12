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

