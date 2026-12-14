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
SRC="build/offscreen-render-src.$$"
TMP_RENDER_OUT=""
STAMP_TMP=""
mkdir -p "$SRC"
trap 'rm -rf "$SRC"; [ -z "$TMP_RENDER_OUT" ] || rm -f "$TMP_RENDER_OUT"; [ -z "$STAMP_TMP" ] || rm -f "$STAMP_TMP"' EXIT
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
python3 -I - "$SRC" <<'PY'
import pathlib, re, sys
needle = 'timeline.date.timeIntervalSinceReferenceDate'
count = 0
animations = 0
symbols = 0
animation_pattern = re.compile(r'\.animation\((?:reduce|reduceMotion) \? nil : Motion\.[A-Za-z]+, value:')
symbol_pattern = re.compile(r'\.symbolEffect\(\.pulse, options: \.repeating, isActive: [^)]+\)')
low_power_needle = 'ProcessInfo.processInfo.isLowPowerModeEnabled'
transition_needle = '.contentTransition(.numericTextUnlessReduced(reduce))'
low_power = 0
transitions = 0
paused_timelines = 0
for path in pathlib.Path(sys.argv[1]).glob('*.swift'):
    text = path.read_text()
    found = text.count(needle)
    if found:
        text = text.replace(needle, 'Double.zero')
        count += found
    low_found = text.count(low_power_needle)
    if low_found:
        text = text.replace(low_power_needle, 'false')
        low_power += low_found
    transition_found = text.count(transition_needle)
    if transition_found:
        text = text.replace(transition_needle, '.contentTransition(.identity)')
        transitions += transition_found
    pause_count = text.count('paused: !running') + text.count('paused: !activePulse')
    if pause_count:
        text = text.replace('paused: !running', 'paused: true').replace('paused: !activePulse', 'paused: true')
        paused_timelines += pause_count
    text, animation_count = animation_pattern.subn('.animation(nil, value:', text)
    gentle_count = text.count('.animation(Motion.gentle, value:')
    text = text.replace('.animation(Motion.gentle, value:', '.animation(nil, value:')
    text, symbol_count = symbol_pattern.subn('.symbolEffect(.pulse, options: .repeating, isActive: false)', text)
    animations += animation_count + gentle_count
    symbols += symbol_count
    if found or low_found or transition_found or pause_count or animation_count or gentle_count or symbol_count:
        path.write_text(text)
assert count == 4, f"expected 4 timeline phase reads in the render copy, found {count}"
assert low_power == 4, f"expected 4 low-power-mode reads in the render copy, found {low_power}"
assert transitions == 11, f"expected 11 numeric content transitions in the render copy, found {transitions}"
assert paused_timelines == 4, f"expected 4 live timeline pause inputs in the render copy, found {paused_timelines}"
assert animations == 27, f"expected 27 animation modifiers in the render copy, found {animations}"
assert symbols == 3, f"expected 3 repeating symbol effects in the render copy, found {symbols}"
PY
# RENDER_FLAGS="-O" builds an optimised binary for the `perf` timing mode (relay5); renders
# themselves stay at the default debug build so image output is unchanged.
RENDER_OUT="${RENDER_OUT:-build/offscreen-render}"
RENDER_STAMP="$RENDER_OUT.stamp"
RENDER_FINGERPRINT=$(python3 -I - "$SRC" "${RENDER_FLAGS:-}" scripts/offscreen-render/*.swift "$SRC"/*.swift <<'PY'
import hashlib
import subprocess
import sys

h = hashlib.sha256()

def feed(label, data):
    if isinstance(data, str):
        data = data.encode()
    h.update(label.encode())
    h.update(b"\0")
    h.update(len(data).to_bytes(8, "big"))
    h.update(data)
    h.update(b"\0")

def command_output(command):
    try:
        return subprocess.check_output(command, stderr=subprocess.STDOUT)
    except Exception as error:
        return repr(error).encode()

source_root = sys.argv[1]
feed("flags", sys.argv[2])
feed("path", "scripts/render-offscreen.sh")
with open("scripts/render-offscreen.sh", "rb") as source: feed("source", source.read())
for label, command in (
    ("swiftc", ["swiftc", "--version"]),
    ("xcode", ["xcodebuild", "-version"]),
    ("sdk-version", ["xcrun", "--show-sdk-version"]),
    ("sdk-build", ["xcrun", "--show-sdk-build-version"]),
    ("sdk-path", ["xcrun", "--show-sdk-path"]),
):
    feed(label, command_output(command))
for path in sys.argv[3:]:
    logical = "build/offscreen-render-src/" + path.rsplit("/", 1)[-1] if path.startswith(source_root + "/") else path
    feed("path", logical)
    with open(path, "rb") as source:
        feed("source", source.read())
print(h.hexdigest())
PY
)
cache_hit() {
  [ -x "$RENDER_OUT" ] && [ -f "$RENDER_STAMP" ] && [ "$(cat "$RENDER_STAMP")" = "$RENDER_FINGERPRINT" ]
}
if cache_hit; then
  echo "offscreen-render build cache hit."
else
  echo "offscreen-render build cache miss; compiling."
  # Concurrent cold invocations must not copy over one another or publish half-written cache
  # metadata. Sources are already per-process; this lock serializes only the compile/publish step.
  LOCK_FILE="$RENDER_OUT.lock"
  exec 9>"$LOCK_FILE"
  flock 9
  if cache_hit; then
    echo "offscreen-render build cache hit after lock."
  else
    TMP_RENDER_OUT="$RENDER_OUT.next.$$"
    swiftc ${RENDER_FLAGS:-} -parse-as-library -swift-version 5 -D SELF_TEST "$SRC"/*.swift scripts/offscreen-render/*.swift -o "$TMP_RENDER_OUT" \
      -framework SwiftUI -framework AppKit -framework IOKit -framework ServiceManagement -framework AppIntents -framework Charts -framework CoreAudio
    mv "$TMP_RENDER_OUT" "$RENDER_OUT"
    TMP_RENDER_OUT=""
    STAMP_TMP="$RENDER_STAMP.next.$$"
    printf '%s\n' "$RENDER_FINGERPRINT" > "$STAMP_TMP"
    mv "$STAMP_TMP" "$RENDER_STAMP"
    STAMP_TMP=""
  fi
  flock -u 9
  exec 9>&-
fi
mkdir -p "$OUT"; rm -f "$OUT"/*.png
TZ=UTC LANG=C.UTF-8 LC_ALL=C.UTF-8 "$RENDER_OUT" "$OUT" "$MODE"
