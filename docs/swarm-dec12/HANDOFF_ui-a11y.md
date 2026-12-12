# Swarm lane handoff — ui-a11y

- Lane: ui-a11y (popover, widgets and accessibility polish)
- Branch: relay9/chargegarden-ui-a11y-seq-dec12
- Base commit: 31b8aa3fefaed30320fed71ef72a8e9d3c79e8c1 (model-telemetry lane tip; includes relay8d, SW01 backend work and SW02 model/telemetry work)
- Start time: 2026-12-12 14:25 WET
- Scope: `NativeApp/Popover*.swift`, `NativeApp/Widget*.swift` except `WidgetsCharts*.swift`, `Enhancements*.swift`, `Guidance.swift`, `GuidanceViews.swift`, `CardSurfaces.swift`, `DesignSystem.swift`, `DesignColour.swift`, `ControlStyles.swift`, `LayoutPrimitives.swift`, `PowerFlow*.swift`, `StatusBar*.swift`, `ReferenceLayout.swift`, new `NativeApp/ChecksSwarmUI*.swift` checks, and additive offscreen-render scenes. Headless verification only; no privileged helper install/update, sudo, SMC/charging writes, hardware-changing flows, installed-app changes, real-window interaction or `scripts/check-native.sh`.

## Starting state

- Carry-over directory `/Users/ops/.prompts/20261212/swarm/carry/chargegarden/` contained no patch or untracked archive outside `applied/`; nothing had to be applied.
- Read before starting: `docs/handoff-relay8d-dec12.md`, `docs/handoff-relay8c-dec11.md`, `docs/handoff-relay8-dec11.md`, `docs/handoff-relay5-dec10.md`, `docs/swarm-dec12/HANDOFF_backend.md`, `docs/swarm-dec12/HANDOFF_model-telemetry.md`, `FEATURES.md`, and `SECURITY_MODEL.md`. Completed R5/R7/R8/R8C/R8D/SW01/SW02 items are not being redone.
- Host load at start (`uptime`): 4.06 4.18 5.46.
- The generated helper binary will be restored rather than committed if backend rebuilds regenerate it in this lane.

## Items

### SW03-1 — VoiceOver state announcements and separate metric values

Evidence before: the new `swarmUIAccessibilityChecks()` source/behaviour checks failed 8 checks in a headless run (`/tmp/swarm-ui-a11y-logs/u1-failing.log`): no `announcementRequested` posting existed anywhere, separate menu-bar metric items had no accessible value and their tooltip was frozen at creation time, and the keyboard regressions listed in SW03-2 were absent.

Changes:
- `NativeApp/StatusBarModels.swift` adds `AccessibilityAnnouncementPlanner` (initial state only primes; repeated identical state keys never re-announce; each real transition announces once) plus `StatusBarAccessibility` helpers. The spoken message reuses existing localized copy and carries readout freshness/latest-refresh-failure context when present.
- `NativeApp/StatusBarController.swift` posts `.announcementRequested` through the permanent status item when the composed state/freshness/failure message changes. It does not announce at launch and does not announce once per `objectWillChange` publication.
- Separate menu-bar metric buttons now receive the metric title as the accessibility label, the live metric text as the accessibility value, and a live tooltip (`ChargeGarden · <metric> · <value>`); previously VoiceOver heard only raw value text and the tooltip never changed after item creation.
- `NativeApp/ChecksSwarmUIAccessibility.swift` adds planner one-shot/repetition behaviour checks, exact live-tooltip composition checks, freshness/failure message checks, and source regressions for the AppKit posting/label/value wiring. `scripts/check-headless.sh` now includes `ChecksSwarmUI*.swift` in the same way as the model swarm checks.

Verification: `scripts/check-headless.sh` green, 1,115,406 checks, 0 failures, production compile typecheck passed (`/tmp/swarm-ui-a11y-logs/u1-check3.log`). Host load at measurement: 6.27 12.92 10.59.

### SW03-2 — Keyboard focus restoration and keyboard-reachable energy quit controls

Changes:
- `NativeApp/Popover.swift` gives the header Edit and Done controls a shared `@FocusState`: entering edit mode moves keyboard focus to Done, and leaving edit mode restores it to Edit instead of dropping focus when the activated control is removed.
- The bottom press-and-hold edit strip keeps the same visual footprint while editing but becomes inert and leaves the keyboard/VoiceOver focus chain. Before this it remained a focusable button-like stop whose Space/Return action only set `popoverEditing = true` again.
- `NativeApp/WidgetEnergy.swift` keeps the hover-disclosed Quit treatment but adds focus disclosure: the control exists for keyboard/VoiceOver users, becomes visible when focused, is labelled with the app name it will quit, carries the impact level as its value, and is not hit-testable while invisible (so clicking the impact text cannot accidentally terminate an app).
- Regression coverage is in `swarmUIAccessibilityChecks()` (same green run as SW03-1).

Verification: failing first as part of the 8-failure run above; then `scripts/check-headless.sh` green, 1,115,406 checks, 0 failures, production compile typecheck passed. Host load at measurement: 6.27 12.92 10.59.

### SW03-3 — Accessibility-mode rendering, Reduce Motion/Transparency seams, clipping and contrast

Evidence before: the first accessibility renders showed the charge ring's target tick/tip glow clipped by the canvas edge, the expanded Power Flow explanation truncating with an ellipsis, and small secondary copy on tinted cards falling below the intended WCAG AA contrast in pixel measurements (the tight light Power Flow caption crop measured about 2.85:1 before the contrast pass). The standard SwiftUI accessibility environment values for Reduce Motion/Transparency are read-only in this macOS target, so the renderer could not honestly simulate those modes through production code.

Changes:
- `NativeApp/EnhancementsMotion.swift` adds a narrow render/check-only environment override (`accessibilityReduceMotionEffective`) and a `SELF_TEST`-only static override for animation presets. Production still reads `NSWorkspace.shared.accessibilityDisplayShouldReduceMotion` when no override exists. Lane views now use the effective value, so the rendered Reduce Motion evidence exercises the same production animation gates.
- `NativeApp/ReferenceLayout.swift` now honours the system Reduce Transparency setting as well as the app preference (`ReferenceLayoutAccessibility.reduceTransparency`); the headless checks cover system-on, app-on and both-off cases.
- `NativeApp/EnhancementsChargeRing.swift` reserves 7 pt of canvas padding for stroke caps, the target tick and tip halo instead of clipping them at the nominal frame edge.
- `NativeApp/PowerFlow.swift`/`PowerFlowNodes.swift` use surface-aware measured ink for captions, node labels and breakdown rows; small labels are medium-weight where the render showed too few full-strength pixels. The expanded explanatory footnote now wraps (`fixedSize`) instead of truncating. `PowerFlowView` gained a default-off `initialDetails` render seam so the evidence uses the production expanded card rather than a renderer-owned approximation.
- `NativeApp/WidgetEnergy.swift` secondary caption/impact copy uses the same measured-readable treatment while preserving the row hierarchy.
- `scripts/offscreen-render/Render.swift` adds an additive `uiaccessibility` evidence mode. It renders the production charge card, energy widget, expanded Power Flow card and onboarding surface as contact sheets in English, light and dark, at default and accessibility-5 Dynamic Type, under Reduce Motion, Reduce Transparency, Increase Contrast and all three combined, plus full-popover Dynamic Type sheets. It uses synthetic data, a fixed clock and a read-only fake helper; final log: `helper writes attempted: 0 []` (`/tmp/swarm-ui-a11y-logs/u3-render-finalcheck.log`).
- Final evidence images are committed in `docs/snapshots/swarm-dec12/ui-a11y/` (18 PNGs). They are contact sheets to keep the count reviewable while still rendering every surface in each requested mode.

Post-fix pixel measurements from the final PNGs, using repeated full-strength text pixels against their local card backgrounds: Power Flow caption 4.81:1 light / 5.97:1 dark; Power Flow footnote 4.88:1 light / 6.47:1 dark; energy caption 4.67:1 light / 5.90:1 dark. These are above WCAG AA's 4.5:1 normal-text threshold; larger headline text is stronger. The measurements are evidence samples, not a substitute for the logical WCAG colour checks already in the harness.

Verification: `scripts/check-headless.sh` green, 1,115,414 checks, 0 failures, production compile typecheck passed (`/tmp/swarm-ui-a11y-logs/u3-smalltext-check.log`).

### SW03-4 — Evidence-driven visual polish from the render matrix

Changes are deliberately small and use the existing design language rather than a redesign: the ring no longer clips its own glow/tick, Power Flow secondary copy has a readable hierarchy instead of faint grey-on-tint, the expanded explanation wraps cleanly at narrow and accessibility widths, and small energy-impact labels keep enough stroke contrast at both Dynamic Type extremes. Before/after evidence is in `/tmp/swarm-ui-a11y-render-probe`, `/tmp/swarm-ui-a11y-render-wrap`, `/tmp/swarm-ui-a11y-render-finalcheck`, and the committed final matrix under `docs/snapshots/swarm-dec12/ui-a11y/`. No AlDente copy, layout, name, icon or artwork was introduced.

Verification: same 1,115,414-check green headless gate as SW03-3; visual inspection of final light/dark default and accessibility-5 sheets found no truncation in the fixed Power Flow explanation, no ring-edge clipping, and intact wrapping/adaptive layout in the popover Dynamic Type matrix.

### SW03-5 — Split the over-350-line charge widget at its action seam

Audit: after the preceding work the only lane-owned source over 350 lines was `NativeApp/WidgetCharge.swift` (395 lines). It mixed card composition/target editing with the separate job of choosing and presenting Top Up, Discharge, Stop/Resume and their explanatory notes.

Refactor: `NativeApp/WidgetChargeActions.swift` now holds the action extension (99 lines); `NativeApp/WidgetCharge.swift` keeps target editing and card composition (305 lines). No condition, action order, label, hint, shortcut anchor or state transition was changed. The only visibility widening is the minimum needed for the same-type extension to use the existing state/helpers.

Verification:
- `scripts/check-headless.sh` initially exposed one source-scan assumption in `scripts/headless-checks/HarnessVisual.swift`: it read only `WidgetCharge.swift` when checking that resume uses `ChargeActionAvailability.resumeBlocker`. That scanner now reads `WidgetCharge.swift + WidgetChargeActions.swift` (a 3-line shared-check harness change outside the lane-owned list, required by the split; noted for the integrator).
- After the scanner adjustment: green, 1,115,414 checks, 0 failures, production compile typecheck passed (`/tmp/swarm-ui-a11y-logs/u5-split-check2.log`).
- Render equivalence evidence: the deterministic Reduce-Motion combined contact sheets are byte-identical before and after the split for `light-uiaccessibility-combined-default.png` and `dark-uiaccessibility-combined-default.png`. The dynamic-type popover sheet still differs only in live battery-wave animation phase because that sheet intentionally renders motion; visual inspection shows identical layout/content. Post-split render log again reports `helper writes attempted: 0 []` (`/tmp/swarm-ui-a11y-logs/u5-render-after-split.log`).

### SW03-6 — Continued audit: Increase Contrast boundaries and Escape in popover editing

Evidence before: two new regression batches failed first. Eight Increase Contrast checks failed in `/tmp/swarm-ui-a11y-logs/u6-contrast-failing.log`: pill-button outlines, settings/spec separators, the charge-target field, battery shell, charge-ring track, Power Flow strip/node borders and stat-tile hairlines all kept faint default-alpha boundaries even though the committed matrix purported to cover Increase Contrast. One keyboard check failed in `/tmp/swarm-ui-a11y-logs/u6-escape-failing.log`: Escape did not leave popover edit mode even though the lane goal names Escape operation.

Changes:
- Interactive/readout boundaries now route through the existing measured `DS.strokeOpacity`/`DS.hairline(... increaseContrast:)` path: pill outlines, settings-row separators, stat-tile/spec hairlines, target field, battery shell, charge-ring track, Power Flow node borders and the Power Flow strip. Default mode is unchanged (`strokeOpacity` returns its input when the setting is off); Increase Contrast raises faint strokes to the audited legible boundary strength.
- The battery Canvas receives the setting explicitly from its parent, keeping drawing deterministic and avoiding a hidden global inside the animatable Canvas.
- Popover edit mode now handles Escape at the popover root. Escape is ignored outside edit mode; inside edit mode it uses the same state transition as Done, so the existing `PopoverHeaderActionFocus` restoration puts keyboard focus back on Edit.
- The accessibility snapshot matrix was regenerated after the boundary fixes. Reduce-Motion images remained deterministic; changed motion images differ only in animation phase except where borders intentionally changed. Render log: `helper writes attempted: 0 []` (`/tmp/swarm-ui-a11y-logs/u6-render.log`).

Verification: `scripts/check-headless.sh` green, 1,115,423 checks, 0 failures, production compile typecheck passed (`/tmp/swarm-ui-a11y-logs/u6-escape-check.log`). Host load at measurement (`uptime`): 2.72 3.46 4.13.

## Final gate on the completed lane tree

Host load before the final closeout (`uptime`): 2.70 3.59 4.07. All commands were run in this worktree; no window was opened and no hardware-changing flow was exercised.

- `scripts/check-headless.sh`: exit 0, **1,115,423 checks, 0 failures**, plus production compile typecheck passed (`/tmp/swarm-ui-a11y-logs/final-headless.log`).
- `scripts/build-backend.sh`: exit 0. JSON gate evidence: **204 passing test results, 0 failing test results** across the script's apierror/daemon/client/config/smc/events packages. The three 3-second fuzz smoke windows passed: config `FuzzFileLoadAndReaders`, MagSafe `FuzzParseControlMagSafeMode` (655,531 execs) and energy `FuzzParseEnergyProcesses` (254,428 execs). Allocation benchmark smoke passed: `MaintainLoopLegacy` 6 allocs/op, `GardenSave` 9 allocs/op, `UnifiedTelemetryEncoding` 9 allocs/op, `LoopRecorderAdd` 0 allocs/op. The script regenerated `NativeApp/Resources/batt`; that generated binary was immediately restored with `git checkout -- NativeApp/Resources/batt` and is intentionally not committed from this lane.
- `npm run check`: exit 0, **19 content/localisation/accessibility checks**, **6 local asset checks** and **8 HTTP route checks** passed. Page weights: **63,754 bytes English / 65,694 bytes Portuguese**, below the 70,000-byte budget (`/tmp/swarm-ui-a11y-logs/final-npm-check.log`).
- `scripts/bench-headless.sh`: exit 0 within the script's budgets (`/tmp/swarm-ui-a11y-logs/final-bench.log`). Representative final numbers on the shared host: telemetry compaction of an 86,400-point one-second day 2.1072 ms; 8,640-point JSON decode 17.4428 ms and encode 15.9946 ms; battery readout burst of 40 automatic triggers 0.0071 ms with one provider entry; visible idle ticks 6 with one `/telemetry?power=0` hit and one `/config` hit.
- `scripts/build-app.sh`: exit 0; built only `build/ChargeGarden.app` inside this worktree and did not replace or quit the installed app (`/tmp/swarm-ui-a11y-logs/final-build-app.log`).
- `scripts/check-native.sh` was **not run**, as instructed. It opens real windows and remains the owner's interactive verification step.

## Notes for the integrator

- Cross-lane/shared-file changes are small and deliberate: `scripts/offscreen-render/Render.swift` gained only the additive `uiaccessibility` evidence mode requested by this lane; `scripts/headless-checks/HarnessVisual.swift` now reads `WidgetCharge.swift + WidgetChargeActions.swift` in its pre-existing charge-action source scan because the action code was split. No model/telemetry, backend source, website, settings or chart-lane files were edited.
- The generated `NativeApp/Resources/batt` binary is **not** included in these lane commits even though the final backend gate rebuilt it. Rebuild it once during integration as planned.
- `docs/snapshots/swarm-dec12/ui-a11y/` intentionally adds 18 PNG evidence files (about 6.6 MB): English light/dark contact sheets for Reduce Motion, Reduce Transparency, Increase Contrast and combined modes at default/accessibility-5 text, plus the full-popover Dynamic Type matrices.
- The final worktree was clean after all gates. Commits on this lane, oldest to newest: `3bb50bc` handoff start, `102732d` VoiceOver/keyboard fixes, `82dcb38` accessibility rendering/contrast/clipping, `77ecfdd` charge-widget split, `b326abd` Increase Contrast boundaries/Escape.
- Model-telemetry lane open item M4 remains a model-lane risk and was not marked complete or otherwise claimed here.

STATUS: DONE
