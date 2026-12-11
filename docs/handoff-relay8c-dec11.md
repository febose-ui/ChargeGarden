# ChargeGarden relay 8c handoff — 11 Dec 2026

Worktree: `relay8c-chargegarden-de-85b02f8d4f629779`, branch `relay8c/chargegarden-dec11b`, created from the relay8b tip b225740 (level with PR #9). Read `docs/handoff-relay8-dec11.md` first: R8-1 through R8-24 are complete and must not be redone. Read `docs/handoff-relay5-dec10.md` for R5-1 through R5-10 and R7-1 through R7-51, also complete. This file only records relay8c items, numbered R8C-1 onward.

Rules kept: no privileged helper install/update/contact, no SMC or charging writes, no sudo; `scripts/check-native.sh` is **not** run because it opens windows (owner step). Verification is headless gates plus offscreen renders. No other worktree is edited.

## Starting state

- Carry-over check: `/Users/ops/.t3/worktrees/ChargeGarden/relay8b-chargegarden-de-2449c6f9ad091ca1` was clean (`git status --short` empty), so there was nothing to carry.
- Start tip: b225740 (`Record R8-24 chart-time handoff`), level with `origin/relay4/chargegarden-dec09`.
- Known inherited gates at b225740: `scripts/check-headless.sh` **1,105,650 checks, 0 failures**, production compile passed; `scripts/build-app.sh` builds and signs `build/ChargeGarden.app`.
- `scripts/check-native.sh`: not run (opens windows), per relay rules.

## Items

### R8C-1 — Full-surface UI deslop audit and targeted cleanup

Audit evidence being assembled under `docs/snapshots/relay8c/`:

- `c1-before/`: 120 images from the inherited audit matrix — every navigation page/settings tab plus the default popover, in light/dark × English/Portuguese × default/accessibility-5. Render log: `helper writes attempted: 0 []`.
- `c1-after/`: 148 images in the expanded matrix — every navigation page/settings tab, all three popover presets, onboarding and language-specific clipped menu-bar item variants, in light/dark × English/Portuguese × default/accessibility-5 where Dynamic Type applies. Final render log: `helper writes attempted: 0 []`.
- `c1-contact/`: contact sheets used for page-by-page visual inspection.

Per-surface audit result:

| Surface | Finding | Disposition |
|---|---|---|
| Dashboard / hero | At the 920 pt minimum width the fixed five-stat row truncated Portuguese labels/details (`Potência do…`, `se estiver desligado…`, heat-limit detail); the preset row only fit side-by-side by squeezing `Armazenamento` into an ellipsis. | Fixed: stat tiles are adaptive and translated label/detail copy wraps; the hero presets move below the slider unless they have at least 320 pt. Before/after: `c1-before/light-audit-dashboard-pt.png` vs `c1-after/light-audit-dashboard-pt.png`. |
| Dashboard widgets, Power Flow, charts | No truncating or overlapping copy found in the inspected default/accessibility light/dark English/Portuguese renders; dense but aligned. | No code change. |
| Insights | Hierarchy and spacing held; no truncation found in the audit matrix. The fixture intentionally includes a missed deadline to expose the warning state. | No code change. |
| Charge Control | Copy and controls remained aligned. Native switches draw in the inactive/offscreen style because captures are non-key borderless windows; this is a renderer artifact, not evidence that the real control lost its active tint. | No app code change. |
| MagSafe LED | Sparse but complete; no truncation or misleading copy. | No code change. |
| Power & Sleep — Energy | The card title `Low Power Mode` was repeated verbatim as the only picker label. | Fixed: picker label is now `Low Power Mode policy` / `Política do modo de baixo consumo`. |
| Power & Sleep — Sleep | Controls and advanced disclosure remained reachable and aligned, including accessibility-5 Portuguese. | No code change. |
| Automation — Schedules | Rows wrapped correctly at accessibility-5 Portuguese; task-result sentences remain in the language in which they were recorded (a localisation issue for C6, not a layout defect). | No C1 code change. |
| Automation — Shortcuts | URL/action controls fit; no truncation found. | No code change. |
| Menu Bar settings | Catalogue wraps rather than truncates in Portuguese and accessibility sizes. | No code change. |
| Popover settings | Style rows and widget controls fit; no truncation found. | No code change. |
| Appearance | `Dashboard Layout` was filler copy with no action. | Fixed: the card now has `Open Dashboard Layout Editor`, which switches to the dashboard and enables the real edit mode. |
| General settings | Long explanations wrapped in both languages; no layout truncation found. | No code change. |
| Feature Finder | Every usable row repeated `Available`, and the final row had a trailing divider. | Fixed: availability copy appears only for exceptions such as unsupported hardware/helper states; the trailing divider is gone. Before/after: `c1-before/light-audit-features.png` vs `c1-after/light-audit-features.png`. |
| Diagnostics | Compact and readable; no layout defect found. | No code change. |
| Popover — minimalist/health/power | The inherited matrix covered only the default style. | Renderer coverage added for all three styles in every theme/language/type-size combination. No production layout defect found in inspected captures. |
| Onboarding | The inherited matrix did not cover onboarding. accessibility-5 Portuguese wraps the welcome title and actions without clipping. Inline battery-bar labels intentionally step out at very large text rather than clipping; the accessibility label retains the values. | Renderer coverage added; no production code change. |
| Menu-bar item | The inherited matrix did not cover it. The first new renderer pass accidentally reused the last Portuguese locale for the nominal English capture. | Renderer fixed to emit language-suffixed English and Portuguese menu-bar evidence. |

Structural regression coverage: `uiDeslopRegression` pins the adaptive stat grid, wrapping tile copy, minimum preset width, Feature Finder exception-only availability/trailing divider, distinct Low Power policy label, and shared dashboard-layout editing state. `fullPageAuditMatrixRegression` now requires the popover styles, onboarding and menu-bar audit coverage.

Verification: `scripts/check-headless.sh` passed **1,105,663 checks, 0 failures** and production compile after all C1 source and renderer changes. `scripts/check-native.sh` was not run, per relay rules.
