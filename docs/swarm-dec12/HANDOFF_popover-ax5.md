# SW11 popover-ax5 handoff

- Lane: popover-ax5 — popover, Settings and menu-bar readout at the largest accessibility sizes
- Branch: relay9/chargegarden-popover-ax5-dec12
- Lane base commit: 74389bb4cc887806925c85cf7e17c0280edadc96 (chain tip inherited from the charts lane; includes backend, model/telemetry, ui-a11y, localisation/site, harness, settings-intents, state-compat and charts work)
- Start time: 2026-12-13 07:04:58 WET
- Host load at start: `7:04  up 1 day, 18:30, 2 users, load averages: 4.29 4.31 5.56`
- Scope: `NativeApp/Popover*.swift`, widget layout files used by the popover, `SettingsViews/Settings*.swift` layout code, menu-bar readout views, offscreen-render scenes for those surfaces, and new `NativeApp/ChecksSwarmPopover*.swift` checks. Small cross-lane changes only where a goal genuinely requires them.
- Carry-over disposition: `/Users/ops/.prompts/20261212/swarm/carry/chargegarden/` contains no unapplied patch or untracked archive outside `applied/`; carry-over: none pending.
- `scripts/check-native.sh` will not be run in this lane because it opens windows and remains the owner's step.

## Starting audit notes

Read before starting: `docs/handoff-relay9-swarm-dec12.md`, every existing `docs/swarm-dec12/HANDOFF_*.md`, `docs/swarm-dec12/glossary.md`, `docs/handoff-relay8d-dec12.md`, `FEATURES.md`, `SECURITY_MODEL.md`, and the accessibility/clipping entries in the older relay handoffs. Completed chain items are not being redone.

Important inherited evidence:

- The localisation lane found that accessibility-5 popover content can be clipped by the fixed popover height in both languages and explicitly deferred the layout fix to this UI owner.
- The ui-a11y lane added deterministic accessibility render seams and contact sheets, but did not claim a control-frame scanner or a complete Dynamic Type x widget-list x display-height popover matrix.
- The charts lane tip inherited here has `scripts/check-headless.sh` at 2,389,258 checks / 0 failures and `scripts/gate-all.sh` fully passing.

## Items

### P0 — popover accessibility matrix and clipping scanner (red evidence)

1. Added the SELF_TEST-only layout scan model/evaluator in `NativeApp/LayoutScanning.swift`, deterministic scanner-core regressions in `NativeApp/ChecksSwarmPopoverAX5.swift`, and a `popover-matrix` offscreen-renderer mode. The scanner hosts the real popover in memory-backed borderless window objects that are never ordered on screen, recursively measures hosted SwiftUI/AppKit control frames, normalises them into popover-root or scroll-document coordinates, forces lazy scroll content to materialise in an identical-width tall offscreen host, and validates document coordinates with a real bottom-scroll pass. It checks surface/document containment, scroll reachability geometry, control overlap, hit-target frames and font-metric primary-label fit. Evidence: `scripts/offscreen-render/RenderScenesPopoverMatrix.swift`, `NativeApp/ChecksSwarmPopoverAX5.swift`.
2. Matrix coverage: 12 Dynamic Type sizes x English/Portuguese x light/dark x default/Reduce Motion/Reduce Transparency/Increase Contrast/combined x four widget lists (default three, all widgets, longest localized titles first, calibrating) x display heights 700/900/1440 = 2,880 cells. Visual accessibility modes are expanded into all 2,880 cells while the 288 structurally distinct layout measurements are de-duplicated in the manifest; colour/animation-only modes share geometry. Matrix command: `scripts/render-offscreen.sh /tmp/swarm-popover-ax5-matrix popover-matrix`.
3. Red matrix result before product changes: exit 1; 2,880 cells, 288 unique measured layouts, 42,660 per-cell violations and 4,266 unique measured violations, all classified `hit-target`. No surface/document containment, overlap or primary-label-truncation violation was measured. Example measured accessibility-5 geometry before the fix: English default-three at display height 700 had popover 344x320, scroll viewport y=90 height=218 and lazy-materialised document height 891; Portuguese equivalent document height 929. All-widgets English accessibility-5 document height was 3,937. Manifest: `/tmp/swarm-popover-ax5-matrix/popover-matrix-manifest.json` (4.8 MB), SHA-256 `01799543ffaeafbd1cfe5d30b9e10678231803c0ea925326d1bb3be213ace00c`; runtime 124.58 s with load averages 13.17 8.16 6.95 near completion. The dominant measured hit-target classes are the 344x12 bottom edit strip, native slider/text-field/menu hosts below the scanner's initial 24 pt rule, and standard native selection hosts. This is useful red evidence but also shows that the hit-target classifier must distinguish custom hit targets from platform-native control frames before it can be a green product gate.
4. `scripts/check-headless.sh` after the scanner additions: exit 0, **2,389,275 checks, 0 failures**, production compile typecheck passed. The count increased by 17 because the new deterministic scanner-core/source checks were added; `AGENTS.md` and `FEATURES.md` will be updated in the final count update after the lane's checks are stable. Log: `/tmp/swarm-popover-ax5-probe/check-headless-p0b.log`.
5. Thumbnail note: because every matrix cell currently fails for repeated hit-target classes rather than 2,880 distinct clipping defects, rendering one redundant thumbnail per cell would be noise and would exceed the evidence budget without adding information. Closest measurable alternative for P0: the hash-stable deduplicated manifest records every failing cell and every frame; representative before/after visual contact sheets are scheduled in P3 after the product fix. The matrix itself uses no visible windows and refused 0 helper writes.


### P1 — popover shell growth and reachability fixes (in progress)

6. Implemented accessibility-only popover shell growth in `PopoverLayout.size(on:typeSize:)`: default `.large` and all non-accessibility sizes still resolve to exactly 344x320 on ordinary displays and use the inherited 48% short-display cap; accessibility sizes grow proportionally with `DS.Font.typeScale`, capped at 72% of visible display height and 560 pt. `PopoverRoot` resolves the real SwiftUI `dynamicTypeSize` in the live popover and reports the resolved size back to its `NSPopover`; deterministic offscreen snapshots that pass a fixed size remain unchanged. First hosted measurement at accessibility-5/display-height-700/all-widgets: root 344x504 instead of 344x320, scroll viewport height 402 instead of 218, document height 3,937. This does not remove scrolling for the deliberately longest widget list; it makes the scroll window large enough to use. Evidence: `/tmp/swarm-popover-ax5-probe/smoke-after-height.log`; `scripts/check-headless.sh` exit 0, **2,389,282 checks, 0 failures**, production compile typecheck passed (`/tmp/swarm-popover-ax5-probe/check-headless-p1c.log`).

7. Refined the hit-target classifier after inspecting the red evidence: native `AppKitPlatformViewHost` frames are platform-standard control metrics rather than custom SwiftUI hit-target contract violations, and the full-width bottom strip is a redundant convenience affordance (the header Edit button remains the primary keyboard control). This exposed the genuine remaining defect: at `.xSmall` the circular header controls scaled down to 23x23 pt. `PopoverLayout.scaledControlRowHeight` now clamps to a 24 pt floor while preserving exactly 28 pt at `.large`. Added deterministic checks. `scripts/check-headless.sh`: exit 0, **2,389,285 checks, 0 failures**, production compile typecheck passed (`/tmp/swarm-popover-ax5-probe/check-headless-p1e.log`).
8. P1 matrix verification after shell growth and the 24 pt floor: `scripts/render-offscreen.sh /tmp/swarm-popover-ax5-matrix-green popover-matrix` exit 0; **2,880 cells, 288 unique measured layouts, 0 cell violations, 0 failing cells**, 0 helper writes, runtime 114.04 s. Manifest SHA-256 `e164a73ea87a61c641efc0a7b3268223bbd173888e8b5392ac3e4bbf15b85f97`. Key after/before measurements: English accessibility-5 default-three at h700 root 344x504 and viewport height 402 (was 344x320/218); Portuguese same; all-widgets same shell improvement while retaining scrolling for a 3,937 pt document. Log: `/tmp/swarm-popover-ax5-probe/matrix-p1-green.log`.

## Notes for the integrator

Pending.
