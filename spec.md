# Proofsheet — Markdown Quick Look & Viewer for macOS: Build Spec

Nov 29, 2026 · @Brent

## 1. Overview and goals

Build a macOS app bundle that adds a Quick Look preview for Markdown (`.md`) files in Finder, renders GitHub-Flavored Markdown with Mermaid diagrams as close to github.com as possible, and ships a companion viewer app that opens, views, prints and exports the rendered result the way Preview does for PDFs.

The quality bar: a Mac user pressing Space on a `.md` file in Finder should assume Apple built this. It uses only system fonts, system controls, system print and PDF panels, system keyboard shortcuts and system window behavior. Nothing looks like a web page, an Electron app, or a third-party utility.

**Product name:** **Proofsheet** (bundle display name; a proof sheet is the printed preview checked before a final run). Personal, non-commercial project; it will not be sold. Do not use Apple trademarks, the Apple logo, or Apple's app icons. "Native-feeling" means behavior and design, not impersonating Apple branding.

### Goals

1. Quick Look preview of `.md` files in Finder (Space bar, column view preview pane, Get Info preview, Spotlight preview, Open/Save panel previews).
2. Quick Look thumbnails for `.md` files (Finder icon and gallery views show the rendered first page).
3. GitHub-parity rendering: GFM, GitHub alerts, footnotes, task lists, syntax highlighting, math, emoji shortcodes, heading anchors, and Mermaid diagrams.
4. A Preview-style viewer app that opens `.md` files and supports read-only viewing, find, zoom, table of contents, printing (all pages, page range, selection) with live print preview and scaling, and PDF export.
5. Light and dark appearance that tracks the system, matching GitHub's light and dark themes.
6. Fully offline. No network access is required to render anything except remote images, which are governed by a privacy setting.

### Non-goals (v1)

- Editing Markdown in v1.0. It was a viewer, like Preview is for PDFs, with editing handed to an external editor (section 7). The built-in native Edit mode (section 18) shipped in 1.1. Full WYSIWYG editing is out of scope; it may come in a later version (section 19.19).
- GitHub-specific rendering that requires GitHub's servers: `@mentions` and `#123` issue links resolved against a repo (deferred), GeoJSON/TopoJSON maps, STL 3D models. These render as plain text or plain code blocks.
- Other formats (`.mdx`, AsciiDoc, reStructuredText). MDX is confirmed out of scope for 1.2 and later (section 17).
- Intel Macs (see section 2).

## 2. Platform and toolchain

Primary target is macOS 27 Golden Gate (released September 14, 2026), which runs only on Apple silicon. Earlier versions are a nice-to-have, so the deployment floor is set where the modern Quick Look APIs are stable, not lower.

| Item | Requirement |
| --- | --- |
| Primary OS | macOS 27 Golden Gate, fully tested and visually tuned |
| Deployment target | macOS 26 Tahoe (compiles and runs on 26 and 27; older is out of scope) |
| Architecture | arm64 only (Golden Gate has no Intel support; do not build x86\_64) |
| SDK / IDE | Latest Xcode that ships the macOS 27 SDK; build from the command line with `xcodebuild` |
| Language | Swift 6, strict concurrency on; SwiftUI for app UI, AppKit where SwiftUI falls short (print panel accessory, `NSDocument`, Quick Look view controller) |
| Web rendering | `WKWebView` (system WebKit). No Chromium, no Electron, no embedded browser engine |
| Dependencies | Swift Package Manager only. No CocoaPods/Carthage. Every JS asset vendored and pinned in the repo |

Use `if #available(macOS 27, *)` guards for Golden Gate-only APIs and visual treatments, with a clean fallback on macOS 26. Never crash or show broken layout on the floor version.

## 3. Architecture

One app bundle contains the viewer app and two Quick Look extensions, all sharing a single rendering framework so a file looks identical in Finder, in the viewer, on paper and in a PDF.

```mermaid
flowchart TB
  subgraph Bundle["Proofsheet.app"]
    App["Viewer app (NSDocument, read-only)"]
    subgraph Ext["PlugIns/"]
      QLP["MarkdownPreview.appex<br/>QLPreviewingController"]
      QLT["MarkdownThumbnail.appex<br/>QLThumbnailProvider"]
    end
    subgraph FW["Frameworks/MarkdownRenderKit.framework"]
      Parse["cmark-gfm parser + GitHub extensions"]
      San["HTML sanitizer (GitHub allowlist)"]
      Tmpl["HTML template + github-markdown-css"]
      Assets["Vendored JS: Mermaid, Shiki, MathJax"]
      Web["WebRenderer (WKWebView host, ready signal)"]
      Print["PrintEngine (pagination, PDF)"]
    end
  end
  Finder["Finder / Quick Look panel"] --> QLP
  Finder --> QLT
  QLP --> Web
  QLT --> Web
  App --> Web
  App --> Print
  Parse --> San --> Tmpl --> Web
  Assets --> Web
```

### Targets

| Target | Type | Responsibility |
| --- | --- | --- |
| `Proofsheet` | macOS app | Document-based viewer, printing, PDF export, settings, registers itself as a viewer (not default editor) for Markdown |
| `MarkdownPreview` | Quick Look Preview Extension (`com.apple.quicklook.preview`) | View-based preview in Finder using `QLPreviewingController` + `WKWebView` |
| `MarkdownThumbnail` | Quick Look Thumbnail Extension (`com.apple.quicklook.thumbnail`) | Renders first page to an image via `QLThumbnailProvider` |
| `MarkdownRenderKit` | Embedded framework | Parsing, sanitizing, templating, asset loading, web rendering, pagination, PDF generation. No UI chrome |
| `MarkdownRenderKitTests` | Unit + snapshot tests | Parser parity, sanitizer, rendering snapshots |
| `ProofsheetUITests` | XCUITest | Viewer and print flows |

### Rendering pipeline

1. Read file bytes; detect encoding (UTF-8 default, honor BOM, fall back to UTF-16/Latin-1 detection). Strip YAML front matter and render it as GitHub does (a small two-column table at the top).
2. Parse with cmark-gfm into HTML with GitHub's extensions enabled (section 4).
3. Post-process HTML in Swift: heading anchors, GitHub alerts, emoji shortcodes, Mermaid and math block detection, relative-link and image-path rewriting.
4. Sanitize against GitHub's allowlist.
5. Inject into a local HTML template that inlines `github-markdown-css` and loads vendored JS from the bundle.
6. In the web view, run syntax highlighting, math, and Mermaid; then post a `renderComplete` message to Swift. Quick Look, thumbnails, printing and PDF export all wait for that signal (with a timeout) before showing or capturing.

The renderer must be deterministic: same input, same settings, same appearance → byte-identical HTML. This makes snapshot testing reliable.

## 4. GitHub-parity Markdown rendering

Parity target: the rendered output of a file viewed on github.com (the repository file view, not issue comments), compared against GitHub's own `POST /markdown` API in `gfm` mode as the reference oracle (section 14).

### Parser

Use GitHub's own parser lineage: **cmark-gfm**, via the `gfm` branch of `swiftlang/swift-cmark` (or `github/cmark-gfm` wrapped in a small SwiftPM C target). Do not use a JavaScript Markdown parser (markdown-it, marked) — it will drift from GitHub on edge cases.

Enable these cmark-gfm extensions and options:

| Feature | Setting |
| --- | --- |
| Tables | `table` extension, with column alignment |
| Strikethrough | `strikethrough` (single and double tilde, as GitHub) |
| Autolinks | `autolink` (www., http(s)://, emails) |
| Task lists | `tasklist`; render as disabled checkboxes like GitHub |
| Raw HTML filtering | `tagfilter` |
| Footnotes | `CMARK_OPT_FOOTNOTES`, with GitHub's footnote section markup and back-references |
| Smart punctuation | OFF (GitHub does not use it) |
| Hard breaks | OFF (GitHub file view treats single newlines as soft breaks) |
| Unsafe HTML | Allow raw HTML through the parser, then sanitize (step below) |

### GitHub additions implemented as post-processing

- **Heading anchors:** GitHub slug rules (lowercase, strip punctuation except `-` and `_`, spaces → `-`, de-duplicate with `-1`, `-2`), wrapped in GitHub's anchor markup. Hovering a heading shows the link icon.
- **Alerts:** `> [!NOTE]`, `[!TIP]`, `[!IMPORTANT]`, `[!WARNING]`, `[!CAUTION]` rendered with GitHub's markup, Octicon icons (vendored SVG) and colors.
- **Emoji shortcodes:** `:smile:` etc. from a vendored copy of GitHub's emoji list (gemoji, MIT), rendered as Unicode emoji.
- **Math:** inline `$…$`, ``$`…`$``, display `$$…$$`, and ```` ```math ```` fences. **Decided: MathJax 3 (SVG output)**, matching GitHub, vendored and loaded only when a document contains math. Bundle size is not a constraint.
- **Syntax highlighting:** **Decided: Shiki**, vendored for offline use, with GitHub's light and dark themes so colors match github.com. Bundle the full grammar set (size is not a constraint), load it lazily only when a document has fenced code, and run it inside the web view. Unknown languages render as plain code. Language aliases follow Linguist names.
- **Relative links and images:** resolve relative to the file's folder. Links to other `.md` files open in the viewer app; in Quick Look they are inert (see section 6). `#anchor` links scroll within the document.
- **`<details>/<summary>`, `<kbd>`, `<sup>`, `<sub>`, `<picture>` with `prefers-color-scheme` sources:** supported as on GitHub.
- **YAML front matter:** rendered as a table at the top, as GitHub does.

### Styling

- Vendor **`github-markdown-css`** (sindresorhus, MIT), pinned, light and dark variants, switched by `prefers-color-scheme` and by an explicit appearance override.
- Content column: max width 980 px, centered, 32 px padding (GitHub's file view), on the system window background — not a white web page floating on gray.
- Fonts: GitHub's stack resolves to `-apple-system` / SF Pro and `ui-monospace` / SF Mono on macOS, which is both GitHub-accurate and native. Do not bundle web fonts.

### Sanitization

Mirror GitHub's HTML allowlist (the `html-pipeline` sanitization filter): allowed elements and attributes only; strip `<script>`, `<style>`, `<iframe>`, event handlers, `javascript:` URLs, `style` attributes, and forms. Sanitization runs in Swift before HTML reaches WebKit. The document's own HTML can never execute script.

## 5. Mermaid diagrams

Every ```` ```mermaid ```` fenced block renders as a diagram, offline, using a bundled and pinned Mermaid build, styled to match how GitHub shows it.

- **Library:** vendor the latest stable Mermaid 11.x ESM/UMD bundle into the framework's resources. Pin the exact version in `ThirdParty/VERSIONS.md` and document how to upgrade. No CDN loads, ever.
- **Supported types:** everything the bundled Mermaid supports (flowchart, sequence, class, state, ER, gantt, pie, journey, gitGraph, mindmap, timeline, quadrant, sankey, xychart, block, architecture, kanban, etc.).
- **Config:** `startOnLoad: false`; call `mermaid.run()` explicitly after the DOM is ready. `securityLevel: 'strict'`. `theme: 'default'` in light appearance and `'dark'` in dark, re-rendered when appearance changes. `htmlLabels` as GitHub uses them. Font family set to the system font.
- **Presentation:** diagram centered in a block with GitHub's code-block background and border radius, scaled down to fit the content width, never cropped. Wide diagrams scroll horizontally inside their block, never the whole page.
- **Errors:** an invalid diagram shows a native-styled inline error box ("Unable to render Mermaid diagram" + the parser message in small monospace) followed by the original source as a code block. One bad diagram never blocks the rest of the document.
- **Printing/PDF:** diagrams are vector SVG in output; they must never split across pages (`break-inside: avoid`). A diagram taller than a page is scaled to fit the printable height.
- **Performance:** render diagrams in document order; signal `renderComplete` only after all have settled (success or error). Per-diagram timeout of 5 s.
- **Interaction:** none in v1 (GitHub's pan/zoom/fullscreen controls are optional; if added, use SF Symbols-styled buttons that appear on hover).

## 6. Quick Look extension behavior

The preview extension must feel like the built-in previews for PDFs and images: instant, quiet, no chrome of its own, and handing off to the viewer app for anything beyond looking.

### Registration

- Extension point `com.apple.quicklook.preview`, view-based (`QLPreviewingController.preparePreviewOfFile(at:)`), **not** data-based HTML replies — data-based HTML previews do not run JavaScript, so Mermaid, math and highlighting would not render.
- `QLSupportedContentTypes`: `net.daringfireball.markdown` plus any system-declared Markdown UTI present on macOS 27 (check `UTType` at build time; declare `net.daringfireball.markdown` as an **imported** type in the app, conforming to `public.plain-text`, extensions `md`, `markdown`, `mdown`, `mkd`, `mkdn`, `mdwn`, `mdtext`, `mdtxt`, `text/markdown` MIME).
- `QLIsDataBasedPreview` = NO. `QLSupportsSearchableItems` = NO.
- Thumbnail extension `com.apple.quicklook.thumbnail` for the same types; renders the top of the document at the requested size, white/light page on a subtle page frame like Pages and TextEdit thumbnails, appearance always light.

### Behavior

| Situation | Required behavior |
| --- | --- |
| Space bar in Finder | Panel opens with the rendered document, scrolled to top, within the budget in section 11. No flash of unstyled or white content in dark mode |
| Full-screen Quick Look | Content column stays centered at max 980 px; background is the system window color |
| Column view preview pane / Get Info | Same renderer at small size; text scales down via the content width, not by shrinking fonts below 9 pt |
| Arrow keys between files | Each file renders independently; previous web view is torn down; no memory growth across 100 files |
| Scrolling / text selection / ⌘C | Native: trackpad momentum, rubber-banding, text selectable and copyable |
| "Open with Proofsheet" button | Quick Look's own toolbar button opens the viewer app (requires the app to be registered as a viewer for the type) |
| Links | `#anchors` scroll within the preview. External and relative-file links do nothing in Quick Look (do not open the browser from Finder) |
| Relative images | Shown when the sandbox can read them (section 10); otherwise a small native-styled placeholder with the alt text |
| Remote images | Follows the "Load remote images in Quick Look" setting (default off); placeholder when off |
| Very large files | See section 11: render progressively, never hang Finder |
| Render failure | Fall back to a monospaced plain-text view of the source. Never a blank panel |

Printing is not available from inside a Quick Look panel (Apple provides no print hook for preview extensions). The path to print is the panel's "Open with" button, then ⌘P in the viewer — exactly how Quick Look works for PDFs and Preview.

## 7. Viewer app (Preview-style)

The viewer is a read-only, document-based app modeled on Preview: open many files, each in its own window or tab, with a sidebar, a unified toolbar, zoom, find, print and export.

### Document model

- `NSDocument` subclass (read-only; `isEntireFileLoaded`, no save, no autosave of content). Standard File menu: Open…, Open Recent, Close, Duplicate is disabled, Export as PDF…, Print….
- Window tabbing follows the system "Prefer tabs" setting (Preview behavior).
- Window frame, sidebar state and zoom restored per document via state restoration.
- **Live reload:** watch the file with `NSFilePresenter`/`DispatchSource`; when it changes on disk, re-render and keep the scroll position anchored to the nearest heading. No prompt.
- Drag a `.md` file onto the Dock icon or an open window to open it.

### Window layout

- **Sidebar (toggle ⌃⌘S):** "Table of Contents" generated from headings (H1–H4), indented, current section highlighted as you scroll, click to jump. Uses the native source-list sidebar style that extends to the window edge on Golden Gate.
- **Content:** rendered document in a `WKWebView` that behaves natively — momentum scrolling, Look Up (three-finger tap / ⌃⌘D), Services menu on selection, text selection and drag-out of selected text.
- **Unified toolbar** (customizable, like Preview): Sidebar toggle · Zoom out / Zoom in · Actual Size · Share (system share sheet with the `.md` file and "PDF" option) · Print · Search field. Default set mirrors Preview's arrangement.
- **Window title:** filename with the proxy icon (⌘-click the title for the path menu, drag the proxy icon to move/attach the file).

### View commands (View menu)

| Command | Shortcut |
| --- | --- |
| Actual Size | ⌘0 |
| Zoom In / Zoom Out | ⌘+ / ⌘− (also pinch) |
| Zoom to Fit Width | ⌘9 |
| Show/Hide Sidebar | ⌃⌘S |
| Appearance: System / Light / Dark | — (per window, menu items) |
| Show Source (plain-text view of the Markdown) | ⌥⌘U |
| Enter Full Screen | ⌃⌘F / fn-F |

Zoom range 50%–400%, page-zoom (text reflows, as Safari's zoom), not bitmap scaling.

### Find

Standard Find bar (⌘F, ⌘G, ⇧⌘G, ⌘E "Use Selection for Find") using `WKWebView`'s find API, with match count and all-matches highlight, appearing in the toolbar search field like Preview.

### Links

- `#anchor` links scroll in place.
- Relative links to `.md` files open them in a new tab/window (respecting tab preference).
- Relative links to other files open with the default app via `NSWorkspace`.
- `http(s)` and `mailto:` links open in the default browser/mail app.
- Hovering a link shows the URL in a status overlay at the bottom-left, like Safari.

### Open in Editor

The viewer can hand the file to an editor in one step, using the macOS default app for Markdown unless the user picks a specific editor in Settings.

- **Command:** File → Open in Editor (⌥⌘E), an optional toolbar item (SF Symbol `square.and.pencil`), and the content context menu. The menu title names the target app, e.g. "Open in BBEdit".
- **"System Default" (default setting):** resolve with `NSWorkspace.urlForApplication(toOpen:)` for the file. If that returns this app (the user made it the default for `.md`), skip it and fall back to the default app for `public.plain-text`, then to TextEdit. The viewer never opens itself.
- **Specific editor:** Settings lists apps from `NSWorkspace.urlsForApplications(toOpen:)` for a Markdown file (this app excluded), with icons, plus "Other…" (an `NSOpenPanel` on /Applications). Store the bundle identifier; if that app is later removed, fall back to System Default and show a one-line notice in Settings.
- **Ask each time:** shows the standard app chooser on each use.
- **Opening:** `NSWorkspace.open(_:withApplicationAt:configuration:)` (sandbox-safe; no AppleScript, no shell).
- **Open at current position:** when the chosen editor has a known URL scheme, open the file at the source line of the heading currently at the top of the viewer (enable cmark-gfm `CMARK_OPT_SOURCEPOS` to map rendered blocks to source lines). Ship a small table in code, each entry verified on macOS 27 before release: VS Code (`vscode://file/<path>:<line>`), Cursor (`cursor://file/<path>:<line>`), BBEdit (`x-bbedit://open?url=<file-url>&line=<line>`). Other editors open at the top of the file.
- **Quick Look:** no change. The panel's own button opens the system default app; Quick Look offers no hook for a custom editor command.

## 8. Printing and PDF export

Printing uses the standard macOS print sheet with its live preview, so printing all pages, a page range, a selection, or one section — at any scale, to a printer or to PDF — works exactly as it does in Preview and Safari.

### Print (⌘P) and Page Setup (⇧⌘P)

- Print runs as a **sheet** on the document window using `NSPrintOperation` from `WKWebView.printOperation(with:)` (set the operation view's frame before running; run with `runModal(for:delegate:didRun:contextInfo:)`).
- `NSPrintPanel` options: `.showsPreview`, `.showsCopies`, `.showsPageRange`, `.showsPaperSize`, `.showsOrientation`, `.showsScaling`, `.showsPrintSelection`, `.showsPageSetupAccessory`. The panel's built-in preview thumbnail updates live as options change.
- Page Setup uses the standard `NSPageLayout` sheet; the chosen paper and orientation persist per document.

### What can be printed

| Scope | How the user picks it | Implementation requirement |
| --- | --- | --- |
| All pages | Default | Whole rendered document, paginated |
| Page range | Native "From / To" fields | Native page-range handling; page count in the preview must match the output exactly |
| Selection | Native "Selection" option (enabled only when text is selected) | If `WKWebView` ignores `isSelectionOnly`, implement it: clone the selected DOM range, re-sanitize, render it in an offscreen web view with the same template, and print that view. The preview must show only the selection |
| One section | Right-click a heading in the sidebar → "Print Section…" | Prints from that heading up to the next heading of the same or higher level, via the same offscreen path |

### Scaling and layout

- Native Scale field (percentage) applies to both printer and PDF output and is reflected in the preview.
- Print panel **accessory view** (an `NSViewController` adopting `NSPrintPanelAccessorizing`, styled like Safari's accessory) adds: "Fit content to page width" (default on), "Print headers and footers" (file name top-left, date top-right, "Page n of N" bottom-center; default on), "Print backgrounds" (code and alert backgrounds; default on), and "Use light appearance" (default on; off prints in dark theme). Each option updates the preview through `localizedSummaryItems` and key-value observing.
- Margins come from the page setup; default 0.5 in / 12.7 mm.

### Pagination rules (print CSS)

- Headings never end a page (`break-after: avoid`); paragraphs use orphans/widows of 3.
- Never split: images, Mermaid diagrams, math blocks, alerts, table header rows, and code blocks shorter than 25 lines. Longer code blocks may split, with the code background continuing on the next page.
- Images and diagrams larger than the printable area scale to fit; they are never cropped.
- Wide tables shrink to fit the page width down to 70% before wrapping cell text; they never overflow off the page.
- Links print as their text (no URL suffix) by default.

### PDF output

- **File → Export as PDF…** opens a standard save sheet (default name `<file>.pdf`, location next to the source) and writes the paginated document using the current page setup, scale and accessory options — identical to printing with "Save as PDF". No dialog beyond the save sheet, as in Preview.
- The print sheet's own PDF menu (Save as PDF, Open in Preview, etc.) must also work.
- PDF requirements: vector text (selectable, searchable), vector Mermaid and math, embedded system fonts, document title metadata = first H1 or filename, Creator = app name.
- Post-process with PDFKit to add an **outline (bookmarks)** from the heading hierarchy, mapping each heading to its page. Clickable links (external and internal anchors) are a stretch goal — implement if the WebKit print path preserves them; otherwise add link annotations from measured heading/link positions.

## 9. Native design requirements (Apple HIG)

Every surface uses system components and follows the Human Interface Guidelines; if a custom control seems necessary, use the system one instead.

### Golden Gate visual language

- Golden Gate uses Liquid Glass with a unified toolbar at the top and a sidebar that extends to the window edge, and lets users adjust glass transparency. Get all of this for free by using standard `NSToolbar`/SwiftUI `.toolbar`, `NavigationSplitView` sidebar, and system materials — do not draw custom toolbars, blurs or glass.
- Respect the user's transparency, Reduce Transparency, Increase Contrast, and accent color settings automatically (system controls do this; custom CSS must read the matching media queries).
- On macOS 26 Tahoe, the same code must fall back to Tahoe's native look.

### Rules

- **Typography:** SF Pro / SF Mono via system font APIs and `-apple-system` / `ui-monospace` in CSS. Dynamic Type-equivalent: honor the macOS text size accessibility setting where WebKit exposes it.
- **Icons:** SF Symbols only in UI. App icon: original design in the current macOS icon format (Icon Composer layered icon with light, dark and tinted variants), using the supplied original artwork in the Design/Icons folder (a page whose Markdown heading and text flow into a small diagram, one node in International Orange) — no Apple glyphs.
- **Color:** semantic system colors in native UI; document content uses GitHub's palette (section 4). The web view background equals `NSColor.windowBackgroundColor` / `textBackgroundColor` so there is no visible seam.
- **Menus:** complete standard menu bar (App, File, Edit, View, Window, Help) with standard ordering and shortcuts. Edit menu has Copy, Select All, Find submenu, Speech, and AutoFill/Writing Tools items appear only where the system provides them.
- **Context menu** in content: system WebKit menu trimmed to Copy, Look Up, Translate, Search With…, Share, Services — no "Reload", "Inspect Element" or "Back".
- **No web tells:** no focus rings around the web view, no text cursor on non-text, no hover underline styles that differ from Safari's reader-like defaults, no scrollbar styling (system overlay scrollers), no `user-select` surprises, no loading spinners for under 300 ms.
- **Windows:** default size 900 × 1000 pt, centered on first open; cascade subsequent windows. Supports Stage Manager, Split View and tiling.
- **Settings window:** standard SwiftUI `Settings` scene with toolbar-style tabs (section 13).
- **Help:** Help menu search works; a short Apple Help Book is optional for v1.

## 10. Security, sandbox and privacy

A Markdown file is untrusted input previewed by Finder without the user opening it, so the renderer must never execute document-supplied code, never phone home, and never read files the user did not point at.

### Sandboxing and entitlements

| Target | Entitlements |
| --- | --- |
| Viewer app | App Sandbox; `files.user-selected.read-only`; `files.bookmarks.app-scope` (recent files); `network.client` (remote images, only when the setting allows); `print` |
| Preview extension | App Sandbox; `network.client` (in practice required for `WKWebView`'s WebContent process to run inside a sandboxed Quick Look extension — verify on macOS 27 and drop it if no longer needed) |
| Thumbnail extension | App Sandbox; same as preview extension |
| All | Hardened Runtime; no JIT, no unsigned-memory, no library-validation exceptions |

**Relative images in Quick Look:** a preview extension can read the previewed file but not necessarily its siblings. Implement and test, in this order: (1) access granted by Quick Look on macOS 27; (2) a read-only temporary-exception entitlement scoped to the user's home folder (acceptable for Developer ID distribution, not for the Mac App Store); (3) graceful placeholder. Record the result in `docs/DECISIONS.md`.

### Web content hardening

- Serve all bundled assets and local images through a custom `WKURLSchemeHandler` (e.g. `mdv-asset://`) so Swift — not WebKit — decides what is readable. No `file://` URLs in the page.
- Content Security Policy in the template: `default-src 'none'; script-src mdv-asset:; style-src mdv-asset: 'unsafe-inline'; img-src mdv-asset: data:` (+ `https:` only when remote images are allowed); `connect-src 'none'; frame-src 'none'; object-src 'none'`.
- Navigation delegate cancels every navigation except the initial load; link clicks are routed to Swift (section 7).
- Use a non-persistent `WKWebsiteDataStore`; no cookies, no cache on disk.
- JavaScript is enabled only for vendored scripts; sanitized document HTML cannot contain script (section 4).
- Mermaid `securityLevel: 'strict'`; MathJax/KaTeX with `trust: false`.

### Privacy

- No analytics, telemetry, crash reporting services or update pings in v1 (use Sparkle only if Developer ID auto-update is added later, and disclose it).
- Remote images are the only network traffic. Defaults: **off** in Quick Look, **on** in the viewer, both configurable. Add a privacy manifest (`PrivacyInfo.xcprivacy`) declaring no tracking.

## 11. Performance budgets

Quick Look must feel instant: text visible in under 250 ms for a typical README on an M1 Mac, and Finder must never beachball because of this extension.

| Metric (M1, macOS 27, release build) | Budget |
| --- | --- |
| Quick Look, 50 KB README, no diagrams: first content painted | ≤ 250 ms |
| Quick Look, same file with 5 Mermaid diagrams: fully rendered | ≤ 800 ms |
| Thumbnail generation, typical README | ≤ 500 ms |
| Viewer app cold launch to rendered document | ≤ 1.0 s |
| Preview extension peak memory, typical file | ≤ 150 MB (excluding WebKit's shared processes) |
| 1 MB Markdown file | Renders progressively; scrollable within 1.5 s |
| 10 MB+ file | Quick Look renders the first \~1 MB with a native banner "Preview truncated — open in Proofsheet to see the whole file"; viewer renders fully |

Techniques: parse in Swift off the main thread; inline CSS; load heavy JS (Mermaid, MathJax) only when the document contains diagrams or math; keep a warm, reusable `WKProcessPool` within an extension process; cancel work when Quick Look moves to another file.

**Binary files misnamed `.md`:** detect NUL bytes / invalid encodings early and show the plain-text fallback.

## 12. Accessibility and localization

The app must be fully usable with VoiceOver, keyboard only, and every macOS display accommodation, because Apple's own apps are.

- **VoiceOver:** rendered content is a web area with correct semantics (headings, lists, tables with headers, links, task-list checkboxes announced as checked/unchecked). Mermaid SVGs get `role="img"` and an `aria-label` from the diagram's title/accTitle/accDescr, or "Mermaid flowchart diagram" by type. Math gets MathML/assistive text from MathJax. Images use alt text.
- **Rotor:** headings and links navigable via the VoiceOver rotor; the sidebar TOC is a labeled outline.
- **Keyboard:** every command reachable by keyboard; Full Keyboard Access works in toolbar, sidebar and print accessory.
- **Display settings:** Increase Contrast, Reduce Motion (no smooth-scroll animation on TOC jumps), Reduce Transparency, Differentiate Without Color (alerts keep their icons and titles), and the system text size setting.
- **Print/PDF:** exported PDFs are tagged where the WebKit print path supports it; at minimum include the heading outline and document title.
- **Localization:** all UI strings in a String Catalog (`Localizable.xcstrings`); ship English for v1, structured for more. Right-to-left Markdown content renders with `dir="auto"` per block, as GitHub does.

## 13. Settings

Settings are few, live in a standard Settings window (⌘,), and are shared with both extensions through an App Group `UserDefaults` suite so Quick Look picks up changes immediately.

| Tab | Setting | Default |
| --- | --- | --- |
| General | Appearance: Match System / Light / Dark | Match System |
| General | Default zoom | 100% |
| General | Show sidebar in new windows | Off |
| General | Reload automatically when file changes | On |
| General | Open in Editor: System Default / a specific app / Ask each time; plus "Open at current position when supported" | System Default; On |
| Rendering | Load remote images in viewer | On |
| Rendering | Load remote images in Quick Look | Off |
| Rendering | Render Mermaid diagrams | On |
| Rendering | Render math | On |
| Rendering | Show YAML front matter | On |
| Printing | Default: headers and footers / backgrounds / light appearance | On / On / On |
| Quick Look | Status line: "Quick Look extension is enabled" with a button that opens System Settings → General → Login Items & Extensions → Quick Look | — |

The Quick Look tab also shows a native warning if another installed extension is claiming the Markdown type, with a one-line explanation of how to choose between them.

## 14. Testing and acceptance criteria

Parity with GitHub is measured, not eyeballed: a fixture corpus is rendered by both GitHub's Markdown API and this renderer, and the normalized HTML must match.

### GitHub parity harness

1. `Fixtures/` holds 60+ `.md` files: the CommonMark and GFM spec examples, every GitHub feature in section 4, real-world READMEs (pin a handful of popular open-source READMEs with permissive licenses), Mermaid samples for every diagram type, math, alerts, footnotes, nested lists, HTML blocks, malicious HTML, and encoding edge cases.
2. `scripts/fetch-github-reference.sh` posts each fixture to `POST https://api.github.com/markdown` with `{"mode":"gfm"}` (token from env), saving the reference HTML into `Fixtures/Reference/`. References are committed so tests run offline.
3. A test normalizes both outputs (whitespace, attribute order, GitHub's `user-content-` id prefixes and `camo` image proxy URLs) and diffs them. Target: **≥ 95% of fixtures match exactly** after normalization; every remaining difference is listed with a reason in `docs/PARITY.md`.
4. Mermaid is not rendered by the API (it returns the source block). Verify Mermaid with snapshot tests (rendered SVG → PNG) against reviewed baselines, light and dark.

### Other automated tests

- Sanitizer: XSS corpus (script, event handlers, `javascript:` URLs, SVG script, CSS injection) — zero execution.
- Snapshot tests of full-page renders in light and dark at 1× and 2×.
- Print: generate PDFs for fixtures and assert page count, no clipped images/diagrams (compare element bounds to page bounds), headings not at page bottoms, outline present.
- Performance tests for section 11 budgets using `XCTMetric`.
- XCUITests: open file, TOC navigation, zoom, find, print sheet opens with preview, Export as PDF writes a file.

### Manual acceptance checklist (macOS 27)

- [ ] Space on a `.md` file in Finder shows the rendered preview, light and dark.
- [ ] Column-view preview pane and Get Info show the rendered preview.
- [ ] Finder icon/gallery view shows rendered thumbnails.
- [ ] Mermaid flowchart, sequence, gantt and class diagrams render in Quick Look, viewer, print and PDF.
- [ ] A side-by-side check with github.com for 10 real READMEs shows no visible differences beyond documented ones.
- [ ] "Open with Proofsheet" from Quick Look opens the viewer.
- [ ] Print all, page range 2–3, selection, and "Print Section…" each produce the expected pages, matching the print preview.
- [ ] Scale 50% and 150% affect both printer and PDF output.
- [ ] Export as PDF produces selectable text, vector diagrams and a bookmark outline.
- [ ] VoiceOver reads headings, tables and diagram labels.
- [ ] Five people unfamiliar with the project, shown it in Finder, assume it is built into macOS.
- [ ] Runs correctly on macOS 26 with Tahoe's native look.

### Local verification commands

- `qlmanage -r && qlmanage -r cache` — reset Quick Look after installing a build.
- `qlmanage -p Fixtures/readme.md` — show the preview from Terminal.
- `qlmanage -t -s 512 -o /tmp Fixtures/readme.md` — generate a thumbnail.
- `pluginkit -m -v -p com.apple.quicklook.preview` — confirm the extension is registered and enabled.
- `log stream --predicate 'subsystem == "<bundle id>"'` — extension logging via `os.Logger`.

## 15. Build, signing and distribution

Distribute as a Developer ID–signed, notarized DMG published on GitHub Releases from the project repository, under Apple Developer team `XMPGHYQJ25`. No Mac App Store build, so the sandbox exception for relative images in Quick Look (section 10, tier 2) is allowed.

### Project layout

```
Proofsheet/
  Proofsheet.xcodeproj            (generated by XcodeGen from project.yml, or hand-maintained — pick one and document it)
  project.yml
  Config/                         Base.xcconfig (PRODUCT_SLUG = proofsheet, team, bundle IDs)
  App/                            viewer app sources, Assets, Settings, PrintAccessory
  PreviewExtension/               QLPreviewingController, Info.plist, entitlements
  ThumbnailExtension/             QLThumbnailProvider, Info.plist, entitlements
  RenderKit/                      framework: Parser/, Sanitizer/, Template/, Web/, Print/, Resources/
  RenderKit/Resources/vendor/     mermaid, shiki, mathjax, github-markdown-css, octicons, gemoji
  Design/Icons/                   supplied icon art (see Icon assets)
  ThirdParty/VERSIONS.md          pinned versions, licenses, upgrade steps
  Fixtures/  Fixtures/Reference/  test corpus and GitHub reference HTML
  Tests/  UITests/
  scripts/                        fetch-github-reference.sh, vendor-assets.sh, build-dmg.sh, notarize.sh, release.sh
  docs/                           DECISIONS.md, PARITY.md, ARCHITECTURE.md
  CLAUDE.md                       working rules for Claude Code (section 16)
```

### Icon assets (supplied in the handoff package)

Original icon art ships in `Design/Icons/`; use it as-is and do not redraw it.

| Path | Use |
| --- | --- |
| `Design/Icons/IconComposer/{light,dark,tinted}/` | Layer SVGs (background, page, content, content-small) to assemble the macOS 26+/27 `.icon` file in Icon Composer; add it to the app target as the app icon |
| `Design/Icons/AppIcon.appiconset/` | Optional legacy asset-catalog icon (16–1024 px, simplified art at 16 and 32 px). The Icon Composer icon covers macOS 26 and 27; keep this only for tools that need PNG sizes |
| `Design/Icons/AppIcon.icns` | Ready-made `.icns` if the asset catalog route is not used |
| `Design/Icons/DocumentIcon.icns` and `DocumentIcon.iconset/` | Icon for the imported `net.daringfireball.markdown` type (`CFBundleTypeIconFile`), used only when this app is the default handler for `.md` files |
| `Design/Icons/Masters/` | 1024 px SVG and PNG masters for marketing, the DMG background and About window |
| `Design/Icons/make_icons.py` | Generator script; edit colors or geometry there and re-run (`python3 make_icons.py`, needs `cairosvg` and Pillow) |

On macOS 26+ the system can generate document icons from the app icon; also declare `UTTypeIcons` (badge from the app icon, text `md`) so the generated icon matches.

### Identifiers and signing

- **Team ID:** `XMPGHYQJ25`.
- **Bundle IDs:** `com.ferree.proofsheet` (app), `com.ferree.proofsheet.PreviewExtension`, `com.ferree.proofsheet.ThumbnailExtension`. Defined once in `Config/Base.xcconfig` (`PRODUCT_SLUG = proofsheet`), never hard-coded elsewhere. Register these App IDs in the Apple Developer portal before Phase 1 signing.
- **App Group:** the Team-ID-prefixed form `XMPGHYQJ25.com.ferree.proofsheet` (the macOS convention for Developer ID apps). Confirm against the macOS 27 SDK and record the result in `docs/DECISIONS.md`.
- **Signing:** Developer ID Application certificate for team `XMPGHYQJ25`. Only the team's Account Holder can create it, in the Apple Developer portal (App Store Connect access alone is not enough). Hardened Runtime on all targets.
- **Notarization:** `notarytool` with an App Store Connect API key, stored as a keychain profile locally (or as secrets if CI is added). Staple the app and the DMG.
- **Build from the CLI:** `xcodebuild -scheme Proofsheet -configuration Release -destination 'platform=macOS,arch=arm64' build`; tests via `xcodebuild test`.
- **Release:** `scripts/build-dmg.sh` builds, signs, notarizes and staples `Proofsheet-<version>.dmg`. `scripts/release.sh` creates the GitHub Release with `gh release create`, attaching the DMG and its SHA-256. Version numbers come from the git tag (semantic versioning).

### Install behavior

- Users drag the app to /Applications and launch it once; the extensions register automatically. The first-launch window (one sheet, Apple-style) confirms Quick Look is enabled or links to the System Settings pane to enable it.
- Register as a **Viewer** (`LSHandlerRank` = Alternate) for Markdown so it appears in "Open With" without hijacking the user's default editor. Offer "Make Proofsheet the default app for Markdown files" in Settings.

### Licenses

All vendored components (cmark-gfm, Mermaid, highlighter, MathJax/KaTeX, github-markdown-css, Octicons, gemoji) are MIT/BSD/Apache-style; list them in an Acknowledgements window (App menu → About → Acknowledgements) and in `ThirdParty/`.

## 16. Instructions for Claude Code

Build this in six phases, each ending in a green build, passing tests and a short report; do not start a phase until the previous one meets its exit criteria.

### Working rules (put these in `CLAUDE.md`)

- Read this whole spec before writing code. When the spec and reality disagree (an API behaves differently on macOS 27), stop, record the finding in `docs/DECISIONS.md` with evidence, choose the option closest to the spec's intent, and continue.
- Verify Apple APIs against the installed macOS 27 SDK headers and documentation, not memory. Prefer the newest non-deprecated API; guard with `#available`.
- Never fetch JS/CSS from a CDN at runtime. Vendor with `scripts/vendor-assets.sh`, pin exact versions, record licenses.
- Build and test from the command line after every meaningful change (`xcodebuild build` / `xcodebuild test`). Fix warnings; Swift 6 strict concurrency stays on.
- Keep `MarkdownRenderKit` UI-free and fully unit-testable.
- Use `os.Logger` with a subsystem per target; no `print` in shipping code.
- Small, reviewable commits with descriptive messages, one concern each.
- Ask before: adding any dependency not named in this spec, changing the deployment target, changing distribution approach, or weakening any sandbox/security rule.

### Phases

| Phase | Scope | Exit criteria |
| --- | --- | --- |
| 1. Skeleton | Project, four targets, signing via xcconfig, App Group, imported UTI, empty preview showing filename | `qlmanage -p` shows the stub; `pluginkit` lists both extensions |
| 2. RenderKit core | cmark-gfm integration, GitHub post-processing, sanitizer, template, CSS, scheme handler, highlighting; parity harness | ≥ 90% fixture parity; sanitizer corpus passes |
| 3. Quick Look | Preview extension with WKWebView, render-complete signal, appearance, fallbacks; thumbnail extension | Section 6 table behaviors verified; section 11 Quick Look budgets met |
| 4. Mermaid + math | Vendored Mermaid and MathJax/KaTeX, lazy loading, theming, errors, a11y labels | All diagram fixtures snapshot-pass in light/dark |
| 5. Viewer app | NSDocument viewer, toolbar, sidebar TOC, zoom, find, links, live reload, settings | XCUITests pass; HIG review checklist (section 9) done |
| 6. Print + PDF | Print sheet, accessory, selection and section printing, pagination CSS, Export as PDF, outline | Print tests and manual print checklist pass; ≥ 95% parity; full section 14 checklist |

At the end of each phase, report: what was built, test results, budget measurements, deviations from spec (with reasons), and open questions.

### Phase 7: Edit mode

Deferred from v1 until the owner had used the viewer; built from the requirements in section 18 and shipped as 1.1.0 (Nov 29, 2026; review in docs/EDITOR-REVIEW.md).

### Phases 8–12: version 1.2 and later

Requirements are in sections 19 and 20 (phase 9b, added Nov 30, 2026, is released with 8–9 as 1.2; phase 10 then becomes 1.3). Each phase ends with the same report as phases 1–6.

| Phase | Scope | Exit criteria |
| --- | --- | --- |
| 8. Folders | Folder windows and Files sidebar, `.gitignore` subset, find and replace in folder, link checking, paste and drop images, table editing (19.1–19.4) | 19.18 tests for these sections pass; 2,000-file budgets met; byte-fidelity gate green |
| 9. Writing help | Editor outline and section moves, front matter properties, word count, link completion, lint (19.5–19.9) | 19.18 tests pass; lint matches markdownlint fixtures for the listed rules |
| 10. Content in and out | Export as HTML, Copy as Rich Text, Word and EPUB export (19.10–19.12) | HTML snapshot and determinism tests; `epubcheck` passes; DOCX spike decided |
| 9b. Navigation and editing polish | Editor header, optional autosave with recovery copies, cursor marker in the preview, find bar and Search pane, Open Quickly, back and forward (section 20) | Section 20.6 tests pass; palette and keystroke budgets met; byte-fidelity gate green |
| 11. Mac integration | Spotlight import extension, App Intents and Quick Actions, Compare With… and the git reader (19.13–19.15) | Spikes recorded; `mdimport` shows attributes; git reader agrees with `git cat-file` |
| 12. Workspace and polish | File management with link updates, backlinks, git status, copy buttons and heading links, clickable task boxes, emoji completion, table paste, folder export (section 21) | Section 21.9 tests pass; byte-fidelity gate green; no file written outside a granted folder |

## 17. Platform constraints, risks and open decisions

Two things in the request cannot be done exactly as a built-in Apple feature would, and the spec handles both by design: Quick Look panels cannot print, and GitHub parity can be very close but not perfect offline.

### Known constraints

| Constraint | Handling |
| --- | --- |
| Quick Look preview extensions have no print or export hook | Print/PDF live in the viewer app, one click away via "Open with" — same as PDFs and Preview |
| GitHub renders some content server-side (mentions, issue refs, camo proxy, GeoJSON/STL, exact Linguist highlighting) | Documented deviations in `docs/PARITY.md`; the parity harness quantifies the rest |
| GitHub updates its renderer and Mermaid version over time | Pinned versions; a documented upgrade script and a re-run of the parity harness |
| Another installed Markdown Quick Look extension may win the type | Settings detects and explains it (section 13) |
| `WKWebView` inside sandboxed Quick Look extensions has historically needed workarounds (entitlements, blank renders) | Phase 3 spikes this first and records the working configuration |
| Relative images in Quick Look may need a sandbox exception | Tiered approach in section 10 |
| macOS 27.3 (in beta as of Nov 2026) adds Apple's own formatted Markdown preview to Quick Look. Its support for Mermaid, GitHub-specific syntax, math and printing is unknown | Phase 3 tests on 27.3: confirm this extension takes priority over the built-in preview when installed, and compare the two on the fixture corpus. If Apple's preview covers most needs, keep the extension for Mermaid, GitHub parity and math, and the viewer for print/PDF |

### Open decisions for the product owner

Decided on Nov 29, 2026:

- Distribution: notarized DMG on GitHub Releases, team `XMPGHYQJ25`; no Mac App Store.
- Product name: Proofsheet; bundle ID `com.ferree.proofsheet`. Personal, non-commercial.
- Math: MathJax 3.
- Highlighting: Shiki with GitHub themes; size is not a constraint.
- Open in Editor: included, System Default unless a specific editor is chosen in Settings (section 7).
- Deployment floor: macOS 26 Tahoe. Built primarily for personal use; shared publicly if others benefit.
- Editors: VS Code and Cursor, opened at the current reading position. WYSIWYG editing is not built (see phase 7 for the scoped alternative).
- Built-in editing: deferred until the viewer has been in use for a while, with the requirements captured in section 18. (Built as phase 7 and released as 1.1.0 on Nov 29, 2026.)

Decided on Nov 30, 2026:

- Version 1.2 and later: folders, link checking, image paste, tables, writing help, content in and out, and Mac integration are specified in section 19.
- WYSIWYG editing: a later version, not 1.2.
- `@mentions` and `#123` issue links: deferred.
- Obsidian `[[wikilinks]]` and callouts beyond GitHub's five alert types: out of scope. They would break GitHub parity.
- MDX (`.mdx`): out of scope. Its JSX components can't be rendered faithfully without running the site's code; Astro and similar sites still benefit from front matter properties, folders and link checking.

Decided on Nov 30, 2026 (second round, after using phases 8–9):

- Phase 9b (section 20) goes into 1.2: editor header with Close Editor; Autosave becomes a setting, off by default, with Save / Don't Save / Cancel and a recovery copy of unsaved edits; a cursor marker in the preview (tinted block and margin bar); an inline find bar and a Search pane replacing the find panels; Open Quickly (⇧⌘O) over files, headings and text with scope chips and prefixes, searching a single file's folder too; back and forward (⌘[ ⌘], toolbar, Go menu) across file switches, jumps and edit positions.
- Phase 10 (export) moves to 1.3.
- Dec 1, 2026: phase 11 (Mac integration) also goes into 1.3. 1.3.0 is released only when everything specified is built (phases 10 and 11).
- Dec 1, 2026: phase 12 (workspace and polish, section 21) also goes into 1.3.

Still open:

- [ ] Auto-update: add Sparkle with an appcast hosted in the GitHub repo, or rely on manual downloads.
- [ ] If shared: repo visibility and an open-source license (e.g. MIT), and whether to build universal (arm64 + x86\_64) so Intel Macs on macOS 26 can run it.

## 18. Native Edit mode

Status: **built and released as 1.1.0** (Nov 29, 2026; review in docs/EDITOR-REVIEW.md). Deferred from v1 until the owner had used the viewer. The one non-negotiable rule is that saving a file changes only the characters the user changed; every other byte, line ending, space and character stays identical, so a git diff after an edit shows exactly that edit and nothing else.

Quality, reliability and security outrank features. If a feature below cannot meet the byte-fidelity and test requirements, it is cut rather than shipped weaker.

### 18.1 Principles

1. **The file's text is the document.** The editor edits the raw Markdown text. There is never a parse-and-reserialize step: no Markdown AST, ProseMirror/Tiptap/Milkdown model, HTML conversion or "normalize on load" ever writes back to the file.
2. **No silent changes.** Nothing alters text the user did not touch: no on-open cleanup, no on-save formatting, no whitespace trimming, no final-newline insertion, no list renumbering, no Unicode normalization.
3. **Native only.** AppKit `NSTextView` on TextKit 2. No web-based editor component (CodeMirror, Monaco, etc.), no Electron. It should feel like TextEdit and Xcode's editor, with the viewer's rendered preview beside it.
4. **Fail safe.** When the app cannot guarantee a lossless round trip (unknown encoding, invalid bytes, oversized file, unreadable permissions), it opens the file read-only and says why, instead of risking damage.

### 18.2 Byte-fidelity rules

| Property | Rule |
| --- | --- |
| Encoding | Detect on open (UTF-8 with or without BOM, UTF-16 LE/BE with BOM). Save in the same encoding with the same BOM state. Anything else, or bytes invalid in the detected encoding → read-only |
| Line endings | Preserve every existing line ending as-is (LF, CRLF, CR, or mixed). New lines the user types use the file's dominant ending. Converting endings happens only via an explicit Format → Convert Line Endings… command |
| Trailing newline | Keep its presence or absence exactly |
| Trailing spaces | Never strip. Two trailing spaces are a Markdown hard line break |
| Tabs and indentation | Never convert tabs ↔ spaces. Tab key inserts a tab unless the file's existing indentation is spaces, in which case it inserts the same width of spaces; this applies only at the insertion point |
| Unicode | Store and write the exact code points read. No NFC/NFD normalization, no stripping of zero-width or bidi characters, no emoji variation changes |
| Front matter, HTML, unknown syntax | Treated as plain text; never touched by highlighting or commands |
| File metadata | Preserve permissions, owner, ACLs, extended attributes, Finder tags and color labels, creation date, and quarantine flags |
| Symlinks | Write to the link's target; the link stays a link |
| Hard links | If the link count is greater than 1, write in place (after the backup step in 18.5) so every link sees the change |

### 18.3 Typing behavior

All macOS automatic text substitutions are off in the editor and cannot be enabled from inside the app, because each one silently changes characters:

- Smart quotes, smart dashes, text replacement, automatic spelling correction, automatic capitalization, double-space period, link detection and data detectors: **off**.
- Spell checking: **underline only** (on by default; corrections happen only when the user chooses one).
- Writing Tools: available as an explicit user action on a selection only, limited to plain-text results (`writingToolsBehavior = .limited`, plain-text result options); every change goes through Undo. No inline rewriting of unselected text.
- Input methods (Japanese, Chinese, Korean, etc.), Dictation, Character Viewer, and Press and Hold accents work normally.
- **Return in a list** continues the list marker on the new line only (bullets, task boxes, the next number for ordered lists, blockquote `>`). It never renumbers other lines. Return on an empty list item ends the list. Off-switch in Settings.

### 18.4 Editing features

- **Layout:** View → Edit (⇧⌘E) turns a viewer window into a split view: source on the left, live rendered preview on the right (the same renderer as the viewer, so GitHub parity holds). Each pane can be hidden. Read-only viewing stays the default for every newly opened file.
- **Preview sync:** re-render on a \~150 ms pause in typing; scroll positions linked through cmark-gfm `data-sourcepos`.
- **Syntax coloring:** display-only rendering attributes on TextKit 2 (never stored in, or able to change, the text). Computed incrementally off the main thread; a keystroke must never wait on it.
- **Font:** SF Mono by default, size and font configurable; respects the system text-size setting.
- **Format menu (Apple standard placement):** Bold ⌘B, Italic ⌘I, Strikethrough, Inline Code, Link ⌘K, Heading levels, Bulleted/Numbered/Task list, Quote, Code Block. Each inserts or removes only the Markdown markers around the selection or current line.
- **Paste:** Edit → Paste (⌘V) inserts plain text only. Edit → Paste and Match Style (⌥⇧⌘V) is the same. An explicit Edit → Paste as Markdown converts rich text (HTML/RTF) to Markdown and inserts the result at the cursor only. Pasting a URL over a selection makes a link (`[selection](url)`).
- **Find:** standard find bar with Find and Replace, regex, case and whole-word options. Replace All goes through a single Undo.
- **View → Show Invisibles:** shows tabs, trailing spaces and line endings so users can trust what is in the file.
- **Document info:** a Get Info–style panel shows encoding, BOM, line-ending style, line count and file size. Encoding changes only via an explicit command.
- **Undo:** unlimited per-document undo/redo, grouped by typing bursts like TextEdit.
- **Accessibility:** VoiceOver text editing, Full Keyboard Access, line navigation and rotor; same requirements as section 12.

### 18.5 Saving, versions and external changes

- **Document model:** the same `NSDocument` becomes read-write in Edit mode, with standard Apple behavior: autosave in place, Versions (File → Revert To → Browse All Versions), Duplicate, Rename, Move To, Lock. It follows the system setting "Ask to keep changes when closing documents".
- **Safe save:** write through `NSFileCoordinator` to a temporary file in the same volume, then replace the original with `FileManager.replaceItemAt` (keeps metadata). Hard links: see 18.2.
- **Backup before first save:** the first save of an editing session copies the original bytes into the app's container (kept 7 days; File → Revert to Original Version restores it).
- **Verify after save:** read the saved file back and compare its bytes to the expected encoding of the buffer. On any mismatch, restore the backup, keep the edits in the window, and show a standard alert. This must never trigger in testing.
- **Crash safety:** an interruption at any point during save leaves either the complete old file or the complete new file on disk, never a partial one.
- **External changes (VS Code, Cursor, git checkout, sync clients):** watched with `NSFilePresenter`.
  - No unsaved edits → reload silently, keeping cursor and scroll.
  - Unsaved edits → a non-modal banner: "This file was changed by another app." with Keep My Version, Use Other Version, and Compare… (side-by-side diff). Never merge automatically.
  - Save never overwrites a file changed on disk since it was read; the standard NSDocument "changed by another application" sheet appears instead.
- **Locked or read-only files:** standard macOS behavior (Unlock / Duplicate prompts).
- **Size limit:** files up to 20 MB are editable; larger ones open read-only in the editor with a short explanation.

### 18.6 Security

- Sandbox entitlement changes from `files.user-selected.read-only` to `files.user-selected.read-write`; writes go only to the opened file, its autosave/Versions storage, and the backup in the app container.
- The editor makes no network requests and runs no code from the document. Paste as Markdown runs locally with the same sanitizer as the renderer.
- No helper tools, no AppleScript-driven saving, no shell commands. Hardened Runtime unchanged.
- Edit mode never auto-opens: only an explicit user command enables writing to a file.

### 18.7 Testing and acceptance

- **Round-trip corpus:** every fixture, plus variants with CRLF, CR, mixed endings, BOM/no BOM, UTF-16, tabs, trailing spaces, no final newline, zero-width and combining characters: open → Edit mode → save without changes must produce byte-identical files (SHA-256 match).
- **Single-edit diff test:** for each fixture, insert one character at a random position, save, run `git diff --numstat`: exactly 1 line changed, 0 other lines.
- **Property-based fuzzing:** thousands of random edit sequences (typing, deletes, paste, undo/redo, Format commands, find/replace) applied in parallel to the editor and to a reference string; after each save the file must equal the reference exactly.
- **Crash and race tests:** kill the process at random points during save; external writes during typing and during save; git checkout of the file while it is open.
- **Metadata tests:** permissions, xattrs, Finder tags, symlinks and hard links survive saves.
- **Performance:** keystroke-to-screen ≤ 16 ms with syntax coloring on a 1 MB file; preview refresh ≤ 300 ms for a typical README.
- **Soak test:** 8 hours of scripted editing with no leaks (Instruments) and no corrupted saves.
- **Native feel review:** menus, shortcuts and behaviors checked against TextEdit and Xcode; nothing behaves like a web page.
- **Ship gate:** any byte-fidelity failure in any test blocks release.

## 19. Version 1.2 and later: folders, writing help, content in and out, Mac integration

Status: **built.** Decided by the owner on Nov 30, 2026.

| Release | Phases | Built | Reviews |
| --- | --- | --- | --- |
| 1.2.0 (Nov 30, 2026) | 8 folders and links, 9 writing help, 9b navigation and editing polish (section 20) | Nov 30, 2026 | docs/FOLDERS-REVIEW.md, docs/WRITING-REVIEW.md, docs/NAVIGATION-REVIEW.md |
| 1.3.0 | 10 content in and out, 11 Mac integration, 12 workspace and polish (section 21) | Dec 1, 2026 | docs/EXPORT-REVIEW.md, docs/MAC-INTEGRATION-REVIEW.md, docs/WORKSPACE-REVIEW.md |

Owner decision, Dec 1, 2026: 1.3.0 ships when phases 10, 11 and 12 are all built.

Everything in section 18 still holds. In particular:

- **Byte fidelity (18.1, 18.2):** no feature in this section rewrites text the user didn't explicitly ask it to change. Every text change is one named Undo action, limited to the range the command names.
- **Offline (section 1 goal 6):** nothing in this section makes a network request.
- **Sandbox (section 10, 18.6):** no new entitlements. Folders are reached through `files.user-selected.read-write` and `files.bookmarks.app-scope`, both already present. No shell commands, helper tools or AppleScript.
- **Dependencies:** none are added. Where a library would be the obvious choice (YAML, markdownlint, pandoc, git), the spec names an in-house approach. If an item can't meet its bar in-house, stop and ask the owner (CLAUDE.md).

### 19.1 Folders (phase 8)

Most Markdown lives in folders: a repository's `docs/`, a notes folder, a site's `src/content/`.

**Opening a folder**
- File ▸ Open… accepts folders, and so does dropping a folder on the Dock icon.
- A folder window has a third sidebar mode, **Files**, beside Contents (TOC). It shows a file tree of Markdown files (`.md`, `.markdown`, `.mdown`, `.mkd`) and the folders that contain them.
- Selecting a file shows it in the same window, with its own viewer state: scroll, zoom, Edit mode.
- Edit mode works per file. Unsaved changes in one file are kept when another is selected, and the file shows the standard edited dot in the tree.
- Recent folders appear in File ▸ Open Recent, restored through app-scope security-scoped bookmarks.
- Each file still opens as its own `NSDocument`. The folder window is a container. There is no project file and nothing is written into the folder.

**What the tree skips by default**
- Hidden files and folders (`.git`, `.obsidian`), `node_modules`, `.build`, `DerivedData`, `Pods` and `vendor`.
- If the folder has a `.gitignore`, its patterns are honored, read-only and with the subset described in 19.1.1. View ▸ Show Ignored Files reveals the rest.

**Live tree**
- The tree follows changes on disk through `NSFilePresenter` on the folder: create, rename, move and delete.
- Renaming or moving a file from inside Proofsheet uses the standard File ▸ Rename / Move To. It does not offer to update links that point at the file. Link updates are a separate, explicit command (19.2, Fix).

**Limits**
- The tree lists up to 20,000 Markdown files. Above that, it shows the first 20,000 alphabetically and a notice.
- The folder scan runs off the main thread. Opening a folder must show the tree within 500 ms for 2,000 files.

#### 19.1.1 `.gitignore` subset

Supported:
- Blank lines and `#` comments.
- Negation `!`.
- Trailing `/` (directories only), a leading `/` (anchored), `*`, `**` and `?`.
- Character classes `[abc]`.
- Nested `.gitignore` files in subfolders.

Not supported:
- `.git/info/exclude` and the global excludes file.
- Unsupported syntax makes that line inert; it never hides extra files.

#### 19.1.2 Search across files

- **Entry points:** Edit ▸ Find ▸ Find in Folder… (⇧⌘F) opens a search field at the top of the Files sidebar.
- **Options:** the same as the find bar: Contains / Starts With / Whole Word, Ignore Case, and Regular Expression.
- **Results** are grouped by file, showing the line with the match highlighted and up to 3 matches per file before "N more". Clicking a result opens the file and selects the match: in the source in Edit mode, in the rendered page otherwise (the nearest block, through `blockLines`).
- **Scope:** Rendered text (default) or Source.
  - **Rendered** searches what the reader sees: no markup, and link text but not URLs.
  - **Source** searches the raw text, including front matter.
- **Replace in Folder:**
  - Available only in Source scope.
  - Shows every change in a preview list with checkboxes before anything is written.
  - Writes each file through `SafeSave`, with backups and verification.
  - Each changed file that is open gets its own Undo; files that aren't open get an entry in a "Replace in Folder" log in the window, with a Revert button that restores the backups.
  - Files that can't round-trip (18.1 fail safe) are listed as skipped, with the reason.
- **Performance:** first results in ≤ 200 ms for 2,000 files totaling 20 MB on an M-series Mac. Searching runs off the main thread and is cancelled when the query changes. An in-memory index is built after the folder opens and updated by the presenter. Nothing is written to disk.

### 19.2 Link checking (phase 8)

Broken links are a common problem in READMEs and docs, and Proofsheet already computes GitHub's heading anchors.

**What is checked**

| Link | Rule | Example problem |
| --- | --- | --- |
| Relative file link `[x](docs/setup.md)` | Target exists | Missing file |
| Case of the path | Matches the file name on disk exactly | `Setup.md` vs `setup.md`: works on macOS (case-insensitive APFS), breaks on github.com and Linux. Reported as a **warning** |
| Anchor in the same file `[x](#install)` | Matches a heading anchor (GitHub's slug rules, `GitHubFilters.slug`), a `name`/`id` in raw HTML, or `#L10`-style line anchors (always accepted) | Heading renamed |
| Anchor in another file `[x](setup.md#install)` | Target exists and has the anchor | — |
| Image `![x](img/a.png)`, `<img src>` | Target exists; case matches | Missing image |
| Reference links `[x][ref]` | Definition exists. Unused definitions are a **note** | Typo in the reference label |
| Path leaving the opened scope (`../../x.md`) | Checked only if readable; otherwise "not checked (outside the folder)" | — |
| Web links `https://…` | **Not fetched** (offline). Listed under "Web links (not checked)" with a count | — |
| `mailto:`, other schemes | Ignored | — |

**Where results appear**
- **In the editor:** a dotted underline (warning or error color, system colors) on the link's destination. The tooltip and the VoiceOver custom rotor "Link Problems" give the reason.
- **In the viewer:** not shown inline, because the page stays as GitHub would render it.
- **Window ▸ Link Report (⌥⌘L):** a panel listing problems for the current file, or for the whole folder in a folder window. Rows show file, line, link text, destination, problem and severity; selecting one jumps to it. Export is available as Markdown or CSV.
- **Fix:**
  - **Fix…** is offered only when there is exactly one likely target (a case-only mismatch, a renamed heading with one close match, a file moved within the folder).
  - It shows the replacement and changes only the link destination text, as one Undo. It is never automatic.
- **When checks run:** on open, then incrementally after edits (the same ~150 ms pause as the preview), off the main thread.

**Performance:** checking a 2,000-file folder finishes in ≤ 2 s.

### 19.3 Images: paste and drop (phase 8)

Pasting or dropping an image into the editor saves the image file next to the document and inserts a Markdown image at the cursor.

**Folder and naming**

| Item | Rule |
| --- | --- |
| Destination folder | 1. The folder most images in this file already use (`images/`, `assets/`, `img/`, or a sibling `<name>.assets/`). 2. Otherwise Settings ▸ Editing ▸ Image folder, default `images`, relative to the document |
| Access | First use for a document outside a granted folder: an `NSOpenPanel` pre-selected on the document's folder, with the message "Allow Proofsheet to save images in this folder." The grant is stored as a security-scoped bookmark. If it is cancelled, nothing is written |
| File name | Dropped file: its own name. Pasted bitmap: `image-YYYYMMDD-HHMMSS.png` (from the user's clock at paste time; this is file naming, not render output). Spaces become `-`; characters outside `[A-Za-z0-9._-]` are removed |
| Collisions | Never overwrite. If identical bytes already exist under that name, reuse it; otherwise add `-2`, `-3`, … |
| Format | Dropped files are copied byte for byte. Pasted bitmaps: PNG, or JPEG at 0.9 for photos over 2 MP (Settings: Always PNG / Automatic). HEIC is kept as HEIC only if the user chooses "Keep original format" |
| Inserted text | `![alt](images/name.png)`. Alt text is the file name without extension and dashes. The path is relative, uses `/` and is percent-encoded where Markdown needs it (spaces as `%20`) |
| Undo | Undo removes the inserted text. The image file stays on disk (Proofsheet never deletes user files automatically). The Link Report lists images in the folder that no Markdown file references, as notes |

**Other inputs**
- Dropping a non-image file inserts a link `[name](path)` and copies the file only if the user holds ⌥ (the standard copy modifier). Otherwise it links to the file where it is, if the path is inside the granted folder.
- Dragging an image from a web browser: the image data is saved locally. Proofsheet makes no request to fetch it.

**Preview:** the new image appears in the preview on the next refresh. No extra security exception is needed, since the scheme handler already serves files under the document's folder.

### 19.4 Tables (phase 8)

The editor recognizes a GFM table when the cursor is inside one: a header row, a delimiter row, and body rows, using cmark-gfm's own table detection so the editor and renderer agree.

**Navigation**
- Tab and ⇧Tab move to the next or previous cell and select its content.
- Tab in the last cell adds a row (one Undo).
- Return in a cell moves to the same column in the next row, or adds a row at the end. ⌥Return inserts a `<br>` inside the cell.

**Format ▸ Table ▸**
- Insert Table… (rows × columns, header).
- Insert Row Above/Below, Insert Column Left/Right, Delete Row, Delete Column.
- Align Column Left/Center/Right (edits the delimiter row only).
- **Align Columns:** pads cells with spaces so the pipes line up.

**Rules**
- Commands change only the table under the cursor, are one Undo each, and are explicit; tables are never reformatted while typing.
- Align Columns measures display width using East Asian Width, counting emoji as 2 and ignoring zero-width characters. It keeps escaped pipes `\|` and pipes inside code spans as cell content. It keeps each line's ending and the table's leading and trailing pipe style.
- Tables that cmark-gfm doesn't treat as tables (a missing delimiter row) get no table behavior.

### 19.5 Outline in the editor (phase 9)

- In Edit mode the Contents sidebar follows the editor cursor, as it follows the scroll position in the viewer.
- **Move Section Up/Down** (Format ▸ Section, ⌃⌘↑ / ⌃⌘↓) moves the heading under the cursor and everything up to the next heading of the same or higher level, as one Undo.
  - The bytes of the moved section are unchanged. Exactly one line ending is moved at the boundary.
  - The file's final-newline state stays as it was. If the last section has no final newline, moving it adds the file's dominant ending between the sections and removes the one that becomes final.
  - Dragging a heading in the sidebar does the same.
- **Fold Section** (⌥⌘←/→, and a disclosure triangle in the gutter): display only. Folded text stays in the document and is saved unchanged. Find opens a fold that contains a match.

### 19.6 Front matter properties (phase 9)

- **Properties** (View ▸ Show Properties, ⌥⌘P in Edit mode) is a panel above the editor. It shows YAML front matter as key/value rows, using the existing in-house `FrontMatter` parser (no YAML dependency).
- **Editable rows:** top-level scalar values (strings, numbers, booleans, dates) and flat lists of scalars (`tags: [a, b]` or a block list). Editing a row replaces only that value's characters in the source and keeps its quoting style:
  - quotes are added only if the new value needs them;
  - flow or block list style is kept;
  - the line ending is kept.
- **Read-only rows:** nested maps, multi-line strings (`|`, `>`), anchors and aliases, and tags. They are shown read-only with "Edit in source".
- Adding a property appends `key: value` at the end of the front matter with the file's line ending.
- TOML front matter (`+++`, used by Hugo) is shown read-only in v1.2.
- Astro, Jekyll, Hugo and Obsidian fields have no special meaning: a key is a key.

### 19.7 Word count and reading time (phase 9)

- A count in the window's status area (View ▸ Show Word Count) and in Document Info: words, characters (with and without spaces), and reading time.
- **What is counted:**
  - Rendered prose, counted with the NaturalLanguage framework's `NLTokenizer(.word)`, so CJK text is counted correctly.
  - Code blocks and front matter are excluded and shown separately, as "+ N lines of code".
  - With a selection, the counts are for the selection.
- **Reading time:** words ÷ 230 per minute, rounded up; settable in Settings.
- Updates follow the preview refresh (no work per keystroke).

### 19.8 Link entry (phase 9)

- Typing `](` or `[x](`, or pressing ⌘K with an empty link, opens a completion list (standard `NSTextView` completion). It offers:
  - `#anchors` from this document's headings;
  - Markdown files in the granted folder, showing relative paths;
  - after `file.md#`, that file's anchors;
  - images in the image folder (after `![`).
- Paths are inserted relative, with `/` separators and percent-encoding (19.3). Nothing is inserted except the chosen completion.

### 19.9 Markdown lint (phase 9)

An in-house rule set modeled on markdownlint (the rule IDs are reused so people recognize them; no JavaScript, no dependency).

**Default rules**

| ID | Rule | Default |
| --- | --- | --- |
| MD001 | Heading levels increase by one | On |
| MD003 | Consistent heading style (ATX/setext) | On |
| MD004 | Consistent bullet marker | On |
| MD009 | Trailing spaces other than a 2-space hard break | On |
| MD010 | Hard tabs | Off |
| MD012 | Multiple consecutive blank lines | On |
| MD022/MD031/MD032 | Blank lines around headings, fences, lists | On |
| MD024 | Duplicate headings among siblings | On |
| MD025 | More than one H1 | On |
| MD034 | Bare URLs | Off |
| MD040 | Fenced code without a language | On |
| MD042 | Empty links | On |
| MD045 | Images without alt text (also an accessibility check) | On |
| MD047 | File should end with a newline | Off (adding one is a byte change the user must choose) |

**Configuration and display**
- If the folder contains `.markdownlint.json`, `.markdownlint.jsonc` or `.markdownlint.yaml`, rule on/off settings are read from it. Unknown rules and options are ignored and listed once in the report.
- Problems are shown as subtle underlines (system colors) and in the Link Report panel, renamed **Issues** with Links / Style tabs.
- Never fixed automatically.
  - "Fix" on a single issue is explicit, shows the change, is one Undo, and touches only that issue's range.
  - There is no Fix All.
- Lint is off by default for files outside a folder window, and on in folder windows (Settings).

### 19.10 Export as HTML (phase 10)

- File ▸ Export As ▸ HTML… writes one self-contained file to any user-chosen location (the save panel already grants access).
- **Contents:**
  - the rendered HTML;
  - GitHub's CSS inlined, with light and dark themes via `prefers-color-scheme`, or "Light only" in the accessory view;
  - images embedded as `data:` URIs (option: link relative instead);
  - Mermaid diagrams as inline SVG, already rendered;
  - math as MathJax SVG, already rendered;
  - code already highlighted.
- **No JavaScript** in the exported file. It is static, so the security of the exported file doesn't depend on the viewer.
- The `<title>` is the front matter `title`, or the first H1, or the file name. It is deterministic: no timestamps in the output.
- Remote images: embedded only if remote images are allowed and already loaded in the viewer; otherwise kept as remote `<img>` tags.

### 19.11 Copy as rich text (phase 10)

- **Edit ▸ Copy as Rich Text (⌥⌘C)** from the preview selection, or from the editor selection (the rendered form of the selected source).
- **The pasteboard receives:**
  - `public.html`: sanitized, with inline styles so Mail, Pages, Notes and Slack keep formatting without the stylesheet;
  - `public.rtf` (via `NSAttributedString`);
  - `public.utf8-plain-text`: the rendered text;
  - `net.daringfireball.markdown`: the source.
- Mermaid diagrams and math are copied as images (PNG at 2×, with alt text). Task boxes become ☐/☑.
- Plain ⌘C in the preview keeps the standard behavior (system copy of the web selection).

### 19.12 Export as Word and EPUB (phase 10)

No pandoc (GPL, and the sandbox forbids running a user-installed binary) and no new dependency.

**Word (.docx)**
- **Written in-house** (owner decision, Nov 30, 2026, after the spike in DECISIONS.md showed AppKit's Word writer drops tables, heading styles, images and list numbering): WordprocessingML generated from the rendered page, packaged with the ZIP writer below.
- Headings map to Word heading styles (Heading 1–6), so Word's navigation pane works.
- Native Word tables, with header rows and column alignment.
- Bulleted and numbered lists (nested), quotes, links, bold/italic/strikethrough, inline code and code blocks in a monospaced font.
- Images embedded; diagrams and math become images (PNG at 2×, with alt text).

**EPUB 3**
- Written in-house: XHTML chapters split at H1 (or H2 when there is a single H1), CSS, embedded images, a navigation document from the TOC, and metadata from front matter (`title`, `author`, `lang`, `date`).
- Packaged with a small stored (uncompressed) ZIP writer in RenderKit, with the `mimetype` entry first, as EPUB requires.
- Must pass `epubcheck`. It runs as a test-time tool only, Java at build time, like esbuild; it is not shipped.

**Both formats:** deterministic output (fixed timestamps in ZIP entries and metadata, except a `date` the user supplied), so exporting twice gives identical bytes.

### 19.13 Spotlight (phase 11)

macOS already indexes `.md` files as plain text. Proofsheet adds structured metadata, so Markdown files can be found by title, heading and tag.

**What is indexed**
- **Title:** front matter `title`, or the first H1 (`kMDItemTitle`).
- **Headings:** in `kMDItemHeadline`, or the closest attribute available.
- **Keywords:** front matter `tags`/`keywords` (`kMDItemKeywords`).
- **Authors:** `author`/`authors` (`kMDItemAuthors`).
- **Description:** `description` (`kMDItemDescription`).
- **Text:** the rendered text without markup (`kMDItemTextContent`).
- **Word count.**

**How it is indexed** (owner decision, Dec 1, 2026, after the spike in DECISIONS.md: macOS 27 doesn't call a third-party import extension for Markdown)
- **From the app, with Core Spotlight:** Proofsheet adds the Markdown files of folders the user opens, and files opened on their own, to its searchable index. Results appear in Spotlight under Proofsheet and open in it.
- Only new or changed files are indexed again (the folder index already has their text and headings); deleted files are removed.
- **Settings ▸ General:** "Make opened folders searchable in Spotlight" (on by default) and "Remove from Spotlight", which deletes everything Proofsheet added.
- No network access; nothing outside folders and files the user opened.

**Performance:** ≤ 20 ms per typical README, with front matter and headings only (no rendering of Mermaid or math).

### 19.14 Shortcuts and Quick Actions (phase 11)

**App Intents (Shortcuts, Spotlight actions, Siri)**

| Intent | Input → output |
| --- | --- |
| Convert Markdown to PDF | Markdown file(s) → PDF file(s), using the print settings: paper, margins, headers/footers |
| Convert Markdown to HTML | → self-contained HTML (19.10) |
| Convert Markdown to Word / EPUB | → .docx / .epub (19.12) |
| Get Markdown Headings | → list of text (level, title, anchor) |
| Get Front Matter | → dictionary |
| Check Markdown Links | → list of problems (19.2) |
| Count Words | → number |

**Rules**
- Intents run in the app process with the sandbox's file access. Files come from Shortcuts' file parameters; outputs are returned as files, never written beside the input unless the user's shortcut does so.
- **Finder Quick Actions:** "Convert to PDF with Proofsheet" and "Convert to HTML with Proofsheet" as **Services** (`NSServices`): the spike found no App Intents Finder integration on macOS 27 (DECISIONS.md). A service asks once where to save, starting in the files' folder.
- Get Front Matter returns JSON text (App Intents has no dictionary output); Shortcuts' "Get Dictionary from Input" converts it.
- Shortcuts runs these without opening a window, and they need no network. Mermaid and math render offscreen through the existing print path.

### 19.15 Compare and diff (phase 11)

- **File ▸ Compare With…** compares the current file with any file the user chooses, in the existing Compare window (Myers line diff).
- Compare also lists the file's **Versions** (`NSFileVersion`) and, when the file is in a git repository, **the last committed version (HEAD)**.
- **Rendered comparison:** a toggle in the Compare window shows both versions rendered side by side.
  - Changed blocks are tinted (inserted, deleted, modified), matched through `blockLines`. Scrolling is linked.
  - The rendered pages use the normal sanitizer and CSP. The tint is CSS added by the runtime, not document HTML.
- **Git HEAD without git:** an in-house, read-only reader in RenderKit:
  - finds `.git` (directory, or a `gitdir:` file for worktrees and submodules);
  - resolves `HEAD`, packed and loose refs;
  - reads the tree path to the file;
  - reads loose objects (zlib through the Compression framework) and pack files (v2 index, OFS/REF deltas).
  - It never writes inside `.git` and never runs `git`.
  - If anything is unsupported (SHA-256 repositories, partial clones, missing objects, LFS pointers), "Last commit" is hidden with a one-line reason in the tooltip.
  - Requires read access to the repository root: in a folder window this is already granted; for a single file it is requested once with an `NSOpenPanel` pre-selected on the repository root.
- **Tests:** the reader is checked against `git cat-file` output (test-time only) for loose objects, packs, deltas and worktrees on generated fixture repositories.

### 19.16 Settings additions

| Tab | Setting | Default |
| --- | --- | --- |
| General | Show Files sidebar for folders | On |
| General | Show ignored files | Off |
| Editing | Image folder | `images` |
| Editing | Pasted image format: Automatic / Always PNG / Keep original | Automatic |
| Editing | Check links | On |
| Editing | Lint Markdown: Off / In folders / Always | In folders |
| Editing | Reading speed (words per minute) | 230 |
| Export | HTML: embed images / light and dark | On / On |

### 19.17 Accessibility

- **Files sidebar:** an outline with standard VoiceOver behavior.
- **Search and Issues lists:** tables whose rows read "file, line, text".
- **Link and lint underlines:** exposed through a custom rotor and as part of the text attributes; they never rely on color alone (dotted vs. dashed patterns).
- **Table navigation and section moves:** announce the new position ("Row 3, column 2"; "Moved Install above Usage").
- **Exported HTML and EPUB:** keep heading structure, alt text, `lang`, and table header cells. MathJax's assistive MathML is kept in HTML exports.

### 19.18 Testing and acceptance

**Byte fidelity, for every new command**
- The 18.7 single-edit diff test: running the command changes exactly the lines it names.
- The round-trip corpus stays byte-identical when the command isn't used.

**Unit tests (RenderKit, UI-free)**
- `.gitignore` matching against `git check-ignore` output, which is generated at test time.
- The link checker on a fixture folder with every row of 19.2, including case-only mismatches.
- Image naming and collisions.
- Table alignment widths: CJK, emoji, combining characters and zero-width characters.
- Moving a section with all final-newline and line-ending variants.
- Editing front matter values with each quoting and list style.
- Word counts compared with `NLTokenizer` reference counts.
- The lint rules on markdownlint's own test cases (MIT, vendored as fixtures with license recorded).

**Export tests**
- HTML contains no `<script>`, renders identically to the viewer in a snapshot test, and gives identical bytes when exported twice.
- EPUB passes `epubcheck`.
- DOCX opens with `textutil -info` and shows heading styles.

**Git reader**
- Agrees byte for byte with `git cat-file -p` on generated repositories: loose, packed, deltified, worktree.

**UI tests**
- Open a folder, select files, keep unsaved edits across file switches, find in folder, replace in folder with preview and Revert, drop and paste images (into an edit copy), table Tab navigation, Link Report jump.
- The Shortcuts intents, run through `AppIntents` test hooks.

**Performance:** the 19.1 and 19.2 budgets on a generated 2,000-file folder.

**Ship gate:** any byte-fidelity failure, any file written outside a user-granted location, or any network request blocks release.

### 19.19 Not in scope for 1.2

- **WYSIWYG editing:** a later version, not 1.2. The source-plus-preview model stays.
- **`@mentions` and `#123` issue links resolved against GitHub:** deferred. They need the network.
- **Fetching web links to check them:** deferred (it would be the only network feature besides remote images). If added later, it is an explicit command with a disclosure.
- **MDX (`.mdx`):** out of scope (owner decision, Nov 30, 2026).
- **Obsidian wikilinks and callouts:** out of scope (owner decision, Nov 30, 2026).

## 20. Phase 9b: navigation and editing polish (1.2)

Status: **built** (Nov 30, 2026; review in docs/NAVIGATION-REVIEW.md). Owner requests and decisions, Nov 30, 2026 (section 17). Built after phase 9 and released with phases 8–9 as 1.2.0.

The bar: polished and modern, as a savvy developer expects of a professionally made Mac app. Everything is keyboard-first, every control has a label for VoiceOver, and nothing in this section changes the file's bytes except an explicit save or a command the user chooses (sections 18.1–18.2 still hold).

### 20.1 Editor header, closing the editor, saving

This replaces the always-on autosave of 18.5. It's now a choice, off by default.

**Editor header bar** (above Properties, in Edit mode):
- File name, with a dot when there are unsaved changes.
- An **Autosave** switch.
- Save status.
- **Close Editor** (✕).
- Closing works from the button or ⇧⌘E again.

**Autosave off (the default), the save model of VS Code and Xcode:**
- **Saving:** edits stay in the window until ⌘S, which saves with `SafeSave` (byte-exact, verified, backup).
- **Unsaved indicators:** the header dot, the standard window "edited" dot, and a dot on the file in the Files list.
- **Closing with unsaved changes:** closing the editor, the window or a folder window's file, or quitting, asks the standard sheet: **Save / Don't Save / Cancel**.
  - Don't Save puts the editor back to the file as last saved, then closes the editor.
  - With no unsaved changes, it just closes.

**Autosave on:**
- **Saving:** changes are written after a 1-second pause with `SafeSave`.
- **Status:** the header shows "✓ Autosaved" with a relative time ("just now", "2 min ago").
- **Closing** never asks.

**Settings and Versions:**
- The header switch and Settings ▸ Editor ▸ Autosave are the same setting, app-wide.
- File ▸ Revert To (Last Saved, Original Version, Browse All Versions) works in both modes.

**Recovery copy (Autosave off), like VS Code's hot exit:**
- **Kept in the app's container:** after 5 seconds with unsaved changes, the edits go to Proofsheet's container (`Recovery/`), along with the file's path, a bookmark and a hash of the bytes they were based on. They're never written to the file.
- **Cleared** after a save, Don't Save, or a close without changes.
- **After a crash or a quit:** reopening the file shows a bar: "Unsaved changes from <date> were recovered." with **Restore**, **Compare…** and **Discard**.
  - Restore puts them in the editor as an unsaved, undoable change.
  - If the file changed on disk since then, Compare is the default, and nothing is merged automatically.
- Recovery copies are kept 7 days.

### 20.2 Cursor marker in the preview

- **The marker:** in Edit mode, the preview marks the block that contains the editor's cursor with a faint accent tint (about 8% opacity) and a 3-point accent bar in the left margin. It follows the cursor within about 80 ms of it settling, and typing never waits for it.
- **Which block:** the innermost one with a source line. That's a paragraph, heading, list item, table row, block quote paragraph, code block or diagram; anything else is marked through its nearest block.
  - The source map (today one line per top-level block) gains lines for list items, table rows and quoted blocks.
  - It's recorded beside the HTML, as now, so the HTML and GitHub parity are unchanged.
- **Scrolling:** the preview scrolls only if the marked block is off-screen; linked scrolling still applies.
- **Never printed or exported.** It's drawn by the page script on a separate layer, so it's never part of the document. It respects Increase Contrast, and with Reduce Motion it doesn't animate.
- **View ▸ Show Cursor in Preview:** on by default.

### 20.3 Find and Replace redesign

This replaces the find bar of 18.4 and the separate regular-expression panel.

**In-file find bar.** It's docked at the top of the document: over the editor in Edit mode, over the preview otherwise. ⌘F opens or focuses it, and Esc closes it.

| Element | Behavior |
| --- | --- |
| Search field | Results update after a 100 ms pause; an invalid regular expression shows a red outline and the reason |
| Match count | "3 of 12"; "No results" |
| Previous / Next | ↑ ↓ buttons, ⇧⌘G / ⌘G, ⇧↩ / ↩ in the field |
| Options | Icon toggles with tooltips and labels: Match Case (Aa), Whole Word, Regular Expression (.*) |
| Replace row (Edit mode) | A chevron, or ⌥⌘F, shows it: replacement field (`$1` templates with .*), **Replace**, **Replace All** (one Undo) |
| Highlighting | Every match highlighted, the current one stronger (editor: display-only rendering attributes; preview: the existing page highlighting) |

- The toolbar search field leaves the default toolbar but stays available in Customize Toolbar.
- Edit ▸ Find ▸ Find and Replace with Regular Expressions opens the bar with Replace and .* on.

**Search pane (folder windows).** Find in Folder (⇧⌘F) opens a **Search** pane of its own between Files and Contents (in the left column when they're side by side), so Files stays in view; Esc in an empty field or its ✕ hides it. (Owner decision, Nov 30, 2026: originally it replaced Files, like VS Code's.)

- **Query:** a field with the same toggles, plus a **Rendered / Source** switch (19.1.2).
- **Narrowing:** "Files to include" and "Files to exclude" fields take folder paths and globs (`docs/**`, `*.draft.md`).
- **Replace:** a field and a **Replace All…** button, which shows the preview sheet of 19.1.2.
  - With replacement text entered, results show each change inline: old text struck through, new text beside it.
- **Results:**
  - Collapsible file groups with match counts; matches with the highlighted line.
  - Hover actions: Replace this one (Source scope), Dismiss.
  - Keyboard: ↑ ↓ through results, ↩ opens, ⌘⌫ dismisses, ⌥↩ opens in a new window.
  - A summary line ("42 results in 9 files") and the Replace in Folder log with Revert.

### 20.4 Open Quickly (⇧⌘O)

A palette centered near the top of the window, like Xcode's Open Quickly and Spotlight, for jumping anywhere in the folder.

- **Search field and scope chips:** **All · Files · Headings · Text**, and a folder menu: Whole folder, a subfolder (listed), Open files, This file.
- **Prefixes** do the same from the keyboard:
  - `/` paths;
  - `#` headings;
  - `>` text;
  - `in:docs/` a subfolder;
  - `:42` a line in the current file.
  - Tab and ⇧Tab cycle the chips.
- **Results**, grouped as Files, Headings and Text:
  - Files and headings are matched fuzzily (letters in order, scored by word starts, path segments and recency); text is matched as case-insensitive substrings.
  - Up to 50 per group, then "Show all in Search", which opens the Search pane with the query.
- **Before you type:** Recent places from back/forward history (20.5) and recently opened files.
- **Keyboard:** ↑ ↓ move; ↩ opens here; ⌥↩ opens in a new window; ⌘↩ reveals in Files; Esc closes.
- **Single-file windows:** it searches the file's folder and subfolders. The first time, Proofsheet asks for access to the folder (the sandbox granted only the file) and keeps a bookmark. The chip can narrow it to This file.
- **Performance:** results update within 50 ms of a keystroke for 2,000 files. The text comes from the in-memory folder index (19.1.2), plus a heading index built from the same scan.
- **Accessibility:** VoiceOver hears the result count as it changes and reads each row as kind, name, location.

### 20.5 Back and forward

Each window keeps a history of places, like a browser.

- **A place:** a file, plus a position in it (a heading anchor, or a source line and offset, and the scroll position), plus whether it was in Edit mode.
- **What adds a place:**
  - **Switching files:** from Files, Open Quickly, links, Search results and Issues rows.
  - **Jumps within a file:** a heading link, a Contents click, a search result, an Open Quickly heading or line, Go to Line.
  - **The edit position before a jump:** in Edit mode, the cursor's place before any jump above, so Back returns to where you were typing.
  - Ordinary scrolling and typing don't add places. A place identical to the last one isn't added twice.
- **Controls:**
  - **⌘[ / ⌘]**, in a new **Go** menu: Back, Forward, Open Quickly…, Go to Line… (⌘L).
  - **← → toolbar buttons.** Press and hold, or right-click, either one for a menu of up to 20 places.
  - Mouse back/forward buttons and two-finger swipes.
- **Limits:**
  - Up to 100 places per window.
  - Going back to a file that a folder window closed to save memory reopens it.
  - A deleted file is skipped, with a beep.

### 20.6 Testing and acceptance

**Unit tests (RenderKit):**
- the finer source map (list items, table rows, quoted blocks) with HTML unchanged;
- fuzzy matching and ranking;
- prefix and chip parsing;
- include/exclude globs;
- the history model (push, merge, limits, Back and Forward).

**UI tests:**
- closing the editor with and without changes, in both save modes (Save, Don't Save, Cancel);
- the Autosave switch and its status;
- recovering unsaved changes after the app is killed (no write to the file);
- the cursor marker following the editor (a testing hook reports the marked block's line);
- the find bar: count, next and previous, toggles, Replace All as one Undo;
- the Search pane with include/exclude;
- Open Quickly: files, headings and text, chips, prefixes, ↩ and ⌥↩;
- back and forward across files and within a file, including the edit position.

**Performance:**
- the palette within 50 ms per keystroke on 2,000 files;
- the cursor marker adds no measurable keystroke latency (spec 18.7 budget unchanged).

**Ship gate:** the same as 19.18.

## 21. Phase 12: workspace and polish (1.3)

Status: **built Dec 1, 2026** (owner's choices from a review of obvious additions within the current scope; review in docs/WORKSPACE-REVIEW.md). Released with phases 10 and 11 as 1.3.0.

Everything in sections 18 and 19 still holds: byte fidelity (only the text a command names changes, one Undo each), offline, no new entitlements, no new dependencies.

### 21.1 File management in folder windows

- **Files pane:** New File (⌘N in a folder window makes a Markdown file in the selected folder, named in place), New Folder, Rename (from the context menu, or a second click on a selected name; Return still moves focus into the document, as the owner asked in 1.2), Move to Trash (⌘⌫), and drag a file or folder onto another folder to move it.
- **Undo:** each operation is one Undo (Edit menu and ⌘Z in Files): rename back, move back, put back from the Trash.
- **Rules:** never overwrite (a clash asks for another name); names that would hide a file (leading dot) or break links (slashes, colons) are refused with the reason; files open in Edit mode with unsaved changes move with their document (`NSDocument` keeps the new URL).

### 21.2 Rename and move with link updates

- When a file or folder is renamed or moved, Proofsheet finds the links that point to it, or into it, from the folder's other Markdown files (the link checker's index): relative links, images, and links with `#anchors`.
- **Preview first,** like Replace in Folder (19.1.2): each change with its file and line, checkboxes, Update Links / Don't Update.
- **Links inside the moved file** that point elsewhere are updated too, so they still resolve from its new location.
- **Writes:** only the link destinations change (byte fidelity); files open in an editor change there (one Undo each); others are written safely and can be reverted from the log.
- Headings: renaming a heading is not covered (anchors are derived from text); the link checker still reports anchors that broke.

### 21.3 Backlinks

- **Linked from:** a section at the end of the Contents pane (folder windows) listing the files that link to the current file, each with the link's line text; clicking one opens it at that line. Links to the file's headings show the heading.
- Kept current with the folder index; no network, no wikilinks (out of scope).

### 21.4 Git status in Files

- When the folder is in a git repository, Files marks **modified** (M), **added/untracked** (U) and **deleted** files (in a "Deleted" group), with folders showing a dot when something inside changed. The tooltip and VoiceOver say the state in words.
- Read by the in-house reader (19.15), extended to the index (`.git/index`, versions 2–4): a file is modified when its size, modification time or content hash differs from the index entry; untracked when not in the index and not ignored. Read-only; never runs git. Unsupported repositories (19.15) show no marks, with the reason in the Files pane's tooltip.
- Refreshes with the folder watcher, at most once a second.

### 21.5 Copy buttons and heading links

- **Code blocks:** a Copy button in the top right on hover, as on github.com, copying the code exactly (no line numbers, no trailing newline added). Keyboard: the button is focusable; VoiceOver: "Copy code".
- **Headings:** the heading's context menu and its link icon offer **Copy Link to Heading** (`#anchor`) and **Copy Link to Heading from Another File** (`path/to/file.md#anchor`, relative to the folder or the file's folder). Contents rows offer the same.
- These are viewer UI drawn by the runtime, never part of exported or printed output.

### 21.6 Clickable task boxes

- In Edit mode, clicking a task box in the preview toggles `[ ]` ↔ `[x]` in the source at that list item: one character, one Undo ("Toggle Task"). Uppercase `[X]` is kept as written when unchecking from it.
- Outside Edit mode, task boxes stay read-only (the viewer never writes).
- Located through the finer source map (20.2); if the source changed under it, nothing changes and the preview refreshes.

### 21.7 Emoji autocomplete and pasting tables

- **Emoji:** typing `:` and two or more letters offers matching shortcodes from the bundled gemoji list (with the emoji), as link completion does (19.8); Return inserts `:shortcode:`, nothing is inserted until chosen; not inside code.
- **Tables:** pasting tab-separated text (Numbers, Excel, Google Sheets) or CSV with two or more columns in Edit mode offers **Paste as Table** (the default for spreadsheet sources that put TSV on the pasteboard; ⌥⌘V-style "Paste as Plain Text" keeps the text). The first row becomes the header; pipes and line breaks in cells are escaped; columns are aligned like Align Columns (19.4). One Undo.

### 21.8 Export a folder as one document

- **File ▸ Export Folder As ▸ PDF… / EPUB…** in folder windows: every Markdown file in the Files pane's order (ignored files left out), one chapter per file (EPUB) or each file starting on a new page (PDF, with bookmarks per file and heading).
- Links between the folder's files become links within the document; images are embedded as in single-file exports.
- Deterministic like 19.12; EPUB passes `epubcheck`.

### 21.9 Testing and acceptance

**Unit tests (RenderKit):** link updates for renames and moves (relative paths up and down folders, images, anchors, links inside the moved file, percent-encoded names) leaving every other byte unchanged; backlinks; the git index reader against `git status --porcelain` on generated repositories (modified, untracked, deleted, ignored, index v2–v4); TSV/CSV to table (quotes, escapes, CJK widths); emoji matching; task-box toggles byte for byte; folder export ordering, cross-file links and `epubcheck`.

**UI tests:** New File, Rename with link updates (preview, apply, Revert), Move to Trash and Undo; backlinks open the linking file; git marks on a generated repository; Copy button and Copy Link to Heading; clicking a task box toggles it in Edit mode only; emoji completion inserts only when chosen; Paste as Table; Export Folder As PDF and EPUB.

**Ship gate:** the same as 19.18.

### 21.10 Extras (owner request, Dec 1, 2026)

- **Redirect Links to a File:** the Files pane's context menu on a file offers **Redirect Links to “name”…**: choose another file in the folder, and every link to the first file (with its `#anchor` and `?query` kept) is rewritten to point at the second, from each linking file's folder. Shown in the same preview as link updates (21.2) before anything is written; written as Replace in Folder writes (open files in their editor, one Undo each; others saved safely, revertible from the log). For links left behind when a file moved outside Proofsheet.
- **Show Only Changed Files:** in the Files pane's sort menu (also View ▸ Sort Files By), when the folder is in a git repository: only files git status marks (21.4), their folders, and the Deleted group. Off by default, per window.
- **Export Markdown Folder (Shortcuts):** a ninth action taking a folder and a format (PDF or EPUB), returning one document made exactly as File ▸ Export Folder As makes it (21.8), from the files on disk in name order with folders first, ignored files left out.
- **Soak:** the overnight UI soak (18.7) also ticks task boxes, pastes spreadsheet cells and types emoji shortcodes, and is re-run for 1.3.0.
