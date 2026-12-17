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
  xcrun actool "$PWD/Resources/Icons/AppIcon.icon" --compile "$PWD/$APP/Contents/Resources" --platform macosx \
    --minimum-deployment-target 14.0 --app-icon AppIcon \
    --output-partial-info-plist "$(mktemp -d)/partial.plist" >/dev/null
  cp -f Resources/Icons/AppIcon.icns "$APP/Contents/Resources/AppIcon.icns"
  cp -f Resources/Icons/AppIconOpen_Light.png Resources/Icons/AppIconOpen_Dark.png "$APP/Contents/Resources/"
else
  cp -f Resources/AppIcon.icns "$APP/Contents/Resources/AppIcon.icns"
fi
# The signature. With the same certificate every time, macOS keeps the Accessibility permission across builds (the
# ray gun needs it); an ad-hoc signature changes with each build, and the permission has to be given again. A
# certificate can be named in AUTOMATTE_SIGN_IDENTITY; otherwise the first "Developer ID Application" in the
# keychain, and only without one, ad hoc.
IDENTITY="${AUTOMATTE_SIGN_IDENTITY:-$(security find-identity -v -p codesigning 2>/dev/null | awk -F'"' '/Developer ID Application/ { print $2; exit }')}"
codesign --force --sign "${IDENTITY:--}" --timestamp=none "$APP" >/dev/null
echo "signed: ${IDENTITY:-ad hoc}"

cp -f "$BIN/automatte" build/automatte
codesign --force --sign - --timestamp=none build/automatte >/dev/null

echo "Built $APP and build/automatte"
