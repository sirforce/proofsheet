#!/bin/zsh
# Test-only fixtures (never shipped): markdownlint's own test documents, used to check
# Proofsheet's lint rules against markdownlint (spec §19.9, §19.18).
#   scripts/fetch-markdownlint-fixtures.sh
set -euo pipefail
cd "${0:A:h}/.."
TAG=v0.42.2
DEST=Fixtures/markdownlint
SCRATCH=$(mktemp -d)
trap 'rm -rf "$SCRATCH"' EXIT
gh api "repos/DavidAnson/markdownlint/tarball/$TAG" > "$SCRATCH/markdownlint.tar.gz"
mkdir -p "$SCRATCH/src"
tar -xzf "$SCRATCH/markdownlint.tar.gz" -C "$SCRATCH/src" --strip-components=1
rm -rf "$DEST" && mkdir -p "$DEST"
cp "$SCRATCH"/src/test/*.md "$DEST/"
cp "$SCRATCH/src/LICENSE" "$DEST/LICENSE"
print "markdownlint $TAG test documents (MIT). Fetched by scripts/fetch-markdownlint-fixtures.sh; test-only." > "$DEST/SOURCE.txt"
print "$(ls "$DEST"/*.md | wc -l | tr -d ' ') fixtures in $DEST"
