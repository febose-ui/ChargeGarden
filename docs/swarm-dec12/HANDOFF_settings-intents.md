# SW07 settings-intents handoff

- Lane: settings-intents — Settings, App Intents, URL actions and helper-missing flows
- Branch: relay9/chargegarden-settings-intents-seq-dec12
- Lane base commit: 182f4b3 (integration tip inherited from the harness lane)
- Start time: 2026-12-12 20:45:42
- Host load at start: 20:45  up 1 day,  8:10, 1 user, load averages: 15.40 36.15 38.09
- Scope: NativeApp/Settings*.swift, Intents.swift, ChargeActionAvailability.swift, FeatureDirectory.swift, HelperRemoval.swift, URLActionGate.swift, DaemonErrors.swift, Snapshots.swift, App.swift intent/settings wiring, and new NativeApp/ChecksSwarmSettings*.swift / headless harness checks required by the lane.
- Carry-over disposition: the interrupted harness renderer split was reconstructed first as commit be8e6a9; the regenerated NativeApp/Resources/batt binary was restored and not committed because no backend source changed. The renderer cold-cache race was then fixed in 09eaffe with concurrent validation. Harness leftovers not owned by this lane are recorded here only when they affect verification.

## Items

### SW07-1 — strict hostile-input validation for automation URLs

- Evidence before: the new table-driven regression failed 14 of 1,115,511 headless checks, accepting path/userinfo/port/fragment variants, target parameters on targetless actions, duplicate `name`/`target` keys, unknown keys such as `admin`/`confirm`, and percent-encoded spellings (`/tmp/swarm-settings-intents-logs/url-hostile-before.log`).
- Change: `AutomationRequest(url:)` now accepts only the canonical `chargegarden://action` shape with no path, userinfo, port or fragment; exactly one unescaped non-empty `name`; an exactly-once numeric 20...100 `target` only for actions that need one; and no unknown, repeated, empty or percent-encoded query parameters. Generated URLs for every `CareAction` still round-trip and every state-changing action remains confirmation-gated in `URLActionGate`.
- Evidence after: `scripts/check-headless.sh` exit 0, 1,115,511 checks / 0 failures, production compile passed (`/tmp/swarm-settings-intents-logs/url-hostile-after.log`, load averages about 11-25 during the run).
- Files: `NativeApp/Core.swift`, `NativeApp/ChecksSwarmSettings.swift`, `scripts/headless-checks/Harness.swift`.

### SW07-2 — forward-compatible settings persistence

- Evidence before: the regression failed exactly once in 1,115,512 headless checks: a state file containing one valid schedule/history beside future enum cases and wrongly typed values made the entire file unreadable (`/tmp/swarm-settings-intents-logs/settings-forward-before.log`). A diagnostic rerun identified the synthesized decoder's missing-key failure after the first incomplete sanitizing attempt (`settings-forward-debug.log`).
- Change: `StateStore.load()` now validates each current preference value against the current schema and resets only incompatible known keys to defaults; unknown future keys remain ignored and are not written back. Schedule rows decode individually, so future actions/repeat rules or malformed rows drop without sacrificing valid schedules. History rows also decode individually, with an unknown future `titleOrigin` removed so the readable user-visible entry survives.
- Evidence after: `scripts/check-headless.sh` exit 0, 1,115,519 checks / 0 failures, production compile passed (`/tmp/swarm-settings-intents-logs/settings-forward-after3.log`, load averages about 24-28 during the run). Disposable state files only.
- Files: `NativeApp/StateStore.swift`, `NativeApp/ChecksSwarmSettings.swift`, `scripts/headless-checks/Harness.swift`.
- Cross-lane note: `StateStore.swift` is outside the lane's original ownership list, but this is the settings persistence/migration goal itself; the change is confined to load-time sanitising.

### SW07-3 — App Intent execution validation and unsupported power policies

- Evidence before: new headless checks invoked the real App Intent `perform()` entry points with an injected model/helper. Positive Set Charge Limit, helper-missing Top Up/MagSafe and no-battery battery-action checks already passed, but unsupported Low/High Power policy shortcuts did not throw and did write `/garden/power`: 3 failures in 1,115,528 checks (`/tmp/swarm-settings-intents-logs/intents-before2.log`).
- Change: `applyEnergyPolicy` now performs the same support validation as the individual power-mode actions before any helper write: Low Power distinguishes unknown support from affirmative unsupported hardware; High Power rejects affirmative unsupported hardware while preserving the older-helper explicit-false rule.
- Evidence after: `scripts/check-headless.sh` exit 0, 1,115,528 checks / 0 failures, production compile passed (`/tmp/swarm-settings-intents-logs/intents-after.log`). The checks prove a real `SetChargeLimitIntent` sends target 65, helper-missing intents throw the localized helper error, no-battery mutation is rejected before a write, and unsupported power policies make no `/garden/power` write.
- Files: `NativeApp/ModelEnergy.swift`, `NativeApp/Intents.swift` coverage target, `NativeApp/ChecksSwarmSettings.swift`, `scripts/headless-checks/Harness.swift`.
- Cross-lane note: `NativeApp/Model.swift` gained a SELF_TEST-only `sharedOverride` seam so headless checks call the production App Intent entry points rather than duplicating them; production still uses the same lazy singleton and the override is compiled out.

### SW07-4 — destructive schedule deletion requires confirmation

- Evidence before: schedule rows called `model.deleteSchedule` directly from the trash button and the new structural regression failed 5/1,115,533 checks (`/tmp/swarm-settings-intents-logs/settings-confirm-before.log`).
- Change: the trash button now stores the row as a pending destructive action and opens a localized confirmation alert; only the alert's destructive Delete button calls `model.deleteSchedule` for that confirmed row. English and Portuguese copy explain that deletion cannot be undone.
- Evidence after: `scripts/check-headless.sh` exit 0, 1,115,533 checks / 0 failures, production compile passed (`/tmp/swarm-settings-intents-logs/settings-confirm-after2.log`).
- Files: `NativeApp/SettingsViews.swift`, `NativeApp/AppTextCopySettings.swift`, `NativeApp/AppTextCopyCommon.swift`, `NativeApp/AppTextPortuguese.swift`, `NativeApp/ChecksSwarmSettings.swift`.
- Cross-lane note: copy files are outside the lane's original ownership list; the change is limited to three localized strings required by the destructive-action goal.

### SW07-5 — helper-missing and typed daemon-error rendering evidence

- Audit result: the inherited headless `helperMissingRegression`, `hardwareStateRegression` and `daemonTypedErrorChecks` already covered the copy contract: a missing helper says the limit is paused/not enforced and names the helper as the next step; affirmative unsupported firmware and no-battery hardware are distinct permanent states; typed daemon errors map to localized explanations without installing anything. No new copy defect was found in this pass.
- Rendering evidence: `scripts/render-offscreen.sh ... chargestates` exit 0 with helper writes attempted 0 (`/tmp/swarm-settings-intents-logs/render-chargestates.log`, load averages about 6-8 during the render). Sixteen PNGs are committed under `docs/snapshots/swarm-dec12/settings-intents/`: light/dark × English/Portuguese contact sheets for normal/accessibility-size popover and hero charge control, plus light/dark × English/Portuguese typed-daemon-error dashboard renders. Visual review confirmed the typed daemon error footer explains the retryable battery-temperature read failure and the contact sheets include helper-missing, unsupported-firmware, no-battery, stale-telemetry and typed-error rows.
- Files: `docs/snapshots/swarm-dec12/settings-intents/*.png` only; no production change was needed.

### SW07-6 — settings search now reaches exact controls

- Evidence before: the new coverage contract failed 47/1,115,580 checks because 38 exact settings had no catalog entries and exact English/Portuguese queries such as “Reduce Transparency”, “Restore Settings”, “Include Background Processes” and “Cor de destaque” could not reach their controls (`/tmp/swarm-settings-intents-logs/search-coverage-before.log`).
- Change: `SettingsSearchCatalog` now includes exact entries for charge safety, MagSafe LED, energy thresholds/background processes, power-widget visibility, sleep and clamshell controls, menu-bar behavior, popover behavior, accessibility/appearance, units, backup/restore, helper setup, onboarding and reset. The corresponding controls carry stable `.settingsSearchAnchor` identities, and advanced sleep results expand their disclosure group before the exact jump. `SettingsSearchEntry` also supports an explicit anchor alias so future broad/specific rows cannot duplicate SwiftUI identities accidentally.
- Evidence after: `scripts/check-headless.sh` exit 0, 1,115,741 checks / 0 failures, production compile passed (`/tmp/swarm-settings-intents-logs/search-coverage-after2.log`).
- Files: `NativeApp/SettingsSearch.swift`, `NativeApp/SettingsCharge.swift`, `NativeApp/SettingsEnergy.swift`, `NativeApp/SettingsGeneral.swift`, `NativeApp/ChecksSwarmSettings.swift`, `scripts/headless-checks/Harness.swift`, `scripts/headless-checks/HarnessLocalisation.swift`.

### SW07-7 — restoring settings is confirmation-gated

- Evidence before: Restore Settings chose a JSON file and immediately replaced live preferences, schedules and task history; the corrected regression failed 2/1,115,743 checks (`/tmp/swarm-settings-intents-logs/restore-confirm-before2.log`).
- Change: file selection now only stores a pending URL. A localized confirmation explains that the selected file replaces current preferences, schedules and history and that a `state.json.before-restore` copy is saved first; only the destructive Restore button calls the replacement path.
- Evidence after: `scripts/check-headless.sh` exit 0, 1,115,743 checks / 0 failures, production compile passed (`/tmp/swarm-settings-intents-logs/restore-confirm-after.log`).
- Files: `NativeApp/ModelReadout.swift` (small cross-lane settings-restore split), `NativeApp/SettingsGeneral.swift`, `NativeApp/AppTextCopySettings.swift`, `NativeApp/AppTextCopyCommon.swift`, `NativeApp/AppTextPortuguese.swift`, `NativeApp/ChecksSwarmSettings.swift`.
- Cross-lane note: this required three copy strings and a small model readout refactor; both are limited to the settings-restore flow owned by this lane's destructive-action goal.

### SW07-8 — final lane audit and full gate

- Additional audit result: after SW07-1 through SW07-7, the remaining settings-search keyboard contract, exact-control jump audit, VoiceOver label audit, reset/helper/history confirmations, settings migration/corruption recovery, helper-missing wording and typed daemon-error mapping were already covered by inherited or newly added deterministic checks. I did not find another reproducible lane defect worth changing without cosmetic churn.
- Final full gate command: `scripts/gate-all.sh` on the committed final tree, started 2026-12-12 21:43:08 with load averages `3.68 4.09 6.67` and finished 2026-12-12 21:45:36 with load averages `5.49 5.22 6.76` (`/tmp/swarm-settings-intents-logs/final-gate-all.log`).
- Final results, all PASS:
  - headless: 1,115,743 harness checks, 0 failures; production compile typecheck passed.
  - backend: 242 passing test results, 0 failing; 9 passing package results, 0 failing.
  - website: 28 content/localisation/accessibility + 6 asset + 8 HTTP checks; page weights 64,290/66,166 bytes, under the 70,000-byte budget.
  - bench: 51 benchmark measurements within 51 budgets.
  - build-app: exit 0 and app bundle built inside this worktree.
- `scripts/build-backend.sh` regenerated `NativeApp/Resources/batt` as expected; because no backend source changed, the binary was restored with `git checkout -- NativeApp/Resources/batt` after the gate and was not committed. `git status --short` was empty before this handoff update.
- `scripts/check-native.sh` was not run, as required. No hardware write, SMC write, helper installation, installed-app replacement, charging behavior, reboot/lid behavior or MagSafe hardware behavior is claimed. All verification was headless, offscreen or a local build in this worktree.

## Notes for the integrator

- Branch commits after the inherited harness lane, newest first: `d7e79db` restore-settings confirmation, `75aa4cc` exact settings-search coverage, `cd8acc0` helper/daemon render evidence, `154664d` schedule deletion confirmation, `2cdf5ac` unsupported power-policy intent validation, `2676b9f` forward-compatible settings migration, `80ce64c` strict automation URL parsing, `8ddab93` benchmark CPU-time hardening, `267b368` lane handoff start, `09eaffe` renderer cache serialization, `be8e6a9` interrupted renderer reconstruction.
- Small cross-lane/source-adjacent changes to expect in the merge: `Core.swift` URL parsing; `StateStore.swift` load sanitising; `ModelEnergy.swift` power-policy validation plus a SELF_TEST-only model override seam in `Model.swift`; `ModelReadout.swift` restore-file split; localized copy files for destructive confirmations; scripts/harness registration and renderer hardening. Each is narrow and documented in its item above.
- `docs/snapshots/swarm-dec12/settings-intents/` adds 16 PNGs (about 27 MB) of localized helper-missing/unsupported/no-battery/stale-telemetry/daemon-error evidence. They are documentation artifacts only.
- No regenerated `NativeApp/Resources/batt` is included. Rebuild it once centrally if backend inputs change during integration.
- No branch push or PR was made.

STATUS: DONE
