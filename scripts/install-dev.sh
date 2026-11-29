#!/bin/zsh
# Build Debug, install to ~/Applications, register with LaunchServices/PlugInKit,
# and reset Quick Look so the new extensions take effect immediately.
set -euo pipefail
cd "${0:A:h}/.."
LSREGISTER=/System/Library/Frameworks/CoreServices.framework/Frameworks/LaunchServices.framework/Support/lsregister
DERIVED=build/DerivedData
CONFIG=${CONFIG:-Debug}

command -v xcodegen >/dev/null && xcodegen generate --quiet
APP_NAME=$(awk -F' = ' '/^PRODUCT_DISPLAY_NAME/ {print $2}' Config/Base.xcconfig)
# Incremental builds can embed a stale (previously signed) extension; always re-embed.
rm -rf "$DERIVED/Build/Products/$CONFIG/$APP_NAME.app"
xcodebuild -project Proofsheet.xcodeproj -scheme Proofsheet -configuration "$CONFIG" \
  -destination 'platform=macOS,arch=arm64' -derivedDataPath "$DERIVED" build -quiet

SRC="$DERIVED/Build/Products/$CONFIG/$APP_NAME.app"
DEST="$HOME/Applications/$APP_NAME.app"
# Unregister every build-folder copy so only the installed app provides the extensions
# (and "Open With" lists the app once).
for built in "$DERIVED"/Build/Products/*/"$APP_NAME".app(N) build/release/"$APP_NAME".app(N) build/release/*.xcarchive/Products/Applications/"$APP_NAME".app(N); do "$LSREGISTER" -u "${built:A}" 2>/dev/null || true; done
mkdir -p "$HOME/Applications"
rm -rf "$DEST"
ditto "$SRC" "$DEST"
"$LSREGISTER" -f -R "$DEST"
pluginkit -a "$DEST"/Contents/PlugIns/*.appex
pluginkit -e use -i com.ferree.proofsheet.PreviewExtension
pluginkit -e use -i com.ferree.proofsheet.ThumbnailExtension

# The thumbnail agent caches the extension list; restart it (launchd relaunches on demand).
killall -9 com.apple.quicklook.ThumbnailsAgent 2>/dev/null || true
qlmanage -r >/dev/null 2>&1
qlmanage -r cache >/dev/null 2>&1

pluginkit -m -v -i com.ferree.proofsheet.PreviewExtension
pluginkit -m -v -i com.ferree.proofsheet.ThumbnailExtension
echo "Installed $DEST"
