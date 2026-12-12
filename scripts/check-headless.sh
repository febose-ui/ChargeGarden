#!/bin/bash
# Pure-logic checks that never create an NSApplication, window, status item or view host, so
# nothing can appear on screen. Compiles the app sources with the self-test seams but without
# the GUI-driven checks in Checks.swift/ParityChecks.swift, then runs a harness of deterministic
# property tests (chart sampler, chart inspection, daily record, schedule date math) and the
# Insights regression set.
set -euo pipefail
cd "$(dirname "$0")/.."
mkdir -p build
SOURCES=()
for file in NativeApp/*.swift; do
  case "$file" in
    NativeApp/ChecksSwarmModel*.swift) SOURCES+=("$file") ;;
    NativeApp/Checks*.swift | NativeApp/ParityChecks*.swift) ;;
    *) SOURCES+=("$file") ;;
  esac
done
for file in scripts/headless-checks/*.swift; do
  case "$file" in
    scripts/headless-checks/Bench.swift) ;;
    *) SOURCES+=("$file") ;;
  esac
done
# Compile the production (non-SELF_TEST) configuration in parallel, incrementally: the Checks
# files compile away unless their accessors are gated exactly right, and only this catches a
# leak — the harness build cannot, because it defines SELF_TEST. This used to be a typecheck,
# but once the harness compile became incremental the serial typecheck (measured 55 s) became
# the long pole, so it is now a full incremental compile-to-objects with the same caching —
# stronger than a typecheck and near-free on repeat runs. Objects only, no link step.
mkdir -p build/production-incremental
PROD_STAMP="parse-as-library swift-version-5 production Onone incremental compile-only"
if [ "$(cat build/production-incremental/flags.stamp 2>/dev/null || true)" != "$PROD_STAMP" ]; then
  rm -rf build/production-incremental
  mkdir -p build/production-incremental
  echo "$PROD_STAMP" > build/production-incremental/flags.stamp
fi
python3 -I - build/production-incremental NativeApp/*.swift <<'PYEOF' > build/production-incremental/sources.txt
import json, os, sys
objdir = os.path.abspath(sys.argv[1])
sources = sys.argv[2:]
ofm = {"": {"swift-dependencies": os.path.join(objdir, "master.swiftdeps")}}
lines = []
for f in sources:
    base = os.path.basename(f).replace(".swift", "") + "-" + os.path.basename(os.path.dirname(os.path.abspath(f)))
    ap = os.path.abspath(f)
    ofm[ap] = {
        "object": os.path.join(objdir, base + ".o"),
        "swift-dependencies": os.path.join(objdir, base + ".swiftdeps"),
    }
    lines.append(ap)
with open(os.path.join(objdir, "ofm.json"), "w") as fh:
    json.dump(ofm, fh, indent=1)
print("\n".join(lines))
PYEOF
PROD_SOURCES=()
while IFS= read -r line; do PROD_SOURCES+=("$line"); done < build/production-incremental/sources.txt
swiftc -parse-as-library -target arm64-apple-macosx15.0 -swift-version 5 -incremental -c \
  -output-file-map build/production-incremental/ofm.json \
  -module-cache-path build/module-cache-production -module-name ChargeGarden \
  "${PROD_SOURCES[@]}" \
  -framework SwiftUI -framework AppKit -framework IOKit -framework ServiceManagement \
  -framework AppIntents -framework Charts -framework CoreAudio \
  > build/app-typecheck.log 2>&1 &
TYPECHECK_PID=$!

# Incremental compilation with a persistent output-file-map: object files and swiftdeps survive
# between runs in build/harness-incremental, so a no-change gate recompiles nothing (measured
# 0.8 s instead of 75.7 s) and a one-file change recompiles only its dependency cone (measured
# 2.2 s). First-time or clean checkouts pay one full compile (~120 s, file-by-file instead of
# batched); every later run is fast. This is the same mechanism Xcode uses.
mkdir -p build/harness-incremental
# Stale-object guard: swiftc's incremental driver does not revalidate objects when the compile
# flags themselves change, so stamp the object directory with the exact flag set and wipe it
# when the flags drift. Source edits are handled by swiftdeps; this is only for script edits.
FLAGS_STAMP="parse-as-library swift-version-5 SELF_TEST Onone incremental"
if [ "$(cat build/harness-incremental/flags.stamp 2>/dev/null || true)" != "$FLAGS_STAMP" ]; then
  rm -rf build/harness-incremental
  mkdir -p build/harness-incremental
  echo "$FLAGS_STAMP" > build/harness-incremental/flags.stamp
fi
python3 -I - build/harness-incremental "${SOURCES[@]}" <<'PYEOF'
import json, os, sys
objdir = os.path.abspath(sys.argv[1])
sources = sys.argv[2:]
ofm = {"": {"swift-dependencies": os.path.join(objdir, "master.swiftdeps")}}
for f in sources:
    base = os.path.basename(f).replace(".swift", "") + "-" + os.path.basename(os.path.dirname(os.path.abspath(f)))
    ofm[os.path.abspath(f)] = {
        "object": os.path.join(objdir, base + ".o"),
        "swift-dependencies": os.path.join(objdir, base + ".swiftdeps"),
    }
with open(os.path.join(objdir, "ofm.json"), "w") as fh:
    json.dump(ofm, fh, indent=1)
PYEOF
# /bin/bash on macOS is 3.2 (no mapfile), so read the absolute paths line by line.
ABS_SOURCES=()
while IFS= read -r line; do ABS_SOURCES+=("$line"); done < <(python3 -I -c "import json; print('\n'.join(k for k in json.load(open('build/harness-incremental/ofm.json')) if k))")
swiftc -parse-as-library -swift-version 5 -D SELF_TEST -incremental \
  -output-file-map build/harness-incremental/ofm.json \
  -module-cache-path build/module-cache-harness -module-name ChargeGardenHarness \
  "${ABS_SOURCES[@]}" \
  -o build/headless-checks \
  -framework SwiftUI -framework AppKit -framework IOKit -framework ServiceManagement \
  -framework AppIntents -framework Charts -framework CoreAudio
build/headless-checks

if ! wait "$TYPECHECK_PID"; then
  echo "production compile typecheck failed:" >&2
  cat build/app-typecheck.log >&2
  exit 1
fi
echo "production compile typecheck passed."
