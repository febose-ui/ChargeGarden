#!/bin/bash
# Renders app pages offscreen from synthetic data, for docs snapshots and layout review.
# usage: scripts/render-offscreen.sh <outdir> [docs | narrow | page,page,...]
#   docs    the 35 images in docs/snapshots (same names and sizes as `--snapshots`)
#   narrow  the 920 pt window, 328/408 pt power-flow strip and popover, normal and largest text
# Nothing appears on screen: no Dock icon, no activation, borderless windows far off-screen.
# Uses a read-only fake helper (CG_FAKE_HELPER=current|outdated|missing) and temp state files;
# it prints how many writes it refused, which should be 0.
set -euo pipefail
cd "$(dirname "$0")/.."
OUT="$1"; MODE="${2:-}"
SRC=build/offscreen-render-src
rm -rf "$SRC" && mkdir -p "$SRC"
for f in NativeApp/*.swift; do
  case "$f" in NativeApp/Checks*.swift|NativeApp/ParityChecks*.swift) ;; *) cp "$f" "$SRC/" ;; esac
done
# Keep the renderer's telemetry out of the user's real history file.
python3 -I - "$SRC/Model.swift" <<'PY'
import sys
p = sys.argv[1]; s = open(p).read()
a = 'let telemetry = TelemetryHistory()'
assert a in s, "Model.swift no longer creates TelemetryHistory() as expected"
s = s.replace(a, 'let telemetry = TelemetryHistory(file: FileManager.default.temporaryDirectory.appendingPathComponent("cg-offscreen-telemetry-\\(UUID().uuidString).json"))', 1)
open(p, 'w').write(s)
PY
# Pin the macOS charging-policy caption: the host's live powerd plist changes outside the
# fixture's control, so the charge page otherwise flips between "is" and "isn't limiting".
# The read moved with the Model split; patch whichever copied source file performs it.
python3 -I - "$SRC" <<'PY'
import sys, pathlib
src = pathlib.Path(sys.argv[1])
b = 'update(\\.macOSPolicy, MacOSChargePolicy.read())'
candidates = [f for f in src.glob('*.swift') if b in f.read_text()]
assert len(candidates) == 1, f"expected exactly one macOSPolicy refresh site, found {len(candidates)}"
f = candidates[0]
f.write_text(f.read_text().replace(b, 'update(\\.macOSPolicy, nil)', 1))
PY
# RENDER_FLAGS="-O" builds an optimised binary for the `perf` timing mode (relay5); renders
# themselves stay at the default debug build so image output is unchanged.
RENDER_OUT="${RENDER_OUT:-build/offscreen-render}"
swiftc ${RENDER_FLAGS:-} -parse-as-library -swift-version 5 -D SELF_TEST "$SRC"/*.swift scripts/offscreen-render/Render.swift -o "$RENDER_OUT" \
  -framework SwiftUI -framework AppKit -framework IOKit -framework ServiceManagement -framework AppIntents -framework Charts -framework CoreAudio
mkdir -p "$OUT"; rm -f "$OUT"/*.png
"$RENDER_OUT" "$OUT" "$MODE"
