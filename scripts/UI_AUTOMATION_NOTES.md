# ChargeGarden interactive UI automation (notes)

These are **reusable scripts for the interactive checks that offscreen snapshots cannot
cover**: hover, drag-to-reorder, press-and-hold edit mode, and the status-bar popover.
They read the live accessibility (AX) tree via AppleScript/System Events and synthesize
real mouse gestures via CoreGraphics events (JavaScript for Automation). Screenshots
are optional and best-effort.

**Safety:** the scripts only read UI state and move/click the pointer. They never change
charging settings, never write to the helper, never install anything, never call `sudo`,
and never ask for or print a password. The only app-visible "actions" are: opening the
popover through the documented read-only URL `chargegarden://popover?state=open`, and
clicking UI buttons you explicitly target (e.g. `Edit layout`, `Done`). Screenshots are
written **only** under the approved temp dir:

```
/private/var/folders/k_/0_3mb7ts7g31838dcl5gz80m0000gn/T/opencode/chargegarden-ui/
```

These scripts were **written and syntax-checked only**. They have **not** been run against
the live app by the author; the lead runs them. `osacompile -o /dev/null`-style compilation
and `bash -n` were used to validate syntax without interacting with ChargeGarden.

## Files

| File | Role |
|---|---|
| `scripts/ui-automation.applescript` | AX queries + button clicks. Every subcommand returns one leading `STATUS|message` line; `tree`/`find` may append `ROW|...` lines. |
| `scripts/ui-automation.sh` | Runner: permission preflight, mouse-gesture dispatch, result interpretation, screenshots. |
| `scripts/UI_AUTOMATION_NOTES.md` | This document. |

## Permissions and the exact "requires / exits" contract

| Permission | Needed by | Granted to | If unavailable |
|---|---|---|---|
| **Accessibility** | all checks: reading the AX tree (`System Events`) **and** posting mouse events (`CGEventPost`) | `osascript` (i.e. the Terminal/agent process running the script) under System Settings → Privacy & Security → Accessibility | AppleScript `probe` returns `BLOCKED`; every check exits **2 (BLOCKED)** before touching the app. |
| **Screen Recording** | `shot`, and the `SCREENSHOT|...` evidence lines in other checks | same process under System Settings → Privacy & Security → Screen & System Audio Recording | `probe` reports `BLOCKED` for screen recording; screenshot evidence is omitted. Checks that do not need a screenshot can still **PASS** with exit 0. |

The lead historically has had neither permission. Scripts are written so a missing
permission is reported with the specific blocked capability — they do **not** hang,
fall back to a fake pass, or produce a false green result. Every System Events / JXA
call is wrapped in an alarm (`perl alarm` + `exec`) so a stuck accessibility call
times out instead of hanging.

Never paste or request a password; never use `sudo`. Grant the two permissions in
System Settings, then rerun.

## Exit codes (uniform across all commands)

| Code | Status | Meaning |
|---|---|---|
| 0 | `PASS` | Interaction was performed and the expected result was observed (AX-verified where possible). |
| 1 | `FAIL` | Interaction was performed but the expected result was **not** observed. This is a real regression signal, not a permission problem. |
| 2 | `BLOCKED` | Required macOS permission is missing, or mouse events could not be posted. Nothing was concluded about the app. |
| 3 | `PRECOND` | App not running, view not open, element not found, or bad arguments — fix the setup and rerun. |
| 4 | `INCONCLUSIVE` | Action was sent but there was no reliable observable signal to confirm it. |

Every command prints a final line `RESULT: <STATUS> | <message>`. `probe` also prints
two explicit permission lines. The lead should treat only `PASS` as evidence and should
log `RESULT` lines (with timestamps and the raw screenshots) in `docs/LIVE_TESTS.md`.

## Prerequisites for the lead (before running)

- ChargeGarden is running (`pgrep -x ChargeGarden`); installed at `~/Applications/ChargeGarden.app`.
- The **Dashboard window is open and visible on screen** for `hover` and `drag`
  (open it from the menu-bar icon → *Dashboard*, or the gear in the popover). The
  High Usage Apps / Energy widget must be present for `hover`; at least two widgets
  must be present for `drag`.
- The target window must be on-screen and not covered by another window; AX geometry
  and screen coordinates are only meaningful for visible UI.
- Move the pointer away from the Energy widget before starting a manual check — the
  `hover` command already parks it at a neutral corner first.
- Set `SHOT=1` to save a screenshot with each check (requires Screen Recording):

  ```sh
  SHOT=1 scripts/ui-automation.sh hover
  ```

## Commands

### `probe`
Reports Accessibility and Screen Recording status using two independent probes:
- Accessibility: System Events can read the process list (`osascript` authorized?).
- Screen Recording: `screencapture` to the temp dir, then width/height/file-size sanity
  check. A missing permission usually yields a tiny/blank PNG; that is reported as
  `BLOCKED` with a note that a locked/blank screen can look the same. **Eyeball the PNG
  to be sure.**

Exit 0 only if both are available; exit 2 if either is blocked. This is the first
command to run in a fresh session.

### `popover`
Opens the popover through the read-only URL `chargegarden://popover?state=open` (no
settings change, no confirmation dialog), waits, then checks via AX for the popover's
distinctive elements (the bottom-edge *“Press and hold to edit the popover”* help and
the gear button help *“Open Dashboard and Settings”*).

- `PASS` = popover opened and AX-verified. `FAIL` = URL sent but no popover in AX tree.
- `BLOCKED` = no Accessibility. `PRECOND` = app not running.

### `hover`
1. Parks the pointer at a neutral corner.
2. Counts AX buttons named exactly `Quit` (the Energy-row Quit button only exists while
   a row is hovered).
3. Finds an Energy row's level bar (AX label ending in *“energy impact”*, or the
   *“Apps Using Significant Energy”* card as fallback), moves the pointer over it with
   a real `kCGEventMouseMoved`.
4. Re-counts `Quit` buttons.
5. `PASS` if the count increased; `FAIL` if it did not.

- Requires Accessibility (AX read + mouse move) and a visible Dashboard with the Energy
  widget and at least one quit-capable app row.
- Inconclusive if no energy row is exposed in AX (widget hidden or no qualifying app).

### `drag [dashboard|popover]` (default `dashboard`)
1. Ensures the target view is open and in edit mode (clicks `Edit layout` for the
   dashboard, or `Edit popover` for the popover — both are safe UI-only clicks).
2. Builds a positional signature of widgets from the *“Drag to reorder”* handles and
   the text just below each one (the card title).
3. Synthesizes a real drag: left mouse down on handle 1 → ~24 interpolated drag events →
   left mouse up on handle 2.
4. Rebuilds the signature. `PASS` if it changed, `FAIL` if unchanged.

- Requires Accessibility, a visible view with ≥2 widgets, and the widget order being
  reflected in the AX tree.
- The signature is a best-effort identity heuristic. A `FAIL` with an unchanged signature
  should be confirmed with `SHOT=1` before being called a regression.
- `PRECOND` if there are no drag handles (edit mode not entered or view not open).

### `hold`
1. Opens the popover (read-only URL) and makes sure it is **not** already in edit mode
   (clicks `Done` to exit if needed).
2. Finds the popover's bottom-edge grabber (AX help *“Press and hold to edit the
   popover”*, or the bottom-most `Edit popover` button as fallback).
3. Presses and holds the left mouse button for 0.9 s (the app's threshold is 0.6 s),
   then releases.
4. `PASS` if edit mode is now on (`Add Widgets` card / `Done` button present in AX);
   `FAIL` if not.

- This is the check that offscreen snapshots cannot cover — it validates the long-press
  gesture itself, not just the resulting view.
- Requires Accessibility and an open popover.

### `shot [label]`
Saves one full-screen PNG to the temp dir and prints its path. `PASS`/`BLOCKED` only;
no app interaction. A blank/black image means Screen Recording is missing.

### `tree [max]` and `find <needle>` (diagnostics)
`tree` dumps up to `max` (default 400) AX rows as `role | name | description | help |
(x,y) | WxH`. `find` filters by name/description/help/value. Use these when a check
returns `PRECOND` to discover the exact labels/roles/geometry SwiftUI exposes on this
macOS version, then adjust the runner's coordinates if needed. These are read-only.

### `all`
Runs `probe`, `popover`, `hold`, `hover`, `drag` in sequence (each in its own subshell)
and exits with the worst code. Convenient for a full pass once the prerequisites above
are in place; individual commands are preferred when diagnosing a single failure.

## Interpreting results / what remains impossible without permissions

- **Without Accessibility:** none of the four interactions can be performed or verified.
  Hover, drag, hold, popover-AX-verification, and every AX-based screenshot cue will
  exit `2 BLOCKED`. There is no non-Accessibility path on macOS for synthesizing hover
  or drag gestures, so these remain **impossible** until permission is granted to the
  process running `osascript`.
- **Without Screen Recording:** the interactions still run (they only need Accessibility),
  but no visual evidence is captured; `probe` reports the block and screenshot lines are
  omitted. Visual confirmation of animation/press feedback is then unavailable.
- **With both permissions but a covered/minimized/other-Space window:** AX geometry may
  exist while screen coordinates point at the wrong window. Bring the Dashboard/popover
  frontmost before running.
- **SwiftUI AX exposure varies by macOS version:** level-bar labels, `.help()`-derived
  help strings, and button roles are what the scripts key on. Use `tree`/`find` to confirm
  them; if they differ, update the AppleScript match strings rather than treating a
  `PRECOND` as an app bug.
- **Screen-locked or blank display:** the Screen Recording probe can look blocked; the
  notes above plus a manual screenshot check distinguish the two.

The lead owns `docs/LIVE_TESTS.md`; these notes deliberately do not modify it. Log each
`RESULT:` line, the timestamp, and any screenshot paths there.
