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


### SW04-1 — Portuguese terminology contract, semantic corrections and unit formatting

- Evidence before: clean inherited baseline was 1,115,423 checks / 0 failures. The first enforced glossary run failed 16 checks and counted 126 forbidden-term violations in the 1,156-entry Portuguese table, including translated process name `mediaanálised`, `backup`, `suspensão`, `destino`/`alvo` charge targets, `reportar` sensor copy, mixed `fonte de energia`/`adaptador de alimentação`, and breakable unit spacing. Failing evidence: `/tmp/swarm-localisation-site-logs/sw04-1-quality-red.log`.
- Added `docs/swarm-dec12/glossary.md` as the pt-PT terminology contract and `NativeApp/ChecksSwarmL10n.swift`, which parses the glossary's machine-enforced forbidden rules, pins canonical feature/status translations, rejects duplicate table keys, and verifies pt-PT decimal comma, percent shape, and non-breaking unit spacing through `DisplayFormat`.
- Corrected the Portuguese table rather than weakening the check: Apple pt-PT terms now include `modo de pausa`, `proteção de ecrã`, `barra de menus`, `adaptador de corrente`, `ligado à corrente`, `cópia de segurança`, `comunicar`, and `objetivo`. Also fixed concrete mistranslations such as `mediaanalysisd`, power breakdown rendered as a power failure, press-and-hold wording, bare/ambiguous unplugged states, and the lost “lock on lid close” meaning. Forbidden-term count after correction: 0.
- `DisplayFormat` now inserts U+00A0 between formatted values and W/V/A/°C/°F/mAh/h units, and between compact-duration components. VoiceOver conversion and compact menu-bar duration stripping were updated for that separator; existing exact pins were updated to the new intentional output.
- Small cross-lane consequence (needed by the lane's formatter change): consumers/tests in `BatteryTimeCalculation.swift`, `ReadoutEstimates.swift`, `LayoutPrimitives.swift`, `PowerFlowNodes.swift`, `ChecksSwarmUIAccessibility.swift`, and the headless harness files were updated for non-breaking spacing. No view layout or backend behaviour changed.
- Verification after: `scripts/check-headless.sh` exit 0, **1,115,444 checks, 0 failures**, production compile typecheck passed. Final scoped verification log: `/tmp/swarm-localisation-site-logs/sw04-1-scope-green.log`; host load while recording: 3.95 5.43 4.95.

### SW04-2 — Portuguese default/accessibility-size render audit and copy-length fixes

- Rendered the offscreen audit matrix in Portuguese and English, both themes, default Dynamic Type and accessibility-5 type: 148 PNGs in the baseline pass, with `helper writes attempted: 0 []` in `/tmp/swarm-localisation-site-logs/render-audit.log`. Reviewed the Portuguese xlarge dashboard, popover, charge, sleep, menu-bar settings, popover settings, onboarding and insights surfaces.
- Evidence before: Portuguese xlarge onboarding clipped the primary button at the window edge because `Ignorar configuração` consumed the bottom row (`/tmp/swarm-localisation-site-render/light-audit-onboarding-pt-a11y5.png`); the xlarge popover pushed the verbose `Baixo consumo de energia` badge onto a second row (`/tmp/swarm-localisation-site-render/light-audit-menupopover-pt-a11y5.png`). Default Portuguese popover copy otherwise fit without horizontal truncation.
- Fixes are copy-first, as required: `Low Power` is now the short Apple-style `Baixo consumo`; onboarding actions are `Ignorar`/`Começar`; onboarding is `configuração inicial` rather than the calque `integração`; “survey” is `inquérito` rather than `pesquisa`. The same pass corrected render-visible semantics/grammar: power-source labels (`Com bateria`, `Com adaptador de corrente`), unplugging in Sleep Control, macOS “holding” copy, popover animation/history copy, `Histórico diário`, `Número de ciclos`, `Potência do sistema`, and a gender error in `independentemente do intervalo`.
- The glossary/check now also pin those concise render-sensitive translations and reject plural `fontes de energia` plus onboarding/survey calques. `scripts/check-headless.sh` after the copy changes: exit 0, **1,115,444 checks, 0 failures** (`/tmp/swarm-localisation-site-logs/sw04-2-render-copy-green.log`).
- Evidence after: xlarge Portuguese onboarding now shows both buttons inside the window (`/tmp/swarm-localisation-site-render-after/light-audit-onboarding-pt-a11y5.png`); the xlarge popover badge is the shorter `Baixo consumo` and default popover content remains untruncated (`/tmp/swarm-localisation-site-render-after/light-audit-menupopover-pt.png`). The xlarge popover still uses scrolling and its lower edge is clipped by the fixed popover height in both languages; that is a layout constraint, not copy truncation, and is noted for the UI owner rather than patched here.
- Re-render note: host load was high (4.31 4.91 5.39); full matrix rendering reached the final dark Portuguese accessibility pass but timed out twice in the command harness before the last three files. The relevant light before/after evidence above is complete, and no helper writes occurred in the completed baseline pass. A completion rerun is being kept separate from the gate evidence.
