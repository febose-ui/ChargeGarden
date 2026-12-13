# ChargeGarden relay10 revolution handoff — 13 Dec 2026

- Worktree: `/Users/ops/.t3/worktrees/ChargeGarden/relay10-chargegarden-re-b64b58e29395a116` (r5 continuation worktree; earlier sessions used `relay10-chargegarden-re-6296f352691003d3`, `relay10-chargegarden-re-980ca0403880ac2b`, `relay10-chargegarden-re-2155cf57e9269328` and `relay10-chargegarden-re-29b3c7ff8a486b36`)
- Branch: `relay10/chargegarden-revolution-dec13-r5` (created from r4 tip `a1a8521`; the r1/r2/r3/r4 continuations remain ancestors)
- Base commit: `7fa4f1d29d45d26279d521d6c04e76c74eea77d8` (`docs(popover-ax5): record default render comparison caveat`, chain tip inherited from relay9 popover-ax5)
- Start time: 2026-12-13 09:48 WET
- Host load at start: `9:48  up 1 day, 21:13, 2 users, load averages: 2.64 4.68 4.52`
- Carry-over disposition: r2 applied `rev-r1.patch`; this r3 session applied `rev-r2.patch` with `git apply --3way`, validated it with 2,389,297/2,389,297 headless checks plus production compile and a popover scanner smoke render, committed it as `7e6cfc1`, and moved the patch to `carry/chargegarden/applied/`. In r4 `rev-r3.patch` was applied with `git apply --3way`, validated with 2,389,300/2,389,300 headless checks plus production compile (`/tmp/relay10-r4-carry-headless.log`), committed there, and moved to `carry/chargegarden/applied/`. In this r5 session `rev-r4.patch` was applied with `git apply --3way`, validated with 2,389,314/2,389,314 headless checks plus production compile, committed as `35f5873 R1.10 Finish popover surface matrix carry-over`, and moved to `carry/chargegarden/applied/`. No other carry patch is pending.
- Relay-chain audit: every `relay9/chargegarden-*` branch older than the base contributes zero commits missing from `HEAD`; no merge was needed. Empty non-`-seq` stubs remain ignored.
- `scripts/check-native.sh` will not be run because it opens windows and remains the owner's step. No sudo, privileged-helper installation/update, SMC write, charging/calibration/discharge change, real-window interaction, full-screen capture, installed-app replacement, force-push, PR operation, or port-5173 use is permitted or planned.

## Previously done (relay1 to relay9)

The relay line before this run is cumulative and was read rather than redone:

- relay1-relay3 established the original deep-polish line, backend/test expansion, formatting foundations, dashboard/menu-bar polish, deterministic synthetic renders and early performance work.
- relay4 centralised substantial Portuguese/localisation infrastructure, settings search, battery-health windows, website localisation, backup/restore and dynamic-format plumbing.
- relay5 eliminated broad classes of raw English copy, introduced the raw-copy scanner, locale-aware numeric formatting and Portuguese behavioral pins while preserving English output shape.
- relay8/retry passes hardened typed daemon/helper errors end to end, improved empty/error/unsupported hardware states, split some oversized seams, corrected website claims and restored honest unknown Low Power Mode support.
- relay9 SW01 backend hardened daemon/client IPC, atomic persistence, corruption recovery, recorder race behavior, firmware wake recovery and fuzzing; it reduced the maintain-loop steady-state hot path to 3 allocs/op.
- relay9 SW02 model/telemetry moved ordering/freshness/cadence to monotonic time, normalized duplicate/out-of-order evidence, made daily windows calendar-aware, suppressed clock-jump milestones, corrected battery-extreme derivations and added `.corrupt-*` quarantine for telemetry/daily/milestone files.
- relay9 SW03 ui-a11y added one-shot VoiceOver state announcements, live menu-bar metric accessibility values, keyboard focus restoration, Reduce Motion/Transparency render seams, contrast/boundary fixes and charge-widget splitting.
- relay9 SW04 localisation/site added the enforced pt-PT glossary, non-breaking unit formatting, render-driven Portuguese shortening, bilingual website landmarks/focus/terminology and formatter-routed dynamic numeric copy.
- relay9 harness work split oversized harness/renderer files, pinned renderer nondeterminism inputs, added exact-input cache behavior, CPU-time benchmarks and the unified gate, but its own handoff was left in an interim state; later lanes reconstructed/finished parts of that work.
- relay9 SW07 settings-intents hardened automation URL parsing, settings migration, App Intent validation, destructive confirmations, exact settings-search coverage and helper/daemon error render evidence.
- relay9 SW08 state-compat implemented the documented forward-compatible `state.json` contract: schema-version preservation, unknown-key/row round-tripping, incompatible-container preservation, byte-exact damage quarantine, durable atomic writes and historical migration matrices.
- relay9 SW09 charts made chart gaps/extremes honest under hostile generated histories, added AX chart descriptors, keyboard inspection, sampler performance work and committed hash-equivalent chart render evidence.
- relay9 popover-ax5 added the hosted popover matrix scanner, accessibility shell growth and the 24 pt compact-control floor; its matrix is green at 2,880 cells / 288 unique layouts / 0 violations, but the lane is unfinished because deterministic default-render evidence for Increase Contrast and Reduce Transparency differs by 52,929 RGBA channel values and P2-P4 never ran.

Inherited gate reference at the base: headless 2,389,285 checks / 0 failures plus production compile typecheck; popover matrix 2,880 cells / 0 violations; backend 242 passing test results plus 9 package results; website 28+6+8 checks with page weights 64,290/66,166 bytes; 53 benchmark measurements within budgets; build-app green. An earlier cache-miss bench run intermittently exited 133 (`Trace/BPT trap`) and must be root-caused rather than accepted.

## Phase ledger

| Phase | Status | Verification/evidence |
|---|---|---|
| R0 truth, handoff and baseline | done | baseline gate table, popover matrix repetitions, perf/idle baseline artifacts, backend reproducibility defect resolved and inventory complete |
| R1 finish popover-ax5 and deterministic renders | in progress | first every-mode screen: 24/26 modes byte-identical (569 files/run); controls/searchjump visual timing and popover scanner ID order isolated; popover-ax5 P2-P4 pending |
| R2 no silent failures | done | 2,389,297/2,389,297 headless checks + production compile; commit `58c1852` |
| R3 backend trust | done | 416/0 test results, vet/race/benchmarks green, six 120 s fuzz windows green, coverage 51.9% with per-package rationale, ratchet 51.5%, reproducible helper SHA-256 recorded |
| R4 correct and honest numbers | todo | pending |
| R5 native-reading localisation | todo | pending |
| R6 design revolution | todo | pending |
| R7 accessibility without exceptions | todo | pending |
| R8 performance and energy | todo | pending |
| R9 app-to-helper edge reliability | todo | pending |
| R10 website | todo | pending |
| R11 final sweep | todo | pending |
| R12 integrate and push | todo | pending |


## Items

### RC-R1-1 — carry-over deterministic render freeze

- Before: the inherited render seam still allowed numeric-content transitions and live TimelineView capture invalidation; the interrupted session's uncommitted carry patch rewrote 11 numeric transitions to identity and paused 4 live timelines in the renderer copy.
- Evidence: two consecutive `scripts/render-offscreen.sh … uiaccessibility` runs on the patched tree exited 0, refused 0 helper writes, and produced 18/18 byte-identical PNG SHA-256 values. Wall times 40.92 s and 37.13 s; start/end loads `22.78 58.53 51.84` → `10.40 46.23 47.74`; logs/hashes `/tmp/relay10-chargegarden-r1/repeat-ui.log`, `uiA.sha`, `uiB.sha`, `repeat-ui.diff` (diff exit 0).
- After: carry patch validated for the failing `uiaccessibility` mode; broader every-mode determinism remains an R1 acceptance item.


### RC-R2-1 — production `try?` inventory

- Before: raw substring counting reported 51 production `try?` occurrences in the continuation audit, but that count included type names such as `SettingsSearchEntry?`.
- After: lexical word-boundary scan measures exactly **49 production occurrences**, 0 production `try!` and 2 production `@unchecked Sendable`; classification table committed at `docs/relay10/try-inventory.md` with 33 harmless and 16 occurrences requiring work.
- Evidence/log: the scan command and per-site table are recorded in the inventory itself; fixes remain open and are not marked done here.

### RC-R2-2 — silent persistence and helper-endpoint failures

- Before: 16 production `try?` occurrences could hide unreadable multi-year history, failed telemetry/milestone writes, broken optional helper responses, snapshot artifact failures or permission-preservation failures.
- After: unreadable telemetry/daily history is logged and surfaced in Insights; calibration and energy-mode endpoint failures are logged, non-stale, localized unavailable states; malformed incomplete power payloads cannot masquerade as Automatic; snapshot artifact failures are localized stderr/os_log failures; durable atomic writes propagate permission-metadata failures. Regression coverage now injects unreadable persistence files and failed/malformed/empty helper responses.
- Evidence/log: `/tmp/relay10-chargegarden-r2-final.log` — **2,389,297/2,389,297 headless checks plus production compile passed** at 13:02:40; committed as `58c1852 R2.2 Surface silent persistence and helper failures`. This final run includes the post-pass power-payload tightening (`both battery and adapter keys required`, empty-object regression) and repeated-failure publication throttling. `docs/relay10/try-inventory.md` is the per-site inventory.

### RC-R0-4 — hidden performance-measurement recovery

- Before: the elided continuation contained an `idleperf` harness draft and a three-run `perf` measurement whose status was not visible in the handoff.
- After: artifacts recovered under `/tmp/relay10-chargegarden-r0/perf/`: three optimized `perf` runs exited 0 with zero helper writes; medians varied sharply with host load (popover cold 45.93/24.52/66.73 ms; popover live update 7.09/5.44/8.43 ms; dashboard 24 h live battery update 72.01/43.81/80.46 ms; insights raster 1544.13/661.71/950.38 ms). These are **contaminated orientation data, not clean R0 baseline evidence**, because the compile/measurement overlapped active R2 source edits and every run recompiled changed sources. Final R8 evidence must use fresh quiescent medians-of-3.
- Evidence/log: `/tmp/relay10-chargegarden-r0/perf/run{1,2,3}.log`; load averages are recorded inside each log. `summary.tsv` has a malformed first label (`run 3` where run 1 belongs) and is not authoritative.

### RC-R0-5 — first idleperf probe

- Before: no production-shaped idle evidence existed for resident memory, CPU, provider reads or helper cadence.
- After: the first compiled `idleperf` probe exited 0 after 12.252 s, reporting 0 warm-window battery provider reads, 0 warm-window helper requests, 0.0110 s CPU (0.0896%), resident memory 27→27 MiB. It also exposed one startup `/garden` write attempt, traced to the intentional external-display environment report: the fake helper response omitted the backend's `externalDisplay` field, so the production model correctly tried to synchronize it. The fixture must be corrected to match the backend contract and a 125 s probe must be run before this counts as baseline evidence.
- Evidence/log: `/tmp/relay10-chargegarden-r0/idleprobe2.log`; compile overlapped extreme unrelated host load (start load 21.35 18.04 29.84; end load 41.91 108.34 122.96), so even the successful numbers are orientation only.

### RC-R0-6 — hosted idle harness correction and validation

- Before: the first `idleperf` probe measured a write caused by an inaccurate fake-helper steady state and conflated warm-up with the measurement window.
- After: the fake `/garden` fixture now matches the real daemon's external-display/log-level contract; endpoint counts and write attempts are separated into warm-up versus measurement, writes include payload keys, and the run loop is hosted without artificial 10 ms spinning. An 8 s compile/probe exited 0 with 0 warm-up writes, 0 measurement writes, 0 measurement helper requests and 0.0203% CPU over 8.001 s. A full 125 s probe is running separately; short-window zero read counts are expected because hidden production polling is once per minute.
- Evidence/log: `/tmp/relay10-chargegarden-r0/idlevalidate.log`; harness committed as `86f2eda R0.5 Add hosted idle performance measurement`. The every-mode artifact gate is committed as `fa7b5ff R1.6 Add every-mode render determinism gate` and its first full run is `/tmp/relay10-chargegarden-r1-determinism.log` (completion pending).

### RC-R0-7 — idle timer execution isolated

- The first full idle measurements were not valid performance evidence: across 85–125 hidden seconds the production timer advanced but no battery/provider/helper measurement work ran. Instrumented evidence `/tmp/relay10-chargegarden-r0/idleinstrumented.log`: `fires=1 taskStarts=0 refreshEntries=1 readoutEntries=1` (the single refresh/readout entries are warm-up), so the repeating timer fired once while its MainActor refresh either never started or found weak `self` already nil.
- A second probe is running with a non-optional task-start counter to distinguish task-scheduling failure from harness object-lifetime loss. Do not cite near-zero CPU/memory as product idle performance until this is resolved and the timer cadence is shown.

### RC-R1-3 — first every-mode determinism screen

- Screening evidence: `/tmp/relay10-chargegarden-r1-determinism.log`, exit 1 after rendering every artifact mode twice. **24/26 modes passed; 569 artifact files per run**. Passing modes included audit (148 files), states (64), docs (69), uiaccessibility (18) and default (34).
- This was a screening pass, not final proof: renderer diagnostics were edited mid-run, so a clean rerun is still required after sources stabilize.
- Isolated failures: (1) `controls/dark-controls-charge-a11y5.png` has the `80%` TextField digits shifted/clipped vertically in one capture; (2) `searchjump/light-searchjump-notifications.png` differs by scroll position, consistent with asynchronous search-scroll consumption timing; (3) `popover-matrix` PNGs match but manifest evidence IDs differ solely in `cN` prefixes. Root cause for (3) identified: scanner IDs were assigned during unspecified Swift Dictionary enumeration order before sorting. A deterministic-order fix is now in the working tree.

### RC-R1-4 — capture synchronization made deterministic

- Before: the first every-mode screen (`/tmp/relay10-chargegarden-r1-determinism.log`) isolated three remaining nondeterminism sources: scanner IDs from unspecified Dictionary order, one accessibility-5 charge TextField capture, and search-jump scroll position. A focused pre-fix pair happened to pass once, so it was not treated as proof. Source inspection showed the shared capture seam sleeping the async MainActor function without pumping the main run loop: `DispatchQueue.main.async` scroll consumption, animation timers and deferred AppKit control layout could all land at load-dependent times.
- After: `RenderContext.write` now pumps the run loop and yields the MainActor while readiness/layout/animations settle, and failing readiness aborts the render instead of emitting timing-dependent pixels. Search-jump captures explicitly wait until their target has been consumed. The product scroll implementation was investigated rather than churned: hosted geometry showed the notifications target exactly centered (`control y=499…519`, viewport `75…943`, common center `509`) and calibration at the bottom clamped position, so no product scroll rewrite was retained.
- Validation: `/tmp/relay10-chargegarden-r1-sync.log`, 15:00–15:04 WET, load `2.30 2.80 3.76 → 4.75 3.72 3.96`, controls 40/40 files byte-identical and searchjump 2/2 byte-identical across two runs. `/tmp/relay10-chargegarden-r1-jumpfix.log` repeated searchjump byte-identically after the readiness assertions were added. A clean every-mode proof is still pending and remains the R1 acceptance gate.

### RC-R0-8 — idle timer root cause and validated refresh cadence

- Before: `/tmp/relay10-chargegarden-r0/idle-repro.log` reproduced the defect on this tree at 14:43–14:44 WET (load 16.71 6.29 4.81 → 29.86 11.22 6.71): 67.008 s hidden, `fires=1`, `probeTasks=0`, `taskStarts=0`, `refreshEntries=1`, `readoutEntries=1`, 0 measurement provider reads and 0 measurement helper requests.
- Root cause: the hosted harness bug was MainActor starvation, not a missing product executor. `renderIdlePerf` is itself MainActor and immediately re-entered a blocking `RunLoop` turn after every pump; the timer closure ran inside that turn, but its `Task { @MainActor … }` could not start because the harness never yielded the actor. The production app uses the normal SwiftUI/NSApplication event loop (`NativeApp/App.swift`), which interleaves main-run-loop sources and MainActor continuations instead of occupying the actor in a measurement loop, so the product does not have this harness-specific starvation bug.
- After: the harness now yields and drains queued MainActor work after each run-loop pump, and long measurements fail rather than report near-zero cost if a timer fire produces no task or provider read. Validation `/tmp/relay10-chargegarden-r0/idle-fixed.log`: 67.010 s, `fires=1 probeTasks=1 taskStarts=1 refreshEntries=2 readoutEntries=2`, one provider read. Long validation `/tmp/relay10-chargegarden-r0/idle-validate125.log` at 14:49–14:51 WET (load 2.18 5.10 5.21 → 1.86 3.95 4.72): exit 0, 125.009 s, 2 provider reads (57.60/hour), 4 helper requests (`/config=1,/garden=2,/telemetry?power=0=1`), 0 writes, CPU 0.0111 s (0.0089%), resident memory 27→27 MiB (delta 48 KiB), `fires=2 probeTasks=2 taskStarts=2 refreshEntries=3 readoutEntries=3`.
- Commit: this item's harness change is committed with this handoff update; final R8 evidence still requires quiet median-of-3 measurements.

### RC-R0-9 — baseline closure

- R0 is closed as a truthful baseline rather than as final performance acceptance. The three baseline gate runs and marginal cold-benchmark failure are preserved in the gate log; the popover matrix baseline repeated green three times (603.690/127.346/150.899 s, median 150.899 s, 2,880 cells and 0 violations each) before the strict-scanner repeat also passed; contaminated perf runs are explicitly labelled orientation data; the 125 s idle cadence/CPU/memory baseline is validated; the helper reproducibility drift was root-caused in R3 as a stale committed artifact and replaced by two byte-identical builds with SHA-256 `847be86775c6c28b4042f4135d2120ed9e705919d224f7abd13f995286c84568`.
- Open measurements deliberately carry forward to their owning phases: R8 needs quiet median-of-3 performance/energy runs after UI changes settle, and R11 needs final full gates. Those are acceptance measurements, not missing R0 baseline reconstruction.

### RC-R3-1 — backend trust gate and client/utility contracts

- Before: backend validation covered tests, four fuzz smoke windows and allocation benchmarks, but did not measure statement coverage, run the race detector or run `go vet` as a gate. Client write/read endpoint shape had only narrow coverage; small utility packages had none. `osver.Parse` accepted negative version components.
- After: `scripts/build-backend.sh` runs tests with a coverage profile, vet, race, all four fuzz windows and benchmarks concurrently, then enforces a **42.5% statement-coverage ratchet**. Added contract coverage for client power/calibration/schedule/telemetry methods and strict response shapes, compatibility feature mapping/JSON, pointer helpers and OS-version parsing/comparison. Negative OS-version components are now rejected.
- Evidence/log: `/tmp/relay10-chargegarden-r3-build.log` — exit 0; **285 passing test results, 0 failing, 14 passing package results, 0 failing**; coverage **42.5%**; vet and race both exit 0. Baseline before these tests was 39.4% (`build/r3/coverage-tests.log`). R3 remains open for deeper daemon/GUI/hardware-edge coverage rather than treating the ratchet itself as completion.

### RC-R3-2 — CLI/client contracts, fuzzing and negative-duration defect

- Before: cmd/batt was 17.5% covered, pkg/client 67.0%, and there were no fuzz targets for CLI argument parsing or client response decoding. The first new CLI fuzz run immediately exposed that standard negative durations such as `-1s` parsed successfully even though every command using them requires a positive delay.
- After: table-driven tests cover integer argument validation, restore-delay formatting, time-to-limit math, battery-state mapping, `fetchStatusData`, and exact status JSON shape against an in-test Unix-socket daemon. New fuzz targets cover CLI duration/integer parsing and strict client response decoding. `parseDuration` now rejects negative standard durations; the generated `-1s` regression input is committed under `cmd/batt/testdata/fuzz/`.
- Evidence: `/tmp` orientation plus `build/r3/build-after-duration-fix.log` — exit 0 at 15:31 WET, load `6.31 5.27 6.03 → 10.74 6.24 6.36`; **318 passing test results, 0 failing, 14 passing package results**, coverage **44.2%**, vet/race/fuzz/benchmark jobs green. Additional config mutation/export/timer round-trip coverage is committed in the following R3.3 increment. R3.4 adds GUI calibration-title/notification/AppleScript-escaping contracts and atomic-file replacement/error cleanup tests; `build/r3/build-after-gui-atomic.log` is exit 0 at 15:36 WET, load `3.37 4.24 5.38 → 8.50 5.33 5.75`, with **337 passing test results, 0 failing, 14 passing package results** and total coverage **46.1%**. Package coverage after this increment: config **82.0%**, GUI **13.4%** (native systray shell remains the documented coverage exception), atomic-file **63.6%**, daemon **48.3%**; daemon/GUI/atomic-file depth and the required 120 s fuzz windows remained open at that point.

R3.5 adds table-driven daemon API validation evidence across scalar shape, numeric range, multi-document, trailing-junk, empty and 64 KiB+ oversized request bodies, plus typed unsupported-capability conflicts. `build/r3/build-after-api-validation.log` is exit 0 at 15:42 WET, load `53.62 29.58 15.62 → 38.48 28.62 15.84`, with **369 passing test results, 0 failing, 14 passing package results** and total coverage **47.2%** (daemon **50.3%**). All six fuzz targets then completed the required 120 s windows with exit 0 under `build/r3/fuzz120/`: config load 10,042 execs, MagSafe mode 5,558,825 execs, daemon energy plist 1,458,259 execs, daemon IPC 686,336 execs, CLI duration/integer parsing 1,484,295 execs and client response decoding 2,090,951 execs; no crashers beyond the already fixed committed `-1s` regression input.

### RC-R3-6 — CLI/client/install contracts, reproducible helper and coverage rationale

- Before: status text was untested, daemon-unavailable and permission failures shared the generic exit path, malformed reader responses and SSE framing had little coverage, privileged install/uninstall had no fake-filesystem proof, and the committed helper binary differed from the current source build.
- After: CLI tests pin status text/JSON shape, power-command/flag endpoint wiring, typed diagnostics and stable sysexits-style mappings (69 daemon unavailable, 77 permission denied). Client tests reject malformed/zero-shaped responses and parse multi-line SSE frames with prompt cancellation. `pkg/utils/daemon` now has narrow filesystem/launchctl seams and fake-filesystem install/uninstall tests; no real LaunchDaemon or `launchctl` is touched. `docs/relay10/backend-coverage-rationale.md` records the required per-package 70%-or-reason disposition.
- Evidence: `build/r3/build-after-install-seams.log` exit 0 at 15:56 WET, load `4.81 6.49 9.14 → 43.28 16.53 12.72`: **416 passing test results, 0 failing, 14 passing package results**, total coverage **51.9%**; client **80.3%**, config **82.0%**, utils/daemon **86.4%**, daemon **50.3% with written reason**, GUI **13.4% with written reason**, SMC **37.7% with written reason**, atomicfile **63.6% with written reason**, cmd/batt **52.9% with written reason**. Two consecutive same-source builds produced SHA-256 `847be86775c6c28b4042f4135d2120ed9e705919d224f7abd13f995286c84568`; the prior binary drift was a stale committed artifact, not nondeterministic output. The regenerated binary is committed with this source change and the ratchet is raised to **51.5%**.

### RC-R1-6 — UI accessibility capture root-cause narrowing

- Before: the first complete 26-mode proof had exactly one failing mode. Twenty-five modes were byte-identical; `uiaccessibility` differed in two broad accessibility contact sheets and one Dynamic Type popover sheet. Search-jump, scanner-order and all other prior modes were green.
- Diagnosis: the broad contact-sheet differences were downstream few-point layout shifts caused by capturing before deferred geometry had settled. Requiring two consecutive byte-identical pixel captures after another pumped run-loop turn removed them. The popover failure was different: the numeric target field had magic widths with insufficient editing slack, producing clipped/overlapping `80` digits; measured monospaced-digit width fixed the clipping. Explicit measured font height then reduced the remaining failure to one dark tile, where bright-glyph row analysis shows vertically offset duplicate digit rasterization inside the artificial twelve-popover sheet. This is being treated as a capture/identity defect to eliminate, not as noise to tolerate.
- Evidence: first full proof `/tmp/relay10-chargegarden-r1-determinism-final.log`, 569 files/run, exit 1 solely for `uiaccessibility`; focused logs `/tmp/relay10-uia-stability.log`, `/tmp/relay10-uia-width.log`, `/tmp/relay10-uia-height.log`. Headless validation after the measured-field change: **2,389,298/2,389,298 checks plus production compile typecheck** in `/tmp/relay10-headless-target-width.log`; r4 validation of the carried width/height/capture-stability state: **2,389,300/2,389,300 checks plus production compile typecheck** in `/tmp/relay10-r4-carry-headless.log`.

### RC-R1-7 — charge target field made layout-deterministic

- Before: the atomic-font intermediate reduced the target-field mismatch but did not eliminate it. A final two-render proof of that intermediate still differed once in `light-popover-every-dynamic-type.png`: a 258-pixel bbox `(940,529,962,547)` in which the same digits were rasterized one point higher/lower. Platform-view diagnostics had already shown the underlying defect: SwiftUI's platform text field could preserve a stale native intrinsic frame (16 pt) while using the scaled 21.45 pt font in an accessibility-size capture.
- After: the charge-target editing control is a deliberately small `NSViewRepresentable` (`NativeApp/ChargeTargetTextField.swift`) that applies `ChargeTargetFieldLayout.font(typeScale:)` directly to its `NSTextField`, keeps the exact measured width/height as the outer frame, and preserves editing, submit, focus, disabled and accessibility behavior. This removes the SwiftUI platform-adaptor/intrinsic-size ordering from the render path rather than weakening readiness or excluding the mode.
- Evidence: `/tmp/relay10-r1-customfield-headless.log` — exit 0, **2,389,301/2,389,301 headless checks plus production compile typecheck**. `/tmp/relay10-r1-uia-custom/result.txt` — `arc=0 brc=0 diff=0`; both focused uiaccessibility renders wrote all 18 PNGs byte-identically. Visual crop `/tmp/relay10-uia-crops/custom-target-default.png` confirms the `80 %` value remains centered and legible. The full 26-mode proof is still pending and remains the R1 acceptance gate.

### RC-R1-7a — render capture settling made evidence-driven

- Before: every capture waited a fixed 1.5 s before even testing pixel stability. That made each two-run every-mode proof cost roughly half an hour on hundreds of mostly static images, while a genuinely running animation still needed the stability check rather than the fixed delay.
- After: the capture pumps first-turn work once, then requires two consecutive byte-identical pixel captures. Static trees finish immediately; running animations extend the wait only until pixels actually stop changing, with the same loud deadline failure if they never do.
- Evidence: warm focused `searchjump` render before **5.818 s** at load `5.30 4.84 4.92` versus after **2.844 s** at load `5.09 4.86 4.92`; both PNG SHA-256 values were byte-identical across the seam (`4542bef8…17294`, `4a13b0d3…91a6`). A twelve-image `missingpower` warm adaptive render completed in **9.136 s** with 0 helper writes. Full every-mode proof remains the closure gate.

### RC-R1-8 — combined menu-bar readout degrades whole metrics

- Before: the combined menu-bar readout appended every selected metric without a content-width ceiling; with enough metrics, large Dynamic Type-like units, wide spacing or a notch/crowded menu bar, AppKit could clip the tail and slice through a number or unit.
- After: `MenuBarLayout.fittedValues` enforces a documented 360 pt maximum for the combined item and removes trailing metrics in the user's priority order until the measured attributed content fits. Surviving metrics are complete whole values. Separate metric items are unchanged because they already have independent cells.
- Evidence: failing-first harness expectations were added before the implementation; `/tmp/relay10-r1-menuwidth-headless.log` — exit 0, **2,389,304/2,389,304 headless checks plus production compile typecheck**. The settings/reference-surface scanner and render evidence remain open popover-ax5 P2-P4 items.

### RC-R1-9 — reference/onboarding surface matrix red-green evidence

- Before: popover geometry had a strict matrix, but Settings, onboarding, dashboard cards and menu-bar editing rows had no equivalent hosted control-frame matrix. The first new surface scan was deliberately run before product repairs and found real sub-24 pt pointer targets: 7.5x9 pt disclosure targets on Sleep/Help and 13 pt-high menu-metric row buttons, repeated across English/Portuguese and default/accessibility-5 (**12 violations / 12 failing cells**; `/tmp/relay10-surface-matrix-first.log`, surface manifest SHA-256 `f98cb9b5be48c7c790308b9ff667be55ee7f4e09a4e63d7de824a00fb557d9cb`).
- After: `AccessibleDisclosureGroup` makes the whole disclosure header a 24 pt-or-larger button target; menu metric rows have a 24 pt minimum content shape; the scanner writes a deterministic `surface-matrix-manifest.json` for 14 navigation pages plus all six onboarding steps × English/Portuguese × default/accessibility-5 = 80 cells.
- Evidence: `/tmp/relay10-surface-matrix-fixed.log` — renderer exit 0, **2,880 popover cells / 288 unique measured layouts / 0 violations** and **80 surface cells / 0 violations / 0 failing cells**, 0 helper writes. Manifests SHA-256: popover `b7882d495249f57e57ce7d6dbc26186c9c9f03c3560058bd70283a6b4194ea66`; surface `d23c8f0d04c6f9c1f5fb7d27420feae0ba50aa07695e2a5138a825bd890f8a2a`. r5 validation completed before the carry commit: `/tmp/relay10-chargegarden-r5/carry-headless.log` — exit 0, **2,389,314/2,389,314 headless checks plus production compile typecheck** (start/end loads `2.64 2.54 3.56` → `12.24 8.04 5.68`); `/tmp/relay10-chargegarden-r5/carry-matrix.log` — renderer exit 0 with the same 2,880/80-cell green matrices and matching manifest hashes; `/tmp/relay10-chargegarden-r5/carry-states.log` exit 0 with 88 files and `/tmp/relay10-chargegarden-r5/carry-pagesa11y.log` exit 0 with 13 files, both refusing 0 helper writes (start/end loads `3.32 6.09 5.39` → `3.47 4.88 5.00`). Full 26-mode byte-identity proof remains the R1 closure gate.

## Gate log

### R0 baseline gates — 13 Dec 2026

Three consecutive `scripts/gate-all.sh` runs, logs preserved in `/tmp/relay10-chargegarden-baseline/`:

| Run | Host load start/end | Wall | Result |
|---|---:|---:|---|
| 1 cold bench cache | 14.87 14.05 8.80 → 8.89 14.67 11.28 | 389.052 s | FAIL at bench: AX conversion 1.8089 ms > 1.7430 ms; headless/backend/website already passed |
| 2 warm bench cache | 7.33 13.55 11.03 → 16.41 17.15 14.06 | 424.244 s | PASS: 2,389,285 checks; backend 242+9; website 28+6+8; bench 53/53; build-app |
| 3 warm bench cache | 16.41 17.15 14.06 → 37.10 35.72 24.36 | 466.641 s | PASS with same counts |

AX chart-descriptor conversion measurements: 1.8089 ms (cold failing run), 1.5114 ms, 1.1424 ms; warm median 1.5114 ms. This is recorded as a marginal cold/host-sensitive benchmark failure, not a license to raise the budget. The earlier cache-miss exit-133 trap remains a separate open defect. macOS crash reports in `~/Library/Logs/DiagnosticReports/bench-headless-*.ips` show `EXC_BREAKPOINT`/`SIGTRAP` in `specialized static Bench.main()` with only a three-frame async stack; exact line-level root cause is still unresolved.

Static inventory measured in R0: 105 production Swift files, 33 check/parity files; 49 production `try?` occurrences (largest: StateStore 10, ModelRefresh 7, InsightsDailyStore 6, Snapshots 5, TelemetryHistory 5); zero production `try!`; two `@unchecked Sendable`; Go backend 128 files / 43 test files. `AGENTS.md` still says 2,389,258 headless checks and is stale by 27 after popover-ax5.

`NativeApp/Resources/batt` differs after each backend build although backend source is unchanged (regenerated SHA-256 `41670cb62894dd5f4a8821385a85159e4b8205ab45d2275cb9182127b532897b`; committed `158f4f5562233858015c600b00b631ae154ddd1297560522bf1dcce7485bce2e`). The regenerated artifact was restored rather than committed; reproducibility drift is an R3 finding, not silent dirt.

### R1 investigation checkpoint — 13 Dec 2026

Prior repeated evidence in `/tmp/swarm-popover-ax5-uiafter` and `/tmp/swarm-popover-ax5-uirepeat` shows 17/18 uiaccessibility images byte-identical within the same host power state, while `light-popover-every-dynamic-type.png` still differed. Compared with committed evidence, exactly the motion-enabled Increase Contrast/Reduce Transparency sheets and popover dynamic-type sheets differed. The uncontrolled input common to those paths is `ProcessInfo.processInfo.isLowPowerModeEnabled` (four production reads). The render copy now pins those reads to `false` in `scripts/render-offscreen.sh`, with an exact count assertion; validation renders are pending because an unrelated relay10 worker is driving host load above 300 and the baseline popover matrix is CPU-starved.

Baseline popover matrix repetition ran directly against the already compiled current-tree renderer so concurrent source edits could not contaminate the measurement. Logs: `/tmp/relay10-popover-baseline/`. Results were green in all three repetitions: wall times 603.690 s (start load 359.33/250.86/132.83), 127.346 s, and 150.899 s; median 150.899 s; every run measured 2,880 cells, 288 unique layouts, 0 cell violations, 0 unique measured violations, 0 failing cells, and 0 helper writes.

R1 scanner audit found and fixed a genuine false-negative: `control-scroll-unreachable` was tautological (`height <= viewport || height > viewport`) and could never fire. A failing pure fixture was added first for vertically clipped unscrollable content and horizontally overflowing vertical scroll content; `LayoutScanEvaluator` now uses `visibleDocument` coordinates. `scripts/check-headless.sh` passed after the fix with 2,389,287 checks and production compile typecheck (commit `6024937`). The full matrix must still be rerun against this stricter evaluator.

Pixel analysis of the inherited popover nondeterminism localized repeated differences to numeric glyphs inside battery bars (not broad artwork): x584…632/rows 161…185 and x408…431/rows 904…921 in `light-popover-every-dynamic-type.png`. This identified a second unpinned input: `.numericText()` content transitions at 11 call sites. The render copy now also rewrites those transitions to `.identity` with an exact-count assertion. Five-repeat validation after pinning low power and numeric transitions produced byte-identical output for 15/18 images in every run. Three files differed only in run 4, which overlapped the concurrent strict-matrix stress run: light/dark popover dynamic-type sheets and dark reduce-transparency accessibility5. Differences remained small numeric-glyph regions, suggesting continuous live TimelineView invalidation/capture racing rather than layout instability. The render copy now also pauses all four live timelines (`paused: true`) while keeping their phase-zero initial content; validation of that stronger freeze is pending.

The strict scanner matrix has already passed with the corrected rule: 2,880 cells, 288 unique measured layouts, 0 violations, 0 failing cells, 0 helper writes (`/tmp/relay10-popover-strict.log`).

Benchmark exit-133 root cause identified from the code and crash shape: `measureAsync` subtracted thread-specific `CLOCK_THREAD_CPUTIME_ID` values across `await` boundaries. Async continuations can resume on another cooperative thread, making unsigned subtraction underflow and trap; output was absent because stdout was pipe-buffered. `Bench.swift` now uses `CLOCK_MONOTONIC_RAW` for async measurements, keeps thread CPU time only for synchronous measurements, and flushes stdout after every measurement. Cache-miss validation completed in `/tmp/relay10-bench-clockfix-1.log` with exit file `/tmp/relay10-bench-clockfix-1.exit` = **0**; the cold compile/run printed all measurement lines, ended with **53 measurements within 53 budgets**, and showed one battery-provider entry during the 40-trigger burst. This closes the exit-133 defect evidence; final R8 still needs fresh quiet-machine median timing runs.


## Final table

Pending.

## Notes for the owner

Pending. `scripts/check-native.sh` has not been run in relay10.
