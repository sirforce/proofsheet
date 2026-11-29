#!/bin/zsh
# Publish a notarized DMG as a GitHub Release (run scripts/build-dmg.sh first).
#   scripts/release.sh            # tag v<MARKETING_VERSION>
set -euo pipefail
cd "${0:A:h}/.."
APP_NAME=$(awk -F' = ' '/^PRODUCT_DISPLAY_NAME/ {print $2}' Config/Base.xcconfig)
VERSION=$(awk -F' = ' '/^MARKETING_VERSION/ {print $2}' Config/Base.xcconfig)
DMG="build/release/$APP_NAME-$VERSION.dmg"
[[ -f "$DMG" ]] || { echo "Missing $DMG — run scripts/build-dmg.sh" >&2; exit 1; }
xcrun stapler validate "$DMG"
TAG="v$VERSION"
git tag -a "$TAG" -m "$APP_NAME $VERSION" 2>/dev/null || true
git push origin "$TAG"
gh release create "$TAG" "$DMG" "$DMG.sha256" --title "$APP_NAME $VERSION" --notes-file docs/release-notes/$TAG.md
