#!/bin/bash
# Opens/closes the popover N times through chargegarden://popover and prints the logged open times.
N=${1:-5}; OUT=$(mktemp)
(/usr/bin/log stream --level debug --predicate 'subsystem == "local.chargegarden.app"' --style compact > "$OUT" 2>&1 &)
sleep 2
open -g "chargegarden://popover?state=closed"; sleep 1.5
for i in $(seq 1 "$N"); do open -g "chargegarden://popover?state=open"; sleep 2; open -g "chargegarden://popover?state=closed"; sleep 1.5; done
pkill -f 'log stream --level debug --predicate subsystem == "local.chargegarden.app"' || true
grep -o "popover .*" "$OUT"; rm -f "$OUT"
