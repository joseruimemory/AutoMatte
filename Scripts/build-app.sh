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
[ -f Resources/AppIcon.icns ] && cp -f Resources/AppIcon.icns "$APP/Contents/Resources/AppIcon.icns"
codesign --force --sign - --timestamp=none "$APP" >/dev/null

cp -f "$BIN/automatte" build/automatte
codesign --force --sign - --timestamp=none build/automatte >/dev/null

echo "Built $APP and build/automatte"
