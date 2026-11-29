# Proofsheet for Markdown

**Quick Look previews and a Preview-style viewer for Markdown on macOS — rendered like github.com, fully offline.**

Press <kbd>Space</kbd> on a `.md` file in Finder and see it the way GitHub shows it: tables, task lists, alerts, footnotes, syntax highlighting, **Mermaid diagrams** and **math** — then open it to read, find, print or export a PDF with bookmarks. Native macOS throughout: system fonts, toolbars, print panel, light and dark.

![Proofsheet viewer in light and dark](docs/images/01-viewer-light.png)

<table>
<tr>
<td><img src="docs/images/04-diagrams-dark.png" alt="Mermaid diagrams in dark mode"></td>
<td><img src="docs/images/05-code-math-light.png" alt="Highlighted code and math"></td>
</tr>
</table>

## Highlights

- **GitHub parity, measured** — 99.5% of 737 test documents render to the same HTML as GitHub's own renderer (cmark-gfm + GitHub's sanitizer rules + GitHub's filters), checked against GitHub's API.
- **Quick Look preview and Finder thumbnails** — content visible in ~170 ms; diagrams and math included.
- **Mermaid** (all 22 diagram types tested), **MathJax** math, **Shiki** syntax highlighting with GitHub's themes — all bundled, no network.
- **Viewer** — table of contents, find with match count, page zoom, live reload, link handling, Show Source, Open in Editor (VS Code / Cursor at the heading you're reading).
- **Printing and PDF** — native print sheet whose live preview is exactly what prints; margins (presets or custom, remembered per document), headers and footers, print a section or a selection. Text, header and footer stay inside each printer's printable area. Export as PDF with bookmarks, selectable text and clickable links.
- **Light / Dark / Auto** — one remembered setting for the viewer and Quick Look; printing uses black text on white by default.
- **Private and safe** — sandboxed, no telemetry, document HTML can never run script, and the only network access is remote images you allow.

## Screenshots

| | |
| :---: | :---: |
| ![Viewer, dark](docs/images/02-viewer-dark.png) <br> Dark appearance | ![Find](docs/images/07-find.png) <br> Find with every match highlighted |
| ![Alerts](docs/images/12-alerts-light.png) <br> GitHub alerts | ![Print sheet](docs/images/08-print-sheet.png) <br> Print sheet with margins and options |
| ![Settings](docs/images/09-settings-general.png) <br> Settings | ![Finder thumbnails](docs/images/14-finder-thumbnails.png) <br> Finder thumbnails |

**Every Mermaid diagram type, light and dark**

![Mermaid gallery, light](docs/images/16-mermaid-gallery-light.png)
![Mermaid gallery, dark](docs/images/17-mermaid-gallery-dark.png)

**Export as PDF** — vector text and diagrams, headers and footers, bookmarks

![PDF export](docs/images/15-pdf-export.png)

## Install

1. Download **Proofsheet-1.0.0.dmg** from [Releases](https://github.com/sirforce/proofsheet/releases) (signed with Developer ID and notarized by Apple).
2. Drag **Proofsheet** to Applications and open it once — the Quick Look extensions register automatically.
3. Press <kbd>Space</kbd> on any Markdown file in Finder.

Requires **macOS 26 Tahoe or later on Apple silicon** (built for macOS 27).

Optional: make Proofsheet the default app for Markdown in **Settings ▸ General**, so Quick Look's "Open with" button opens it.

## Build from source

```sh
brew install xcodegen
xcodegen generate
xcodebuild -project Proofsheet.xcodeproj -scheme Proofsheet -destination 'platform=macOS,arch=arm64' build
scripts/install-dev.sh      # installs to ~/Applications and registers the Quick Look extensions
```

Tests: `xcodebuild … -scheme MarkdownRenderKit test` (unit, parity, snapshots, printing) and `-scheme Proofsheet test` (adds UI tests, which drive the app on screen). Vendored web assets are pinned and rebuilt with `scripts/vendor-assets.sh`.

## Documentation

- [Architecture](docs/ARCHITECTURE.md) · [Decisions and findings](docs/DECISIONS.md) · [GitHub parity](docs/PARITY.md)
- [Testing](docs/TESTING.md) · [Acceptance checklist](docs/ACCEPTANCE.md) · [HIG review](docs/HIG-REVIEW.md) · [Stats](docs/STATS.md)
- [Third-party notices](THIRD_PARTY_NOTICES.md) · [Changelog](CHANGELOG.md)

## Support and warranty

Proofsheet is a personal project shared as-is. **No support is offered**: questions, bug reports and feature requests may go unanswered, and pull requests may not be reviewed.

The software is provided **"AS IS", without warranty of any kind, express or implied**, including but not limited to the warranties of merchantability, fitness for a particular purpose and non-infringement. In no event shall the author be liable for any claim, damages or other liability arising from its use. See [LICENSE](LICENSE).

## License

MIT — see [LICENSE](LICENSE). Bundled third-party components keep their own licenses; see [THIRD_PARTY_NOTICES.md](THIRD_PARTY_NOTICES.md).

Not affiliated with or endorsed by Apple or GitHub.
