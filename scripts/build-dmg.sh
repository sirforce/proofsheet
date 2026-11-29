#!/bin/zsh
# Build a Developer ID–signed Release, package it as a DMG, notarize and staple both.
#   scripts/build-dmg.sh [--skip-notarize]
# Notarization uses the keychain profile in $NOTARY_PROFILE (default "proofsheet-notary"),
# created once with:  xcrun notarytool store-credentials proofsheet-notary --apple-id … --team-id XMPGHYQJ25
set -euo pipefail
cd "${0:A:h}/.."
NOTARY_PROFILE=${NOTARY_PROFILE:-proofsheet-notary}
APP_NAME=$(awk -F' = ' '/^PRODUCT_DISPLAY_NAME/ {print $2}' Config/Base.xcconfig)
VERSION=$(awk -F' = ' '/^MARKETING_VERSION/ {print $2}' Config/Base.xcconfig)
OUT=build/release
rm -rf "$OUT" && mkdir -p "$OUT"

command -v xcodegen >/dev/null && xcodegen generate --quiet
echo "▸ Archiving $APP_NAME $VERSION (Release, Developer ID)"
xcodebuild -project Proofsheet.xcodeproj -scheme Proofsheet -configuration Release \
  -destination 'generic/platform=macOS' -archivePath "$OUT/$APP_NAME.xcarchive" archive -quiet
cp -R "$OUT/$APP_NAME.xcarchive/Products/Applications/$APP_NAME.app" "$OUT/"
APP="$OUT/$APP_NAME.app"

echo "▸ Verifying signature"
codesign --verify --deep --strict --verbose=1 "$APP"
SIGNATURE=$(codesign -dvv "$APP" 2>&1)
[[ "$SIGNATURE" == *"Authority=Developer ID Application"* ]] || { echo "Not signed with Developer ID" >&2; exit 1; }

notarize() {
  xcrun notarytool submit "$1" --keychain-profile "$NOTARY_PROFILE" --wait
  xcrun stapler staple "$2"
}

if [[ "${1:-}" != "--skip-notarize" ]]; then
  echo "▸ Notarizing app"
  ditto -c -k --keepParent "$APP" "$OUT/$APP_NAME.zip"
  notarize "$OUT/$APP_NAME.zip" "$APP"
  rm "$OUT/$APP_NAME.zip"
fi

echo "▸ Building DMG"
STAGE="$OUT/dmg"
mkdir -p "$STAGE"
cp -R "$APP" "$STAGE/"
ln -s /Applications "$STAGE/Applications"
DMG="$OUT/$APP_NAME-$VERSION.dmg"
hdiutil create -volname "$APP_NAME $VERSION" -srcfolder "$STAGE" -fs APFS -format ULFO -ov "$DMG" -quiet
codesign --sign "Developer ID Application" --timestamp "$DMG"
rm -rf "$STAGE"

if [[ "${1:-}" != "--skip-notarize" ]]; then
  echo "▸ Notarizing DMG"
  notarize "$DMG" "$DMG"
  spctl --assess --type open --context context:primary-signature -vv "$DMG"
fi

# Keep build copies out of LaunchServices so they never shadow the installed app's extensions.
LSREGISTER=/System/Library/Frameworks/CoreServices.framework/Frameworks/LaunchServices.framework/Support/lsregister
for built in "$OUT/$APP_NAME.app" "$OUT/$APP_NAME.xcarchive/Products/Applications/$APP_NAME.app"; do
  [[ -d "$built" ]] && "$LSREGISTER" -u "${built:A}" 2>/dev/null || true
done

# Name the file without its folder so `shasum -c` works next to a downloaded copy.
(cd "$OUT" && shasum -a 256 "${DMG:t}") | tee "$DMG.sha256"
echo "✓ $DMG"
