# Architecture

See spec §3. One app bundle, `Proofsheet.app`, contains:

| Target | Product | Notes |
| --- | --- | --- |
| Proofsheet | `Proofsheet.app` | AppKit `NSDocument` viewer, programmatic main menu (`App/MainMenu.swift`) |
| MarkdownPreview | `Contents/PlugIns/MarkdownPreview.appex` | `QLPreviewingController`, view-based |
| MarkdownThumbnail | `Contents/PlugIns/MarkdownThumbnail.appex` | `QLThumbnailProvider` |
| MarkdownRenderKit | `Contents/Frameworks/MarkdownRenderKit.framework` | Shared by all three; UI-free |

## Rendering pipeline (MarkdownRenderKit)

```
bytes ─TextDecoding→ text ─FrontMatter.split→ body
  ─CMarkParser (cmark-gfm)→ HTML
  ─HTMLParser (HTML5 tree building)→ DOM
  ─GitHubFilters.markFootnotes→ ─Sanitizer→
  ─footnotes, taskLists, alerts, codeBlocks, math, headingAnchors*, emoji, links, images, pictures, tables→
  ─HTMLSerializer→ RenderedDocument.html
PageTemplate.page(…) → full HTML (inline github-markdown-css, CSP, runtime.js)
WKWebView + AssetSchemeHandler (mdv-asset://bundle, mdv-asset://document) → runtime.js (Shiki) → "renderComplete"
```
`*` file-view profile only.

| Source | Role |
| --- | --- |
| `Parser/CMarkParser.swift` | cmark-gfm with GitHub's extensions/options |
| `Parser/TextDecoding.swift` | BOM/UTF-16/Latin-1 detection, binary rejection |
| `Parser/FrontMatter.swift` | YAML front matter → table (file view) |
| `HTML/` | DOM, HTML5-style parser, entities, serializer |
| `Sanitizer/Sanitizer.swift` | GitHub allowlist, protocols, `user-content-` ids |
| `Rendering/GitHubFilters.swift` | GitHub's post-processing filters |
| `Rendering/MarkdownRenderer.swift` | Public API: `MarkdownRenderer().render(_:) -> RenderedDocument` |
| `Web/PageTemplate.swift`, `Web/AssetSchemeHandler.swift` | Page assembly and the only route for page resources |
| `Resources/web/` | `runtime.js` (page enhancement + render signal), `proofsheet.css` |
| `Resources/vendor/` | Pinned third-party assets (see ThirdParty/VERSIONS.md) |

Settings are shared through the App Group defaults suite (`SharedSettings.defaults()`).

## Printing and PDF

```
viewer ─▶ PrintJob (offscreen WKWebView at the printable width, print CSS)
            │  layout pass: WebKit prints to a temporary PDF with Proofsheet's margins;
            │  headings stranded at a page end get a forced break; repeat ≤ 3×
            ├─▶ pages (PDF) ─▶ PrintPagesView ─▶ NSPrintOperation + print panel (preview = output)
            └─▶ PDFExporter ─▶ copy pages into a fresh PDFDocument + outline + metadata
```

| Source | Role |
| --- | --- |
| `Print/PrintEngine.swift` | `PrintOptions`, `PrintJob` (layout passes, effective margins, print panel operation), `PDFExporter` |
| `Print/PrintPagesView.swift` | The print panel's view: draws the laid-out pages, plus the header and footer inside the printer's printable area |
| `App/PrintAccessoryController.swift` | Proofsheet's section of the print panel; re-lays out pages on every change |
| `App/PrintSettingsStore.swift` | Per-document paper, orientation, scale, margins and options |

Why the panel prints laid-out pages instead of WebKit's own printing view, and why margins can widen on some printers, is recorded in docs/DECISIONS.md.
