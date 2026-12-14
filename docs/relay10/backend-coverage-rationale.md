# R3 backend package coverage rationale — 13 Dec 2026

Measured by `build/r3/build-after-install-seams.log` / `build/r3/checks-after-install-seams.jsonl`: 416 passing test results, 0 failing test results, 14 passing package results, 0 failing package results; total 51.9% statement coverage. Race, vet, six fuzz smoke windows and allocation benchmarks are in the same gate. Separately, all six fuzz targets completed 120-second exit-zero windows in `build/r3/fuzz120/`.

| Package | Coverage | Disposition |
|---|---:|---|
| `cmd/batt` | 52.9% | Written exception: the remaining statements are privileged install/uninstall orchestration, terminal GUI launch and hardware-mutating command paths that cannot be executed safely in the unprivileged gate. Covered behavior includes flag/argument parsing, power-command endpoint wiring, enable/disable pairs, status text/JSON shape, daemon diagnostics, stable exit-code mapping and 120 s CLI fuzzing. |
| `cmd/chargegarden-inspect` | 0.0% | Written exception: a read-only developer diagnostic whose whole purpose is opening the real SMC and printing key presence/values. It has no production control flow and no safe fake because the diagnostic is specifically the hardware probe. |
| `pkg/apierror` | 71.4% | Meets 70%. |
| `pkg/calibration` | type-only package | Written exception: phase/action/state/status structs and constants; behavior lives in `pkg/daemon`, where calibration state machines are tested. |
| `pkg/client` | 80.3% | Meets 70%; malformed response and SSE parsing/cancellation contracts are covered. |
| `pkg/compatibility` | 100.0% | Meets 70%. |
| `pkg/config` | 82.0% | Meets 70%; corruption tolerance, mutation/export/timer contracts and 120 s fuzzing are covered. |
| `pkg/daemon` | 50.3% | Written exception: the uncovered remainder is concentrated in the launchd server lifecycle, real powerkit/powermetrics reads, SMC writes, sleep assertions and long-running maintain/calibration loops that would mutate charging state or require unavailable hardware. Covered behavior includes API validation/error envelopes, scheduler/calibration state machines, Garden care/heat/discharge/sleep decisions, IPC strictness, history restart behavior, concurrency races and 120 s fuzzing. |
| `pkg/events` | 92.9% | Meets 70%. |
| `pkg/gui` | 13.4% | Written exception: most statements instantiate a live native systray/Objective-C menu or call privileged AppleScript install flows; opening UI is outside the headless backend gate. The testable menu state machine, calibration titles, countdown copy, transition-notification selection and shell escaping are covered. |
| `pkg/powerinfo` | type-only package | Written exception: JSON transport structs and battery-state constants; interpretation behavior is tested in `cmd/batt` and `pkg/client`. |
| `pkg/smc` | 37.7% | Written exception: direct IOKit/SMC key access. Further coverage requires physical Apple-Silicon battery hardware and can mutate charging/adapter/LED state, which the revolution rules explicitly forbid in the automated phases. Pure key decoding and safe error paths already have tests. |
| `pkg/utils/atomicfile` | 63.6% | Written exception: successful atomic replace, durability ordering, permissions and concurrent writers plus missing-directory cleanup are covered. The remaining statements require kernel filesystem failures inside `write`, `fsync`, `close` or directory `fsync`; Go cannot portably inject those faults without changing production code purely for coverage. |
| `pkg/utils/daemon` | 86.4% | Meets 70%; install/uninstall uses fake filesystem and launchctl seams. |
| `pkg/utils/osver` | 97.6% | Meets 70%. |
| `pkg/utils/ptr` | 100.0% | Meets 70%. |
| `pkg/version` | constant-only package | Written exception: two linker-populated version strings and no behavior. |
| `hack` | template-only package | Written exception: embedded launchd plist template text; install substitution behavior is tested through `pkg/utils/daemon`. |

The ratchet is raised to 51.5%, below the measured 51.9% but far above the inherited 42.5%, so future regressions fail without making unrelated platform coverage noise a flaky gate.
