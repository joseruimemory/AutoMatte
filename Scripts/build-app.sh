#!/bin/bash
# Builds AutoMatte.app and the automatte command-line tool into build/.
# Ad-hoc signed: fine for your own Mac. For distribution, sign with a Developer ID and notarise.
set -euo pipefail
cd "$(dirname "$0")/.."

swift build -c release --product AutoMatteApp
swift build -c release --product automatte
BIN="$(swift build -c release --show-bin-path)"

APP="build/AutoMatte.app"
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources"
cp -f "$BIN/AutoMatteApp" "$APP/Contents/MacOS/AutoMatte"
cp -f Resources/Info.plist "$APP/Contents/Info.plist"
cp -Rf Resources/en.lproj Resources/pt-PT.lproj "$APP/Contents/Resources/"
# The icon: the Icon Composer file (light and dark) goes into Assets.car; the .icns stays for macOS 14 and 15.
xcrun actool Resources/Icons/AppIcon.icon --compile "$APP/Contents/Resources" --platform macosx \
  --minimum-deployment-target 14.0 --app-icon AppIcon \
  --output-partial-info-plist "$(mktemp -d)/partial.plist" >/dev/null
cp -f Resources/AppIcon.icns "$APP/Contents/Resources/AppIcon.icns"
# The open aperture, shown in the Dock while pictures are being cut out.
cp -f Resources/Icons/AppIconOpen_Light.png Resources/Icons/AppIconOpen_Dark.png "$APP/Contents/Resources/"
codesign --force --sign - --timestamp=none "$APP" >/dev/null

cp -f "$BIN/automatte" build/automatte
codesign --force --sign - --timestamp=none build/automatte >/dev/null

echo "Built $APP and build/automatte"
