#!/bin/bash
# Headless microbenchmark for the pure hot paths. Compiles the app sources like
# check-headless.sh (without the GUI-driven checks) and times the chart sampler, history
# compaction, JSON persistence and insights math. Prints one line per benchmark.
set -euo pipefail
cd "$(dirname "$0")/.."
mkdir -p build
SOURCES=()
for file in NativeApp/*.swift; do
  case "$file" in
    NativeApp/Checks*.swift | NativeApp/ParityChecks*.swift) ;;
    *) SOURCES+=("$file") ;;
  esac
done
FINGERPRINT=$(python3 -I - "${BENCH_FLAGS:--O}" scripts/bench-headless.sh scripts/headless-checks/Bench.swift "${SOURCES[@]}" <<'PYEOF'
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

feed("flags", sys.argv[1])
for label, command in (
    ("swiftc", ["swiftc", "--version"]),
    ("xcode", ["xcodebuild", "-version"]),
    ("sdk-version", ["xcrun", "--show-sdk-version"]),
    ("sdk-build", ["xcrun", "--show-sdk-build-version"]),
    ("sdk-path", ["xcrun", "--show-sdk-path"]),
):
    feed(label, command_output(command))
for path in sys.argv[2:]:
    feed("path", path)
    with open(path, "rb") as source:
        feed("source", source.read())
print(h.hexdigest())
PYEOF
)
BINARY=build/bench-headless
STAMP=build/bench-headless.stamp
if [ -x "$BINARY" ] && [ -f "$STAMP" ] && [ "$(cat "$STAMP")" = "$FINGERPRINT" ]; then
  echo "bench-headless build cache hit."
else
  echo "bench-headless build cache miss; compiling."
  TMP_BINARY="build/bench-headless.next.$$"
  trap 'rm -f "$TMP_BINARY"' EXIT
  swiftc ${BENCH_FLAGS:--O} -parse-as-library -swift-version 5 -D SELF_TEST "${SOURCES[@]}" scripts/headless-checks/Bench.swift \
    -o "$TMP_BINARY" \
    -framework SwiftUI -framework AppKit -framework IOKit -framework ServiceManagement \
    -framework AppIntents -framework Charts -framework CoreAudio
  mv "$TMP_BINARY" "$BINARY"
  trap - EXIT
  printf '%s\n' "$FINGERPRINT" > "$STAMP.next"
  mv "$STAMP.next" "$STAMP"
fi
TZ=UTC LANG=C.UTF-8 LC_ALL=C.UTF-8 "$BINARY"
