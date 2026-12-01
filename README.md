# Proofsheet for Markdown

**Quick Look previews, a Preview-style viewer and a native editor for Markdown on macOS — rendered like github.com, fully offline.**

Press <kbd>Space</kbd> on a `.md` file in Finder and see it the way GitHub shows it: tables, task lists, alerts, footnotes, syntax highlighting, **Mermaid diagrams** and **math** — then open it to read, find, print, or export as PDF, HTML, EPUB or Word, or press <kbd>⇧⌘E</kbd> to **edit it beside a live preview**, saving exactly what you typed and nothing else. Native macOS throughout: system fonts, toolbars, print panel, light and dark.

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
- **Export and share (new in 1.3)** — File ▸ Export As **PDF, HTML, EPUB and Word**, every one deterministic: static HTML with no scripts, EPUB that passes W3C EPUBCheck, real Word documents with heading styles and tables. **Copy as Rich Text** (⌥⌘C) for Mail, Pages and Slack. Export a **whole folder** as one PDF or EPUB.
- **Mac integration (new in 1.3)** — **Spotlight** finds the Markdown files you've opened by title, headings and tags; nine **Shortcuts** actions (convert, export a folder, headings, front matter, links, word count); Finder **Quick Actions**; **Compare With** the last git commit, a saved version or another file, rendered side by side.
- **Workspace (new in 1.3)** — New File, rename, move and trash in the Files pane, with **links updated** across the folder after a preview; **Linked From** backlinks; **git status** marks in Files; Copy buttons on code blocks and **Copy Link to Heading**; click task boxes while editing; **emoji** autocomplete; spreadsheet cells **paste as tables**.
- **Folders and repositories (new in 1.2)** — open a folder: Files and Contents panes that honor `.gitignore`, a **Search** pane with Find and Replace across files (rendered text or source, include/exclude filters, every change previewed inline before anything is written), and **link checking** that catches missing files, images and headings and file-name case that would break on github.com, with one-click fixes.
- **Writing help and navigation (new in 1.2)** — move and fold sections, front matter **Properties**, word count, **link autocomplete**, **Markdown lint** compatible with markdownlint, paste and drop images, table editing; **Open Quickly** (⇧⌘O) to any file, heading or line, browser-style **back and forward** (⌘[ ⌘]), a find bar, a cursor marker in the preview, and optional autosave with recovery copies.
- **Edit mode** — native editor beside the live preview with linked scrolling and click to type; Format menu, syntax coloring, Show Invisibles, Paste as Markdown, regex Find and Replace. **Byte-exact saving**: a `git diff` shows only your edit — line endings, spaces, encoding and file metadata are untouched — with safe saves, Versions and a backup of the original.
- **Changes from other apps** — keep yours, take theirs or compare side by side; nothing is merged or lost silently (editors, sync clients, `git checkout`).
- **Light / Dark / Auto** — one remembered setting for the viewer and Quick Look; printing uses black text on white by default.
- **Any drive** — external and network drives work fully, including images and links next to your files.
- **Private and safe** — sandboxed, no telemetry, document HTML can never run script, and the only network access is remote images you allow.

## Screenshots

| | |
| :---: | :---: |
| ![Viewer, dark](docs/images/02-viewer-dark.png) <br> Dark appearance | ![Find](docs/images/07-find.png) <br> Find with every match highlighted |
| ![Alerts](docs/images/12-alerts-light.png) <br> GitHub alerts | ![Print sheet](docs/images/08-print-sheet.png) <br> Print sheet with margins and options |
| ![Settings](docs/images/09-settings-general.png) <br> Settings | ![Finder thumbnails](docs/images/14-finder-thumbnails.png) <br> Finder thumbnails |

## Edit mode (1.1)

![Edit mode: source with syntax coloring beside the live preview](docs/images/18-editor-light.png)

| | |
| :---: | :---: |
| ![Edit mode, dark](docs/images/19-editor-dark.png) <br> Dark appearance | ![Find and Replace with regular expressions](docs/images/20-find-replace.png) <br> Find and Replace with regular expressions |
| ![Changed by another app](docs/images/22-change-bar.png) <br> Changed by another app: you choose | ![Compare](docs/images/23-compare.png) <br> Compare your version with the one on disk |
| ![Document Info](docs/images/21-document-info.png) <br> Document Info: encoding, line endings, size | |

**Every Mermaid diagram type, light and dark**

![Mermaid gallery, light](docs/images/16-mermaid-gallery-light.png)
![Mermaid gallery, dark](docs/images/17-mermaid-gallery-dark.png)

**Export as PDF** — vector text and diagrams, headers and footers, bookmarks

![PDF export](docs/images/15-pdf-export.png)

## Folders, writing help and navigation (1.2)

File ▸ Open accepts a folder or repository. Details in [CHANGELOG.md](CHANGELOG.md); the full requirements are in [spec.md §19–20](spec.md).

![A folder window: Files and Contents panes beside the rendered README](docs/images/24-folder-window.png)

| | |
| :---: | :---: |
| ![Search pane](docs/images/26-search-pane.png) <br> Search and Replace across files, previewed inline | ![Open Quickly](docs/images/27-open-quickly.png) <br> Open Quickly: files, headings and text |
| ![Issues](docs/images/28-issues.png) <br> Issues: broken links and style, with fixes | ![Cursor marker](docs/images/29-cursor-marker.png) <br> The preview marks the block you're editing |
| ![Properties](docs/images/30-properties.png) <br> Front matter as properties | ![Folder window, dark](docs/images/25-folder-dark.png) <br> Dark appearance |

## Export, Mac integration and workspace (1.3)

Details in [CHANGELOG.md](CHANGELOG.md); the full requirements are in [spec.md §19.10–19.15 and §21](spec.md).

![Files with git status and Linked From backlinks](docs/images/31-git-backlinks.png)

| | |
| :---: | :---: |
| ![Compare, rendered](docs/images/32-compare-rendered.png) <br> Compare with the last commit, rendered side by side | ![Link updates](docs/images/34-link-updates.png) <br> Rename a file: links across the folder follow, after a preview |
| ![Copy button](docs/images/33-copy-button.png) <br> Copy buttons on code blocks | ![PDF export](docs/images/15-pdf-export.png) <br> PDF with bookmarks; also HTML, EPUB and Word |

## Install

1. Download **Proofsheet-1.3.0.dmg** from [Releases](https://github.com/sirforce/proofsheet/releases) (signed with Developer ID and notarized by Apple).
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
- [Testing](docs/TESTING.md) · [Acceptance checklist](docs/ACCEPTANCE.md) · [HIG review](docs/HIG-REVIEW.md) · [Edit mode review](docs/EDITOR-REVIEW.md) · [Export review](docs/EXPORT-REVIEW.md) · [Mac integration review](docs/MAC-INTEGRATION-REVIEW.md) · [Workspace review](docs/WORKSPACE-REVIEW.md) · [Stats](docs/STATS.md)
- [Third-party notices](THIRD_PARTY_NOTICES.md) · [Changelog](CHANGELOG.md)

## Support and warranty

Proofsheet is a personal project shared as-is. **No support is offered**: questions, bug reports and feature requests may go unanswered, and pull requests may not be reviewed.

The software is provided **"AS IS", without warranty of any kind, express or implied**, including but not limited to the warranties of merchantability, fitness for a particular purpose and non-infringement. In no event shall the author be liable for any claim, damages or other liability arising from its use. See [LICENSE](LICENSE).

## License

MIT — see [LICENSE](LICENSE). Bundled third-party components keep their own licenses; see [THIRD_PARTY_NOTICES.md](THIRD_PARTY_NOTICES.md).

Not affiliated with or endorsed by Apple or GitHub.
