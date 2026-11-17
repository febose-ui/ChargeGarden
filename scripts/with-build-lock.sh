#!/bin/bash
# Serialize every build / typecheck / test across the lead and the five lanes, and wait out a low-RAM
# window first. Usage: scripts/with-build-lock.sh <command> [args...]
set -euo pipefail
LOCK=/private/var/folders/k_/0_3mb7ts7g31838dcl5gz80m0000gn/T/opencode/chargegarden-build.lock

free_ram() {
  memory_pressure -Q summary 2>/dev/null | awk -F'[:%]' '/System-wide memory free percentage/{gsub(/ /,"",$2); print $2; exit}'
}

free=$(free_ram)
if [ -n "$free" ] && [ "$free" -lt 20 ]; then
  echo "with-build-lock: free RAM ${free}% (<20%), waiting before the heavy command..." >&2
  while :; do
    sleep 5
    free=$(free_ram)
    [ -n "$free" ] && [ "$free" -ge 20 ] && break
  done
fi

while ! mkdir "$LOCK" 2>/dev/null; do sleep 1; done
trap 'rmdir "$LOCK" 2>/dev/null || true' EXIT
"$@"
