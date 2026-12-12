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

