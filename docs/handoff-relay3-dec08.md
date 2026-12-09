# ChargeGarden relay 3 handoff — 9 December 2026

Branch `relay3/chargegarden-deep-dec08`, stacked on `relay2/chargegarden-polish-dec08-retry2`.
All work happened in the relay3 worktree; nothing was installed, no SMC or charging state was
written, no windows were opened, and `scripts/check-native.sh` was deliberately **not** run
because it opens windows — its coverage overlaps the headless and compile gates but the
GUI-driven remainder is owner-territory.

## Final gate results

| Gate | Result |
|---|---|
| `scripts/check-headless.sh` | **1,103,653 checks, 0 failures**, 23 groups; plus the new parallel production typecheck |
| production compile typecheck (new, runs inside the headless gate) | passes |
| `scripts/build-backend.sh` | **174 results, 0 failures** (169 pass events incl. 65 subtests + 5 package results) |
| `npm run check` | 4 content + 3 asset + 6 HTTP checks pass |
| `scripts/build-app.sh` | builds into `build/` only (ad-hoc sign, no install, no open) |
| offscreen renders | **0 of 35 images differ between identical runs** (was 4 of 35) |

## Item-by-item

**1. Baseline — done.** All gates ran before any change; numbers recorded (1,103,640 headless
at baseline, backend 165 pass events/170 results).

**2. Localisation — done.** Remaining explanatory/help strings moved into the copy tables; a
source audit fails on new hard-coded user-facing strings in views (negative-tested). Locale-aware
`HH:mm` and `–now` literals fixed. Harness copy tables (`Common`, `Navigation`) are exempted by
design. The audit missed one class — lines containing `calibration["phase"]` — which turned out
correct in item 20: those are backend protocol literals, not copy.

**3. Model.swift split — done.** 695 lines split by job into the `Model*.swift` cluster
(persistence, refresh, session, status, actions, readout state). Identical check counts. The
split had one latent defect — see item 22.

**4. ReferenceLayout/PowerFlow/Readout splits — done.** View, layout math and formatting
separated; pure parts already covered by existing harness checks; counts identical.

**5. StatusBarController/Services/Telemetry splits — done.** Same treatment; counts identical.

**6. Harness/check file splits — done.** The big harness files split by behaviour (core,
automation, insights, fuzz, layout, visual, regressions, cross-surface); `ChecksPowerSources`
and `ChecksRuntime` split the same way with hoisted shared fixtures. Counts identical.

**7. Daemon handler unification — done.** `pkg/daemon` handlers now go through one small
handler pattern; the "ugly handlers" TODO is gone. Backend results identical (170 at the time).

**8. Scheduler/controller/handler splits + edge tests — done.** Split complete. The new
fake-clock tests found a **real bug**: after sleep, the scheduler replayed every missed run in
a burst (3 rapid-fire executions in the test). Fixed to catch up exactly once. Edge coverage:
missed runs, overlapping replacement (newest wins), DST spring-forward and fall-back. Backend
grew 165→169 pass events, 174 total. One regression the split caused: none (compiler-verified).

**9. Go test splits — done.** calibration/loop/history/scheduler test files split by behaviour
with shared fixtures; identical 174 results.

**10. Idle cost — done.** The architecture was already tight; two real costs remained and were
fixed: the menu bar wrote accessibility description/label on every tick even when unchanged, and
a visible popover/dashboard polled the helper telemetry endpoint every refresh. Evidence via a
counting fake backend: **6 → 1 telemetry IPCs per 6-tick visible window** (config hits unchanged
at 6, by design). Benchmark reference points: menu-bar redraw key ≈0.0009 ms, readout burst of
40 triggers coalesces into 1 provider entry, uncached chart derivation ≈0.153 ms vs ≈0.0001 ms
cached, week chart derivation 0.004–0.57 ms depending on metric.

**11. Charts — done.** Derivation already O(n) and memoized (the 100× gap between metrics is
data-shape, not algorithm). Real find: **y-axis ticks were unitless while headlines carry units**.
Ticks now render `100 %`, `40,0 °C`, `40,0 W` locale-aware; cycles stays bare by design.
Before/after renders in `docs/snapshots/relay3/`. Also repaired the render script, which had
gone stale after the item-3 split (it now locates the macOS-policy patch site dynamically).

**12. Dashboard/popover design — done.** Token pass audit found one measurable defect class:
status text used raw accent hues that fail contrast on light cards. Routed through the
contrast-checked ink path; harness contrast coverage extended. Before/after numbers: light-mode
minimums now 4.51–4.54:1 (was failing). Light renders change; dark unchanged (ink = hue there).

**13. Guidance/help — done.** Copy lengths audit found most detail justified; the real
inconsistency was identical commit interactions labelled "Apply" in one place and "Save" in
another — unified. Settings↔help linkage validation already existed and passes.

**14. Enhancements consistency — done.** Layout/token audit found the health grade label using
raw grade colour: **1.71:1 contrast on light cards → 4.51:1** after routing through ink.

**15. Settings — done.** Two zombie settings found and removed: `compact` (a visible "Compact
Spacing" toggle nothing ever read) and `popoverPreset` (write-only in production). A permanent
audit (`HarnessDeadSettings.swift`) now fails on any Preferences key nothing reads — writes and
persistence plumbing do not count as reads, aliased member access does. Negative proof: planting
`zombieProof` fails the audit by name. +3 checks.

**16. Real bugs — done.** Re-read the bug-hunt document and both audit JSONs: every numbered
finding was already fixed with regressions on master/relay1/relay2 (verified one by one); the
linker warnings were resolved by relay2's CGO flags. What remained reproducible was the
**offscreen renderer nondeterminism** found in item 2: identical fixtures produced 4 differing
images because the power-flow strip read the host's live silicon power counters through IOReport
and Insights views read the wall clock. Fixed: the SoC sampler is now an injectable init
parameter (production default unchanged), the renderer injects a fixture sampler, Insights uses
the model clock, and captures wait out the gauge fill spring. **Before: 4/35 images differed
(SoC 2,5 vs 4,6 W). After: 0/35.** Evidence in `docs/snapshots/relay3/item16-deterministic/`.

**17. Insights export/history — done.** Disposable-file probes found three real defects in the
multi-year daily record: a truncated file lost everything, one wrong-typed row either killed the
file or silently became a measured zero, and duplicate day keys persisted forever. The store now
mirrors the telemetry philosophy: truncation is repaired at the last complete row, rows with
corrupt value types lose only themselves (exact JSON boundaries, no guessing), wrong-typed fields
fail their row honestly, duplicate days merge with the more-measured row winning. Verified and
locked in: full-day export selects every in-window sample plus the boundary sample, CSV renders
one row per sample, day-key offsets count calendar days across both DST directions. +9 checks.

**18. Accessibility — done (verification pass).** The infrastructure from relays 1/2 is
comprehensive: chart VoiceOver summaries carry localized units and gap descriptions, inspection
is an adjustable rotor action, gauges/rings/sliders have labels and values, the popover window
is deliberately key with escape-to-close, charts and the charge slider have focus states, and
the Dynamic Type system scales manually on macOS with layout adaptation. Generated
accessibility5 renders and verified visually: text scales throughout, popover controls stack,
the battery bar's redundant inline text steps out by design, the ScrollView carries overflow.
No new defects found; the unscaled-remainder of fixed-font text is a documented deliberate
tradeoff for compact surfaces. Evidence in `docs/snapshots/relay3/item18-accessibility-sizes/`.

**19. Website — done.** The site *was* the problem: a vendored copy of another battery app's
pricing page (424 KB HTML, 1.8 MB assets, 100+ foreign brand references). Replaced with an
original single-page ChargeGarden site: hand-written 9.7 KB HTML/CSS, no JavaScript, no
webfonts, ~66 KB per load in 3 requests (**~33× lighter**), the real app icon, dashboard renders
served through `<picture>` so only the active theme downloads, copy describing actual features.
Content checks now assert the ChargeGarden copy **and fail on any reference to another battery
app**. All 85 vendored assets deleted; server/package renamed. Verified with a headless browser
capture (correct dark-theme selection).

**20. Dead code — done.** Type-level sweep clean (all single-reference types are
system-instantiated App Intents or the entry point). Resources, scripts, docs all live. One
zombie copy key (`WidgetCalibration.idle`) removed — and a lesson encoded: the tempting "fix"
of wiring it into the view would have been wrong, because calibration phases are backend
protocol values, not display copy. New permanent audit (`HarnessDeadCopy.swift`) fails on copy
keys nothing references, with string-literal blanking so copy text cannot pose as a code
reference. Negative-tested with a planted zombie. +3 checks.

**21. Docs — done.** AGENTS.md, README.md, FEATURES.md updated: file layout after all splits,
gate counts, the website's new nature, and a compact relay3 maintenance section in FEATURES.md.

**22. Second pass — done, and it earned its keep.** The full-gate rerun exposed a regression
invisible to the headless harness: the item-3 split had moved `showReadoutForChecks` out of the
`#if SELF_TEST` region, so the **production app compile was broken** while the harness compile
(SELF_TEST defined) stayed green. Fixed by gating the accessor with the property it touches.
Then the process fix: `check-headless.sh` now typechecks the full production compile **in
parallel** with the harness compile — zero added wall-clock on multi-core machines, and the
negative proof shows it catches exactly this class. The stale `batt` binary was refreshed
(build verified byte-reproducible across rebuilds).

## Known loose ends

- **One unexplained harness flake**: a single run failed the truncation-salvage probe; it has
  not reproduced in five full gate runs since, and every mechanism in the path is deterministic.
  The probe now loops 30 independent files per run and prints recovered counts on failure, so a
  recurrence will arrive with evidence. Watch for it.
- `scripts/check-native.sh` not run (opens windows). The GUI-driven remainder of that suite is
  the main coverage gap versus a full local run; the headless gate plus the production typecheck
  cover compilation and logic.
- Hardware/owner-only items remain as documented in the bug-hunt review: real calibration runs,
  lid/reboot/sleep behaviour, MagSafe hardware, mute/lock restoration, physical adapter
  transitions, Shortcuts discovery on a logged-in session, signing/notarization, helper install.
- The count drift between audit lines (1,103,653 vs 1,103,654 in one failing run) is structural:
  per-line source audits scale their check count with file content. Not a bug.

## For the owner

1. `scripts/check-native.sh` once, interactively, if you want the GUI-driven checks.
2. Nothing else required — no helper changes need your password this round.
