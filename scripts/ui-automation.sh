#!/bin/bash
# scripts/ui-automation.sh — reusable interactive UI checks for ChargeGarden.
#
# These checks cover what offscreen snapshots cannot: hover, drag-to-reorder,
# press-and-hold edit mode, and the status-bar popover. They use System Events
# (AppleScript) for the accessibility tree and CoreGraphics mouse events (JXA)
# for real hover/drag/hold gestures. Screenshots are opt-in (SHOT=1).
#
# Usage:
#   scripts/ui-automation.sh <command> [args]
#   SHOT=1 scripts/ui-automation.sh hover        # also save a screenshot to the temp dir
#
# Commands:
#   probe                  report Accessibility + Screen Recording permission status
#   popover                open popover via chargegarden://popover?state=open, verify via AX
#   hover                  hover an Energy row, verify the "Quit" button appears
#   drag [dashboard|popover]  drag widget 1 onto widget 2, verify order changed
#   hold                   press-and-hold popover bottom edge, verify edit mode
#   shot [label]           save a screenshot to the approved temp dir and print its path
#   tree [max]             dump ChargeGarden's AX tree (diagnostic)
#   find <needle>          AX search by name/description/help/value (diagnostic)
#   all                    run probe, popover, hold, hover, drag in sequence
#
# Exit codes (all commands):
#   0 PASS  1 FAIL  2 BLOCKED (permission)  3 PRECOND (app/view missing or bad args)
#   4 INCONCLUSIVE (action sent, no reliable signal)
#
# The lead runs these. This script never changes charging settings, never uses
# sudo, never asks for a password, and never activates the App Store or a helper.

set -u

HERE="$(cd "$(dirname "$0")" && pwd)"
APPLESCRIPT="$HERE/ui-automation.applescript"
BUNDLE="local.chargegarden.app"
TMPBASE="/private/var/folders/k_/0_3mb7ts7g31838dcl5gz80m0000gn/T/opencode"
TMP="$TMPBASE/chargegarden-ui"
mkdir -p "$TMP" 2>/dev/null || true

# ---------------------------------------------------------------------------
# Result protocol and exit codes
# ---------------------------------------------------------------------------
finish() {
  local status="$1"; shift
  printf 'RESULT: %s | %s\n' "$status" "$*"
  case "$status" in
    PASS) exit 0;;
    FAIL) exit 1;;
    BLOCKED) exit 2;;
    PRECOND) exit 3;;
    INCONCLUSIVE) exit 4;;
    *) exit 3;;
  esac
}

token_of() { printf '%s\n' "$1" | head -1 | cut -d'|' -f1; }
value_of() { printf '%s\n' "$1" | head -1 | cut -d'|' -f2-; }

# Run a command with an alarm so a stuck System Events call cannot hang the lead.
timeout_run() {
  local secs="$1"; shift
  /usr/bin/perl -e 'alarm shift @ARGV; exec @ARGV' "$secs" "$@"
}

# ---------------------------------------------------------------------------
# AppleScript bridge
# ---------------------------------------------------------------------------
as() {
  timeout_run 30 /usr/bin/osascript "$APPLESCRIPT" "$@" 2>&1
}

check_ax_or_finish() {
  local p; p=$(as probe)
  if [ "$(token_of "$p")" = "BLOCKED" ]; then
    finish BLOCKED "$(value_of "$p")"
  fi
}

require_app() {
  if ! /usr/bin/pgrep -x ChargeGarden >/dev/null 2>&1; then
    finish PRECOND "ChargeGarden is not running — launch it (open -g ~/Applications/ChargeGarden.app) and rerun"
  fi
}

# ---------------------------------------------------------------------------
# CoreGraphics mouse gestures via JavaScript for Automation.
# Posting mouse events requires the same Accessibility permission as System Events.
# ---------------------------------------------------------------------------
jxa_mouse() {
  local mode="$1" x="$2" y="$3" tx="${4:-0}" ty="${5:-0}"
  timeout_run 25 /usr/bin/osascript -l JavaScript - "$mode" "$x" "$y" "$tx" "$ty" <<'JXA'
function run(argv) {
    var mode = argv[0], x = parseFloat(argv[1]), y = parseFloat(argv[2]);
    var tx = parseFloat(argv[3]), ty = parseFloat(argv[4]);
    ObjC.import('CoreGraphics');
    ObjC.import('Foundation');
    function nap(sec) { $.NSThread.sleepForTimeInterval(sec); }
    // kCGEventSourceStateHIDSystemState = 1; kCGHIDEventTap = 0
    var src = $.CGEventSourceCreate(1);
    function post(type, px, py) {
        var ev = $.CGEventCreateMouseEvent(src, type, $.CGPointMake(px, py), 0);
        $.CGEventPost(0, ev);
    }
    if (mode === 'hover') {
        post(5, x, y);                       // kCGEventMouseMoved
    } else if (mode === 'hold') {
        post(1, x, y); nap(0.9); post(2, x, y); // left down/up (>= the 0.6 s gesture)
    } else if (mode === 'drag') {
        post(1, x, y); nap(0.15);
        for (var i = 1; i <= 24; i++) {
            var f = i / 24;
            post(6, x + (tx - x) * f, y + (ty - y) * f); // kCGEventLeftMouseDragged
            nap(0.02);
        }
        nap(0.2); post(2, tx, ty);
    } else {
        return 'ERR unknown mode ' + mode;
    }
    return 'OK';
}
JXA
}

# ---------------------------------------------------------------------------
# Screen Recording probe and screenshots. Screenshots go only to the approved
# temp dir. A missing Screen Recording permission usually yields a tiny/blank PNG.
# ---------------------------------------------------------------------------
screenrecording_status() {
  local f="$TMP/.sr-probe.png"
  local err="$TMP/.sr-probe.err"
  rm -f "$f" "$err"
  if ! timeout_run 15 /usr/sbin/screencapture -x -t png "$f" 2>"$err"; then
    printf 'BLOCKED|screencapture failed: %s' "$(tr '\n' ' ' < "$err" 2>/dev/null)"
    return
  fi
  local w h sz
  w=$(/usr/bin/sips -g pixelWidth "$f" 2>/dev/null | /usr/bin/awk '/pixelWidth/{print $2}')
  h=$(/usr/bin/sips -g pixelHeight "$f" 2>/dev/null | /usr/bin/awk '/pixelHeight/{print $2}')
  sz=$(/usr/bin/stat -f%z "$f" 2>/dev/null || printf '0')
  rm -f "$f" "$err"
  if [ "${w:-0}" -lt 800 ] || [ "${h:-0}" -lt 600 ] || [ "${sz:-0}" -lt 20000 ]; then
    printf 'BLOCKED|screen capture looks blank (%sx%s, %s bytes) — Screen Recording permission is likely missing or the screen is locked/blank' "${w:-0}" "${h:-0}" "${sz:-0}"
  else
    printf 'PASS|screen recording works (%sx%s, %s bytes)' "${w:-0}" "${h:-0}" "${sz:-0}"
  fi
}

shot() {
  local label="${1:-ui}"
  [ "${SHOT:-0}" = "1" ] || return 0
  local f="$TMP/$(date +%Y%m%d-%H%M%S)-${label}.png"
  if /usr/sbin/screencapture -x -t png "$f" 2>/dev/null && [ -f "$f" ]; then
    printf 'SCREENSHOT|%s' "$f"
  else
    printf 'SCREENSHOT|failed (check Screen Recording permission)'
  fi
}

# ---------------------------------------------------------------------------
# View setup helpers
# ---------------------------------------------------------------------------
ensure_popover() {
  local st; st=$(as state popoverOpen)
  if [ "$(token_of "$st")" = "BLOCKED" ]; then return 2; fi
  if [ "$(token_of "$st")" = "DATA" ] && [ "$(value_of "$st")" = "true" ]; then return 0; fi
  /usr/bin/open -g "chargegarden://popover?state=open"
  sleep 1
  st=$(as state popoverOpen)
  if [ "$(token_of "$st")" = "DATA" ] && [ "$(value_of "$st")" = "true" ]; then return 0; fi
  return 1
}

ensure_dashboard() {
  local st; st=$(as state dashboardOpen)
  if [ "$(token_of "$st")" = "DATA" ] && [ "$(value_of "$st")" = "true" ]; then return 0; fi
  # Try the popover gear ("Open Dashboard and Settings") if the popover is open.
  local p; p=$(as state popoverOpen)
  if [ "$(token_of "$p")" = "DATA" ] && [ "$(value_of "$p")" = "true" ]; then
    as clickhelp "Open Dashboard and Settings" >/dev/null 2>&1 || true
    sleep 1
  fi
  st=$(as state dashboardOpen)
  if [ "$(token_of "$st")" = "DATA" ] && [ "$(value_of "$st")" = "true" ]; then return 0; fi
  return 1
}

# ---------------------------------------------------------------------------
# Commands
# ---------------------------------------------------------------------------
cmd_probe() {
  local axp srp
  axp=$(as probe)
  srp=$(screenrecording_status)
  printf 'Accessibility:    %s\n' "$axp"
  printf 'Screen Recording: %s\n' "$srp"
  if [ "$(token_of "$axp")" = "BLOCKED" ] || [ "$(token_of "$srp")" = "BLOCKED" ]; then
    finish BLOCKED "one or more permissions missing (see above). Hover/drag/hold need Accessibility; screenshots need Screen Recording."
  fi
  finish PASS "Accessibility and Screen Recording both available"
}

cmd_popover() {
  require_app
  check_ax_or_finish
  /usr/bin/open -g "chargegarden://popover?state=open"
  sleep 1
  local st; st=$(as state popoverOpen)
  local tok; tok=$(token_of "$st")
  local sl; sl=$(shot popover)
  case "$tok" in
    BLOCKED) finish BLOCKED "$(value_of "$st") $sl";;
    PRECOND) finish PRECOND "$(value_of "$st") $sl";;
    DATA)
      if [ "$(value_of "$st")" = "true" ]; then
        finish PASS "popover opened via read-only URL and AX-verified. $sl"
      else
        finish FAIL "popover not detected via AX after URL open. $sl"
      fi
      ;;
    *) finish INCONCLUSIVE "$st $sl";;
  esac
}

cmd_hover() {
  require_app
  check_ax_or_finish
  if ! ensure_dashboard; then
    finish PRECOND "Dashboard not open — open it (menu bar icon -> Dashboard, or the popover gear) so the Energy widget is visible, then rerun"
  fi
  # Move the pointer to a neutral spot first so a pre-existing hover cannot make
  # the "before" count already include a Quit button.
  jxa_mouse hover 2 2 >/dev/null 2>&1 || true
  sleep 0.3
  local q0; q0=$(as state quitCount)
  case "$(token_of "$q0")" in
    BLOCKED|PRECOND|INCONCLUSIVE) finish "$(token_of "$q0")" "$(value_of "$q0")";;
  esac
  local pt; pt=$(as point energy)
  case "$(token_of "$pt")" in
    BLOCKED|PRECOND|INCONCLUSIVE) finish "$(token_of "$pt")" "$(value_of "$pt")";;
  esac
  local xy; xy=$(value_of "$pt")
  local x="${xy%%,*}" y="${xy#*,}"
  local mv; mv=$(jxa_mouse hover "$x" "$y")
  [ "$mv" = "OK" ] || finish BLOCKED "posting mouse-move failed: $mv (Accessibility permission needed to synthesize events)"
  sleep 0.7
  local q1; q1=$(as state quitCount)
  case "$(token_of "$q1")" in
    BLOCKED|PRECOND|INCONCLUSIVE) finish "$(token_of "$q1")" "$(value_of "$q1")";;
  esac
  local before; before=$(value_of "$q0")
  local after; after=$(value_of "$q1")
  local sl; sl=$(shot hover)
  if [ "$after" -gt "$before" ]; then
    finish PASS "Quit button appeared on hover (AX Quit buttons $before -> $after) at ($x,$y). $sl"
  else
    finish FAIL "no new Quit button after hovering ($before -> $after) at ($x,$y). $sl"
  fi
}

cmd_drag() {
  local where="${1:-dashboard}"
  if [ "$where" != "dashboard" ] && [ "$where" != "popover" ]; then
    finish PRECOND "usage: drag [dashboard|popover]"
  fi
  require_app
  check_ax_or_finish

  if [ "$where" = "popover" ]; then
    local er; er=$(ensure_popover)
    [ "$er" = 2 ] && finish BLOCKED "$(value_of "$(as probe)")"
    [ "$er" = 1 ] && finish PRECOND "popover not open — run 'popover' first"
    local em; em=$(as state editMode)
    if [ "$(value_of "$em")" != "true" ]; then
      as click "Edit popover" >/dev/null 2>&1 || true
      sleep 0.5
    fi
  else
    if ! ensure_dashboard; then
      finish PRECOND "Dashboard not open — open it first, then rerun"
    fi
    local h; h=$(as point handle:1)
    if [ "$(token_of "$h")" != "DATA" ]; then
      as click "Edit layout" >/dev/null 2>&1 || true
      sleep 0.6
    fi
  fi

  local o0; o0=$(as state order)
  case "$(token_of "$o0")" in
    BLOCKED|PRECOND|INCONCLUSIVE) finish "$(token_of "$o0")" "$(value_of "$o0")";;
  esac
  local p1; p1=$(as point handle:1)
  local p2; p2=$(as point handle:2)
  case "$(token_of "$p1")" in
    BLOCKED|PRECOND|INCONCLUSIVE) finish "$(token_of "$p1")" "$(value_of "$p1")";;
  esac
  case "$(token_of "$p2")" in
    BLOCKED|PRECOND|INCONCLUSIVE) finish "$(token_of "$p2")" "$(value_of "$p2")";;
  esac
  local xy1 xy2
  xy1=$(value_of "$p1"); xy2=$(value_of "$p2")
  local x1="${xy1%%,*}" y1="${xy1#*,}"
  local x2="${xy2%%,*}" y2="${xy2#*,}"

  local mv; mv=$(jxa_mouse drag "$x1" "$y1" "$x2" "$y2")
  [ "$mv" = "OK" ] || finish BLOCKED "posting drag events failed: $mv (Accessibility permission needed)"
  sleep 0.7
  local o1; o1=$(as state order)
  case "$(token_of "$o1")" in
    BLOCKED|PRECOND|INCONCLUSIVE) finish "$(token_of "$o1")" "$(value_of "$o1")";;
  esac
  local s0; s0=$(value_of "$o0")
  local s1; s1=$(value_of "$o1")
  local sl; sl=$(shot "drag-$where")
  if [ "$s0" != "$s1" ]; then
    finish PASS "widget order changed: [$s0] -> [$s1] (dragged ($x1,$y1) to ($x2,$y2)). $sl"
  else
    finish FAIL "widget order unchanged after drag: [$s0] (dragged ($x1,$y1) to ($x2,$y2)). $sl"
  fi
}

cmd_hold() {
  require_app
  check_ax_or_finish
  local er; er=$(ensure_popover)
  [ "$er" = 2 ] && finish BLOCKED "$(value_of "$(as probe)")"
  [ "$er" = 1 ] && finish PRECOND "popover not open — run 'popover' first"

  local em; em=$(as state editMode)
  if [ "$(value_of "$em")" = "true" ]; then
    as click "Done" >/dev/null 2>&1 || true
    sleep 0.5
    em=$(as state editMode)
    [ "$(value_of "$em")" = "true" ] && finish PRECOND "popover was already in edit mode and 'Done' did not exit it — exit manually and rerun"
  fi

  local pt; pt=$(as point hold)
  case "$(token_of "$pt")" in
    BLOCKED|PRECOND|INCONCLUSIVE) finish "$(token_of "$pt")" "$(value_of "$pt")";;
  esac
  local xy; xy=$(value_of "$pt")
  local x="${xy%%,*}" y="${xy#*,}"
  local mv; mv=$(jxa_mouse hold "$x" "$y")
  [ "$mv" = "OK" ] || finish BLOCKED "posting hold events failed: $mv (Accessibility permission needed)"
  sleep 0.6
  local after; after=$(as state editMode)
  case "$(token_of "$after")" in
    BLOCKED|PRECOND|INCONCLUSIVE) finish "$(token_of "$after")" "$(value_of "$after")";;
  esac
  local sl; sl=$(shot hold)
  if [ "$(value_of "$after")" = "true" ]; then
    finish PASS "press-and-hold on popover bottom edge entered edit mode at ($x,$y). $sl"
  else
    finish FAIL "press-and-hold did not enter edit mode at ($x,$y). $sl"
  fi
}

cmd_shot() {
  local label="${1:-ui}"
  local f="$TMP/$(date +%Y%m%d-%H%M%S)-${label}.png"
  if /usr/sbin/screencapture -x -t png "$f" 2>/dev/null && [ -f "$f" ]; then
    local sz; sz=$(/usr/bin/stat -f%z "$f" 2>/dev/null || printf '0')
    if [ "${sz:-0}" -lt 20000 ]; then
      rm -f "$f"
      finish BLOCKED "capture looks blank (${sz:-0} bytes) — Screen Recording permission likely missing (or screen locked); see 'probe'"
    fi
    finish PASS "screenshot saved: $f (${sz} bytes)"
  fi
  finish BLOCKED "screencapture could not write $f — Screen Recording permission likely missing; see 'probe'"
}

cmd_all() {
  local worst=0 rc
  for c in probe popover hold hover drag; do
    printf '\n=== %s ===\n' "$c"
    # Each check runs in a subshell so its `finish` (which exits) cannot abort the sequence.
    (
      case "$c" in
        probe) cmd_probe;;
        popover) cmd_popover;;
        hold) cmd_hold;;
        hover) cmd_hover;;
        drag) cmd_drag dashboard;;
      esac
    )
    rc=$?
    [ "$rc" -gt "$worst" ] && worst=$rc
  done
  printf '\n=== summary: worst exit code %s (0 PASS 1 FAIL 2 BLOCKED 3 PRECOND 4 INCONCLUSIVE) ===\n' "$worst"
  exit "$worst"
}

# ---------------------------------------------------------------------------
# Dispatch
# ---------------------------------------------------------------------------
cmd="${1:-}"
case "$cmd" in
  probe) cmd_probe;;
  popover) cmd_popover;;
  hover) cmd_hover;;
  drag) shift; cmd_drag "${1:-dashboard}";;
  hold) cmd_hold;;
  shot) shift; cmd_shot "${1:-ui}";;
  tree) shift; as tree "${1:-400}"; exit $?;;
  find) shift
    if [ "$#" -lt 1 ]; then finish PRECOND "usage: find <needle>"; fi
    as find "$1"; exit $?;;
  all) cmd_all;;
  *) 
    printf 'ChargeGarden interactive UI checks\n'
    printf 'Usage: %s <probe|popover|hover|drag|hold|shot|tree|find|all>\n' "$0"
    printf 'Set SHOT=1 to save screenshots under %s\n' "$TMP"
    exit 3;;
esac
