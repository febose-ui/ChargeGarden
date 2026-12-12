#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/../NativeApp/Backend"
mkdir -p ../../build
TASK_GO="${CHARGEGARDEN_GO:-go}"
HELPER_RELEASE="$(cat ../Resources/chargegarden-helper-version.txt)"
"$TASK_GO" version
export CGO_CFLAGS='-mmacosx-version-min=15.0' CGO_LDFLAGS='-mmacosx-version-min=15.0 -Wl,-no_warn_duplicate_libraries' MACOSX_DEPLOYMENT_TARGET=15.0
# The test suite, the four fuzz smoke windows and the allocation benchmarks are
# independent jobs writing separate logs, so they run concurrently and the wall-clock is the
# longest of them instead of their sum (measured: 22–26 s sequential, ~14 s parallel). The
# 3 s fuzz windows and 100x benchmark iterations are unchanged — evidence, not weakened gates.
"$TASK_GO" test -json ./... > ../../build/backend-checks.jsonl 2>&1 &
TEST_PID=$!
"$TASK_GO" test ./pkg/config -run '^$' -fuzz FuzzFileLoadAndReaders -fuzztime 3s > ../../build/backend-fuzz-config.log 2>&1 &
FUZZ1=$!
"$TASK_GO" test ./pkg/config -run '^$' -fuzz FuzzParseControlMagSafeMode -fuzztime 3s > ../../build/backend-fuzz-magsafe.log 2>&1 &
FUZZ2=$!
"$TASK_GO" test ./pkg/daemon -run '^$' -fuzz FuzzParseEnergyProcesses -fuzztime 3s > ../../build/backend-fuzz-energy.log 2>&1 &
FUZZ3=$!
"$TASK_GO" test ./pkg/daemon -run '^$' -fuzz FuzzDecodeJSONDocument -fuzztime 3s > ../../build/backend-fuzz-ipc.log 2>&1 &
FUZZ4=$!
"$TASK_GO" test ./pkg/daemon -run '^$' -bench 'Benchmark(MaintainLoopLegacy|GardenSave|UnifiedTelemetryEncoding|LoopRecorderAdd)' -benchtime=100x -benchmem > ../../build/backend-benchmarks.txt 2>&1 &
BENCH=$!
FAILED=0
for pid in "$TEST_PID" "$FUZZ1" "$FUZZ2" "$FUZZ3" "$FUZZ4" "$BENCH"; do wait "$pid" || FAILED=1; done
if [ "$FAILED" -ne 0 ]; then echo "backend tests/fuzz/benchmarks failed — see build/backend-*.log" >&2; exit 1; fi
python3 -I - ../../build/backend-checks.jsonl <<'PYEOF'
import json
import sys

passing_tests = 0
failing_tests = 0
passing_packages = 0
failing_packages = 0
for line in open(sys.argv[1], encoding="utf-8"):
    try:
        event = json.loads(line)
    except json.JSONDecodeError:
        continue
    is_test = "Test" in event
    if event.get("Action") == "pass":
        if is_test:
            passing_tests += 1
        else:
            passing_packages += 1
    elif event.get("Action") == "fail":
        if is_test:
            failing_tests += 1
        else:
            failing_packages += 1
print(f"backend gate: {passing_tests} passing test results, {failing_tests} failing test results, {passing_packages} passing package results, {failing_packages} failing package results")
if failing_tests or failing_packages:
    raise SystemExit(1)
PYEOF
"$TASK_GO" build -buildvcs=false -ldflags "-X github.com/charlie0129/batt/pkg/version.Version=$HELPER_RELEASE" -o ../Resources/batt ./cmd/batt
