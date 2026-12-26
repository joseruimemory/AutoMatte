#!/bin/bash
# Builds AutoMatte Ray.app and the automatte command-line tool into build/.
# Ad-hoc signed: fine for your own Mac. For distribution, sign with a Developer ID and notarise.
set -euo pipefail
cd "$(dirname "$0")/.."

swift build -c release --product AutoMatteApp
swift build -c release --product automatte
BIN="$(swift build -c release --show-bin-path)"

APP="build/AutoMatte Ray.app"
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources"
cp -f "$BIN/AutoMatteApp" "$APP/Contents/MacOS/AutoMatte"
cp -f Resources/Info.plist "$APP/Contents/Info.plist"
cp -Rf Resources/en.lproj Resources/pt-PT.lproj "$APP/Contents/Resources/"
# pt (Portuguese without a region) gets the PT-PT text, as in Raybox and the other Ray Guns.
rm -rf "$APP/Contents/Resources/pt.lproj"
cp -R Resources/pt-PT.lproj "$APP/Contents/Resources/pt.lproj"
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
# Signature. With RAYGUN_SIGN_IDENTITY set to a Developer ID ("Developer ID Application: …"), the app and the tool are
# signed with the hardened runtime and a secure timestamp, as notarisation requires; the same variable serves all 13 Ray
# Guns. The same certificate every time also keeps the Accessibility permission across builds (the ray gun needs it).
# Without it, the signature is ad hoc: this Mac only, not notarisable, and the permission is asked again after a build.
if [ -n "${RAYGUN_SIGN_IDENTITY:-}" ]; then
  codesign --force --options runtime --timestamp --sign "$RAYGUN_SIGN_IDENTITY" "$APP"
  cp -f "$BIN/automatte" build/automatte
  codesign --force --options runtime --timestamp --sign "$RAYGUN_SIGN_IDENTITY" build/automatte
  echo "Built $APP and build/automatte (signed: $RAYGUN_SIGN_IDENTITY, hardened runtime, timestamp)"
else
  echo "warning: RAYGUN_SIGN_IDENTITY is not set: signing ad hoc (this Mac only, not notarisable)" >&2
  codesign --force --sign - --timestamp=none "$APP"
  cp -f "$BIN/automatte" build/automatte
  codesign --force --sign - --timestamp=none build/automatte
  echo "Built $APP and build/automatte (signed: ad hoc)"
fi
