#!/bin/bash
# Back up the installed app (timestamped, kept forever), install build/ChargeGarden.app, relaunch in the background.
set -euo pipefail
cd "$(dirname "$0")/.."
DEST="$HOME/Applications/ChargeGarden.app"; mkdir -p "$HOME/Applications/backups"
if [ -d "$DEST" ]; then
  V=$(/usr/libexec/PlistBuddy -c "Print :CFBundleShortVersionString" "$DEST/Contents/Info.plist")
  cp -R "$DEST" "$HOME/Applications/backups/ChargeGarden-$V-$(date +%Y%m%d-%H%M%S).app"
fi
pkill -x ChargeGarden || true; sleep 2
rm -rf "$DEST"; cp -R build/ChargeGarden.app "$DEST"
codesign --verify --deep --strict "$DEST"
open -g "$DEST"
echo "Installed $(/usr/libexec/PlistBuddy -c "Print :CFBundleShortVersionString" "$DEST/Contents/Info.plist")"
