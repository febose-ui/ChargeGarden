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
