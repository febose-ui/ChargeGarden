#!/bin/bash
# Install build/ChargeGarden.app as the one and only copy, then relaunch it in the background.
# The previous app goes to the Trash (recoverable until emptied) and is unregistered from
# LaunchServices, so Spotlight, Open With and Shortcuts never see more than one ChargeGarden.
set -euo pipefail
cd "$(dirname "$0")/.."
LSREGISTER=/System/Library/Frameworks/CoreServices.framework/Versions/A/Frameworks/LaunchServices.framework/Versions/A/Support/lsregister
DEST="$HOME/Applications/ChargeGarden.app"
[ -d build/ChargeGarden.app ] || { echo "build/ChargeGarden.app missing: run scripts/build-app.sh first" >&2; exit 1; }
pkill -x ChargeGarden || true; sleep 2
if [ -d "$DEST" ]; then
  V=$(/usr/libexec/PlistBuddy -c "Print :CFBundleShortVersionString" "$DEST/Contents/Info.plist")
  "$LSREGISTER" -u "$DEST" 2>/dev/null || true
  mv "$DEST" "$HOME/.Trash/ChargeGarden-$V-replaced-$(date +%Y%m%d-%H%M%S).app"
fi
cp -R build/ChargeGarden.app "$DEST"
codesign --verify --deep --strict "$DEST"
# The build output is a second registered copy of the app; keep only the installed one visible.
"$LSREGISTER" -u "$PWD/build/ChargeGarden.app" 2>/dev/null || true
"$LSREGISTER" -f "$DEST"
open -g "$DEST"
echo "Installed $(/usr/libexec/PlistBuddy -c "Print :CFBundleShortVersionString" "$DEST/Contents/Info.plist")"
