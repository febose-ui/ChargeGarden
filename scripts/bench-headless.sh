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
swiftc ${BENCH_FLAGS:--O} -parse-as-library -swift-version 5 -D SELF_TEST "${SOURCES[@]}" scripts/headless-checks/Bench.swift \
  -o build/bench-headless \
  -framework SwiftUI -framework AppKit -framework IOKit -framework ServiceManagement \
  -framework AppIntents -framework Charts -framework CoreAudio
build/bench-headless
