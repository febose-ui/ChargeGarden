# Swarm lane handoff — localisation-site

- Lane: localisation-site (Portuguese/English copy and the website)
- Branch: relay9/chargegarden-localisation-site-seq-dec12
- Base commit: 010ea2b4a9f4838a43081b864d7ea20fb083e383 (ui-a11y lane tip; includes relay8d plus SW01/SW02/SW03 work)
- Start time: 2026-12-12 15:48 WET
- Scope: `NativeApp/AppText*.swift`, `NativeApp/AppTextPortuguese.swift`, `NativeApp/Localisation.swift`, `NativeApp/MenuBarReadoutText.swift`, `NativeApp/Formatting.swift`, `index.html`, `pt.html`, `assets/**` used by the site, `server.mjs`, website check scripts, and new `NativeApp/ChecksSwarmL10n*.swift` checks. Headless verification only; no privileged helper install/update, sudo, SMC/charging writes, hardware-changing flows, installed-app changes, real-window interaction or `scripts/check-native.sh`.

## Starting state

- Carry-over directory `/Users/ops/.prompts/20261212/swarm/carry/chargegarden/` contained no patch or untracked archive outside `applied/`; nothing had to be applied.
- Read before starting: `docs/handoff-relay8d-dec12.md`, `docs/handoff-relay8c-dec11.md`, `docs/handoff-relay8-dec11.md`, `docs/swarm-dec12/HANDOFF_backend.md`, `docs/swarm-dec12/HANDOFF_model-telemetry.md`, `docs/swarm-dec12/HANDOFF_ui-a11y.md`, `FEATURES.md`, and `SECURITY_MODEL.md`. Completed R8/R8C/R8D/SW01/SW02/SW03 items are not being redone.
- Host load at start (`uptime`): 6.19 4.27 3.67.
- The generated helper binary will be restored rather than committed if backend rebuilds regenerate it in this lane.

## Items

