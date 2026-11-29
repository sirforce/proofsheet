#!/bin/zsh
# Fetch and bundle pinned third-party web assets into RenderKit/Resources/vendor.
# Versions are pinned in scripts/vendor/package.json (+ package-lock.json) and below;
# record any change in ThirdParty/VERSIONS.md. Never loaded from a CDN at runtime.
set -euo pipefail
cd "${0:A:h}/.."
ROOT=$PWD
OUT=RenderKit/Resources/vendor
GEMOJI_TAG=v4.1.0
LINGUIST_TAG=v9.7.0
CMARK_REV=437611671145d47e6d9679761b8a5987766f4ae5  # keep in sync with project.yml

cd scripts/vendor
npm ci --no-audit --no-fund
cd "$ROOT"
NM=scripts/vendor/node_modules
TMP=$(mktemp -d)
trap 'rm -rf "$TMP"' EXIT

rm -rf "$OUT"
mkdir -p "$OUT"/{github-markdown-css,shiki,octicons,gemoji,linguist,entities,mermaid,mathjax,mathjax-fonts/mathjax-newcm-font}

# github-markdown-css (MIT)
cp "$NM"/github-markdown-css/github-markdown-{light,dark}.css "$NM"/github-markdown-css/license "$OUT/github-markdown-css/"

# Octicons (MIT)
node scripts/vendor/build-data.mjs octicons "$NM/@primer/octicons/build/data.json" "$OUT/octicons/octicons.json"
cp "$NM/@primer/octicons/LICENSE" "$OUT/octicons/LICENSE"

# gemoji (MIT) — GitHub's emoji alias list
curl -fsSL "https://raw.githubusercontent.com/github/gemoji/$GEMOJI_TAG/db/emoji.json" -o "$TMP/emoji.json"
curl -fsSL "https://raw.githubusercontent.com/github/gemoji/$GEMOJI_TAG/LICENSE" -o "$OUT/gemoji/LICENSE"
node scripts/vendor/build-data.mjs gemoji "$TMP/emoji.json" "$OUT/gemoji/emoji.json"
# GitHub-only emoji names (no Unicode equivalent), from GitHub's public /emojis API.
curl -fsSL -H "Accept: application/vnd.github+json" -H "User-Agent: markdown-vendor-script" https://api.github.com/emojis -o "$TMP/github-emojis.json"
node scripts/vendor/build-data.mjs custom-emoji "$TMP/github-emojis.json" "$OUT/gemoji/custom.json"

# Linguist (MIT) — language names/aliases → TextMate scope, scope → Shiki grammar
curl -fsSL "https://raw.githubusercontent.com/github-linguist/linguist/$LINGUIST_TAG/lib/linguist/languages.yml" -o "$TMP/languages.yml"
curl -fsSL "https://raw.githubusercontent.com/github-linguist/linguist/$LINGUIST_TAG/LICENSE" -o "$OUT/linguist/LICENSE"
(cd scripts/vendor && node build-data.mjs linguist "$TMP/languages.yml" "$ROOT/$OUT/linguist/languages.json")

# HTML named character references, from cmark-gfm's generated table (BSD-2-Clause)
curl -fsSL "https://raw.githubusercontent.com/swiftlang/swift-cmark/$CMARK_REV/src/entities.inc" -o "$TMP/entities.inc"
python3 - "$TMP/entities.inc" "$OUT/entities/entities.json" <<'PY'
import json, re, sys
src = open(sys.argv[1]).read()
out = {}
for name, nums in re.findall(r'\{\(unsigned char\*\)"([^"]+)", \{([0-9, ]+)\}\}', src):
    b = bytes(int(n) for n in nums.split(',') if int(n) != 0)
    out[name] = b.decode('utf-8')
json.dump(dict(sorted(out.items())), open(sys.argv[2], 'w'), ensure_ascii=False, separators=(',', ':'))
PY
curl -fsSL "https://raw.githubusercontent.com/swiftlang/swift-cmark/$CMARK_REV/COPYING" -o "$OUT/entities/COPYING"

# Shiki (MIT) — ESM bundle with code-split, lazily loaded grammars and themes.
# The entry is generated so GPL-licensed grammars are left out.
(cd scripts/vendor && node build-data.mjs shiki-entry "$TMP/excluded-grammars.json" shiki-entry.js)
(cd scripts/vendor && npx esbuild shiki-entry.js --bundle --splitting --format=esm --minify \
  --target=safari18 --legal-comments=none --chunk-names='chunks/[name]-[hash]' \
  --metafile="$TMP/shiki-meta.json" --outdir="$ROOT/$OUT/shiki" --log-level=warning)
mv "$OUT/shiki/shiki-entry.js" "$OUT/shiki/shiki.js"
cp "$NM/shiki/LICENSE" "$OUT/shiki/LICENSE"

# Mermaid (MIT) — prebuilt ESM bundle with lazily loaded diagram chunks
cp "$NM/mermaid/dist/mermaid.esm.min.mjs" "$OUT/mermaid/"
cp -R "$NM/mermaid/dist/chunks/mermaid.esm.min" "$OUT/mermaid/chunks-mermaid.esm.min"
# The bundle imports "./chunks/mermaid.esm.min/…"; keep that layout.
mkdir -p "$OUT/mermaid/chunks" && mv "$OUT/mermaid/chunks-mermaid.esm.min" "$OUT/mermaid/chunks/mermaid.esm.min"
cp "$NM/mermaid/LICENSE" "$OUT/mermaid/LICENSE"
find "$OUT/mermaid" -name "*.map" -delete   # source maps are debugging aids, not shipped

# MathJax 4 (Apache-2.0) — loaded component by component (startup + TeX input + SVG output +
# assistive MathML). The combined tex-svg bundle is not shipped: it starts a speech Worker.
for item in startup.js core.js loader.js input output adaptors a11y ui LICENSE; do
  cp -R "$NM/mathjax/$item" "$OUT/mathjax/"
done
# MathJax's default font (New Computer Modern), loaded on demand from the bundle. MathJax's
# default font path is a CDN; the page runtime points loader.paths.fonts here instead.
cp -R "$NM/@mathjax/mathjax-newcm-font/svg" "$NM/@mathjax/mathjax-newcm-font/svg.js" "$OUT/mathjax-fonts/mathjax-newcm-font/"
cp "$NM/@mathjax/mathjax-newcm-font/LICENSE" "$OUT/mathjax-fonts/mathjax-newcm-font/LICENSE" 2>/dev/null || cp "$NM/mathjax/LICENSE" "$OUT/mathjax-fonts/mathjax-newcm-font/LICENSE"

# Third-party notices for everything that ships (repo root + inside the app bundle)
(cd scripts/vendor && node notices.mjs "$TMP/shiki-meta.json" "$TMP/excluded-grammars.json" "$ROOT/$OUT" "$ROOT/THIRD_PARTY_NOTICES.md")
cp THIRD_PARTY_NOTICES.md "$OUT/THIRD_PARTY_NOTICES.md"

echo "Vendored into $OUT:"
du -sh "$OUT"/*
