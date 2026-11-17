#!/bin/bash
# Opens/closes the popover N times through chargegarden://popover and prints the logged open times.
set -u
N=${1:-5}; OUT=$(mktemp)
/usr/bin/log stream --level debug --predicate 'subsystem == "local.chargegarden.app"' --style compact > "$OUT" 2>&1 &
LOGPID=$!
cleanup() { kill "$LOGPID" 2>/dev/null || true; wait "$LOGPID" 2>/dev/null || true; rm -f "$OUT"; }
trap cleanup EXIT
sleep 2
open -g "chargegarden://popover?state=closed"; sleep 1.5
for i in $(seq 1 "$N"); do open -g "chargegarden://popover?state=open"; sleep 2; open -g "chargegarden://popover?state=closed"; sleep 1.5; done
grep -o "popover .*" "$OUT" || true
