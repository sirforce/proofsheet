#!/bin/zsh
# Test-time tool (never shipped): W3C EPUBCheck, which the EPUB export must pass (spec §19.12,
# §19.18). Needs Java at test time only, like esbuild at build time.
#   scripts/fetch-epubcheck.sh
set -euo pipefail
cd "${0:A:h}/.."
TAG=v5.4.0
VERSION=${TAG#v}
DEST=build/tools/epubcheck-$VERSION
[[ -f "$DEST/epubcheck.jar" ]] && { print "EPUBCheck $VERSION already in $DEST"; exit 0 }
SCRATCH=$(mktemp -d)
trap 'rm -rf "$SCRATCH"' EXIT
gh release download "$TAG" -R w3c/epubcheck -p "epubcheck-$VERSION.zip" -D "$SCRATCH"
mkdir -p build/tools
ditto -x -k "$SCRATCH/epubcheck-$VERSION.zip" build/tools
[[ -f "$DEST/epubcheck.jar" ]] || { print -u2 "epubcheck.jar not found in $DEST"; exit 1 }
print "EPUBCheck $VERSION in $DEST"
