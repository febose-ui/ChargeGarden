#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/../NativeApp/Backend"
mkdir -p ../../build
TASK_GO="${CHARGEGARDEN_GO:-go}"
HELPER_RELEASE="$(cat ../Resources/chargegarden-helper-version.txt)"
"$TASK_GO" version
"$TASK_GO" test -json ./pkg/daemon ./pkg/client ./pkg/config ./pkg/smc > ../../build/backend-checks.jsonl
CGO_CFLAGS='-mmacosx-version-min=15.0' CGO_LDFLAGS='-mmacosx-version-min=15.0' MACOSX_DEPLOYMENT_TARGET=15.0 "$TASK_GO" build -ldflags "-X github.com/charlie0129/batt/pkg/version.Version=$HELPER_RELEASE" -o ../Resources/batt ./cmd/batt
