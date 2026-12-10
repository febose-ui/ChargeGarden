# ChargeGarden relay 5 handoff — 10 Dec 2026

Worktree: `relay5-chargegarden-dec-4fe6e86e032a5354`, branch `relay5/chargegarden-dec10`, created from the tip of `relay4/chargegarden-dec09` (b43cf4a). `relay4/chargegarden-dec09` is merged in (never the other way) before each commit during the first hour and before every push. Pushes go to PR #9's head branch as fast-forwards only.

Rules kept: no privileged helper install/update/contact, no SMC or charging writes, no sudo; `scripts/check-native.sh` was **not** run because it opens windows (owner step). Verification is headless gates plus offscreen renders (borderless windows at -20000,-20000 via `scripts/render-offscreen.sh`; every run printed `helper writes attempted: 0 []`). No other worktree was edited.

## Gate baseline (00:24)

- `scripts/check-headless.sh`: **1,104,459 checks, 0 failures**, production compile passed; cold run 102.6 s wall.

## Items

R5-1. **Raw-English and raw-unit copy outside the copy table; whole-app scanner.** The A1–A9 scanners only saw strings already routed through `CopyText` (localisation contract) or literals in *view* files (`userFacingStringSourceAudit`, which also missed hyphenated words). Copy assembled in model/presentation files was invisible to both. A whole-app scan found and fixed:
- Chart empty/unavailable states ("No readings in this time range", "No {field} measurements…", and both hints) — English inside Portuguese cards. Render: `docs/snapshots/relay5/r5-1-rawcopy/pt-before-*-emptycharts.png` vs `pt-after-*-emptycharts.png`.
- Menu-bar VoiceOver sentence: "Last known ", " · battery reading ", " · latest refresh failed", " · refreshing" were spliced in as raw English; now keyed (English output byte-identical).
- "Fine-tune" settings card title (raw literal; hyphen escaped the view audit). Render: `pt-after-light-menubar-finetune.png` ("Ajuste fino").
- Task history: `BatteryCareIntent` logged `"Shortcut · " + action.rawValue` — the raw enum identifier ("Shortcut · setLimit") — plus raw "Completed"; the other intent path used the title but raw English. Both now `AppText.ActionCopy.shortcutHistoryTitle(action.title)`/`completed`. "Longevity profile" and "Lock Screen" history entries keyed too.
- Longevity rollback error named settings by raw identifiers ("care policy", "preventIdleSleep") — now localised labels.
- Diagnostics "Care policy:" header keyed; adapter name fallback "Power adapter" removed (`BatterySnapshot.adapterName` is now `String?`; the Specifications row shows the localised "Unavailable", like the firmware row).
- Raw `"\(n)%"`/`"\(n) mAh"` interpolation in the health gauge, presets, Insights session gain and the Battery Health card now go through `DisplayFormat` (new `percent(signed:)`). Measured: the health card said "5103 mAh"/"1204" while the menu-bar metric said "5,103 mAh"/"1,204" for the same reading; now they agree (pinned). Note: pt-PT CLDR writes "80%" without a space, so the percent change is consistency, not a visible pt difference. Side effect: `ChecksHealthCard` (native, not run here) compared against `"4600 mAh"` while the production metric already produced the grouped form; it now compares against `DisplayFormat`.
- Dead `SoCPower.rows` (raw English labels, zero callers) removed.
- Scanner: new `scripts/headless-checks/HarnessRawCopy.swift`. `rawCopySourceAudit` requires every prose-looking literal (two words), every literal handed straight to a presenter (Text/Label/Button/title:/message:/help/accessibility/log), and every raw `\(x)%`/`\(x) mAh` interpolation in production code to be a Portuguese-table key or on a justified technical allowlist (log lines, AppleScript, pmset/IOReport tokens, paths, defaults keys, App Intents metadata). Twelve self-tests prove it catches each shape that shipped and passes keys/identifiers/logs/comments. `rawCopyBehaviourChecks` pins Portuguese output and byte-identical English output for every fixed surface.
- Honest gaps left: App Intents titles/descriptions (Shortcuts app) are build-time metadata localised only through bundle string tables, not `CopyText` — still English. The temporary InsightsMath allowance was removed after merging relay4's A10 (typed trend reasons); the audit passes without it.
- Gate: **1,104,494 checks, 0 failures** before the relay4 merge; **1,104,497** after merging A10/A11 and dropping the allowance. Production compile passed. Portuguese keys +21.
