# ChargeGarden relay 8b handoff — 11 Dec 2026

Worktree: `relay8b-chargegarden-de-2449c6f9ad091ca1`, branch `relay8b/chargegarden-dec11`, created from the relay7 tip a4c0d41 (level with PR #9). Read `docs/handoff-relay5-dec10.md` first: R5-1 through R5-10 and R7-1 through R7-51 are complete and must not be redone. The abandoned relay8 thread made no commits; its only uncommitted board edit was not carried over.

Rules kept: no privileged helper install/update/contact, no SMC or charging writes, no sudo; `scripts/check-native.sh` is **not** run because it opens windows (owner step). Verification is headless gates plus offscreen renders. No other worktree is edited.

## Gate baseline

- `scripts/check-headless.sh`: **1,105,277 checks, 0 failures**, production compile passed (baseline at a4c0d41).

## Items

### R8-1 — Typed daemon and helper errors end to end

Arbitrary English daemon/helper error strings no longer cross the app boundary. The Go daemon now has a shared `pkg/apierror` machine-code contract (61 codes), every daemon endpoint emits `{"error":{"code","detail"}}` through central typed writers, and the Go client decodes the typed envelope as well as legacy bare-string/`{"error":"…"}` responses for mixed-version helpers. `detail` is diagnostic CLI/log text only. Garden care state persists `lastError` as a code, migrates old prose to `legacy_daemon_error`, logs each diagnostic once per code transition, and bumps the care protocol from v4 to v5 because the field's semantics changed.

The Swift app now decodes only the code in `DaemonErrors.swift`, maps every one of the 61 codes to keyed English and European Portuguese copy, never exposes detail to a view, and maps older prose/unknown future codes safely (`legacy_daemon_error`/`unexpected_response`). The old `batt` CLI escape hatch was removed from the Swift backend contract; charge-limit, calibration, sleep, sailing-range and MagSafe mutations now use the typed Unix-socket HTTP transport. `AutomationError.daemon(code)` carries the typed representation.

Evidence and verification:

- Backend structural audit after migration: zero matches for `garden.LastError = err.Error()`, `gin.H{"error": err.Error()`, endpoint JSON bodies containing `err.Error()`, or the old Go-client `got %d: %s` response error.
- Lock audit: `setGardenLastErrorLocked` call sites are either inside `applyGardenCare`/`shutdownGarden`/explicit `gardenMu` sections or the explicitly locked LED path; no new unsynchronised garden-state write was introduced.
- `scripts/build-backend.sh`: exit 0; **178 passing test results, 0 failures** (`pkg/apierror` 4, daemon 134, config 25, SMC 8, client 4, events 3); three 3-second fuzz smoke windows passed (config loader, MagSafe parser, energy plist parser); helper rebuilt.
- `scripts/check-headless.sh`: exit 0; **1,105,416 checks, 0 failures**, production compile typecheck passed. Added `daemonTypedErrorChecks`, including Go/Swift wire-code parity, typed and legacy envelope decoding, persisted-state migration, exact English/Portuguese copy pins, and a regression scanner/self-tests proving raw response bodies or process output cannot again be wrapped as UI errors.
- Portuguese coverage: 49 new daemon-error copy keys translated; the harness checks every code has non-English Portuguese copy.
- `scripts/build-app.sh`: exit 0; app built and signed at `build/ChargeGarden.app` with App Intents metadata extraction. The installed app was not touched.
- `scripts/check-native.sh`: not run (opens windows), per the relay rules.

### R8-2 — Localised App Intents metadata

The Shortcuts surface is no longer English-only. `NativeApp/Resources/en.lproj` and `pt.lproj` now carry `Localizable.strings` for all 43 extracted intent/parameter/enum title and description keys, plus `AppShortcuts.strings` for both Siri trigger utterances. English is explicit rather than implicit; European Portuguese translates every entry. The bundle declares `CFBundleDevelopmentRegion=en` and `CFBundleLocalizations=[en,pt]`, and `scripts/build-app.sh` lints every table, copies both `.lproj` folders and validates the utterance tables with Apple's `appshortcutstringsprocessor` after metadata extraction.

Important correction: Apple's processor treats `AppShortcuts.strings` as utterances only. Putting the two `shortTitle` values there produced “phrase is not used” warnings, so short titles stay in `Localizable.strings` with the other `LocalizedStringResource` metadata; the processor is clean only in that arrangement.

Evidence and verification:

- `scripts/check-headless.sh`: exit 0; **1,105,474 checks, 0 failures**, production compile passed. New `appIntentsLocalisationChecks` extract the metadata keys from `Intents.swift`, require exact key-set equality in both locales, require Portuguese output to differ from English, preserve `${applicationName}` in every trigger translation and pin exact Portuguese samples.
- `scripts/build-app.sh`: exit 0; metadata extraction succeeded and `appshortcutstringsprocessor` returned `status: success` with no warnings for both `en.lproj/AppShortcuts.strings` and `pt.lproj/AppShortcuts.strings`. The signed bundle contains both `.lproj` directories.
- `scripts/check-native.sh`: not run (opens windows), per the relay rules.

### R8-3 — Native settings controls scale with the settings font

Settings and shared widget controls no longer keep small fixed-value text at accessibility sizes. New scaled primitives in `NativeApp/ControlStyles.swift` cover the four failing shapes: `ScaledMenuPicker` keeps a real macOS pop-up menu but supplies scaled current-value content and stacks vertically at accessibility sizes; `ScaledMenuButton` does the same for action menus such as Manual Sleep's Prevent menu; `ScaledStepper` keeps native stepper buttons/repeat behaviour while scaling the value-bearing label; and `ScaledDatePicker` uses a real `NSDatePicker` through `NSViewRepresentable` with its AppKit font set from ChargeGarden's Dynamic Type scale. `ScaledChoiceChips` replaces the remaining segmented power-mode style control with wrapping, selected-state-exposing buttons. Menu shells keep their native keyboard/menu behaviour; date editing keeps native text fields and steppers.

Migrations cover the settings pages and the shared surfaces embedded in them: Appearance language/mode/accent, menu-bar style/right-click/history, charge sailing/temperature/macOS-calibration/MagSafe LED, energy threshold/power-mode display, low/high-power mode, sleep prevention and re-enable threshold, automation action/repeat/target, popover widget presets and compact/full power-mode style, the graph estimate menu, and the Insights deadline picker. The chart axis label problem was already fixed in R7-43/R7-45 and was not redone; the page tab segmented control was already ChargeGarden's custom scaled control. A new `scaledSettingsControlChecks` harness scans production sources for raw `Picker`, `Menu`, `Stepper`, `DatePicker` and `.pickerStyle(.segmented)` constructors (with token-boundary self-tests so `makeContextMenu()` and scaled wrappers do not false-positive), checks the wrappers keep scaling/accessibility hooks, and now forms part of the headless gate.

Evidence and verification:

- New `controls` offscreen mode renders five representative surfaces (charge, sleep, appearance, energy/power mode, schedule editor) in light/dark × English/Portuguese × default/accessibility-5. Before evidence: `docs/snapshots/relay8b/controls-before/` (40 images), where popup/menu values such as Language/System, action/repeat values and the schedule date stay small while labels grow. After evidence: `docs/snapshots/relay8b/controls-after/` (40 images), where those values are scaled, stack instead of colliding at accessibility-5, Portuguese strings wrap without clipping, the schedule date field is large, and helper writes attempted remain **0**.
- Representative inspected pairs: `light-controls-appearance(-a11y5).png`, `light-controls-schedule(-a11y5).png`, `light-controls-sleep(-a11y5).png`, and `dark-controls-energy-pt-a11y5.png` in the two directories above.
- `scripts/check-headless.sh`: exit 0; **1,105,488 checks, 0 failures**, production compile typecheck passed. One earlier run during the work hit the existing timing-sensitive `large telemetry history load stays bounded and fast` budget while the machine was busy; the unchanged rerun and final gate passed.
- `scripts/build-app.sh`: exit 0; app built and signed at `build/ChargeGarden.app`; both AppShortcuts string-table validations again returned `status: success` with empty messages. The installed app was not touched.
- `scripts/check-native.sh`: not run (opens windows), per the relay rules.

### R8-4 — Visible-idle helper config polling is coalesced

The visible refresh loop no longer performs a `/config` Unix-socket round-trip on every idle tick. Care configuration changes rarely and every user-initiated mutation still uses a non-background refresh that reads it immediately; timer/notification-driven refreshes now reuse it for 30 s while UI is visible and 120 s hidden, so external/CLI edits are still discovered promptly. The correction is reset with the rest of the helper-reading cache when the helper disappears.

Evidence and verification:

- `scripts/bench-headless.sh` before: visible idle ticks **6**, `/telemetry?power=0` hits **1**, `/config` hits **6**; after: ticks **6**, `/telemetry?power=0` hits **1**, `/config` hits **1**. The benchmark now fails if visible-idle config polling rises above one hit across the six-tick burst. Exit 0.
- The same after-run kept the chart budgets green: 238/240 plotted points for week histories and bounded two-year histories; cache hits remained ~0.0001 ms.
- `scripts/check-headless.sh`: exit 0; **1,105,488 checks, 0 failures**, production compile typecheck passed.
- `scripts/check-native.sh`: not run (opens windows), per the relay rules.
### R8-5 — Dashboard chart cards are pruned from unrelated battery redraws

`TelemetryGraph` no longer observes the whole `BatteryModel`. Production chart construction in `WidgetDashboard.widget` is now `.equatable()`, with immutable equality inputs captured at construction (window length/end time, copy language, update interval/visibility, averaging preference, battery/readout only for Level/Power, and the sailing band only for Level). Health, Cycles and Temperature cards therefore skip reconstruction when a live battery read changes unrelated model state, while a genuine displayed input still invalidates the exact card. History remains directly observed, so a newly recorded sample cannot be frozen by equality. The first draft compared mutable model properties through the shared reference; regression coverage caught that it could not distinguish old/new inputs, and the committed version captures value-type inputs instead.

Evidence and verification:

- Correct optimised hosted measurement (`RENDER_FLAGS=-O`; earlier debug numbers are not representative): before, dashboard live battery update median **93.34 ms** (min 61.65, max 102.50); after, **81.04 ms** (min 76.31, max 90.34), a **13% median reduction**. Popover live update remained **8.30→8.61 ms** (noise); helper writes attempted remained **0**. The remaining dashboard cost is dominated by the widgets that genuinely display live state plus full-tree layout, and is the next Area D target.
- New `telemetryGraphEqualityRegression`: identical inputs compare equal; battery-only republishes do not invalidate Health/Cycles; changed end time/window/sailing band do invalidate the relevant card; production construction uses `.equatable()`.
- `scripts/check-headless.sh`: exit 0; **1,105,497 checks, 0 failures**, production compile typecheck passed.
- `scripts/check-native.sh`: not run (opens windows), per the relay rules.
### R8-6 — Visible telemetry history publication is coalesced

Telemetry recording still happens at the user-selected update interval, but visible chart invalidation no longer happens for every stored sample. `TelemetryHistory` now coalesces visible `objectWillChange` publications to three visible polls, bounded to 12–30 s (`TelemetryHistory.visiblePublishInterval(pollInterval:)`); the data revision still increments for every mutation, the first due sample publishes all skipped points, and becoming visible flushes trailing hidden/throttled changes. At the default 10 s poll this turns roughly three or four per-tick chart invalidations into one; at the fastest setting it is every third sample. The hero, menu bar and other truly live widgets still update at full cadence — only historical chart publication is coalesced.

Evidence and verification:

- New `telemetryPublicationCoalescingRegression`: a controlled burst of four rapid visible mutations publishes once instead of four times, skipped mutations still advance `contentRevision`, the next due sample publishes them, hidden mutations emit nothing, becoming visible flushes once, and the 2/5/20 s poll cadence maps to exactly 12/15/30 s. Headless total: **1,105,507 checks, 0 failures**, production compile typecheck passed.
- `scripts/bench-headless.sh`: exit 0. Week chart output remains bounded at 238/240 plotted points; two-year output remains bounded; derived-series cache hits remain ~0.0001 ms; visible idle IPC regression stays at **1** `/config` hit over six ticks.
- The hosted perf renderer now has a separate `dashboard live telemetry update (24 h)` measurement that appends history as well as the battery read. Hosted timing medians during this item were not usable as a machine-independent before/after comparison because unrelated processes drove the host load average above 25 (even the unchanged battery-only control moved from ~78 ms to ~133 ms); the controlled publication-count regression is the reliable evidence for this item. Helper writes attempted remained **0**.
- `scripts/check-native.sh`: not run (opens windows), per the relay rules.
### R8-7 — Slow hardware cards are precise equatable leaves

Specifications, Battery Health, Power Adapter and the Health Gauge no longer observe the whole `BatteryModel`. The three row cards capture the exact localised rows/title/note they render; the gauge captures only its scalar health, cycle, condition, full-charge-milestone, language and visibility inputs. Percent/watts-only live movement therefore skips those cards, while a rendered temperature/capacity/cycle/plug/language/visibility change still invalidates the exact card. Production dashboard/popover construction uses `.equatable()` for all four.

Evidence and verification:

- Stable optimised hosted measurement (`RENDER_FLAGS=-O`, load average back near 1.7): dashboard live battery update median **81.97 ms → 74.48 ms** (min 74.48/71.96, max 87.98/81.88), a further **9% median reduction** after R8-5. Popover live update remained noise-level (**7.50→8.04 ms**). Helper writes attempted remained **0**.
- New `hardwareWidgetEqualityRegression`: watts-only movement leaves all four cards equal; rendered temperature, capacity and unplug transitions invalidate the correct card; production construction contains all four `.equatable()` call sites. The first test version used a hidden/background readout and correctly exposed the model's menu-fingerprint optimisation; it now records non-background visible-model updates explicitly.
- `scripts/check-headless.sh`: exit 0; **1,105,519 checks, 0 failures**, production compile typecheck passed.
- `scripts/check-native.sh`: not run (opens windows), per the relay rules.

### R8-8 — Full-page audit matrix and repeatable hosted perf timing

The offscreen renderer now has an `audit` mode covering all 14 navigation pages/settings tabs plus the menu popover in light/dark × English/Portuguese × default/accessibility-5 text. That is 120 real hosted, offscreen renders rather than source-only review. The same tooling now measures synchronous host/update/layout work with main-thread CPU time rather than wall time and adds a realistic watts-only live-update case: percent stays constant while negative consumption watts jitter, instead of flipping charge/discharge sign on every sample. The renderer also restates its fixture sampler's `@unchecked Sendable` conformance cleanly.

Evidence and verification:

- Full audit render: **120 images**, exit 0, helper writes attempted **0**. Compact review sheets are committed in `docs/snapshots/relay8b/audit-matrix/` (`contact-light-en-default.jpg` through `contact-dark-pt-a11y5.jpg`); every sheet was visually inspected. The audit exposed the still-small settings switches fixed in R8-11. Large-type popovers use the existing scroll area rather than clipping; Portuguese's longer low-power/charge strings fit their stacked rows.
- New `fullPageAuditMatrixRegression` requires all page ids, both themes, both languages, both Dynamic Type sizes and the popover render in the matrix.
- `scripts/check-headless.sh` after the combined audit/performance/keyboard work: exit 0; **1,105,561 checks, 0 failures**, production compile typecheck passed.
- `scripts/check-native.sh`: not run (opens windows), per the relay rules.

### R8-9 — Control cards, mode chips and chart estimates are precise equatable leaves

Power Mode, Energy/Apps Using Significant Energy and Manual Sleep no longer observe the whole `BatteryModel`. Each captures only the exact immutable helper/power-mode/energy/sleep/copy inputs it renders and is constructed with `.equatable()` in production; the sleep countdown remains live because its `Text(_:, style: .timer)` is part of the captured leaf rather than dependent on parent invalidation. `ActiveModesStrip` likewise captures only the ordered active-mode keys, accent and copy language, and production uses `.equatable()` in both the popover and charge card. Level/Power chart equality now compares the final displayed system/runtime estimate strings instead of entire battery/readout snapshots, so watt or temperature jitter that rounds to the same minute/hour copy no longer relayouts those chart cards.

Evidence and verification:

- Paired optimised binaries were built from the same renderer: pre-R8-9 (R8-7 product sources) and post-R8-9. Because unrelated machine load remained high, three alternating focused trials were run and the least-contaminated median per binary is compared (external load can only add main-thread/system time). Dashboard live battery update median **116.33 ms → 82.23 ms**; watts-only live update **110.27 ms → 80.31 ms** (about **27%** lower); telemetry update **112.67 ms → 77.70 ms** (about **31%** lower). Helper writes attempted remained **0** in every run. A second contaminated pair (138.68/141.39 battery medians) was discarded rather than treated as a regression.
- New regressions: `controlWidgetEqualityRegression` (watts-only movement does not invalidate Power Mode/Energy/Sleep, while real mode/energy/sleep changes do), `activeModesEqualityRegression` (watts-only equality, heat-hold invalidation, production `.equatable()` construction), and `telemetryEstimateEqualityRegression` (exact final estimate strings, not whole-snapshot inputs).
- `scripts/check-headless.sh`: exit 0; **1,105,561 checks, 0 failures**, production compile typecheck passed.
- `scripts/check-native.sh`: not run (opens windows), per the relay rules.

### R8-10 — Popover edit mode is keyboard reachable

The popover's press-and-hold bottom edit handle is now in the keyboard focus chain, shows a visible accent focus ring and activates with Space or Return. The existing VoiceOver label/hint/action remain, so the same affordance is operable by pointer, keyboard and VoiceOver rather than being pointer-only.

Evidence and verification:

- New `popoverKeyboardEditingRegression`: the handle is focusable, focused, has Space/Return key handling and a visible focus ring; the long-press handle remains the only tap-only popover interaction. Keyboard activation paths before: **0**; after: **2** keys plus the existing VoiceOver action.
- `scripts/check-headless.sh`: exit 0; **1,105,561 checks, 0 failures**, production compile typecheck passed.
- `scripts/check-native.sh`: not run (opens windows), per the relay rules.

### R8-11 — Settings switches scale with accessibility text

The R8-8 audit showed that settings labels and scaled pop-up/date controls grew at accessibility-5 while the macOS switch artwork stayed at its small fixed size. `SettingsSwitch` now measures the same Dynamic Type scale as the settings font and scales the native SwiftUI switch itself, preserving AppKit/SwiftUI click, keyboard and VoiceOver behaviour. The reserved layout footprint uses the measured native control size, **54×24 pt**, so default-size layout is unchanged while accessibility-5 reserves **89.1×39.6 pt** instead of letting enlarged artwork overlap or clip.

Evidence and verification:

- Before/after visual evidence: pre-change `docs/snapshots/relay8b/controls-after/light-controls-appearance-a11y5.png` has small fixed switches beside scaled text; post-change `docs/snapshots/relay8b/switches-after/` shows the same surface at default, accessibility-5, light/dark and Portuguese with enlarged, unclipped switches and unchanged default layout. Offscreen controls render: exit 0, helper writes attempted **0**.
- `scaledSettingsControlChecks` now requires the measured native footprint, Dynamic Type scaling and preserved native switch implementation.
- `scripts/check-headless.sh`: exit 0; **1,105,563 checks, 0 failures**, production compile typecheck passed.
- `scripts/check-native.sh`: not run (opens windows), per the relay rules.

### R8-12 — Widget reordering no longer has dead VoiceOver stops

The pointer-only drag grip in every dashboard/popover edit row was exposed to VoiceOver even though activating it could do nothing; keyboard and VoiceOver users already have explicit Move Up, Move Down and Remove buttons in the same row. The grip is now hidden from assistive technology while keeping its pointer drag behaviour and tooltip.

Evidence and verification:

- Before: **1** non-actionable VoiceOver stop per visible edit row. After: **0**; the three actionable controls per row remain labelled and keyboard reachable.
- New `reorderVoiceOverRegression` blocks the grip label from returning and requires the explicit move/remove actions to remain.
- `scripts/check-headless.sh`: exit 0; **1,105,568 checks, 0 failures**, production compile typecheck passed.
- `scripts/check-native.sh`: not run (opens windows), per the relay rules.

### R8-13 — Power Flow's breakdown control remains operable in VoiceOver

The active Power Flow diagram wrapped its whole geometry canvas in one combined accessibility element. That gave a passive summary but flattened away the real button on the Mac node, so VoiceOver users could not open the per-component power breakdown. The diagram no longer combines the interactive branch into one element. Passive adapter/battery nodes now expose concise label/value pairs, the Mac button remains a separate labelled action with current Mac watts as its value, positional detail labels do not duplicate the accessible rows below, and the visible caption still carries the full sentence.

Evidence and verification:

- Before: **0** reachable VoiceOver actions for the Mac breakdown in the active diagram. After: **1** labelled action (`Show/Hide what is using the power`) with the current Mac wattage as its value; passive nodes remain readable without scattered text fragments.
- New `powerFlowVoiceOverRegression` blocks the swallowing `.combine` modifier and requires the button value, concise passive nodes and non-duplicated detail rows.
- `scripts/check-headless.sh`: exit 0; **1,105,573 checks, 0 failures**, production compile typecheck passed.
- `scripts/check-native.sh`: not run (opens windows), per the relay rules.

### Masonry measurement experiment — investigated and intentionally not committed

A width-keyed `MasonryLayout` arrangement cache was prototyped after sampling showed repeated arrangement work. Harness-only counters were added temporarily to compare arrangement calculations, cache hits and child measurements in identical pre/post instrumented binaries. Across repeated dashboard battery/watts update runs both versions converged on the same distribution (typically **3–6 arrangements**, **4–8 hits** and **39–78 child measurements** per update; helper writes **0**), so the cache change had no measurable benefit. A focused update-loop sample also showed the large masonry measurement cost is concentrated in initial/cold layout rather than the repeated live-update path (only about **8** of roughly **417** repeated-layout samples touched masonry). The experiment was reverted rather than committed as speculative complexity. Remaining live-update cost is mostly SwiftUI/AttributeGraph invalidation and layout caching, not a simple arrangement-cache miss.


### R8-14 — Settings search results are keyboard navigable

Settings search previously required either a pointer click or a blind Return on the first result. The search field now keeps keyboard focus while Down/Up move a visible selection through the result list (wrapping at both ends), Return opens the selected result or the first match when nothing is selected, and Escape clears the query. The selected row has a stronger fill plus accent outline and exposes the selected state to assistive technology; result-count changes clamp the selection so Return cannot index a stale row.

Evidence and verification:

- Before: **0** arrow-key result-selection paths and **0** visible keyboard-selected rows. After: Up/Down selection with wrap, Return on the selected/clamped row and Escape clearing — **3** keyboard paths, while pointer and ordinary tab-to-button activation remain.
- New settings-search keyboard regression coverage checks first/advance/wrap/no-result/clamp behaviour in the pure movement helper and blocks removal of the key handlers, clamped submit, visual selection and accessibility selected trait.
- `scripts/check-headless.sh`: exit 0; **1,105,581 checks, 0 failures**, production compile typecheck passed.
- `scripts/check-native.sh`: not run (opens windows), per the relay rules.

### R8-15 — Chart redraw pruning no longer freezes unit or language changes

The equatable chart leaf introduced earlier in this relay captured language but not the temperature-unit preference, so switching °C/°F could leave the Temperature card unevaluated. Separately, the derived-series memo key covered history, metric and window but not copy language or temperature units; a language change could therefore reuse a cached English chart-gap note in a Portuguese UI. Both inputs are now explicit: equality captures `temperatureFahrenheit`, and the memo key includes `copyLanguage` and `temperatureFahrenheit`.

Evidence and verification:

- The regression was written first and failed before the fix: language switching reused **1** cached English note entry and the Temperature card compared equal across a °C/°F switch. After the fix: language switching derives **2** entries and the new note is the shipped Portuguese text (`Lacunas no gráfico…`); the °C/°F switch invalidates the Temperature card; unit switching also derives a separate memo entry.
- The same run reproduces the original cache-invalidation contract: append, rewrite and compaction still miss; ordinary unchanged renders still hit; the memo remains bounded.
- `scripts/check-headless.sh`: exit 0; **1,105,586 checks, 0 failures**, production compile typecheck passed.
- `scripts/check-native.sh`: not run (opens windows), per the relay rules.
### R8-16 — Warm popover reopens reuse the popover window

The popover already reused its SwiftUI hosting controller for rapid reopens, but every open still allocated a fresh `NSPopover` and therefore a fresh popover window/surface. Focused production-content hosting measurements split the cost: a fully cold hosted popover update/layout median was **54.90 ms**, while reusing the same hosted view but attaching it to a new window still cost **29.42 ms** — the window/surface half of the open remained even when the view graph was warm. An offscreen AppKit probe confirmed the missing piece: the same completed `NSPopover` retains the same `_NSPopoverWindow` after close, and re-showing that popover cost **7.50 ms** versus **49.97 ms** for its first show in the probe.

The controller now keeps a cleanly closed popover object as bounded standby along with its hosted content for **30 seconds**. A reopen in that window consumes the same popover/window and hosting controller; after the timeout both are detached and released, so a one-off open still does not keep the graph resident indefinitely. A close that is interrupted by a reopen keeps the prior race protection: the old closing popover is detached and a fresh popover is used instead.

Evidence and verification:

- Before: **1** new `NSPopover`/window allocation and **1** hosting-controller attachment on every open; warm controller retention **12 s**. After: **0** new popover/window allocations and **0** controller reattachments for a clean reopen inside the bounded **30 s** warm window.
- Offscreen measurements above: production-content cold hosted open **54.90 ms**; warm host but cold window **29.42 ms**; simple NSPopover object first show **49.97 ms** versus same-popover re-show **7.50 ms**. These are ordering/layout costs in disposable offscreen windows, not user-visible app windows.
- New `popoverWarmReuseRegression` checks the exact 30-second bounded policy, standby consumption, clean-close eligibility, no unnecessary controller reattachment, expiry teardown and the focused renderer measurement hooks.
- `scripts/check-headless.sh`: exit 0; **1,105,596 checks, 0 failures**, production compile typecheck passed.
- `scripts/check-native.sh`: not run (opens windows), per the relay rules.
### R8-17 — Popover header controls scale with accessibility text

The accessibility audit's menu-popover render showed the opposite control-shape problem from the main window: the percentage and mode text grew at accessibility-5, while the circular Edit/Settings actions remained fixed at the compact **28 pt** header-control size even though their glyphs use scaled typography. The header now derives one Dynamic-Type-scaled side through `PopoverLayout.scaledControlRowHeight`, so the visible circles and click targets grow with the same 1.65 scale used elsewhere. The default-size layout is unchanged at exactly **28 pt**.

Evidence and verification:

- Before/after visual evidence: `docs/snapshots/relay8b/popover-controls/header-a11y5-before-after.jpg`. At accessibility-5 the header action side is **28 pt → 46.2 pt** (+65%); at the default text size it remains exactly **28 pt**. The editing state's Done button uses the same scaled minimum height and still fits.
- Focused renders after the change: `/tmp/relay8b-popover-r817/light-popover-xxxl.png`, `light-popover-editing-xxxl.png` and `light-popover.png`; helper writes attempted **0**. (Temporary paths are evidence locations from the render run; the committed contact sheet above is the durable artifact.)
- New `popoverControlScalingRegression`: exact default/accessibility-5 dimensions, proportional smaller sizes, environment wiring and no fixed 28 pt circular-header frame.
- `scripts/check-headless.sh`: exit 0; **1,105,602 checks, 0 failures**, production compile typecheck passed.
- `scripts/check-native.sh`: not run (opens windows), per the relay rules.

#### Add Widget scaling investigation — negative result, not committed

The same audit initially made the dashboard's disabled Add Widget menu look unscaled. A true paired enabled-control render was built by temporarily reconstructing the old inline native menu: at accessibility-5 its enabled label already scaled to essentially the same size as Edit Layout, so there was no enabled-menu font defect to fix. The extraction/scanner experiment was reverted rather than committed as speculative churn; the popover header-control defect above was the real fixed-size control exposed by the audit. Scope note from R8-21: this negative result covered only the enabled native menu. The disabled face—the state shown when every widget is already visible—did remain frozen and is fixed in R8-21.
### R8-18 — Charge-ring values scale with accessibility text

The accessibility matrix exposed the same frozen-typography defect inside the charge ring that relay8 had already fixed on ordinary labels: at accessibility-5 the dashboard and Charge-page ring kept using fixed semantic/manual fonts, so the surrounding status copy grew while the ring's percentage and target stayed at their compact default sizes. Both ring sizes now use the shared scaled-font path. Default rendering remains on the exact original font styles, while accessibility sizes scale the compact percentage/target and the hero percentage/target proportionally.

Evidence and verification:

- Before/after visual evidence: `docs/snapshots/relay8b/charge-ring/hero-a11y5-before-after.jpg`. At accessibility-5 the hero ring percentage nominal size is **27.84 pt → 45.94 pt** and its target caption **10 pt → 16.5 pt**; the compact ring percentage is **15 pt → 24.75 pt** and its target caption **10 pt → 16.5 pt**. The scaled text remains inside the ring in light rendering.
- Focused renders after the change: `/tmp/relay8b-ring-r818/light-dashboard-920-xxxl.png`, `light-charge-920-xxxl.png`, `dark-charge-920-xxxl.png` and their default-size companions; helper writes attempted **0**. (Temporary paths are evidence locations from the render run; the committed contact sheet above is the durable artifact.)
- The scaled-controls regression now checks both compact and hero ring font paths and rejects the frozen conditional `.font(size > 100 ...)` implementation.
- `scripts/check-headless.sh`: exit 0; **1,105,605 checks, 0 failures**, production compile typecheck passed.
- `scripts/check-native.sh`: not run (opens windows), per the relay rules.
### R8-19 — Remaining meaningful frozen text scales

A final direct-font audit found a small set of meaningful user-facing text still bypassing the scaled-font path while the rest of the interface grew: chart headlines/units, the collapsed power-flow labels/readings, helper-missing banner titles, diagnostics details and the copyable automation URL. These now use `dsFont` with the same default point sizes, so default rendering is unchanged while accessibility sizes scale them with the rest of the app. Purely decorative badge/icon glyph fonts and the internal status-icon sheet labels intentionally remain fixed geometry.

Before/after numbers at accessibility-5:

- chart headline **32 pt → 52.8 pt**; chart unit **15 pt → 24.75 pt**;
- collapsed power-flow label **10 pt → 16.5 pt** and reading **13 pt → 21.45 pt**;
- helper-banner title **13 pt → 21.45 pt** (compact **12 pt → 19.8 pt**);
- diagnostics and automation URL text **10 pt → 16.5 pt**.

Evidence and verification:

- Durable visual evidence: `docs/snapshots/relay8b/scaled-text/powerflow-a11y5-before-after.jpg` and `docs/snapshots/relay8b/scaled-text/chartpeak-light-a11y5.jpg`. At accessibility-5 the wide power-flow row correctly falls back to its designed compact summary rather than overflowing; the scaled readings remain legible, and the full flow remains available by expanding the row.
- Full post-change audit render: all **120** hosted renders completed in `/tmp/relay8b-audit-r819/`; helper writes attempted **0**. Focused chart renders: `/tmp/relay8b-chart-r819/light-chartpeak-a11y5.png` and dark/default companions; helper writes attempted **0**. (Temporary paths are evidence locations from the render runs; the committed images above are the durable artifacts.)
- `chartpeak` now has a dedicated accessibility-5 render so this surface stays visually reviewable.
- The scaled-controls regression now rejects frozen direct fonts for these five meaningful surfaces while leaving decorative glyphs alone.
- `scripts/check-headless.sh`: exit 0; **1,105,610 checks, 0 failures**, production compile typecheck passed.
- `scripts/check-native.sh`: not run (opens windows), per the relay rules.

### R8-20 — Decorative surfaces are quiet; colour is reserved for meaning

The full-page audit's biggest visual problem was not any single control: semantic colours were doing too much work. Large page washes, hue-tinted cards, saturated stat wells, the hero halo and the Power Flow strip all competed with the readings they were supposed to frame, especially in dark mode where the dashboard became a muddy green sheet. The colour system now has explicit `SurfaceTint` strengths and the production surfaces use them instead of scattered hard-coded opacities. The information palette itself is unchanged: state pills, symbols, charts, connectors and primary actions keep their hue, but the neutral canvas is quiet enough for readings and controls to lead the hierarchy.

Before/after strengths:

- page wash **0.13 → 0.055**; sidebar selection **0.18 → 0.12**;
- card colour wash **0.10/0.16 → 0.045/0.075** (light/dark);
- hero main wash **0.20/0.30 → 0.09/0.14**, secondary wash **0.05/0.10 → 0.025/0.055**, radial glow **0.32/0.45 → 0.15/0.20**;
- hero ring's duplicate halo **0.30 → 0.09/0.12**;
- stat-tile fill **0.105/0.17 → 0.055/0.085**, tile gradient bottom **0.06/0.10 → 0.025/0.04**;
- tinted pills **0.14/0.20 → 0.10/0.14**;
- Power Flow strip **0.13/0.20 + 0.08 → 0.055/0.085 + 0.025**;
- active-mode chips changed from solid saturated gradient capsules with colour shadows (fill opacity effectively **1.0**) to the same restrained tinted-pill treatment plus a thin hue hairline;
- empty-state wells gained a legible hairline so they read as deliberate inset wells rather than flat grey slabs.

Evidence and verification:

- Durable visual evidence: `docs/snapshots/relay8b/quiet-surfaces/dashboard-light-before-after.jpg` and `docs/snapshots/relay8b/quiet-surfaces/dashboard-dark-before-after.jpg`. In the matched dashboard crop, measured mean pixel saturation fell **0.1007 → 0.0560** (−44%) in light mode and **0.3371 → 0.2276** (−32%) in dark mode; 90th-percentile saturation fell **0.2179 → 0.1143** light and **0.6484 → 0.4915** dark. The remaining high-saturation pixels are the meaningful state pills, symbols, connectors and actions rather than page-sized decoration.
- Final narrow render matrix: `/tmp/relay8b-polish-r820-final/` (dashboard, charge, insights, sleep, general, flow strip and popover, light/dark, default/accessibility-5), exit 0, helper writes attempted **0**.
- The first corrected gate exposed two light Power Flow title contrast failures (**4.43/4.46:1**) because the harness still modelled the old 0.08 adapter endpoint while production had become quieter. The contrast model now exposes both real gradient endpoints and chooses the worst endpoint for node ink; final minimums are light flow-node title **4.53:1** and idle text **4.65:1** (dark title **4.52:1**, idle **5.98:1**).
- New `quietSurfaceRegression` pins the restrained token strengths, requires production surfaces to use the shared tokens, blocks the old saturated literals (including solid shadowed mode chips), requires the empty-state hairline and requires the contrast model to use the same endpoint values the view draws.
- `scripts/check-headless.sh`: exit 0; **1,105,629 checks, 0 failures**, production compile typecheck passed.
- `scripts/check-native.sh`: not run (opens windows), per the relay rules.

### R8-21 — Add Widget and scaled menu faces carry accessibility text through the native menu boundary

The R8-17 enabled-control result was true but too narrow. The dashboard usually shows Add Widget disabled because every widget is already visible, and that disabled native face stayed small at accessibility-5 while Edit Layout grew. Moving the control to the shared scaled-menu abstraction was not sufficient by itself: the first replacement still rendered frozen because `ScaledMenuFace` read `dynamicTypeSize` inside SwiftUI's native `Menu` label hosting boundary, where that environment value does not reliably arrive. The fix captures the text size in `ScaledMenuButton`/`ScaledMenuPicker` before crossing that boundary and passes it explicitly into the face, so the same implementation now scales both enabled and disabled faces. Add Widget uses the shared control with its leading plus symbol, and the scaled-control scanner now catches trailing-closure `Menu {` constructors as well as `Menu(`.

Evidence and verification:

- Regression first: broadening the scanner produced exactly **1** failure — `WidgetsCore.swift:126 raw Menu` — out of **1,105,630 checks** before the production fix.
- The first naive extraction still rendered the enabled and disabled faces frozen at accessibility-5; after the explicit Dynamic Type capture, the disabled dashboard face visibly grows from the small native menu size to the same nominal **13 pt → 21.45 pt** scale as Edit Layout. Durable before/after evidence: `docs/snapshots/relay8b/add-widget-scale/disabled-before-after.jpg`.
- Enabled-menu evidence is durable in `docs/snapshots/relay8b/add-widget-scale/enabled-a11y-language-theme.jpg`: English and Portuguese, light and dark, all keep the longer `Adicionar widget` label on one readable scaled line beside Edit Layout. The focused `addmenu` renderer mode hides one fixture widget specifically so this enabled state is reviewable; ordinary narrow renders continue to cover the disabled state. All focused renders reported helper writes attempted **0**.
- The regression now requires the explicit captured-size handoff, symbol-capable scaled menu buttons, dashboard use of `ScaledMenuButton`, and scanner self-tests for trailing-closure menus.
- `scripts/check-headless.sh`: exit 0; **1,105,634 checks, 0 failures**, production compile typecheck passed.
- `scripts/check-native.sh`: not run (opens windows), per the relay rules.

### R8-22 — Dashboard Time uses a real measured estimate

The hero Time tile previously depended on macOS's directional time estimate. That estimate is often absent while plugged in or holding at the limit, so the dashboard showed **On power / No time estimate** even though ChargeGarden already had the measured capacity, voltage, charge power and machine consumption needed for a useful answer. The tile now calculates its own estimate from those measurements:

- while charging below the configured limit, it shows time **to the configured limit** from current charge power rather than macOS's target-blind time-to-full estimate;
- while actually on battery (including a plugged-in battery-supplement state), it shows time remaining from current measured consumption;
- while plugged in and holding/idle, it shows the current battery-only runtime explicitly labelled **if unplugged**, because there is no real countdown while the adapter is carrying the Mac;
- when capacity, voltage or usable power is unavailable, it still falls back to the honest macOS/readout state instead of inventing a number.

Evidence and verification:

- Regression coverage pins exact calculations: a 60 Wh fixture battery charging from 70% to an 80% limit at 30 W gives **12 minutes**; holding 80% with 15 W machine consumption gives **192 minutes** as a battery-only runtime; being at 60% while discharging at 10 W gives **216 minutes**; missing consumption returns no estimate.
- Durable visual evidence: `docs/snapshots/relay8b/time-estimate/dashboard-time-matrix.jpg`. The fixture dashboard now shows **2h 13m / if unplugged** instead of **On power / No time estimate** in English; Portuguese, light/dark and accessibility-5 renders keep the longer copy inside the tile. All focused renders reported helper writes attempted **0**.
- `scripts/check-headless.sh`: exit 0; **1,105,638 checks, 0 failures**, production compile typecheck passed.
- `scripts/check-native.sh`: not run (opens windows), per the relay rules.
- Scope note: this fixes the visible Time calculation and its presentation. It does not change the lower-level `SystemLoad`/adapter power-channel semantics or rewrite already-recorded telemetry history.

### R8-23 — Adapter volts/amps are live measurements, not the charger contract

The Power Adapter card mixed two different quantities: `AdapterDetails.Current`/`AdapterVoltage` are the negotiated contract ceiling, while `PowerTelemetryData.SystemPowerIn` is the live draw. On this Mac the card could therefore show something like **20 V × 3.4 A = 68 W** beside a live **13.6 W** power reading. The live evidence was unambiguous: macOS reported contract **20,000 mV / 3,400 mA / 68 W** but live input **20,069 mV / 679 mA / 13,636 mW**; the live pair multiplies to **13.627 W**, matching the reported 13.636 W within telemetry rounding. The parser now reads live voltage/current from `SystemVoltageIn`/`SystemCurrentIn`, keeps `AdapterDetails.Watts` only as Rated Power/contract evidence, and can derive adapter power from measured volts × amps when the direct power key is absent. Contract ceilings no longer pose as live measurements; if live telemetry is absent the rows dash rather than inventing zeros or repeating the ceiling.

Evidence and verification:

- Regression coverage pins the exact live fixture above: before the fix the same parsed dictionary produced **20.0 V / 3.4 A**; after it produces **20.069 V / 0.679 A / 13.636 W**, with volts × amps within **0.02 W** of the reported power. A contract-only dictionary now yields no live volts/amps while retaining the **68 W** rated maximum.
- Durable visual evidence: `docs/snapshots/relay8b/adapter-live-before/light-dashboard.png` showed the inconsistent fixture at **1.74 A / 20.00 V / 25.6 W**; `docs/snapshots/relay8b/adapter-live-after/light-dashboard.png` shows the coherent **1.28 A / 20.00 V / 25.6 W** (**20 × 1.28 = 25.6**). Both focused offscreen renders reported helper writes attempted **0**.
- `scripts/check-headless.sh`: exit 0; **1,105,644 checks, 0 failures**, production compile typecheck passed.
- `scripts/check-native.sh`: not run (opens windows), per the relay rules.

### R8-24 — Battery Level chart uses the same measured time estimate as the hero

R8-22 fixed the hero Time tile, but the Battery Level chart still used only macOS's directional estimate. In the common plugged-in/holding state macOS reports no countdown, so one screen simultaneously showed **2h 13m if unplugged** in the hero and **Plugged in, not charging — no time estimate** under the chart. The Level chart now uses the same measured `BatteryTimeCalculation` as the hero when the readout is live: charging copy names the configured target, on-battery copy says time remaining, and plugged-idle copy explicitly says **Battery runtime if unplugged**. Stale, paused or failed reads do not present an old calculation as current; they keep the existing freshness-aware OS-estimate fallback and its explicit reasons. English and European Portuguese copy are covered.

Evidence and verification:

- Regression coverage pins all three measured copy kinds, proves a non-live readout falls back instead of showing a stale measured value, and proves the Level card text is **Time Remaining: 2h 20m** in a fixture where macOS reports no estimate. Graph equality now invalidates the Level card when watt movement changes its rounded measured estimate, while watt jitter that leaves the rounded copy unchanged still avoids a redraw.
- Durable visual evidence: `docs/snapshots/relay8b/chart-time-before/light-dashboard.png` shows the old contradictory chart caption; `docs/snapshots/relay8b/chart-time-after/` contains focused paired Time-tile/Level-card renders in light/dark, English/Portuguese and default/accessibility-5 text. The after renders show **2h 13m if unplugged** in the Time tile and **Battery runtime if unplugged: 2h 13m** under the chart (Portuguese: `Autonomia da bateria se desligada da corrente: 2h 13m`). The focused renderer reported helper writes attempted **0**.
- `scripts/check-headless.sh`: exit 0; **1,105,650 checks, 0 failures**, production compile typecheck passed.
- `scripts/build-app.sh`: exit 0; built `build/ChargeGarden.app` with successful English and Portuguese App Intents metadata export and a replaced existing signature.
- `scripts/check-native.sh`: not run (opens windows), per the relay rules.
