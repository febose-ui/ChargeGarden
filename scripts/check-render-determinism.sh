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
FAILED=0
TOTAL_FILES=0
STARTED=$(date '+%Y-%m-%d %H:%M:%S %Z')
echo "render determinism started $STARTED"
uptime
for mode in "${MODES[@]}"; do
  a="$ROOT/$mode/a"; b="$ROOT/$mode/b"
  rm -rf "$a" "$b"; mkdir -p "$a" "$b"
  # The two passes are independent processes and the renderer compile/publish step is already
  # serialized by render-offscreen.sh's lock. Running them together halves wall time and makes
  # the byte proof stronger, not weaker: output must remain identical even when a sibling render
  # is competing for CPU and the run loop. Persistent animations cannot hide behind a quiet machine.
  if [ "$mode" = default ]; then
    scripts/render-offscreen.sh "$a" > "$ROOT/$mode-a.log" 2>&1 & apid=$!
    scripts/render-offscreen.sh "$b" > "$ROOT/$mode-b.log" 2>&1 & bpid=$!
  else
    scripts/render-offscreen.sh "$a" "$mode" > "$ROOT/$mode-a.log" 2>&1 & apid=$!
    scripts/render-offscreen.sh "$b" "$mode" > "$ROOT/$mode-b.log" 2>&1 & bpid=$!
  fi
  wait "$apid"; arc=$?
  wait "$bpid"; brc=$?
  if [ "$arc" -ne 0 ] || [ "$brc" -ne 0 ]; then
    echo "FAIL $mode: renderer exits $arc/$brc"
    FAILED=1
    continue
  fi
  files=$(cd "$a" && find . -type f | sort)
  count=$(printf '%s\n' "$files" | sed '/^$/d' | wc -l | tr -d ' ')
  TOTAL_FILES=$((TOTAL_FILES + count))
  if diff -r "$a" "$b" > "$ROOT/$mode.diff" 2>&1; then
    echo "PASS $mode: $count files byte-identical"
  else
    echo "FAIL $mode: outputs differ (see $ROOT/$mode.diff)"
    sed -n '1,20p' "$ROOT/$mode.diff"
    FAILED=1
  fi
done
echo "render determinism finished $(date '+%Y-%m-%d %H:%M:%S %Z'): ${#MODES[@]} modes, $TOTAL_FILES files per run"
uptime
exit "$FAILED"
