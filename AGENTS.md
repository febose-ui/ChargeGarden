# Source of truth
This directory is the source checkout for ChargeGarden and the earlier AlDente pricing-page copy. Native source is `NativeApp/*.swift`; the modified GPL batt helper source is `NativeApp/Backend/`. `build/`, bundled source archives, helper binaries, and `~/Applications/ChargeGarden.app` are generated copies: edit source then rebuild. `assets/` contains vendored website assets.

## Checks
- Native: `scripts/build-app.sh` then `scripts/check-native.sh` (252 native checks, App Intents metadata extraction, code-signature verification).
- Backend: `scripts/build-backend.sh` with Go 1.24.5+; override its executable with `CHARGEGARDEN_GO`. Covers 134 results (130 tests + 4 package results) in daemon/client/config/SMC packages. Rebuild app after helper changes so its source archive and executable match.
- Charging integration needs the user's interactive administrator setup. Do not claim hardware writes, full calibration, reboot/lid behavior or MagSafe were verified without exercising them.
- Earlier website: `npm run check` (3 content, 83 asset and 6 HTTP checks).
