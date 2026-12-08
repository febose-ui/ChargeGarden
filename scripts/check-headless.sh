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
swiftc -parse-as-library -swift-version 5 -D SELF_TEST "${SOURCES[@]}" \
  -o build/headless-checks \
  -framework SwiftUI -framework AppKit -framework IOKit -framework ServiceManagement \
  -framework AppIntents -framework Charts -framework CoreAudio
build/headless-checks
