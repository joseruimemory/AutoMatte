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
# The icon. Resources/Icons/ holds a private icon that is not part of the repository (an Icon Composer file,
# light and dark, compiled into Assets.car, and the two Dock images for while the app is open). Without it,
# the app gets the plain icon in Resources/AppIcon.icns.
if [ -d Resources/Icons/AppIcon.icon ]; then
  xcrun actool Resources/Icons/AppIcon.icon --compile "$APP/Contents/Resources" --platform macosx \
    --minimum-deployment-target 14.0 --app-icon AppIcon \
    --output-partial-info-plist "$(mktemp -d)/partial.plist" >/dev/null
  cp -f Resources/Icons/AppIcon.icns "$APP/Contents/Resources/AppIcon.icns"
  cp -f Resources/Icons/AppIconOpen_Light.png Resources/Icons/AppIconOpen_Dark.png "$APP/Contents/Resources/"
else
  cp -f Resources/AppIcon.icns "$APP/Contents/Resources/AppIcon.icns"
fi
codesign --force --sign - --timestamp=none "$APP" >/dev/null

cp -f "$BIN/automatte" build/automatte
codesign --force --sign - --timestamp=none build/automatte >/dev/null

echo "Built $APP and build/automatte"
