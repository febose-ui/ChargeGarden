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
