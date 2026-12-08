# ChargeGarden polish pass — handoff (relay1/relay1b, 8 Dec 2026)

Worktree-only notes. Every number below was measured on this machine in this
worktree; nothing here is claimed without running it. `scripts/check-native.sh`
was **not** run because it opens windows, which the brief forbids. No helper was
installed or updated, no charging state was changed, and the installed app was
not replaced.

The resumed thread is on `relay1b/chargegarden-polish-dec08`; the original brief
named `relay1/chargegarden-polish-dec08`. I did not rewrite or retarget the old
branch.

## Baseline (item 1), before changes

| Gate | Baseline result |
|---|---|
| `scripts/check-headless.sh` | 21 groups, **1,098,021 checks**, 0 failures |
| `scripts/build-backend.sh` | **164 passing results** (95 tests + 65 subtests + 4 package results) |
| `npm run check` | 3 content + 83 asset + 6 HTTP checks, all pass |
| `scripts/build-app.sh` | success, zero warnings, ad-hoc signed |
| Offscreen renders | 35 baseline images in `docs/snapshots/relay1/before/` |

Bench baseline highlights: chartNote 0.3749 ms; `points(in:)` 0.6199 ms
alternating / 0.9112 ms gap-heavy; compaction 1.8013 ms; JSON decode/encode
59.96/61.46 ms for 8,640 points.

## Final gate results

| Gate | Final result |
|---|---|
| `scripts/check-headless.sh` | 21 groups, **1,103,687 checks**, 0 failures |
| `scripts/build-backend.sh` | **164 passing results**, 0 failures in `build/backend-checks.jsonl` |
| `npm run check` | 3 content + 83 asset + 6 HTTP checks, all pass |
| `scripts/build-app.sh` | success, ad-hoc signed into `build/ChargeGarden.app`; not installed |
| Offscreen renders | token pass: 35 images in `docs/snapshots/relay1/after-tokens/`; hero pass: dashboard/insights in `docs/snapshots/relay1/after-dashboard-hero/`; helper writes attempted: 0 |

Final benchmark highlights:
- automatic battery-read burst: **1 provider entry for 40 automatic triggers**, mean trigger cost **0.0111 ms** (pre-change shape: one provider entry per trigger).
- week at one-minute samples (10,080 rows): Level/Power/Temperature each plot **241 bounded points** and derive in **0.0037–0.0038 ms**; Health and Cycles plot **240 bounded points** and derive in **0.4752/0.5557 ms**.
- memoized chart derivation: uncached **0.1596 ms**, cache hit **0.0001 ms**.
- JSON decode/encode improved on the final run to 45.4552/42.1611 ms; compaction to 0.6164 ms. These are machine-load-sensitive benchmark numbers, not guarantees.

## Backlog status

1. **Baseline — done.** Recorded before edits.
2. **Split `Checks.swift` — done** (`52eaf11`). 3,824 lines became per-group files plus `ChecksSupport.swift` and a small entry point. Evidence: 3,612 moved lines matched modulo documented glue, 761 `check(` call sites before/after, gate unchanged.
3. **Split `Widgets.swift` — done** (`1d6a5c0`). Split into per-widget files and shared chart pieces; ordered concatenation reproduced the original byte stream exactly.
4. **Split `Model.swift`/`Insights.swift` — done** (`a66e034`). Added `Formatting.swift`, `InsightsMath.swift`, `ModelEnergy.swift`, `ModelReadout.swift`; formatting and pure model logic are pinned headlessly.
5. **Split headless `Harness.swift` — done** (`b4e7a0e`). Harness is split into focused core/fuzz/layout/automation/insights/regression files.
6. **Idle cost — done** (`e5f8e1b`). Duplicate automatic battery reads now join one flight or reuse a successful post-transition read for at most two seconds; retries still force a fresh read; IOReport chip-power sampling is spaced at least four seconds; menu-metric polling only runs when needed. Regression coverage is in `scripts/headless-checks/HarnessIdle.swift`. Evidence: 40 automatic triggers caused exactly one provider entry.
7. **Chart performance — done** (`c2cb53f`, `34655aa`). Added week-long one-minute profiles for all five charts, bounded-output validation, a mutation revision on `TelemetryHistory`, cache keys that invalidate on compaction/same-shape rewrites, and production chart-end bucketing so unrelated republishes can hit the memo. Benchmark numbers above.
8. **Design system — partly done** (`2f25c48`). Typography, radius and motion tokens were expanded and the remaining raw typography/radius/press-animation uses outside token definitions were removed. Colours already centralize through `Hue`/`Contrast`. Some literal spacing remains inside individual layouts where it is geometric rather than a named token.
9. **Dashboard hero — partly done** (`168098d`). Status typography is stronger, hero padding is token-aligned, stat tiles are quieter and use hairline borders. Dashboard/insights snapshots were rendered after the change.
10. **Popover — not completed.** Existing popover already has grouping, edit mode and offscreen large-text renders, but I did not finish a dedicated calm/row-height pass.
11. **Settings — not completed.** No unused settings were removed; proving a key unused requires a careful audit and was not finished.
12. **Empty/loading/unavailable states — partly pre-existing.** The harness covers helper-missing wording, unavailable readouts and honest dashes; no additional systematic card-by-card pass was completed.
13. **Accessibility — partly pre-existing.** Existing checks cover contrast, Reduce Motion and many labels; charts have inspection/readout accessibility. A full icon-only-control audit was not completed.
14. **Telemetry/history hardening — partly pre-existing.** Atomic writes, compaction, backwards-clock and corruption regressions already exist; this pass added mutation revisions but did not perform a new large-file audit.
15. **Parser robustness — partly pre-existing.** Existing fuzz/property coverage includes sentinel/missing/negative/non-finite cases; no new parser cases were added in this pass.
16. **Localisation readiness — not completed.** User-facing strings are not yet centralized; locale-safe formatting was not systematically audited.
17. **Dead code — not completed.** No types/settings/assets were removed because each removal still needs proof of non-use.
18. **Backend health — not changed.** Final backend suite remains green (164 passing results); no new backend tests were added.
19. **Docs — done.** `AGENTS.md`, `FEATURES.md` and `README.md` now reflect the split file layout and final headless count.
20. **Second pass — partly done.** Final gates were rerun and this handoff written; a full line-by-line second pass over every touched file was not completed.

## Notes and owner actions

- `NativeApp/Resources/chargegarden-backend-source.tar.gz` changed in the carried-over wip because `scripts/build-app.sh` now regenerates it deterministically; the older tracked archive appeared to contain extra `Backend/build` artifacts not present in source. This should be reviewed in PR but is reproducible generated output.
- High Power Mode is unsupported on this Mac. Hardware behavior, calibration, lid/reboot/MagSafe/audio/lock paths remain unverified here.
- Owner-only actions remain: install/update the privileged helper if desired, test real charging/calibration/discharge on hardware, and run `scripts/check-native.sh` when opening windows is acceptable.
