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

Pending.

## Notes for the integrator

Pending.
