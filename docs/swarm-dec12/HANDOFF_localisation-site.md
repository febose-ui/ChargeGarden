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
- Re-render note: the first two command-harness attempts timed out under high host load, but the compiled-renderer rerun later completed the full 148-image matrix with exit 0 and `helper writes attempted: 0 []` (`/tmp/swarm-localisation-site-logs/render-audit-final.log`).

### SW04-3 — Bilingual website accessibility, performance and terminology

- Audit evidence before: the English page had no `<main>` landmark and no named sections while the Portuguese page had only a partial version of that structure; neither page had a skip link, visible `:focus-visible` treatment, or explicit accessible names on the language-switch links. Portuguese marketing copy also conflicted with the app glossary: `gama`, `fluxo de energia`, `em direto`, `voltagem`, uppercase mid-sentence `Carga completa`, `App de barra de menus` and `analítica`.
- Measured contrast before/after (unchanged palette, recorded so the audit is evidence-based): light quiet text 5.77:1, light green chip 4.94:1, light focus/link green 5.10:1; dark quiet text 8.15:1, dark green chip 8.45:1, dark focus/link green 6.10:1. Existing body/quiet colors therefore pass WCAG AA for normal text; the missing piece was keyboard visibility/landmarks, not the palette.
- Fixes: both pages now have one `<main id="main">`, a skip link, named feature/explainer sections, explicit language-link accessible names and a high-contrast focus outline. Heading order remains one `h1` followed by `h2` then `h3`. There are no animations; the check now requires any future animation to include a `prefers-reduced-motion` path.
- Portuguese site copy now uses the same enforced terminology as the app: `intervalo`, `Fluxo de potência`, `Proteção térmica`, `tensão`, `em tempo real`, lower-case feature names in running text, `Aplicação na barra de menus`, and `sem telemetria`. It also corrects the direction of the 80% health statement (“ficar abaixo dos 80%”) and the power-source wording.
- Strengthened `scripts/check.mjs` from 19 to 28 content/localisation/accessibility assertions without weakening existing exact-copy checks. Verification: `npm run check` exit 0 — **28 content/localisation/accessibility + 6 asset + 8 HTTP checks**; page weights **64,290 bytes English / 66,166 bytes Portuguese**, still below the 70,000-byte budget (inherited measured baseline was 63,754/65,694 bytes). Log: `/tmp/swarm-localisation-site-logs/site-check-after.log`; host load while recording: 3.49 3.82 4.40.
- Full-page offscreen WebKit renders are committed under `docs/snapshots/swarm-dec12/site/`: `before-en.png`, `before-pt.png`, `after-en.png`, `after-pt.png`. The English before/after hashes are identical because its changes are non-visual landmarks/focus behavior; the Portuguese after image differs because visible copy changed. The capture was offscreen only and did not use the user's browser or windows.

### SW04-4 — Dynamic numeric copy through formatters

- Failing-first evidence: adding pt-PT pins for maximum temperature, capacity deltas, custom manual-sleep durations and notification percent composition initially stopped compilation because maximum-temperature formatting had no Fahrenheit path, then exposed the raw-unit concatenation being checked (`/tmp/swarm-localisation-site-logs/sw04-4-dynamic-red.log`).
- Concrete defects fixed: `Maximum Temperature` hard-coded °C and ignored the app's Fahrenheit preference; capacity deltas concatenated signs, mAh and percent units around raw decimals; custom durations used the English-shaped `{hours} h {minutes} min` template rather than localized abbreviated units; the over-limit notification interpolated raw integers into percent signs.
- `DisplayFormat` now has digit-selectable temperature formatting, signed milliamp-hour deltas and Foundation-backed abbreviated durations. Copy templates carry complete sentences while values arrive already formatted (`35 °C`/`95 °F`, `+12 mAh · +1,5%`, `1h 30min`, `84%`). The settings call site passes the real Fahrenheit preference.
- Verification after: `scripts/check-headless.sh` exit 0, **1,115,451 checks, 0 failures**, production compile typecheck passed (`/tmp/swarm-localisation-site-logs/sw04-4-dynamic-after1.log`; load while recording: 5.39 4.70 4.61). The seven added checks account for the increase from 1,115,444.
- Full render-matrix completion after SW04-2: the compiled offscreen renderer finished all **148 audit PNGs**, exit 0, `helper writes attempted: 0 []` (`/tmp/swarm-localisation-site-logs/render-audit-final.log`).

### SW04-5 — Remaining percent placeholders routed through the formatter

- Failing-first evidence: the new source scan failed one check and named `Policy.swift`, `ReadoutHealth.swift` and `AppTextDynamic.swift` for templates such as `{limit}%`, `{target}%` and `{rate}%` (`/tmp/swarm-localisation-site-logs/sw04-5-percent-red.log`).
- Fixed the remaining dynamic percent paths rather than exempting them: charge-policy explanations, sailing ranges, over-limit/held-at-limit explanations, the charge-ring target, and charge-plan rates now pass `DisplayFormat.percent` values into templates that no longer append `%` themselves. Spoken accessibility percentages use locale-formatted digits rather than `String(Int)` interpolation.
- This also corrects Portuguese grammar where the percent sign belongs with the value (`limite de {limit}`) while preserving the user-visible shape in English. Verification: `scripts/check-headless.sh` exit 0, **1,115,452 checks, 0 failures**, production compile typecheck passed (`/tmp/swarm-localisation-site-logs/sw04-5-percent-after.log`; load while recording: 4.52 4.60 4.57).

## Final full gate

Run sequentially on the final committed source tree, 2026-12-12 17:04–17:07; load average at gate start **3.63 4.37 4.49**, at gate end **5.11 4.87 4.68**. Driver log: `/tmp/swarm-localisation-site-logs/final-gate-driver.log`.

- `scripts/check-headless.sh`: **exit 0; 1,115,452 checks, 0 failures; production compile typecheck passed** (`/tmp/swarm-localisation-site-logs/final-headless.log`; exit load 3.67 4.32 4.47).
- `scripts/build-backend.sh`: **exit 0; 204 backend test results, 0 failures** in six packages (`build/backend-checks.jsonl` has 204 passed named tests plus six package pass events); all three 3-second fuzz smoke runs passed (`build/backend-fuzz-config.log`, `build/backend-fuzz-magsafe.log`, `build/backend-fuzz-energy.log`); allocation benchmarks passed (`build/backend-benchmarks.txt`). Exit load 5.11 4.61 4.57.
- `npm run check`: **exit 0; 28 content/localisation/accessibility + 6 local asset + 8 HTTP route checks; page weights 64,290 bytes English / 66,166 bytes Portuguese**, below the 70,000-byte budget (`/tmp/swarm-localisation-site-logs/final-site.log`).
- `scripts/bench-headless.sh`: **exit 0 within the script's budgets** (`/tmp/swarm-localisation-site-logs/final-bench.log`; exit load 4.57 4.73 4.63).
- `scripts/build-app.sh`: **exit 0**; built and ad-hoc signed `build/ChargeGarden.app` in this worktree, with both English and Portuguese AppShortcuts strings processed successfully (`/tmp/swarm-localisation-site-logs/final-buildapp.log`). A post-build `codesign --verify --deep --strict build/ChargeGarden.app` also returned exit 0. The installed app was not replaced or launched.
- `scripts/build-backend.sh` regenerated `NativeApp/Resources/batt` as expected; because no backend source changed in this lane, that generated binary was restored with `git checkout -- NativeApp/Resources/batt` and is **not committed**. The deterministic backend source archive did not change.
- `scripts/check-native.sh` was **not run** because it opens windows and is explicitly an owner step. No sudo, privileged-helper install/update, SMC write, charging/calibration/discharge change, real-window interaction, full-screen capture, or installed-app replacement occurred.

## Notes for the integrator

- All work is local on `relay9/chargegarden-localisation-site-seq-dec12`; nothing was pushed. The lane's main commits are `a89bb17` (terminology/units), `1d05439` (render-proven Portuguese shortening), `49acdcf` (website), `66fcad2` (dynamic number units), and `03bc2ce` (remaining dynamic percentages), followed by this closeout commit.
- Small out-of-lane source touches were needed by the copy/formatter contract and are intentional: `BatteryTimeCalculation.swift`, `ReadoutEstimates.swift`, `LayoutPrimitives.swift`, `PowerFlowNodes.swift`, `Policy.swift`, `ReadoutHealth.swift`, and `SettingsCharge.swift`. They only consume formatted copy/values; no backend, charging-control or layout behavior was changed.
- `NativeApp/AppTextPortuguese.swift`, `NativeApp/Localisation.swift` and `NativeApp/ChecksSwarmL10n.swift` are the highest-conflict files if another branch also touched copy. The glossary in `docs/swarm-dec12/glossary.md` is authoritative for the enforced terminology.
- Update stale operational counts in `AGENTS.md` during integration: headless is now **1,115,452 checks**, backend **204 test results**, and website **28+6+8 checks**. The current file still describes the older relay8d counts.
- Render/layout follow-up for a future UI owner: at accessibility-5 the popover's fixed height can still clip lower scrolled content in both languages. This is not a copy truncation issue after the shortening and was deliberately not patched here.
- M4 future-version `state.json` compatibility remains an open non-lane item from earlier handoffs; it was not fixed or claimed here.
- Full-page website evidence is in `docs/snapshots/swarm-dec12/site/`; the final native render audit matrix completed all 148 PNGs offscreen with 0 helper writes.

STATUS: DONE
