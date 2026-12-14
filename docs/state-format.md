# ChargeGarden `state.json` format and compatibility rules

The app state lives at `~/Library/Application Support/ChargeGarden/state.json`. The current writer emits pretty-printed, sorted JSON with these root keys:

- `schemaVersion`: integer schema marker. Version 1 is the current schema.
- `preferences`: the current `Preferences` object.
- `schedules`: an array of `ScheduledTask` objects.
- `history`: an array of `TaskHistory` objects.

## Version and unknown-data contract

Persistence is deliberately tolerant because a user may downgrade, upgrade, or restore a file written by another build:

- A newer integer `schemaVersion` is preserved instead of downgraded. Missing, older, malformed, or non-integral markers are tolerated and normalized to 1 on rewrite.
- Unknown root and preference keys round-trip byte-for-byte. Repo-obsolete preference keys also round-trip for downgrade compatibility, except `urlActionAllowlist`, which is intentionally retired because it encoded a security-sensitive confirmation bypass.
- A known preference with an incompatible future or foreign value shape falls back locally to its default. The original value is written back while the user has not replaced that preference; an explicit replacement wins.
- Unknown fields inside readable schedule/history rows round-trip. Duplicate row identifiers are tracked by identity plus occurrence order so their unknown fields do not merge.
- Rows that cannot be decoded because of a future enum case or incompatible shape are hidden from the active model but preserved as complete rows and reinserted at their original indexes.
- A future provenance enum in `TaskHistory.titleOrigin` does not hide an otherwise readable history row; the provenance value is preserved as unknown row data.
- If an entire `preferences`, `schedules`, or `history` container has an incompatible shape, the model uses safe empty/default data. While unchanged, the original container round-trips in place. If the user edits that section, the current edit becomes live and the original JSON moves to `chargegardenPreservedContainers` rather than disappearing.

## Legacy migrations

Migration is field-by-field. No file is rejected merely because a key is absent, obsolete, wrongly typed, or from an older release. The regression matrix pins all 12 unique historical preference signatures in repository history. Covered migrations include:

- menu visibility booleans to `menuItems`;
- widget visibility booleans to `hiddenWidgets`;
- opt-in `menuItemIcons` to `hiddenItemIcons`;
- `popoverPreset` or dashboard mirroring to `popoverWidgets`;
- insertion of `healthGauge` beside `health` in older widget orders;
- files predating `onboardingCompleted` count onboarding as complete;
- `ios` icon style to `battery` and the retired pause/top-up right-click actions to current actions;
- legacy history rows without `titleOrigin` remain valid and do not gain invented provenance.

Migration is idempotent. Reset Settings is the deliberate exception to preservation for preference data: it clears unknown, legacy, and incompatible preference preservation, after writing the normal byte-for-byte `.before-reset` backup. Schedules, history, root metadata, and helper-owned battery settings are not reset.

## Damage recovery and write durability

Unreadable JSON is never treated as a readable document. Before an ordinary save replaces it, the exact original bytes (including a zero-length file) are written beside it as `<name>.corrupt-<timestamp>-<id>`. If that keep-aside copy cannot be written, the save fails and the original is left untouched. Once the sidecar exists, valid current state may be written.

Every state write uses a unique same-directory temporary file, preserves the destination POSIX mode (or the damaged file's mode for a sidecar), fsyncs the file, atomically renames it over the destination, fsyncs the containing directory, and removes temporary files. Sidecars and live state therefore do not become more permissive than the file they replace.
