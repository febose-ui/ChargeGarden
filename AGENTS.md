# Source of truth
This directory is the source checkout for ChargeGarden and the earlier AlDente pricing-page copy. Native source is `NativeApp/*.swift`; the modified GPL batt helper source is `NativeApp/Backend/`. `build/`, bundled source archives, helper binaries, and `~/Applications/ChargeGarden.app` are generated copies: edit source then rebuild. `assets/` contains vendored website assets.

## Checks
- Native: `scripts/build-app.sh` then `scripts/check-native.sh` (1302 native checks, App Intents metadata extraction, code-signature verification).
- Headless: `scripts/check-headless.sh` compiles the app sources without the GUI-driven checks and runs deterministic property tests (chart sampler, chart inspection, daily record, schedule date math, readout ordering, widget order, automation URLs, settings migration, parser robustness) plus the Insights regressions. It never creates an NSApplication, window or status item, so nothing appears on screen.
- Backend: `scripts/build-backend.sh` with Go 1.24.5+; override its executable with `CHARGEGARDEN_GO`. Covers 163 results (159 tests and subtests + 4 package results) in daemon/client/config/SMC packages; config and daemon include fuzz targets (`go test -fuzz=...`) for the config loader, MagSafe decoder and energy-plist parser. Rebuild app after helper changes so its source archive and executable match.
- Charging integration needs the user's interactive administrator setup. Do not claim hardware writes, full calibration, reboot/lid behavior or MagSafe were verified without exercising them.
- Earlier website: `npm run check` (3 content, 83 asset and 6 HTTP checks).
