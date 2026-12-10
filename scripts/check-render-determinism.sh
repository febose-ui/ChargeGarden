#!/bin/bash
# Renders the same synthetic fixture in two separate processes and requires every PNG to be
# byte-identical. This catches wall-clock reads, live power samples and continuous animation
# leaking into snapshots. Nothing appears on screen; the renderer's fake helper remains read-only.
# usage: scripts/check-render-determinism.sh [docs | narrow | page,page,...]
# CG_RENDER_DETERMINISM_KEEP=1 retains both render directories and logs for debugging.
set -euo pipefail
cd "$(dirname "$0")/.."
MODE="${1:-docs}"
TMP="$(mktemp -d "${TMPDIR:-/tmp}/cg-render-determinism.XXXXXX")"
cleanup() {
  status=$?
  if [ "${CG_RENDER_DETERMINISM_KEEP:-0}" = "1" ]; then
    echo "render determinism artifacts retained at $TMP" >&2
  else
    rm -rf "$TMP"
  fi
  exit "$status"
}
trap cleanup EXIT

A="$TMP/a"
B="$TMP/b"
mkdir -p "$A" "$B"

if ! scripts/render-offscreen.sh "$A" "$MODE" >"$TMP/render-a.log" 2>&1; then
  echo "first render failed; last log lines:" >&2
  tail -80 "$TMP/render-a.log" >&2 || true
  exit 1
fi
# The first command compiled build/offscreen-render. Run that same binary again in a new process:
# matching output proves render repeatability, which is the regression this gate owns; it does not
# try to prove compiler reproducibility.
if ! build/offscreen-render "$B" "$MODE" >"$TMP/render-b.log" 2>&1; then
  echo "second render failed; last log lines:" >&2
  tail -80 "$TMP/render-b.log" >&2 || true
  exit 1
fi

python3 -I - "$A" "$B" "$TMP/render-a.log" "$TMP/render-b.log" <<'PY'
from pathlib import Path
import hashlib
import re
import sys

first_dir, second_dir, first_log, second_log = map(Path, sys.argv[1:5])

def images(root: Path) -> dict[str, bytes]:
    return {p.name: p.read_bytes() for p in root.glob("*.png")}

def digest(data: bytes) -> str:
    return hashlib.sha256(data).hexdigest()[:16]

first = images(first_dir)
second = images(second_dir)
errors: list[str] = []

if not first:
    errors.append("first render produced no PNG files")
if not second:
    errors.append("second render produced no PNG files")

only_first = sorted(set(first) - set(second))
only_second = sorted(set(second) - set(first))
if only_first:
    errors.append("missing from second render: " + ", ".join(only_first))
if only_second:
    errors.append("missing from first render: " + ", ".join(only_second))

different = []
for name in sorted(set(first) & set(second)):
    if first[name] != second[name]:
        different.append(
            f"{name} ({len(first[name])}B/{digest(first[name])} vs {len(second[name])}B/{digest(second[name])})"
        )
if different:
    errors.append("byte differences in " + "; ".join(different))

for label, path in (("first", first_log), ("second", second_log)):
    text = path.read_text(encoding="utf-8", errors="replace")
    match = re.search(r"^helper writes attempted: (\d+) \[(.*)\]\s*$", text, re.MULTILINE)
    if not match:
        errors.append(f"{label} render did not report its helper-write count")
    elif int(match.group(1)) != 0:
        errors.append(f"{label} render attempted helper writes: {match.group(2)}")

if errors:
    print("render determinism FAILED", file=sys.stderr)
    for error in errors:
        print("- " + error, file=sys.stderr)
    sys.exit(1)

print(f"render determinism passed: {len(first)}/{len(first)} PNGs byte-identical; helper writes attempted: 0 in both renders")
PY
