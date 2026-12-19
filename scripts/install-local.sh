#!/bin/bash
# Stage and verify the replacement before touching the installed app. Keep the previous
# bundle recoverable until LaunchServices accepts the new one and the launch succeeds.
set -euo pipefail
cd "$(dirname "$0")/.."
LSREGISTER=/System/Library/Frameworks/CoreServices.framework/Versions/A/Frameworks/LaunchServices.framework/Versions/A/Support/lsregister
SOURCE="$PWD/build/ChargeGarden.app"
DEST="$HOME/Applications/ChargeGarden.app"
[ -d "$SOURCE" ] || { echo "build/ChargeGarden.app missing: run scripts/build-app.sh first" >&2; exit 1; }
codesign --verify --deep --strict "$SOURCE"
mkdir -p "$HOME/Applications"
STAGE=$(mktemp -d "$HOME/Applications/.chargegarden-install.XXXXXXXX")
PREVIOUS="$STAGE/ChargeGarden-previous.app"
NEXT="$STAGE/ChargeGarden.app"
installed=0
cleanup() {
  local rc=$?
  trap - EXIT
  if [ "$rc" -ne 0 ]; then
    if [ "$installed" = 1 ]; then
      "$LSREGISTER" -u "$DEST" 2>/dev/null || true
      mv "$DEST" "$NEXT"
    fi
    if [ -d "$PREVIOUS" ]; then
      mv "$PREVIOUS" "$DEST"
      "$LSREGISTER" -f "$DEST" || true
    fi
  fi
  rm -rf "$NEXT"
  rmdir "$STAGE" 2>/dev/null || echo "Previous app retained at $PREVIOUS" >&2
  exit "$rc"
}
trap cleanup EXIT
ditto "$SOURCE" "$NEXT"
codesign --verify --deep --strict "$NEXT"
VERSION=$(/usr/libexec/PlistBuddy -c "Print :CFBundleShortVersionString" "$NEXT/Contents/Info.plist")
if pgrep -x ChargeGarden >/dev/null; then
  pkill -x ChargeGarden || true
  for ((i=0; i<50; i++)); do
    pgrep -x ChargeGarden >/dev/null || break
    sleep 0.1
  done
  if pgrep -x ChargeGarden >/dev/null; then echo "ChargeGarden is still running" >&2; exit 1; fi
fi
if [ -d "$DEST" ]; then
  mv "$DEST" "$PREVIOUS"
  "$LSREGISTER" -u "$DEST" 2>/dev/null || true
fi
mv "$NEXT" "$DEST"
installed=1
codesign --verify --deep --strict "$DEST"
"$LSREGISTER" -u "$SOURCE" 2>/dev/null || true
"$LSREGISTER" -f "$DEST"
open -g "$DEST"
if [ -d "$PREVIOUS" ]; then /usr/bin/trash "$PREVIOUS" || true; fi
echo "Installed $VERSION"
