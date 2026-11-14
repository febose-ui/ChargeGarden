#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."
mkdir -p build
swiftc -parse-as-library -swift-version 5 -D SELF_TEST NativeApp/*.swift -o build/native-checks -framework SwiftUI -framework AppKit -framework IOKit -framework ServiceManagement -framework AppIntents -framework Charts -framework CoreAudio
build/native-checks
codesign --verify --deep --strict build/ChargeGarden.app
