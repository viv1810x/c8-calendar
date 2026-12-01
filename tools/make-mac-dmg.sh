#!/bin/bash
# Builds the native Mac app (Mac Catalyst, the same app that goes to the Mac App Store) and packs it into a DMG.
#
#   tools/make-mac-dmg.sh [version]
#
# Without signing secrets the app is ad-hoc signed: people open it the first time with right-click → Open
# (or System Settings → Privacy & Security → Open Anyway). With a Developer ID it is signed and notarized:
#   MAC_SIGN_IDENTITY="Developer ID Application: Your Name (TEAMID)"
#   NOTARY_APPLE_ID=you@example.com NOTARY_TEAM_ID=TEAMID NOTARY_PASSWORD=app-specific-password
set -euo pipefail
cd "$(dirname "$0")/.."
VERSION="${1:-${VERSION:-1.0.0}}"
OUT="dist"; BUILD="build/mac-release"
mkdir -p "$OUT"
command -v xcodegen >/dev/null && ./gen.sh

SIGN_ARGS=(CODE_SIGN_IDENTITY=- CODE_SIGNING_REQUIRED=NO CODE_SIGN_STYLE=Manual DEVELOPMENT_TEAM=)
[ -n "${MAC_SIGN_IDENTITY:-}" ] && SIGN_ARGS=(CODE_SIGN_IDENTITY="$MAC_SIGN_IDENTITY" CODE_SIGN_STYLE=Manual OTHER_CODE_SIGN_FLAGS=--timestamp)

# The GitHub build updates itself from these releases (C8_UPDATE_REPO, e.g. yourname/c8-calendar) and is not
# sandboxed so it can replace itself; the App Store build is made in Xcode with neither.
ENTITLEMENTS=C8Calendar/C8Calendar-mac-direct.entitlements
xcodebuild -project C8Calendar.xcodeproj -scheme C8Calendar -configuration Release \
  -destination 'generic/platform=macOS,variant=Mac Catalyst' -derivedDataPath "$BUILD" \
  MARKETING_VERSION="$VERSION" C8_UPDATE_REPO="${C8_UPDATE_REPO:-}" CODE_SIGN_ENTITLEMENTS="$ENTITLEMENTS" \
  "${SIGN_ARGS[@]}" build | grep -E "error:|BUILD (SUCCEEDED|FAILED)" || true

APP="$BUILD/Build/Products/Release-maccatalyst/C8Calendar.app"
[ -d "$APP" ] || { echo "Mac build failed"; exit 1; }

STAGE=$(mktemp -d)
cp -R "$APP" "$STAGE/C8 Calendar.app"
if [ -n "${MAC_SIGN_IDENTITY:-}" ]; then
  codesign --force --deep --options runtime --timestamp --entitlements "$ENTITLEMENTS" -s "$MAC_SIGN_IDENTITY" "$STAGE/C8 Calendar.app"
else
  codesign --force --deep -s - --entitlements "$ENTITLEMENTS" "$STAGE/C8 Calendar.app"
fi
# The zip is what the built-in updater downloads.
ZIP="$OUT/C8-Calendar-$VERSION-mac.zip"
rm -f "$ZIP"
/usr/bin/ditto -c -k --keepParent "$STAGE/C8 Calendar.app" "$ZIP"
echo "built $ZIP"
ln -s /Applications "$STAGE/Applications"
DMG="$OUT/C8-Calendar-$VERSION-mac.dmg"
rm -f "$DMG"
hdiutil create -quiet -volname "C8 Calendar" -srcfolder "$STAGE" -ov -format UDZO "$DMG"
rm -rf "$STAGE"

if [ -n "${MAC_SIGN_IDENTITY:-}" ] && [ -n "${NOTARY_APPLE_ID:-}" ]; then
  codesign -s "$MAC_SIGN_IDENTITY" --timestamp "$DMG"
  xcrun notarytool submit "$DMG" --apple-id "$NOTARY_APPLE_ID" --team-id "$NOTARY_TEAM_ID" --password "$NOTARY_PASSWORD" --wait
  xcrun stapler staple "$DMG"
fi
echo "built $DMG"
