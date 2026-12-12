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

