#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."
APP="$PWD/build/ChargeGarden.app"
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources"
sources=()
for file in "$PWD"/NativeApp/*.swift; do
  case "${file##*/}" in Checks*.swift|ParityChecks*.swift) continue ;; esac
  sources+=("$file")
done
swiftc -parse-as-library -target arm64-apple-macosx15.0 -swift-version 5 -O -whole-module-optimization -module-name ChargeGarden -emit-const-values-path build/ChargeGarden.swiftconstvalues -Xfrontend -const-gather-protocols-file -Xfrontend scripts/const-protocols.json "${sources[@]}" -o "$APP/Contents/MacOS/ChargeGarden" -framework SwiftUI -framework AppKit -framework IOKit -framework ServiceManagement -framework AppIntents -framework Charts -framework CoreAudio
# Deterministic source archive: sorted names, normalized mtimes and no gzip timestamp, so a
# rebuild of unchanged Backend source reproduces the same tracked archive instead of churning it.
STAGE=$(mktemp -d)
trap 'rm -rf "$STAGE"' EXIT
cp -R NativeApp/Backend "$STAGE/Backend"
find "$STAGE" -exec touch -t 200001010000 {} +
(cd "$STAGE" && find Backend | LC_ALL=C sort | COPYFILE_DISABLE=1 tar --no-recursion -cf - -T - | gzip -n) > NativeApp/Resources/chargegarden-backend-source.tar.gz
rm -rf "$STAGE"; trap - EXIT
for strings_file in NativeApp/Resources/*.lproj/*.strings; do plutil -lint "$strings_file" >/dev/null; done
cp -R NativeApp/Resources/* "$APP/Contents/Resources/"
cat > "$APP/Contents/Info.plist" <<'PLIST'
<?xml version="1.0" encoding="UTF-8"?><!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd"><plist version="1.0"><dict><key>CFBundleIdentifier</key><string>local.chargegarden.app</string><key>CFBundleName</key><string>ChargeGarden</string><key>CFBundleExecutable</key><string>ChargeGarden</string><key>CFBundleIconFile</key><string>ChargeGarden.icns</string><key>CFBundlePackageType</key><string>APPL</string><key>CFBundleDevelopmentRegion</key><string>en</string><key>CFBundleLocalizations</key><array><string>en</string><string>pt</string></array><key>CFBundleShortVersionString</key><string>3.2.8</string><key>CFBundleVersion</key><string>3.2.8</string><key>LSMinimumSystemVersion</key><string>15.0</string><key>CFBundleURLTypes</key><array><dict><key>CFBundleURLName</key><string>ChargeGarden automation</string><key>CFBundleURLSchemes</key><array><string>chargegarden</string></array></dict></array><key>NSHighResolutionCapable</key><true/></dict></plist>
PLIST
printf '%s\n' "${sources[@]}" > build/native-sources.list
printf '%s\n' "$PWD/build/ChargeGarden.swiftconstvalues" > build/native-const.list
xcrun appintentsmetadataprocessor --output "$APP/Contents/Resources" --toolchain-dir "$(xcode-select -p)/Toolchains/XcodeDefault.xctoolchain" --module-name ChargeGarden --sdk-root "$(xcrun --show-sdk-path)" --xcode-version "$(xcodebuild -version | tail -1 | awk '{print $3}')" --platform-family macOS --deployment-target 15.0 --target-triple arm64-apple-macosx15.0 --source-file-list "$PWD/build/native-sources.list" --swift-const-vals-list "$PWD/build/native-const.list"
TOOLCHAIN="$(xcode-select -p)/Toolchains/XcodeDefault.xctoolchain"
for strings_file in NativeApp/Resources/*.lproj/AppShortcuts.strings; do
    "$TOOLCHAIN/usr/bin/appshortcutstringsprocessor" --source-file "$strings_file" --input-data-path "$APP/Contents/Resources/Metadata.appintents" --platform-family macOS --deployment-target 15.0
done
codesign --force --deep --sign - "$APP"
printf 'Built %s\n' "$APP"
