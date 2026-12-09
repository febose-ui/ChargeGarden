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
# Typecheck the production (non-SELF_TEST) compile in parallel: the Checks files compile away
# unless their accessors are gated exactly right, and only this catches a leak — the harness
# build cannot, because it defines SELF_TEST. A full -O build is unnecessary; typechecking
# catches every name/scope error. It runs concurrently with the harness compile, so on a
# multi-core machine it adds no wall-clock time to the gate.
swiftc -parse-as-library -target arm64-apple-macosx15.0 -swift-version 5 -typecheck \
  -module-cache-path build/module-cache-typecheck \
  -module-name ChargeGarden NativeApp/*.swift \
  -framework SwiftUI -framework AppKit -framework IOKit -framework ServiceManagement \
  -framework AppIntents -framework Charts -framework CoreAudio \
  > build/app-typecheck.log 2>&1 &
TYPECHECK_PID=$!

swiftc -parse-as-library -swift-version 5 -D SELF_TEST \
  -module-cache-path build/module-cache-harness "${SOURCES[@]}" \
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
