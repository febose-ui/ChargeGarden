#!/bin/bash
set -uo pipefail
cd "$(dirname "$0")/.."
# The 26-mode byte-identical render proof is strict but expensive (measured 17.3 min when
# cold/loaded in relay10), so the fast standard gate keeps it opt-in. CI or a release-style
# verification can request it explicitly without weakening either proof.
RENDER_DETERMINISM="${GATE_RENDER_DETERMINISM:-0}"
for arg in "$@"; do
  case "$arg" in
    --render-determinism) RENDER_DETERMINISM=1 ;;
    *) echo "usage: scripts/gate-all.sh [--render-determinism]" >&2; exit 2 ;;
  esac
done
mkdir -p build/gate-all
RESULTS=build/gate-all/results.tsv
: > "$RESULTS"

print_table() {
  python3 -I - "$RESULTS" <<'PY'
import re
import sys

rows = []
for line in open(sys.argv[1], encoding="utf-8"):
    name, status, log = line.rstrip("\n").split("\t")
    text = open(log, encoding="utf-8", errors="replace").read()
    detail = ""
    if name == "headless":
        count = re.search(r"All harness checks passed \((\d+) checks\)", text)
        production = "production compile typecheck passed" in text
        detail = f"{count.group(1)} harness checks" if count else "harness count not found"
        if production:
            detail += "; production compile passed"
    elif name == "backend":
        count = re.search(r"backend gate: ([^\n]+)", text)
        detail = count.group(1) if count else "backend count not found"
    elif name == "website":
        content = re.search(r"Passed 28 content/localisation/accessibility checks and (\d+) local asset checks; page weights ([^\n]+)", text)
        http = re.search(r"Passed (\d+) HTTP route checks", text)
        if content and http:
            detail = f"28 content/localisation/accessibility + {content.group(1)} asset + {http.group(1)} HTTP checks; page weights {content.group(2)}"
        else:
            detail = "website count not found"
    elif name == "bench":
        measurements = len(re.findall(r"\s\d+\.\d{4} ms$", text, re.M))
        detail = f"{measurements} benchmark measurements"
    elif name == "build-app":
        detail = "app bundle built" if re.search(r"Built .*/ChargeGarden\.app", text) else "app bundle output not found"
    rows.append((name, "PASS" if status == "0" else "FAIL", detail, log))

width = max([8] + [len(row[0]) for row in rows])
print(f"{'STEP':<{width}}  RESULT  COUNTS")
print(f"{'-' * width}  ------  ------")
for name, result, detail, _ in rows:
    print(f"{name:<{width}}  {result:<6}  {detail}")
PY
}

run_step() {
  name="$1"; shift
  log="build/gate-all/$name.log"
  printf 'RUN  %s\n' "$name"
  "$@" > "$log" 2>&1
  status=$?
  printf '%s\t%s\t%s\n' "$name" "$status" "$log" >> "$RESULTS"
  if [ "$status" -ne 0 ]; then
    printf 'FAIL %s (exit %s; see %s)\n\n' "$name" "$status" "$log"
    print_table
    exit "$status"
  fi
  printf 'PASS %s\n' "$name"
}

run_step headless scripts/check-headless.sh
run_step backend scripts/build-backend.sh
run_step website npm run check
run_step bench scripts/bench-headless.sh
run_step build-app scripts/build-app.sh
if [ "$RENDER_DETERMINISM" = "1" ]; then
  run_step render-determinism scripts/check-render-determinism.sh build/render-determinism
fi
printf '\n'
print_table
