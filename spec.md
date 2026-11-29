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

- Editing Markdown. This is a viewer, like Preview is for PDFs. Editing is handed to an external editor (section 7). A built-in native Edit mode is specified but deferred (section 18); full WYSIWYG editing is out of scope.
- GitHub-specific rendering that requires GitHub's servers: `@mentions` and `#123` issue links resolved against a repo, GeoJSON/TopoJSON maps, STL 3D models. These render as plain text or plain code blocks.
- Other formats (`.mdx`, AsciiDoc, reStructuredText).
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

### Phase 7 (deferred): Edit mode

Not part of v1. Build only after the owner has used the viewer and asks for it; the full requirements are in section 18.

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
- Built-in editing: deferred until the viewer has been in use for a while. Requirements are captured in section 18 so it can be revisited without re-deciding the fundamentals.

Still open:

- [ ] Auto-update: add Sparkle with an appcast hosted in the GitHub repo, or rely on manual downloads.
- [ ] If shared: repo visibility and an open-source license (e.g. MIT), and whether to build universal (arm64 + x86\_64) so Intel Macs on macOS 26 can run it.

## 18. Deferred: native Edit mode

Status: **deferred — do not build in v1.** When it is built, the one non-negotiable rule is that saving a file changes only the characters the user changed; every other byte, line ending, space and character stays identical, so a git diff after an edit shows exactly that edit and nothing else.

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
