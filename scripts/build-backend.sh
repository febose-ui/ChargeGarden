#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/../NativeApp/Backend"
mkdir -p ../../build
TASK_GO="${CHARGEGARDEN_GO:-go}"
HELPER_RELEASE="$(cat ../Resources/chargegarden-helper-version.txt)"
"$TASK_GO" version
CGO_CFLAGS='-mmacosx-version-min=15.0' CGO_LDFLAGS='-mmacosx-version-min=15.0 -Wl,-no_warn_duplicate_libraries' MACOSX_DEPLOYMENT_TARGET=15.0 "$TASK_GO" test -json ./pkg/daemon ./pkg/client ./pkg/config ./pkg/smc ./pkg/events > ../../build/backend-checks.jsonl
# Fuzz the hand-editable/pasted-byte parsers for a small deterministic smoke window, then run
# the allocation benchmarks. Their wall-clock output is evidence, not a flaky timing assertion.
CGO_CFLAGS='-mmacosx-version-min=15.0' CGO_LDFLAGS='-mmacosx-version-min=15.0 -Wl,-no_warn_duplicate_libraries' MACOSX_DEPLOYMENT_TARGET=15.0 "$TASK_GO" test ./pkg/config -run '^$' -fuzz FuzzFileLoadAndReaders -fuzztime 3s > ../../build/backend-fuzz-config.log 2>&1
CGO_CFLAGS='-mmacosx-version-min=15.0' CGO_LDFLAGS='-mmacosx-version-min=15.0 -Wl,-no_warn_duplicate_libraries' MACOSX_DEPLOYMENT_TARGET=15.0 "$TASK_GO" test ./pkg/config -run '^$' -fuzz FuzzParseControlMagSafeMode -fuzztime 3s > ../../build/backend-fuzz-magsafe.log 2>&1
CGO_CFLAGS='-mmacosx-version-min=15.0' CGO_LDFLAGS='-mmacosx-version-min=15.0 -Wl,-no_warn_duplicate_libraries' MACOSX_DEPLOYMENT_TARGET=15.0 "$TASK_GO" test ./pkg/daemon -run '^$' -fuzz FuzzParseEnergyProcesses -fuzztime 3s > ../../build/backend-fuzz-energy.log 2>&1
CGO_CFLAGS='-mmacosx-version-min=15.0' CGO_LDFLAGS='-mmacosx-version-min=15.0 -Wl,-no_warn_duplicate_libraries' MACOSX_DEPLOYMENT_TARGET=15.0 "$TASK_GO" test ./pkg/daemon -run '^$' -bench 'Benchmark(MaintainLoopLegacy|GardenSave|UnifiedTelemetryEncoding|LoopRecorderAdd)' -benchtime=100x -benchmem > ../../build/backend-benchmarks.txt 2>&1
CGO_CFLAGS='-mmacosx-version-min=15.0' CGO_LDFLAGS='-mmacosx-version-min=15.0 -Wl,-no_warn_duplicate_libraries' MACOSX_DEPLOYMENT_TARGET=15.0 "$TASK_GO" build -ldflags "-X github.com/charlie0129/batt/pkg/version.Version=$HELPER_RELEASE" -o ../Resources/batt ./cmd/batt
