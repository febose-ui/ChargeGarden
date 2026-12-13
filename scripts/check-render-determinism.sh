#!/bin/bash
# Renders every artifact-producing offscreen mode twice and requires byte-identical output.
# Diagnostic modes whose output is intentionally a timing/sample measurement (perf, idleperf)
# are not byte artifacts; popover-matrix-smoke is a text-only scanner probe. Everything with
# checked-in or reviewable visual/manifest evidence is covered here.
set -uo pipefail
cd "$(dirname "$0")/.."
ROOT="${1:-build/render-determinism}"
shift || true
if [ "$#" -gt 0 ]; then MODES=("$@"); else
  MODES=(missingpower narrow addmenu charttime audit controls states enhancements7 pagesa11y menubarpage dailydata displayaccessibility enhancements menubar chartpeak chartaudit chartinspect emptycharts menucatalog chargestates l10nhistory uiaccessibility popover-matrix searchjump docs default)
fi
mkdir -p "$ROOT"
STARTED=$(date '+%Y-%m-%d %H:%M:%S %Z')
echo "render determinism started $STARTED"
uptime

run_mode() {
  local mode="$1"
  local a="$ROOT/$mode/a" b="$ROOT/$mode/b"
  rm -rf "$a" "$b"; mkdir -p "$a" "$b"
  rm -f "$ROOT/$mode.result" "$ROOT/$mode.count" "$ROOT/$mode.diff"
  # The two passes are independent processes and the renderer compile/publish step is already
  # serialized by render-offscreen.sh's lock. Running them together halves wall time and makes
  # the byte proof stronger, not weaker: output must remain identical even when sibling renders
  # are competing for CPU and the run loop. Persistent animations cannot hide behind a quiet machine.
  if [ "$mode" = default ]; then
    scripts/render-offscreen.sh "$a" > "$ROOT/$mode-a.log" 2>&1 & local apid=$!
    scripts/render-offscreen.sh "$b" > "$ROOT/$mode-b.log" 2>&1 & local bpid=$!
  else
    scripts/render-offscreen.sh "$a" "$mode" > "$ROOT/$mode-a.log" 2>&1 & local apid=$!
    scripts/render-offscreen.sh "$b" "$mode" > "$ROOT/$mode-b.log" 2>&1 & local bpid=$!
  fi
  wait "$apid"; local arc=$?
  wait "$bpid"; local brc=$?
  if [ "$arc" -ne 0 ] || [ "$brc" -ne 0 ]; then
    echo "FAIL $mode: renderer exits $arc/$brc" > "$ROOT/$mode.result"
    return
  fi
  local files count
  files=$(cd "$a" && find . -type f | sort)
  count=$(printf '%s\n' "$files" | sed '/^$/d' | wc -l | tr -d ' ')
  echo "$count" > "$ROOT/$mode.count"
  if diff -r "$a" "$b" > "$ROOT/$mode.diff" 2>&1; then
    echo "PASS $mode: $count files byte-identical" > "$ROOT/$mode.result"
  else
    {
      echo "FAIL $mode: outputs differ (see $ROOT/$mode.diff)"
      sed -n '1,20p' "$ROOT/$mode.diff"
    } > "$ROOT/$mode.result"
  fi
}

run_lane() {
  local lane="$1"; shift
  local mode
  for mode in "$@"; do run_mode "$mode"; done
}

# Modes are independent output trees. Packing the measured large modes across four lanes keeps
# the whole gate near the cost of its largest lane rather than the sum of 26 serial modes. The
# grouping is cost-based (artifact count), not semantic; unknown future modes join the small lane.
lane1="" lane2="" lane3="" lane4="" lane5="" lane6=""
for mode in "${MODES[@]}"; do
  case "$mode" in
    audit) lane1="$lane1 $mode" ;;
    states|docs) lane2="$lane2 $mode" ;;
    controls|narrow|enhancements7|default) lane3="$lane3 $mode" ;;
    chartpeak|chartaudit|chartinspect|emptycharts|menucatalog|chargestates|l10nhistory) lane5="$lane5 $mode" ;;
    uiaccessibility|popover-matrix|searchjump) lane6="$lane6 $mode" ;;
    *) lane4="$lane4 $mode" ;;
  esac
done
pids=""
# Intentional word splitting turns each space-separated lane list into mode arguments.
if [ -n "${lane1# }" ]; then run_lane 1 $lane1 & pids="$pids $!"; fi
if [ -n "${lane2# }" ]; then run_lane 2 $lane2 & pids="$pids $!"; fi
if [ -n "${lane3# }" ]; then run_lane 3 $lane3 & pids="$pids $!"; fi
if [ -n "${lane4# }" ]; then run_lane 4 $lane4 & pids="$pids $!"; fi
if [ -n "${lane5# }" ]; then run_lane 5 $lane5 & pids="$pids $!"; fi
if [ -n "${lane6# }" ]; then run_lane 6 $lane6 & pids="$pids $!"; fi
lanerc=0
for pid in $pids; do wait "$pid" || lanerc=1; done

FAILED=$lanerc
TOTAL_FILES=0
for mode in "${MODES[@]}"; do
  if [ -f "$ROOT/$mode.count" ]; then
    TOTAL_FILES=$((TOTAL_FILES + $(cat "$ROOT/$mode.count")))
  fi
  if [ -f "$ROOT/$mode.result" ]; then
    cat "$ROOT/$mode.result"
    grep -q '^PASS ' "$ROOT/$mode.result" || FAILED=1
  else
    echo "FAIL $mode: no result recorded"
    FAILED=1
  fi
done
echo "render determinism finished $(date '+%Y-%m-%d %H:%M:%S %Z'): ${#MODES[@]} modes, $TOTAL_FILES files per run"
uptime
exit "$FAILED"
