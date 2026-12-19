#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."
mkdir -p build
# ChecksSwarm files depend on the headless harness and run in check-headless.sh.
sources=()
for file in NativeApp/*.swift; do
  case "$file" in NativeApp/ChecksSwarm*.swift) continue ;; esac
  sources+=("$file")
done
swiftc -parse-as-library -swift-version 5 -whole-module-optimization -D SELF_TEST "${sources[@]}" -o build/native-checks -framework SwiftUI -framework AppKit -framework IOKit -framework ServiceManagement -framework AppIntents -framework Charts -framework CoreAudio
build/native-checks
codesign --verify --deep --strict build/ChargeGarden.app
