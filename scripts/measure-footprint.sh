#!/bin/bash
# Sample a process's memory footprint over a window and report whether it stays flat.
# Usage: scripts/measure-footprint.sh <pid> [interval-seconds] [duration-seconds]
#   e.g. scripts/measure-footprint.sh 92444 30 300
# Parses the raw-byte Footprint lines from `footprint --sample` so the spread is exact.
set -euo pipefail
PID=${1:?usage: measure-footprint.sh <pid> [interval] [duration]}
INTERVAL=${2:-30}
DURATION=${3:-300}
OUT=$(mktemp)
trap 'rm -f "$OUT"' EXIT
footprint -p "$PID" --noCategories -f bytes --sample "$INTERVAL" --sample-duration "$DURATION" > "$OUT" 2>/dev/null || true
python3 - "$OUT" <<'PY'
import re, sys
t = open(sys.argv[1]).read()
vals = [int(v) for v in re.findall(r'Footprint:\s+(\d+) B', t)]
if not vals:
    print('no footprint samples captured'); sys.exit(1)
lo, hi = min(vals), max(vals)
mib = lambda b: round(b / 1048576, 1)
print(f'footprint samples: {len(vals)}')
print(f'min {mib(lo)} MB / max {mib(hi)} MB / spread {(hi-lo)/1024:.0f} KB')
print('flat' if hi - lo <= 4 * 1048576 else 'GROWING (>4 MB spread)')
PY
