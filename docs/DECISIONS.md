# Decisions and findings

Findings where reality differed from (or refined) the spec, with evidence. Newest first.

## 2026-12-01 · Phase 12: workspace and polish (spec section 21)

- **Rename is not on Return** (spec 21.1 corrected): Return in Files moves into the document (owner request, 1.2). Rename is in the context menu and on a second click on a selected name, as in Finder.
- **Moves are coordinated** (`NSFileCoordinator` with `item(at:willMoveTo:)`/`didMoveTo:`) so an open document follows its file. Undo moves back (and offers the link updates again); Undo of Move to Trash puts the item back from the Trash.
- **Link updates** change only destinations; `#anchors` and `?queries` stay as written, and percent-encoding follows the link's own style. Found by the tests: the link checker's source-range finder matched a destination that was a prefix of another (`(docs/` inside `(docs/a.md`); it now tries whole-destination matches first.
- **New empty folders** stay listed (the scanner lists only folders that hold Markdown files) until they disappear from disk.
- **Git status** reads `.git/index` versions 2–4 (v4 path prefix compression, extended flags, skip-worktree and assume-valid) and HEAD's tree: size and modification time first, then the blob hash (SHA-1 through CryptoKit), as git does. Staged changes and conflicts show as modified, files in the index but not in HEAD as added (U, like untracked). Changes inside `.git` (index, HEAD, refs) refresh the marks when `.git` is inside the opened folder; for a subfolder of a repository the sandbox grants only that folder, so the repository isn't readable and no marks are shown.
- **Copy buttons and heading links** are runtime UI; the pasteboard is written by the host (the page can't reach the system pasteboard). Right-click on a heading is reported by a `contextmenu` listener before the menu opens.
- **Task boxes** are enabled only while a source map is set (Edit mode); a click is cancelled in the page and the source changes instead, located by the list item's line from the block details.
- **Emoji completion** uses NSTextView's completion list: it shows "😄  :smile:" and inserts `:smile:`. Each keystroke ends NSTextView's completion session, so the list reopens with the longer shortcode (found by the UI test).
- **Paste and Match Style:** AppKit disables it in a plain-text view, so it did nothing before this phase; the editor now enables it (it pastes the text as is), which Paste as Table relies on for "keep the text".
- **Export Folder As:** the files are combined into one Markdown document behind per-file markers. A marker must be a CommonMark HTML block: `<a id></a>` is two tags and ended up inside a paragraph, so the marker is `<div id="ps-folder-file-N" title="path">`. Heading anchors are numbered across the whole document as GitHub would (`setup`, `setup-1`), mapped per file by order. Front matter is left out of the book. PDF: a page break before each file (print CSS), a bookmark per file holding its headings. Found by the tests: PDF bookmarks searched case-insensitively and could land on an earlier lower-case mention; exact case is tried first now (single-file PDFs too).

## 2026-12-01 · Phase 11: Compare With and the git reader (spec §19.15)

- **The git reader** (RenderKit, read-only, never runs `git`): finds `.git` or a `gitdir:` file (worktrees via `commondir`), resolves HEAD through loose refs, `packed-refs` or a detached id, walks commit → tree → path, and reads loose objects (zlib through the Compression framework, header skipped) and v2 packs (fanout search, large offsets, OFS and REF deltas). SHA-256 repositories (`objectformat`), partial clones (promisor), missing objects and LFS pointers give a one-line reason, shown as the greyed-out "Last Commit" item's tooltip. Every object of generated repositories (loose; `gc --aggressive`; REF deltas via `repack.useDeltaBaseOffset=false`; packed refs; detached HEAD; worktrees) matches `git cat-file`, and so does this project's own repository (4 packs, about 5,000 objects).
- **Found by the tests:** walking up from a folder outside any repository never ended: as a URL, the parent of `/` is `/..`, not `/`. The walk now stops at `/`.
- **Compare With…** (File menu): the current text against the last commit, up to 20 saved Versions (`NSFileVersion`), or any other file. In a single-file window the sandbox doesn't grant the repository, so "Last Commit (HEAD)…" asks once for its top folder and keeps a bookmark.
- **Rendered comparison:** both versions rendered side by side; changed blocks are tinted by classes the runtime adds (`ps-diff-added/removed/changed`, CSS in the page chrome, never document HTML), found by mapping changed lines to `blockLines`. Blank lines are skipped (they separate blocks; a new blank line shouldn't tint the paragraph above it, which a test caught). A user scroll on one side scrolls the other to the matching line.

## 2026-12-01 · Phase 11: Shortcuts actions and Finder Quick Actions (spec §19.14)

- **Spike: App Intents can't add Finder Quick Actions on macOS 27.** The installed SDK's App Intents interface (and AppKit's) has no Finder, quick-action or file-action API. As the spec directs, Finder gets **Services** instead: "Convert to PDF with Proofsheet" and "Convert to HTML with Proofsheet" (`NSServices`, Markdown files only), which Finder shows under Quick Actions and Services. `pbs -dump_pboard` lists both after install.
- **Services and the sandbox:** a service gets read access to the files Finder hands over, not to their folder, so it asks once where to save (an open panel starting in the files' folder, "Save Here"), never overwrites ("name 2.pdf"), and shows the results in Finder.
- **Shortcuts actions:** eight App Intents (Convert to PDF, HTML, Word, EPUB; Get Markdown Headings; Get Front Matter; Check Markdown Links; Count Markdown Words) run in the app without a window, return files rather than writing next to the input, and use the same `MarkdownConverter` (RenderKit, unit-tested) as the services. All eight are in the app's App Intents metadata. A UI-testing command runs every action's `perform()` on a fixture handed over as bytes, as Shortcuts does.
- **Deviation:** App Intents can't return a dictionary type, so **Get Front Matter returns JSON text**; Shortcuts' "Get Dictionary from Input" turns it into a dictionary.
- **Images next to a file** load when Shortcuts hands over the file itself (with access); when it hands over only bytes, the document is rendered from a temporary copy and relative images show placeholders.

## 2026-12-01 · Phase 11 spike: Spotlight importer (spec §19.13)

Built a `CSImportExtension` (`MarkdownSpotlight.appex`, sandboxed, no network) declaring `CSSupportedContentTypes` = `net.daringfireball.markdown` and Proofsheet's own `markdown-variant`, filling title, headline (headings), keywords, authors, description, text content and a custom word-count attribute from front matter and one cmark parse. Dev-signed build in `~/Applications`, macOS 27.2.

- **Registered and discovered:** `pluginkit` lists it (enabled with `pluginkit -e use`); `mdimport -e` lists it as a modern importer for both types; `mdbulkimport` logs it among discovered extensions.
- **Never used for indexing:** `mdimport -t -d2` imports `.md` and even `.mdown` (our own exported type) with the system's legacy importer (`RichText.mdimporter`). `mdimport -m -y … -u …` launches the extension process but reports "Couldn't find an indexing extension for bundleID:CoreSpotlightApp" and disconnects within 3 ms; the import method's log line never appears. Ordinary indexing of new and changed `.md` and `.mdown` files in `~/Documents` (waited about a minute each, also after launching the app) leaves `kMDItemTitle`, `kMDItemKeywords`, `kMDItemHeadline`, `kMDItemAuthors` and the custom attribute empty, and the extension never runs.
- **Notarized build, same result:** 1.3.0 (11), Developer ID signed, notarized and stapled, installed in `~/Applications` and registered (`lsregister`, `pluginkit`, enabled); new `.md` and `.mdown` files in `~/Documents` and `mdimport -r` on the extension (re-import every file of its types): attributes stay empty and the import method never runs.
- **Conclusion:** on macOS 27.2 a third-party import extension is not used for Markdown files, alongside or in place of the system importer. Decision back to the owner.
- **Owner decision (Dec 1, 2026): index from the app with Core Spotlight.** The import extension is removed. Proofsheet donates the Markdown files of folders the user opens (and files opened on their own) to its Core Spotlight index: title, headings, keywords, authors, description, text. Results appear under Proofsheet and open in it. It covers files Proofsheet has seen, not every Markdown file on the Mac; a Settings switch turns it off and removes what was added.

## 2026-11-30 · Phase 10: Export as Word, written in-house

- **The pipeline:** render offscreen (as for HTML), embed local images, lay the page out once more in a light offscreen view, snapshot diagrams and math at 2× (as for Copy as Rich Text), then walk the laid-out page into blocks and runs (headings, paragraphs with bold/italic/strikethrough/code/links/super- and subscript, lists, tables with header rows and alignment, code, quotes, alerts, images, rules) and write WordprocessingML.
- **What Word gets:** built-in `heading 1–6` styles with outline levels (the navigation pane and the Table of Contents feature work), numbering definitions for bulleted and numbered lists (each list restarts, nested levels indent), native tables (`Table` style plus borders on each table, header row repeats across pages), Menlo code with shading, links as hyperlinks (web) or bookmark links (in the document; bookmarks on headings), images as DrawingML pictures at their layout size (at most 6.5 in wide) with alt text, alerts and quotes as bordered paragraph styles, task boxes ☐/☑. Front matter goes to the document properties (title, author, language), not the body.
- **Checks:** every XML part parses; `textutil -info` identifies Office Open XML and `textutil -convert txt` reads the text; AppKit's own Word reader reads the table back as a table (it doesn't load DrawingML pictures, so images are checked in the package); Quick Look renders it (headings, table, math images, code, links). Exporting twice gives identical bytes (no dates in the properties).
- **Found by looking:** Quick Look ignored the table style (no borders) and the document-default font (serif); borders now also sit on each table and the Normal style names its font.

## 2026-11-30 · Phase 10: Export as EPUB

- **EPUBCheck v5.4.0 is the oracle** (test-time only, `scripts/fetch-epubcheck.sh`). Both test books (a three-part book with front matter, cross-chapter links, a table, task lists, inline and display math, code and an alert; the showcase README with diagrams, math and an image) pass with **0 errors and 0 warnings** (one info: MathJax's embedded font type).
- **What EPUBCheck found, and the fixes:** GitHub's CSS uses `:has(>…)` selectors EPUBCheck can't parse, `data:` icon URLs (RSC-020) and `direction` (not allowed in EPUB CSS, also in MathJax's sheet): the EPUB stylesheet drops those rules and declarations. GitHub's task checkboxes carry `id=""`: removed. Display math sits inside a `<p>`, so it's a block-styled `<span>`, not a `<div>`. Mermaid's HTML labels put `<p>` inside `<span>`: they become block spans. The GitHub-style front matter table is book metadata, not a chapter, so it's left out.
- **Structure:** chapters split at H1, or at H2 when there's a single H1. XHTML comes from the browser's `XMLSerializer` (well-formed by construction). In-book `#anchor` links point at their chapter file; links to local files and remote images (not allowed in an EPUB) become plain text; obsolete `align` becomes CSS; MathJax's custom elements become a labeled SVG (alt text from its assistive MathML). Images inside the document's folder are copied in as files.
- **Deterministic:** stored ZIP with fixed timestamps, `mimetype` first; the identifier is a UUID derived from the title and chapters; `dcterms:modified` is the front matter `date` (else 2000-01-01). Exporting twice gives identical bytes (tested).

## 2026-11-30 · Phase 10: Copy as Rich Text

- **Inline styles from computed styles.** The fragment is laid out offscreen with the export's light CSS; each element gets, inline, the inherited properties that differ from its parent and the box properties that aren't defaults; classes and ids go. So Mail, Pages, Notes and Slack keep headings, code fonts, tables and quotes without a stylesheet, and the HTML stays compact.
- **Diagrams and math as images** are native snapshots of their laid-out boxes at 2× (`WKWebView.takeSnapshot`), not canvas drawing: Mermaid labels use `foreignObject`, which taints a canvas. Alt text is the diagram's `aria-label` or MathJax's assistive MathML text. A test decodes each PNG and checks it is 2× its layout size and has drawn content.
- **Four flavors:** `public.html`, `public.rtf` (AppKit's HTML import, then RTF; images don't survive RTF, the HTML flavor has them), `public.utf8-plain-text` (the rendered text, task boxes ☐/☑), and `net.daringfireball.markdown`: the editor selection as is, or for a preview selection the source lines of the top-level blocks it touches (whole blocks: the source of a partial paragraph has no exact counterpart).
- The editor's selection is rendered offscreen first (same path as Export as HTML), so it gets highlighting, diagrams and math too.

## 2026-11-30 · Phase 10: Export as HTML

- **Rendered offscreen, then made static by the page runtime.** The exporter loads the page in its own offscreen `WebRenderer` (like printing), so zoom, find highlights and folds never leak into the file. The runtime clones the article with Shiki highlighting, Mermaid SVG and MathJax SVG already in place, puts image placeholders back as `<img>` tags (the original `src` is kept on the placeholder), and strips scripts and `on…` attributes. Swift assembles the page: GitHub's CSS inlined (light and dark via `prefers-color-scheme`, or light only), Proofsheet's page CSS (so it lays out like the viewer), MathJax's own SVG stylesheet, a strict CSP (`default-src 'none'`), and a final check that refuses to write any file containing script.
- **Images are embedded in Swift, not by the page.** The viewer's CSP blocks `fetch`, so the runtime can't read image bytes. Swift embeds relative images that resolve inside the document's folder (symlinks resolved, as the scheme handler allows); remote, outside and missing images are left as they are. Remote images stay remote `<img>` tags.
- **Rendered in the light appearance**, so diagrams (whose colors Mermaid bakes into the SVG) and the bytes don't depend on the Mac's setting. Exporting twice gives identical bytes (tested).
- **Found while testing:** the runtime first picked MathJax's stylesheet by searching for `mjx-container`, which also matched Proofsheet's own CSS, so the app stylesheet (with its dark rules) was copied in again as "math". It now takes MathJax's sheet by its id. Light-only exports also drop the `prefers-color-scheme: dark` blocks of Proofsheet's CSS and MathJax's.
- **Menu:** File ▸ Export As ▸ PDF… / HTML… (Word and EPUB join it). Settings gets an Export tab with the two HTML defaults; the save panel's checkboxes override them per export.

## 2026-11-30 · Phase 10 spike: AppKit's Word writer (spec §19.12)

Test document: H1–H3, bold/italic/code/link, nested bullet and numbered lists, a 3-row table with a right-aligned column, a code block, a quote and an image (`data:` PNG). Pipeline as specified: HTML → `NSAttributedString` (HTML import) → `.officeOpenXML`.

- **The HTML import keeps the structure:** 6 runs in `NSTextTableBlock`s, 10 in `NSTextList`s, 1 image attachment. RTF output keeps the table too (`\trowd`).
- **The Word writer drops it:** the `.docx` (3,882 bytes) has no `styles.xml` and no `w:pStyle` (so **no Word heading styles**: the navigation pane stays empty), **no `<w:tbl>`** (the table becomes plain paragraphs), **no image**, and no `numbering.xml` (lists lose their numbering). The text, bold/italic and the Menlo code font survive. The older `.wordML` writer drops the same things. `textutil -info` opens the file.
- The spec expected at most a table problem and gave the owner "tables as images" or "drop DOCX". Headings and images are lost as well, so the decision went back to the owner.
- **Owner decision (Nov 30, 2026): write DOCX in-house.** Proofsheet generates WordprocessingML itself from the rendered page (heading styles, native tables, numbered and bulleted lists, embedded images, monospaced code), packaged with the same deterministic ZIP writer as EPUB. No new dependency; AppKit's writer isn't used.

## 2026-11-30 · Owner decision: Search gets its own pane

Testing preview 8, the owner asked why Search hid Files. It was a design choice (spec 20.3 followed VS Code, where Search replaces the sidebar), not a technical limit. Of three options (its own pane in the left column, a right-side pane, sidebar tabs) the owner chose **its own pane**: Files, Search and Contents stack in the left column (Contents keeps its own column side by side). ⇧⌘F shows it and focuses the field; Esc in an empty field or ✕ hides it. Clicking a result keeps the file's row visible in Files. Pane sizes are remembered per layout (new autosave names, so older two-pane layouts reset once).

- **It opens with room:** if Search would open under 300 pt, Files gets about a third of the column and Search about half; after that, the user's sizes are remembered.
- **A collapsed Search pane takes its controls out of the window**, so VoiceOver and Tab can't land in a hidden pane; the search keeps its state.
- **Test-harness bug found on the way (since phase 8):** folder tests launch with `-ProofsheetUITesting -ProofsheetEditFolderCopy <path>`. AppKit reads `-Key value` pairs as settings, pairs the two flags with each other, and opens the leftover path as a document, so a second window showed the repository's original fixture folder beside the copy. It went unnoticed until every folder window had a search field. In UI-testing copy mode the document controller now ignores that path.

## 2026-11-30 · Phase 9b release gate

- **Keystroke latency failed the gate (p95 24.6 ms, budget 16).** An A/B against the commit before groups 2–5, under the same machine load, measured 11.6–14.6 ms, so this was a regression, not load. Cause: the UI-testing hook for back/forward (`cursor=`) counted lines across the whole 1 MB text on every selection change. It ran only in UI-testing mode, which is exactly what the gate measures; shipping builds never had it. The hook now updates in the 80 ms outline follow using the editor's cached line starts, and the history uses the same. After the fix: 12.4–13.4 ms. The comparison also shows the cursor marker adds no measurable latency (spec §20.6).
- **The shortcut and label check still expected the old find panel**; it now checks the find bar (Replace shown, Regex on and labeled).
- **The screenshot review found five issues, all fixed** before the final run: Edit mode no longer opened at an even split (the hidden Properties grid pinned the editor pane to its width, and the editor's holding priority equaled the preview's; measured by logging pane widths: 599 | 600 set, 919 | 280 a second later), counts like "1 errors" (now Foundation's automatic grammar agreement), the Issues window of a folder titled by the open file, a front-matter list showing only its first value (token field wrapping), and nested names truncated in a default-width Files pane.
- **Final full run:** 71 UI tests passed, 0 failed; 170 unit/integration tests passed; keystroke p95 13.9 ms.
- **Counting failures:** searching the log for `error:` also matched system log noise and hid the second failure at first. The gate now counts `Test Case … failed` lines.

## 2026-11-30 · Phase 9b: back and forward

- **The model stores only where you left**, not where you are: each jump puts the current place (file, top source line, and in Edit mode the cursor) on the Back list, and Back/Forward capture the current place as they go. Positions are always current without tracking every scroll. Consecutive places on the same line (or the same cursor line while editing) merge. 100 places per list. Places in deleted files are skipped with a beep and dropped.
- **The preview's top line is cached from its scroll events.** `runtime.js` now reports the top source line on every scroll, flagged user or programmatic; only user scrolls drive the editor, as before. A jump can then record its starting point synchronously, without a WebKit round trip that could race the jump. In-page `#anchor` links send `anchorJump` with the line before they scroll.
- **Bug found: WKWebView answers `goBack:` and `goForward:` itself** (its own history, empty here). With the page focused, ⌘[ went to WebKit and did nothing. The window's actions are `navigateBack:` / `navigateForward:`.
- **Recorded jumps:** file switches through `showFile` (Files, Open Quickly, links, Search results, Issues rows), Contents clicks, in-page heading links, Open Quickly in the same file, Go to Line, Issues rows in single-file windows. Scrolling and typing are not recorded.
- **Edit mode is not re-entered by Back.** Going back to a place recorded while editing restores the cursor if the file is still in Edit mode, and otherwise the scroll position in the preview. Turning Edit mode on is an explicit command (spec §18.6), so Back doesn't make a file writable on its own.
- **Gestures:** mouse buttons 4/5 and swipe events (trackpads set to swipe between pages with three fingers, Magic Mouse) go back and forward. **Two-finger scroll-swipe tracking is not implemented**: the preview (wide tables, code blocks) and the editor scroll horizontally, and taking over horizontal scrolls would break that. This is closest to the spec without harming scrolling. Revisit with edge detection if wanted.
- **Toolbar:** Back/Forward is a two-segment control; press and hold, or right-click, for up to 20 places with their file and section. The toolbar's autosave identifier changed (`ProofsheetDocumentToolbar.2`) so saved layouts pick up the new item; earlier customizations reset once.
- **Open Quickly's Recent Places** now come from this history.

## 2026-11-30 · Phase 9b: Open Quickly

- **Matching** is a dynamic-programming fuzzy match (letters in order) over UTF-16 units: bonuses at the start, after `/`, after `- _ . space ( [ :`, and at camelCase humps; runs score higher than gaps. File results add a bonus when every letter falls in the file name, plus recency; heading results get a boost in the current file. Text is case- and diacritic-insensitive substrings, one result per line. Ties sort by path in byte order (deterministic and cheap; `localizedStandardCompare` in the sort cost more than the matching).
- **Headings come from the folder index**: `SearchDocument` now records each heading's level, text, line and anchor while it builds the rendered text (anchors use the renderer's slug and numbering). No second parse.
- **Performance, measured** (2,000 files, 6,000 headings, worst of six keystrokes): about 3 ms optimized, against the 50 ms budget. Unoptimized Debug builds take 90–140 ms, so the unit test allows 500 ms under `DEBUG` and 50 ms otherwise. Preview DMGs are Release builds. The search runs off the main thread, so typing never waits on it.
- **⌥↩ in a text field is `insertNewlineIgnoringFieldEditor:`**, not `insertNewline:` with Option. The palette handles both. ⌘↩ is caught in the panel's `performKeyEquivalent` before menus see it.
- **Single-file windows ask for folder access before the palette appears.** A sheet on the window would take key focus and close the palette. The question is asked once per window; declining limits the palette to This File. A bookmark is kept (`FolderBookmarks`, ancestors included). In a single-file window, another file's result opens in that file's own window.
- **Each opening starts at the All chip** and keeps the last query, selected (as in Xcode). In testing, a chip left on Text made a later file search land on a text result.
- **Recent places** before typing are, for now, the files this window showed most recently plus File ▸ Open Recent entries inside the folder. Back/forward history (20.5) adds positions within files.

## 2026-11-30 · Phase 9b: cursor marker, find bar, Search pane

- **The cursor marker is an overlay**, not a class on the block: `#ps-cursor-marker` is placed over the innermost block (list item, table row, paragraph in a quote, …) whose source line is at or before the cursor, using a per-block detail map (`blockDetails`: tag, ordinal, line) next to `blockLines`. Re-rendering never mutates the document's own elements, and print hides it.
- **NSTextView disables Find when its own bar is off.** With `usesFindBar = false`, `NSTextView` validates `performTextFinderAction:` menu items as disabled, so ⌘F in the editor did nothing. `EditorTextView.validateMenuItem` enables them when the find bar handles them.
- **A titlebar accessory keeps its frame height.** `NSTitlebarAccessoryViewController` (`.bottom`) doesn't grow when an Auto Layout row inside it is unhidden: the Replace row was 2 pt tall. The bar sets its own height from `fittingSize` when Replace shows or hides.
- **Crash found in testing:** the find bar activated a width constraint between the find and replace fields before they shared a superview, and AppKit raised an exception the first time the window drew the bar (`-[NSLayoutConstraint setActive:]` from `FindBar.loadView`). It's now activated after both are in the bar. Both find UI tests crashed before the fix, and pass after it.
- **Search pane filters** use `PathFilter`: comma-separated globs; a trailing `/` means everything under that folder; a pattern with `/` matches the whole relative path (anchored, `**` across folders); a pattern without one matches any path component. Include and exclude apply to the search, its inline previews and Replace All…
- **Inline previews** come from the same `FolderReplace.plan` that Replace All… uses, keyed by source location, so what the list shows is what gets written. Replace This Match writes one change through the same path (safe save, log entry with Revert; Undo for open files). The old Starts With mode left the UI; `FolderQuery` still supports it.

## 2026-11-30 · Phase 9b: closing the editor, optional autosave, recovery copies

- **Autosave is AppKit's own switch.** `MarkdownDocument.autosavesInPlace` follows the setting (off by default), so with it off AppKit's classic save model applies everywhere: ⌘S, the window's edited state, Save / Don't Save / Cancel when closing a window or quitting. The value is cached and refreshed on settings changes: AppKit asks it several times per edit, and reading the settings store each time showed up in keystroke timing.
- **Close Editor** (✕ or ⇧⌘E) asks Save / Don't Save / Cancel with unsaved changes (autosave off); Don't Save puts the editor back to the file as last saved and nothing is written. Folder windows ask about each unsaved file they hold in the background before closing.
- **Recovery copies** (autosave off): the encoded bytes of unsaved edits, 5 s after typing stops, in `Application Support/Recovery/` keyed by the file's path, with a hash of the bytes they were based on. Reopening offers Restore / Compare… / Discard; if the file changed since, Restore opens Compare first. A UI test kills the app and checks the file wasn't written and Restore brings the text back.
- **AppKit's own "changed by another application" sheet is bypassed** (`presentedItemDidChange` no longer calls super): with autosave off AppKit would show it on top of Proofsheet's change bar. Proofsheet's reload and change bar handle every case.
- **Bug found:** the recheck when the app becomes active (phase 8) reported a change already shown in the change bar again, which closed an open Compare window. A change waiting for the user's choice is now reported once (`testCompareShowsBothVersionsSideBySide` checks the window stays open).
- **Edited-state notifications only when saved ⇄ unsaved flips** (every keystroke updates the change count). The fold gutter looks up only headings on screen (asking TextKit for far-off positions can force layout of a large file).
- **Keystroke check:** under heavy load (load average 9–13) an A/B against the phase 9 gate build gave p95 12.9–16.4 ms (this build) vs. 16.2–17.7 ms (gate). This build shows one slower keystroke per run (about 73 ms vs. 45 ms, likely the first edit showing the header's dot); to watch.

## 2026-11-30 · Phase 9: folding; release gate

- **Folding hides paragraphs during layout, never text.** `NSTextContentManagerDelegate.textContentManager(_:shouldEnumerate:options:)` skips the paragraphs of a folded section's body (Apple's documented way to hide text in TextKit 2), so the characters, Undo and saving are untouched; a UI test saves a file with a fold and compares the bytes. Folds follow edits through `NSTextStorageDelegate` (every edit path: typing, commands, Undo) by shifting their ranges, without re-parsing; an edit or a selection inside a fold opens it (Find, Select All, click to type). The gutter is an `NSRulerView` with a chevron beside each heading.
- **Release gate:** full UI suite 60 passed, 0 failed (7 on-demand skipped); 158 unit and integration tests; keystroke p95 13.6 ms on a 1 MB file with coloring, link checking and lint running (budget 16 ms); preview refresh 44 ms. Review: docs/WRITING-REVIEW.md.

## 2026-11-30 · Phase 9: Markdown lint

- **Checked against markdownlint itself.** markdownlint v0.42.2's 437 test documents (MIT, test-only, `scripts/fetch-markdownlint-fixtures.sh`) mark every expected issue (`{MD022}`, `{MD022:5}`, `{MD022:-2}`), and markdownlint's own test runner treats those markers as complete. `MarkdownlintFixtureTests` compares Proofsheet's 16 rules on 389 of them (48 use inline enable/disable comments or rule options Proofsheet doesn't implement and are skipped): **89% overall (338/379), 93% on the rules on by default (289/311)**; the test fails below 85% / 90%. Remaining differences are in `build/lint-parity-report.md` (mostly MD034 bare URLs, which is off by default, and rare cases inside quotes).
- **Getting there meant matching markdownlint's definitions**, read from its source rather than its docs: MD025 applies only when nothing but blank lines and HTML comments precede the first H1 (and skips DocFX tab headings); MD003 has three styles (`#`, closed `# #`, underlined) and flags any heading unlike the first; MD024 compares headings' source text (escapes and link syntax included), across the whole document by default; "blank" lines include HTML-comment-only and `>`-only lines; rules are named by ID, any alias (`single-title` = `single-h1`) or tag (`headings`).
- **MD024 among siblings by default** (spec §19.9) when there's no markdownlint config file; with one, markdownlint's default (whole document) applies unless it sets `siblings_only`. Rule options other than `siblings_only` aren't implemented and are listed once in the Issues window.
- **Fixes are offered only where unambiguous:** heading level (MD001), bullet marker (MD004), trailing spaces (MD009), hard tabs (MD010), extra blank lines (MD012), a missing blank line around headings, fences or lists (MD022, MD031, MD032), final newline (MD047). Each fix re-lints the current text first and changes only that issue's characters, as one Undo. No Fix All.
- **The Link Report became Issues** (⌥⌘L) with Links and Style tabs, as the spec describes. Lint runs in folder windows by default (Settings ▸ Editor ▸ Check Markdown style: Off / In folder windows / Always); underlines are a quiet dotted grey, under any link underline.

## 2026-11-30 · Phase 9: outline, properties, word count, link completion

- **Moving a section keeps the separators in place:** the two sections' contents trade places while the run of line endings after each stays where it was. The blank line between sections stays between them and the file's final-newline state is exactly as before (spec §19.5 described moving one line ending at the boundary; that version added a final newline when a section ended in a blank line, caught by a unit test). Only top-level headings start sections; headings in lists, quotes and code don't. Dragging a heading in Contents moves its section among its siblings (Edit mode only).
- **Contents follows the cursor** while editing, 120 ms after the cursor settles (the line comes from the editor's cached line starts, so typing never waits).
- **Properties read front matter with source ranges** (a small reader beside the existing `FrontMatter` parser, which has no positions). Editing changes only the value's characters: the quoting style is kept, plain values are quoted only when YAML would otherwise read them differently, and comments after a value stay. Lists keep their flow or block style and each existing item's quoting. Nested maps, multi-line strings, anchors, aliases, tags and TOML are shown read-only with Edit in Source.
- **Word count** uses the rendered prose (cmark's tree, as Find in Folder does) and `NLTokenizer`, so CJK text is counted by words, not spaces. Code blocks are counted as lines; front matter and link URLs aren't counted.
- **Link completion** uses `NSTextView`'s own completion list, opened by typing `](` or by ⌘K on an empty link, with nothing pre-selected, so nothing is inserted until a completion is chosen. Files and images come from a background scan refreshed at most every 10 s; anchors of another file come from rendering it, like the link checker.

## 2026-11-30 · Owner feedback: folder window panes, keyboard browsing, sorting

- **Names were cut short in a wide sidebar** (`CURR…S.md`): the outline's only column kept its initial width instead of following the pane. The Files list, the table of contents and the search results now resize their column with the pane.
- **Files and Contents are separate panes**, not tabs: stacked in the sidebar with a draggable divider (the default, positions remembered), or side by side as their own resizable columns (View ▸ Files and Contents Side by Side; the Contents column uses AppKit's content-list style, as in Mail). Each can be hidden from the View menu; hiding the last visible pane hides the sidebar.
- **Keyboard browsing:** selecting a file in the list (click or arrow keys) shows it but keeps focus in the list; Return moves focus to the document. Arrowing quickly is safe: a file that finishes opening after a newer selection is kept ready but not shown, and files beyond the six most recently shown are closed unless they're being edited, have unsaved changes or are waiting for a choice, so memory stays flat in large folders.
- **Sorting:** View ▸ Sort Files By (and a sort button on the Files pane): Name, Date Modified (newest first; a folder takes its newest file's date) or Size (largest first; a folder takes its files' total), with Folders on Top (default on). Re-sorting doesn't rescan the folder. Name order ignores case, as Finder's does.

## 2026-11-30 · Phase 8: tables; File ▸ Open for folders

- **File ▸ Open couldn't choose folders (owner report).** Setting `canChooseDirectories` in `beginOpenPanel(_:forTypes:)` isn't enough: AppKit then filters the panel by the document types (Markdown), which greys folders out. File ▸ Open now shows its own panel allowing Markdown files and folders (`UTType.folder`); each choice goes through the document controller, so recents, folder windows and already-open documents behave as before. UI tests can't drive the sandboxed Open panel, so this needs a check by hand (owner, preview 1.2.0 (6)).
- **Pipes in code spans split cells**, as GFM and cmark-gfm do (spec §19.4 said they'd be kept as content; that would disagree with the renderer). Only backslash-escaped pipes stay in a cell. Tables are found by asking cmark-gfm about the run of non-blank lines around the cursor, so the editor and renderer agree on what is a table. Tables inside lists and block quotes get no table behavior.
- **Return on an empty last row ends the table** (the row is removed and the cursor goes below), like Return on an empty list item. The spec has Return always add a row, which leaves no way out of a table from the keyboard.
- **Commands keep bytes they don't need to change:** a row rebuilds to its exact original text until a command changes it; new rows copy the header's pipe style and column widths (so aligned tables stay aligned) and the file's line ending; deleting the last row of a file that doesn't end in a newline keeps it that way; Align Column changes only that delimiter cell at the same width. Align Columns measures display width (East Asian Wide and Fullwidth and emoji count 2; combining marks and zero-width characters 0) and never adds trailing spaces to a row without a trailing pipe.
- **One-off UI test failure:** `testGitCheckoutWithoutUnsavedEditsIsAnnouncedAndUndoable` missed its reload notice once in a full run under load; it passed in six later runs (two isolated batches of three file-change tests). Watched.

## 2026-11-30 · Phase 8: paste and drop images

- **Files already inside the folder are linked where they are**, images included; ⌥ copies them instead. Spec §19.3 says dropped files are copied, which would duplicate an image that already sits next to the document. **Files from outside the folder are always copied in** (the spec copies non-images only with ⌥): a link to `../../Downloads/x.pdf` works on this Mac only and breaks on github.com. Both are about making links that survive a push.
- **Image folder:** the one most of the document's local images already use (any name, not only `images/`, `assets/`, `img/` or `<name>.assets/`), else Settings ▸ Editor ▸ Image folder (default `images`).
- **Pasted PNG data is written byte for byte**, not re-encoded; TIFF (what many apps put on the pasteboard) becomes PNG; Automatic switches to JPEG 0.9 above 2 megapixels without transparency. Keep Original keeps PNG, JPEG and HEIC bytes as they are.
- **Paste was disabled for images:** `NSTextView` validates Paste against its readable types (plain text only, spec §18.4), so ⌘V was greyed out with only an image or a file on the pasteboard. Paste is now enabled when the pasteboard holds files or image data; text paste is unchanged. Found by the new UI tests.
- **Write access:** a document opened on its own only grants that file. If its folder can't be written, Proofsheet asks once with an Open panel on that folder ("Allow Proofsheet to save images in this folder."); the grant is kept as a security-scoped bookmark, and cancelling writes nothing.
- **Unused images:** folder Link Reports list images no Markdown file in the folder uses (notes; selecting one shows it in Finder). Hidden and dependency folders are skipped.

## 2026-11-30 · Phase 8: link checking; Acknowledgements crash

- **Anchors come from the renderer itself**, not a separate slug function: the target file is rendered and every `user-content-` id is collected, so heading slugs (with `-1`, `-2` for duplicates), footnotes and raw-HTML `id`/`name` match what the page has exactly. Fragments compare case-insensitively, as the sanitizer lowercases ids and github.com matches that way. `#L10`-style line anchors are always accepted.
- **Links come from cmark's tree**, so links in code spans and code blocks never count. Link lines are counted from the block's start line plus line breaks. Reference definitions are consumed by cmark, so they're found in the source (outside code blocks) to report unused ones; `[text][label]` left unresolved in a paragraph is an undefined reference.
- **Paths are compared with their exact case**, component by component against the directory listing: APFS is usually case-insensitive, so `Setup.md` → `setup.md` works on a Mac but breaks on github.com and Linux. That is a warning, with a Fix that corrects only the case.
- **Fix is offered only for one likely target:** a case-only mismatch, a misspelled anchor with exactly one close match (edit distance ≤ max(2, a third of its length)), or a missing file whose name exists exactly once elsewhere in the folder. Fix replaces only the destination's characters, enters Edit mode if needed (an explicit command, spec §18.6) and is one Undo.
- **Speed:** 2,000 files with 10 links each are checked in about 1 s (Debug, in parallel) against the 2 s budget. Regexes compiled once per link were the main cost and were replaced with direct checks; each target file's anchors are computed once even when parallel checks need them at the same moment.
- **Underlines are display-only** rendering attributes, like syntax coloring: dotted for errors, dashed for warnings, dash-dot for notes, so the meaning doesn't rely on color alone. A tooltip gives the reason, and VoiceOver has a "Link Problems" rotor.
- **Acknowledgements crashed (owner report, Mac Studio).** The window's document was made outside the document controller, and `NSWindowController.document` is `assign` (not retained), so the document was freed as soon as the menu command returned. The next title update or menu validation then touched freed memory. The app delegate now keeps the document while its window is open. 1.1 has the same code, so it is likely affected too. Regression test: `ViewerTests.testAcknowledgementsOpensAndReopens` (opens it, uses the menus, closes and reopens).
- **Keystroke latency on a quiet machine:** p95 13.6 ms (1 MB file), back in 1.1's range, which confirms the earlier 16+ ms readings were load from other apps.

## 2026-11-30 · Phase 8: Find and Replace in Folder; changes from git and Terminal

- **Changes from git, Terminal and scripts (owner question):** measured on the dev build with a file open in the viewer: `printf … >> file` (append in place), `printf … > file` (truncate and rewrite in place) and `sed -i ''` (write a temporary file, rename it over) each reached the open document within about a second, through its file presenter. The folder tree uses file-system events, which see every local change. Two gaps had no events at all and are now covered:
  - **Network volumes:** changes made by another computer on SMB/NFS shares produce no local events. Files and folders on non-local volumes (`volumeIsLocal == false`) are checked every 3 s (files, by modification date) and 5 s (folders, rescan).
  - **Missed events** (sleep, a dropped event stream): when Proofsheet becomes active, open documents compare the file on disk with what they hold, and folder windows rescan. Unchanged files are left alone.
  - Regression test: `ReleaseGateUITests.testTerminalAppendWithoutUnsavedEditsIsAnnouncedAndUndoable` appends in place with no coordination and no rename.
- **Rendered-text search** comes from cmark's tree, not the full HTML pipeline: block text with source lines, link text without URLs, raw HTML without tags, no image alt text, no front matter (its lines are blanked so line numbers stay). 2,000 files of 10 KB: index built in parallel; a search over 20 MB takes well under the 200 ms budget in either scope (`FolderSearchTests`).
- **Unsaved edits are searched as typed:** files open in Edit mode with changes are searched from the editor's text, not the file on disk.
- **Replace in Folder writes each file only if it still matches what was searched.** Files open in Edit mode change in their editor as one undoable edit ("Replace in Folder"); other files are written with `SafeSave` (backup, verified) after checking the bytes on disk still decode to the searched text, and are listed in the window's log with Revert. Revert restores a file only if it still holds exactly what the replace wrote.
- **The source map is now loaded outside Edit mode too**, so a search result can scroll the rendered page to its block. The page's scroll and click reports are ignored outside Edit mode, as before.
- **Keystroke latency check:** with heavy load from other apps (load average 11–18), the 1 MB keystroke test measured p95 16.0–17.3 ms. An A/B run alternating the group 1 build and this one under the same load gave 16.4–17.5 ms vs. 16.3–17.3 ms, so this group adds no measurable cost; to be re-measured on an idle machine at the phase 8 release gate.

## 2026-11-30 · Phase 8: folder windows

- **Window structure:** everything that belongs to one document (rendering, Edit mode, zoom, find, external-change bars, print) moved from `DocumentWindowController` into `DocumentViewController`. A window (`HostWindowController`) shows one at a time and forwards document commands to it through `supplementalTarget(forAction:sender:)`. Single-file windows behave as before: all 38 existing UI tests pass unchanged.
- **One document, one window controller:** the folder window attaches itself to the selected file's `NSDocument` (`addWindowController`), so title, edited dot, Save and Versions work as in any document window. Files it showed earlier stay open, without a window controller, keeping their state and unsaved edits; they're autosaved and closed when the folder window closes. If a file is already open in its own window, the folder window doesn't show a second copy: it says so and offers Show Window.
- **Live tree uses file-system events, not `NSFilePresenter`** (spec §19.1 named the presenter). A presenter on a folder hears only coordinated writes. git, Terminal and most command-line tools don't coordinate, so their changes would never appear. `FSEventStream` sees every change; events inside `.git/` are ignored, and the rescan runs off the main thread (2,000 files in about 40 ms).
- **Folder windows are not restored at relaunch.** A folder window isn't owned by a document, and AppKit's document-window restoration would reopen the selected file in a window of its own. Folders reopen from File ▸ Open Recent, backed by an app-scope security-scoped bookmark per folder.
- **`.gitignore`:** the matcher agrees with `git ls-files --others --ignored --exclude-standard` on a generated folder covering negation, anchors, `**`, folder-only rules, classes and nested files (`FolderTests`).
- **Keystroke latency check after the restructure:** one full-suite run measured p95 16.7 ms; three isolated runs measured 14.0, 14.6 and 14.7 ms (1.1: 13.0–14.3 ms). Watched in later runs.

## 2026-11-30 · Phase 7 release gate: results

- **Changes from tools that don't coordinate:** a UI-testing command replaces the open file the way `git checkout` does (temporary file plus `rename`, no file coordination). With unsaved edits, the choice bar appears and the edits are untouched; without, the reload is announced and undoable (`ReleaseGateUITests`).
- **Performance**, measured in the app's Debug build with the testing hook. Keystroke to frame commit, 1 MB file with syntax coloring: p95 14.3 ms, max 33 ms (budget 16 ms). Preview refresh for the ripgrep README: 41 ms (budget 300 ms).
- **Library soak**, 10 minutes: random typing, Format commands, regex Replace All, line-ending conversion, rendering and coloring, with 111,235 safe saves each verified byte for byte and 0 corrupted.
  - **Memory:** the first run "grew" to 2.2 GB because the test loop never drained the autorelease pool; draining it per round, as a run loop does, gave 90 → 171 MB over 10 minutes, with growth slowing (+56 MB in the first 3 minutes, +25 MB in the next 7). That fits caches filling up, not a leak.
  - **Overnight run:** `scripts/soak-ui.sh [hours]` runs the 8-hour UI soak in the real app with a `leaks` report every 20 minutes. It's left for the owner to run overnight; it isn't part of this release.
- **Native-feel review** (docs/EDITOR-REVIEW.md): Edit ▸ Spelling and Grammar and Transformations were added (explicit, undoable actions; TextEdit has them). The Substitutions menu stays out on purpose. No keyboard shortcut is assigned twice (checked automatically).
- **Fixed during screenshots:** the source pane didn't follow Proofsheet's Appearance setting (a dark editor beside a light preview); it does now. Edit mode now opens with the source and preview at equal widths, where the editor used to start at its minimum width.
- **Testing lesson, repeated:** a separate launch-argument value (`-ProofsheetWindowSize 1600x1000`) is opened by AppKit as a document, causing "1600x1000 could not be opened" alerts on the owner's screen. Values are now part of the same argument (`-ProofsheetWindowSize=1600x1000`). The edit-copy route was checked: the repository fixtures were not modified.

## 2026-11-29 · Owner request: click to type

In Edit mode, a plain click in the preview puts the editor's cursor at the same spot in the source and focuses the editor. Clicking a link still follows it, and ending a text selection still selects.
- **The page:** it maps the clicked element to its top-level block, and so to the block's source lines (the linked-scrolling source map). It reports up to 24 characters of rendered text on each side of the click (`caretRangeFromPoint`).
- **The editor:** `EditorAssist.sourceOffset` searches the block's lines for that text. Whitespace runs match line breaks, since the preview collapses soft breaks. Markdown syntax (emphasis markers, brackets, `](url)`) may sit between any two characters, so a click lands after the markup, on the word. It falls back to shorter pieces, then to the start of the block.
- **The preview stays put:** the editor's own scroll isn't sent back to the preview, so it stays where the user clicked.
- **Tests:** unit and web-view tests (emphasis, soft breaks, links, code, lists) and a UI test (click a paragraph, type, save: the character lands in that paragraph only).

## 2026-11-29 · Phase 7 release gate: crash and race safety

- **Crash test** (`CrashSafetyTests`, spec §18.7 "kill the process at random points during save"): a test-only tool (`SaveTorture`, never shipped) saves a 3 MB and a 2 MB version of a file in a loop through `SafeSave`, and is `SIGKILL`ed at random moments, 150 times per run. Every time the file was exactly one complete version (e.g. A 68, B 82), and no partial siblings were left next to it.
- **Race test:** another writer replaces the file the way `git checkout` and editors' atomic saves do (temporary file, then `rename`) every 2 ms, while saves run with an expected-original check. There was never a mixture (about 1,050 saves, 970 replacements, 325 saves correctly refused).
- **Bug found and fixed:** when a save's read-back didn't match, `SafeSave` restored the pre-save bytes even if the mismatch came from another program replacing the file right after our write. That would have overwritten the other program's newer file. The file's identity (inode) is now taken from the write itself: the swapped-in temporary file, or the file written in place. Only a bad write to our own file is restored; a replacement by someone else is reported as "changed on disk" and left alone.
- **Hard links** are written in place (spec §18.2) and so aren't crash-atomic; the backup taken before the first save covers that case.

## 2026-11-29 · Phase 7: Paste as Markdown and regex Find and Replace

- **Edit ▸ Paste as Markdown (⌃⌘V):**
  - **HTML** (what browsers copy) has its head, styles, scripts and comments removed, then is parsed and cleaned by the renderer's own GitHub sanitizer (spec §18.6) and converted. Headings, emphasis, strikethrough, code spans and fenced blocks keep their language; links, images, nested and numbered lists and task boxes are kept; so are quotes, rules and GFM tables with alignment, with Markdown characters in text escaped.
  - **What the sanitizer would otherwise drop:** `class` (the code language) and `<input>` (task boxes). Both are preserved before sanitizing.
  - **RTF without HTML** (TextEdit, Notes) is converted from attributed text: bold, italic, strikethrough, links, monospace and list paragraphs.
  - **Insertion:** at the cursor only, as one undoable edit, using the file's line ending.
- **Find and Replace with Regular Expressions… (⌥⇧⌘F):** the standard find bar (⌘F, ⌥⌘F) already offers case and whole-word ("Full Word") options but no regular expressions. A panel adds them: Regular Expression, Match Case and Whole Words, `$1` templates, Previous, Next, Replace and Replace All, plus a live match count and invalid-pattern messages.
  - **Replace All** applies every edit inside one undo group, so a single ⌘Z restores the original exactly (UI-tested).
  - **Logic:** `TextSearch` in MarkdownRenderKit (NSRegularExpression, UTF-16 ranges).

## 2026-11-29 · Owner decision: reloads in Edit mode are announced and undoable

The owner, testing with VS Code, found that a change made by another app replaced the editor's text without any message when there were no unsaved edits. That is spec §18.5 ("reload silently"), but with autosave it can silently drop text typed since the last save that the other app didn't have.

In Edit mode only, the reload is now an undoable edit; the document still counts as unchanged, since it matches the file on disk. A bar reads "Updated with changes made by another app." with **Compare…**, **Undo** and **OK**:
- **Undo** puts the previous text back as an edit, which the next save writes.
- **Compare…** shows the previous text against the new version.
- **Dismissing:** OK, typing, or leaving Edit mode removes the bar.

Reading mode keeps the silent live reload. This deviates from the spec's wording in favor of its intent (no silent loss). Tested by `ExternalChangeUITests.testReloadWithoutUnsavedEditsIsAnnouncedAndUndoable`.

## 2026-11-29 · Phase 7: linked scrolling and hiding panes

- **Linked scrolling** (spec §18.4: "scroll positions linked through cmark-gfm data-sourcepos"):
  - **What the renderer records:** the source line of every block from cmark's sourcepos, which the sanitizer then strips, so the HTML and parity are unchanged (99.5% / 96.7%). It returns `RenderedDocument.blockLines`, one line per top-level block (`-1` when unknown: front matter table, raw HTML). The code and math filters carry the line to the elements they create.
  - **What the page does:** it maps lines to the article's top-level blocks. Mermaid figures the page adds stand in for their hidden source block. Positions are interpolated within a block, so long blocks scroll smoothly.
  - **Direction:** the panes' top lines are linked both ways. The editor reports its top line (TextKit 2 layout fragment plus cached line starts) on scroll. The page reports only scrolls the user made, and scrolls the host requested are ignored for 250 ms, so the panes never feed back. Editor scrolls are coalesced to the latest position.
  - **Test:** `mapMatchesRenderedBlocksAndScrollingRoundTrips` checks that every feature fixture's map matches its rendered blocks one to one, and that scrolling round-trips.
- **Hiding panes:** View ▸ Hide Editor (⌃⌘1) and Hide Preview (⌃⌘2) collapse a pane; one always stays visible. Leaving Edit mode shows the preview again.

## 2026-11-29 · Phase 7: changed by another app, Compare, Revert to Original Version

- **Non-modal change bar:** when the file changes on disk while there are unsaved edits, a titlebar accessory bar appears under the toolbar (the native place for window notices) instead of a sheet. It reads "This file was changed by another app." and offers Compare…, Use Other Version and Keep My Version. Nothing is merged.
  - **While unresolved:** autosave pauses (`hasUnresolvedExternalChange`), and an explicit Save still refuses to overwrite the changed file (`SafeSave` expected-original check).
  - **Keep My Version:** takes the disk version as the new baseline, so the next save replaces it.
  - **Use Other Version:** loads the disk version and discards the unsaved edits.
- **Compare…:** a side-by-side table, your unsaved version against the version on disk, one row per line. Changed, added and removed lines are highlighted, with filler rows keeping both sides aligned, and the view starts at the first difference. The window has the same two buttons.
  - **Diff:** `LineDiff` (Myers' algorithm after trimming the common prefix and suffix) compares lines including their endings, so ending-only changes show. Past 1,000 differing lines it falls back to a full replacement, to bound memory.
- **File ▸ Revert To ▸ Original Version (Before Editing)…:** restores the bytes backed up before the first save of an editing session, as one undoable edit, after a confirmation that shows the backup's date. `SafeSave.Backups` now keeps an index (path → latest backup), so this works after a relaunch for 7 days.
- **Testing:** Xcode sandboxes the UI test runner (it can read anything but write only its own container, and the app can't reach that container). The tests therefore edit a copy in the app's container, and a UI-testing-only command (⌃⌥⌘X) rewrites the file through a separate `NSFileCoordinator`, the way other apps' coordinated saves arrive. Uncoordinated writers (git, many editors) reach the same `presentedItemDidChange` path through file-system events; that path needs a manual check.

## 2026-11-29 · Owner decision: read external and network drives (feedback)

Feedback from a trusted tester: "needs to add external drives". On a simulated external volume (a mounted disk image), relative images next to a Markdown file showed placeholders in thumbnails, and likewise in Quick Look and the viewer, because the read-only exception covered only the home folder.
- **The change:** the owner approved read-only access to `/Volumes/` (`temporary-exception.files.absolute-path.read-only`) for the app and both extensions. This covers every mounted volume: external, USB and SD drives, network shares and disk images. Nothing broader was added; the page can still only load files from the document's own folder (`AssetSchemeHandler`). Verified: the thumbnail of a file on the volume now shows its relative image.
- **Editing on other volumes needs no new entitlement:** opening a file from Finder (LaunchServices) grants write access to it. `EditorUITests.testSavingOnAnExternalVolume` (runs when `PROOFSHEET_EXTERNAL_FILE` is set) opens a file through LaunchServices and saved on the volume byte for byte, with CRLF, permissions and xattrs kept. macOS staged the safe save in the volume's `.TemporaryItems`.
- **Export as PDF** now builds the PDF in the app's container and writes it straight into the chosen file. It used to rewrite the chosen file atomically, which creates a hidden sibling file the sandbox doesn't grant, so exporting outside the home folder could fail.

## 2026-11-29 · Phase 7: Show Invisibles, Document Info, editor settings

- **View ▸ Show Invisibles (⌥⌘I):** a custom TextKit 2 layout fragment (`InvisiblesLayoutFragment`) draws marks over the text: → for tabs, · for trailing spaces, and the Unicode control pictures ␊, ␍␊ and ␍ for LF, CRLF and CR, so mixed endings stay distinguishable. Nothing is inserted into the text. The choice persists in Settings.
- **File ▸ Show Document Info (⇧⌘I):** a Get Info–style utility panel showing encoding and BOM, line-ending style (with counts when mixed), final newline, lines, characters, size on disk, size if saved, and whether the file is editable or why it's read-only. It updates 300 ms after typing stops. Changing the encoding isn't offered; the spec only allows it through an explicit command, which isn't built.
- **Settings ▸ Editor:** font (SF Mono, or any installed fixed-pitch family), size (system size by default), and switches for list continuation on Return, syntax coloring and invisibles. The font is a display attribute only.
- ⌘I is Italic in the Format menu, so these use ⌥⌘I and ⇧⌘I.

## 2026-11-29 · Phase 7: Format menu and syntax coloring

- **Format menu** (between Edit and View; shortcuts follow Notes and Pages):
  - **Commands:** Bold ⌘B, Italic ⌘I, Strikethrough ⇧⌘X, Inline Code, Link ⌘K, Heading 1–6 ⌥⌘1–6 and Body ⌥⌘0, Bulleted List ⇧⌘7, Numbered List ⇧⌘9, Task List ⇧⌘L, Quote ⌘', Code Block ⌥⌘K, and Convert Line Endings ▸ LF/CRLF/CR.
  - **What they change:** each command is a pure `MarkdownFormat` function that adds or removes only the markers on the selection or the selected lines, toggling when they're already present. Lines outside the selection are never touched; existing list markers are swapped rather than stacked. Code fences use the file's line ending.
  - **Undo:** each command is one undoable edit, named in the Edit menu.
- **Syntax coloring:** `MarkdownSyntax` is a line-oriented UTF-16 scanner, not a parser. Its tokens run off the main thread and appear as TextKit 2 rendering attributes, which are display-only and can't change the text.
  - **Speed:** only the visible range plus 20,000 characters is colored at a time, refreshed on scroll, so applying colors to a large file never blocks typing. A 1 MB file tokenizes in ~150 ms in a Debug build.
  - **Uncolored:** front matter and HTML (spec §18.2).
  - **Rendering attributes can't change font weight**, so headings are shown by color rather than bold.

## 2026-11-29 · Phase 7 (Edit mode), milestones 1–2

- **Byte fidelity by construction.** `EditableText.open` decodes the file and re-encodes it. Editing is allowed only if that reproduces the exact bytes (UTF-8 with or without BOM, UTF-16 with BOM, ≤ 20 MB); anything else opens read-only with the reason shown above the editor. An unchanged buffer therefore always saves byte-identical. This is verified over more than 7,000 fixture and variant cases, including CRLF, CR, mixed endings, BOM, UTF-16, tabs, trailing spaces, no final newline, and zero-width, combining and bidi characters.
- **Safe save** (`SafeSave`), the byte-exact save used when saving over the document itself:
  - **Ordinary files:** written to a temporary file, then swapped in atomically with `replaceItemAt`, after `copyfile(COPYFILE_METADATA)` copies permissions, xattrs, Finder tags, quarantine and ACLs across. Creation dates are kept.
  - **Symlinks:** written through to their target; the link stays a link.
  - **Hard links:** written in place, so every name sees the change.
  - **Verification:** the saved bytes are read back; any mismatch restores the original.
  - **Changes on disk:** a file changed since it was read is never overwritten.
  - **Backup:** the first save of a session keeps the original bytes for 7 days, in the app container's Application Support/Backups.
- **The sandbox allows writing only files the user chose:** double-clicked in Finder, picked in the Open panel, or opened from Open Recent, now that user-selected files are read-write. Files reached through the read-only home exception (relative links, launch arguments) get the system's "You don't own the file… Duplicate" alert, which is the correct behavior. Edit-mode UI tests therefore edit a copy inside the app's container (`-ProofsheetEditCopy`) and read the saved bytes back through the `ViewerState` testing hook.
- **Document type role is now Editor** (still `LSHandlerRank` Alternate, so Proofsheet doesn't claim Markdown from other apps). Writable types, Save, Duplicate, Rename, Move and Revert are enabled only in Edit mode (spec §18.6: only an explicit command enables writing).
- **Editor:** an `NSTextView` on TextKit 2, plain text only.
  - **Off:** every automatic substitution (quotes, dashes, text replacement, autocorrect, completion, link and data detection, smart insert).
  - **Spell checking and Writing Tools:** spelling is underline only; Writing Tools is limited to plain-text results.
  - **Return:** inserts the file's dominant line ending and continues lists, task boxes, numbered items and quotes on the new line only. On an empty item it ends the list.
  - **Tab:** follows the file's indentation (tabs, or the file's space width).
  - **Paste:** plain text only; pasting a URL over a selection makes a link.
  - **Preview:** re-renders after a 150 ms pause in typing.
- **External changes while editing:** with no unsaved edits, the editor reloads and keeps the cursor and scroll position. With unsaved edits, the user chooses between Keep My Version and Use Other Version; nothing is merged automatically. This is a sheet for now; the non-modal banner with Compare… comes in a later milestone.

## 2026-11-29 · Owner decision: printing respects the printer's printable area

Printers can't print to the paper's edge. The owner's Brother reports `imageablePageBounds` (18, 40, 576, 734) on Letter, so it can't print the bottom 40 pt or 18 pt on the other sides. AppKit's header and footer sat about 8 pt from the edge with Normal margins and could be clipped. When printing (not exporting), `PrintJob.respectsPrintableArea`:
- **Margins:** each side is the larger of the chosen margin and the printer's inset. The top and bottom also reserve an 18 pt band for the header or footer when those are on.
- **Header and footer:** Proofsheet draws them itself in `PrintPagesView`, inside that band: title left, date right, "Page n of N" centered. AppKit's header and footer are off for these pages.
- **Printer changes:** switching printers in the panel re-lays out the pages.

The same margin setting can therefore look slightly different on different printers (owner: expected, by design). Export as PDF has no printer and keeps the exact chosen margins with AppKit's header and footer. `printedPagesStayInsideMarginsAndPrintableArea` checks body margins and header/footer placement for Narrow, Normal and Wide against the Mac's default printer.

## 2026-11-29 · Printed pages were placed 12 pt off

Owner report: the right and bottom margins looked squeezed. Proofsheet's laid-out pages had the right margins on all four sides, but AppKit's default `locationOfPrintRect(_:)` placed each full-sheet page about 12 pt right and down, so the right and bottom margins lost 12 pt and the left and top gained it. `PrintPagesView` now places pages at the paper's origin. `printedPagesKeepMarginsOnEverySide` checks body text against the chosen margin on every side (Normal and Wide, with the Mac's default printer info); without the fix it measures left 48 / right 24 for Normal.

## 2026-11-29 · Print panel previews and prints Proofsheet's laid-out pages

After the blank-print fix, the owner saw that margin changes didn't show in the print panel's preview. Findings from WebKit's `WKPrintingView.mm` (main branch) and runtime logs:
- It stashes the margins it first sees under `WebKitOriginal{Top,Bottom,Left,Right}Margin` in the print info and restores them on every later layout pass, so margins changed after the preview had drawn were ignored, in the output as well as the preview.
- It caches page rects and preview images until `-endDocument`, which AppKit doesn't call when an accessory changes options. An in-flight layout pass also wrote old margins back over new ones.

Fix: the panel's operation no longer prints WebKit's view. `PrintPagesView` draws the pages of the PDF from Proofsheet's own layout pass (the same pass that keeps headings with their content), as vector PDF. The panel's print info carries paper, orientation and scale, with zero margins and no AppKit header/footer, because the pages already contain Proofsheet's margins, header and footer. Every option, margin, paper or orientation change re-lays out the pages and refreshes the preview, so preview and output are the same pages by construction. The accessory now refreshes the preview only when a new layout is ready (`layoutVersion`); refreshing on the option itself made AppKit read the old layout. Margins are still also written to WebKit's stash keys for the layout passes. Trade-off: "Save as PDF" from the print panel keeps text selectable but loses clickable links. File ▸ Export as PDF keeps links and bookmarks.

Verified by `PrintUITests.testPrintPreviewFollowsMargins`, which measures the first preview page's left margin in the real panel before and after Margins ▸ Wide (it roughly doubles), and by the live-operation unit tests. Page counts aren't a reliable check: `viewer/long.md` and the app's `reflow.md` layout fit the same number of pages with Normal and Wide margins.

## 2026-11-29 · Darker print text

Owner feedback: printed body text looked light and thin. In light printing, body text and headings now print in pure black instead of GitHub's `#1f2328`. Links, code highlighting, and the muted grey of blockquotes and footnotes are unchanged. The owner's printer also reported "Toner Low" at the time, which lightens everything.

## 2026-11-29 · Owner decision: user-selected files read-write

Export as PDF and the print panel's "Save as PDF" write the file the user picks in a save panel, which a sandboxed app can only do with `com.apple.security.files.user-selected.read-write`. The spec (§10) gave the viewer read-only access until the phase 7 editor; the owner approved switching to read-write now. Access still covers only files the user chooses in an Open or Save panel; the viewer never writes to the documents it displays. The UI tests didn't catch this because UI-testing mode bypasses the save panel.

## 2026-11-29 · Release verification: print panel printed blank pages

The owner's real print (notarized build) came out blank except a clipped header, and margin, header/footer and fit-to-width changes didn't show in the panel's preview. Two bugs, both from phase 6, missed because every test exported through `PDFExporter` or the measuring pass and none ran the operation handed to the print panel:
1. **`canSpawnSeparateThread = false` on the panel's operation.** `WKPrintingView` gets page layout from the web content process asynchronously and needs the print thread; without it, it reports an unbounded page range and AppKit prints endless pages with only the header and footer (sampled: main thread looping in `-[WKPrintingView drawPageBorderWithSize:]`). A side-by-side comparison showed this flag alone decides blank vs. correct output.
2. **The panel edits a copy of the print info.** `printOperation(with:)` copies `NSPrintInfo`; the accessory wrote margins and the header/footer flag into the job's original, and the paper and orientation observers watched the original. `PrintJob.makeOperation()` now adopts the operation's print info and keeps the operation's view frame in sync on relayout.
New tests run the panel's own operation to a PDF: content prints, page count matches the measured layout, and Wide margins, A4 paper, headers/footers off and fit-to-width off all reach the output.

## 2026-11-29 · Release verification: stale thumbnails from a reused web view

Testing the notarized build through `QLThumbnailGenerator` returned the wrong document's thumbnail: each request showed the previous file. Cause: the first (cold) request overran its 2 s render budget, and that page's late `renderComplete` message arrived after the next `load()` had started. A reused `WebRenderer` counted it as the new page's event, so the snapshot was taken before the new page was even committed, and the error cascaded to every later request. Fix: `WebRenderer` ignores page messages until the navigation started by the latest `load()` commits; before that, every message comes from the old page. `HostAPITests.reusedRendererIgnoresPreviousPageEvents` reproduces it deterministically: it fails without the fix and passes with it. Live reload in the viewer reuses the renderer the same way and is covered by the same fix.

## 2026-11-29 · Phase 6 (printing and PDF)

### Print engine
Printing and PDF export use `PrintJob`: an offscreen web view sized to the printable width at 96 CSS px per inch (Safari's print scale), loaded with the same page plus print CSS. Spike findings that shaped it (WKWebView `printOperation`, macOS 27.2):
- It lays the page out at the web view's width and scales to fit the page, so the view must be as wide as the printable area or margins shrink text instead of reflowing it.
- `NSPrintInfo` margins, scaling and the header/footer option are honored. AppKit's header/footer gives exactly the spec's layout: file name top-left, date top-right, "Page n of N" bottom-center.
- Link annotations survive into the PDF (the spec's stretch goal comes for free); Mermaid and MathJax print as vector, selectable text.
- `WKPreferences.shouldPrintBackgrounds` controls backgrounds.

### Headings never end a page — measured, not assumed
WebKit ignores `break-after: avoid`. A pagination simulation in the page runtime handles most cases but can't match WebKit exactly, so `PrintJob.keepHeadingsWithContent()` prints to a temporary PDF, finds pages whose last body line is a heading, forces a break before it and repeats (≤3 passes). This runs before the print panel opens (and after any layout-affecting change), so the preview equals the output. Cost: one fast print pass (≈0.1–0.3 s for typical documents).

### PDF outline needs a fresh document
PDFKit on macOS 27 silently drops an outline added to the PDF that WebKit writes (even a minimal standalone script loses it). Copying the pages into a new `PDFDocument` keeps text, links and the outline. Exported PDFs carry title (first H1 or file name), creator and producer. WebKit's print path doesn't produce a tagged PDF (no structure tree); the spec's minimum (outline + title) is met.

### Selection printing: macOS repurposed the native "Selection" option
On macOS 27 the print panel's "Selection" choice means "Select pages from the sidebar" (page thumbnails in the preview), not selected text. Proofsheet therefore offers **Print: Entire Document / Selected Text** in its own panel section when text is selected. Selection and Print Section… print the viewer's rendered DOM (diagrams, math and highlighting intact) through `FragmentSanitizer` (defense in depth: removes script-like elements, event handlers and unsafe URLs) on a page with the same CSP; Mermaid re-renders in the print appearance.

### Margins (owner request) and remembered settings
The Proofsheet section of the print panel adds Margins: Normal 0.5 in / Narrow 0.25 in / Wide 1 in / Custom, with Top/Bottom/Left/Right fields in inches or centimeters by region (always visible; editing switches to Custom, as in Pages). Changes update the live preview. Per document, Proofsheet remembers paper, orientation, scale, margins and print options (in its own defaults, keyed by path — the viewer has no write access to documents); Page Setup is remembered too. Settings ▸ Printing sets defaults for documents never printed, including default margins. Export as PDF uses the same settings.

### Safety
A UI-test run once typed into an open print sheet and pressed Print, queuing a job on the owner's printer (cancelled within seconds). Since then: in UI-testing mode every print job is forced to save to a temporary file, and tests never type into print or save panels. The sandboxed save panel runs in a system service UI tests can't drive, so UI-testing mode exports without it and reports the result through the testing hook.

## 2026-11-29 · Owner request: switchable, remembered appearance

- **One setting, Auto / Light / Dark** (named as in System Settings ▸ Appearance), stored in the App Group and shared by the viewer and Quick Look. It replaces phase 5's per-window override.
- **Where to change it:** viewer toolbar button (`NSMenuToolbarItem`, symbol reflects the choice: half circle / sun / moon), View ▸ Appearance, the document's right-click menu (viewer **and** Quick Look — the native place, since Quick Look panels have no custom controls), and Settings ▸ General. Changes apply immediately everywhere: in-process via a notification, across processes by observing the App Group defaults (Quick Look ↔ viewer). Mermaid diagrams re-render for the new theme.
- **Scope: the document area only.** Like Books' page themes and Mail's message backgrounds, the choice changes the rendered document; window chrome (toolbar, sidebar, Quick Look panel) keeps following the system. Thumbnails stay light (spec) and printing keeps its own "Use light appearance" option.
- **UI tests use a separate settings suite** (`-ProofsheetUITesting`), so tests never change the user's real preferences.

## 2026-11-29 · Phase 5 (viewer app)

- **Viewer sandbox: read-only home exception (owner decision).** Without it the sandboxed viewer can read only the opened file, so relative images and links to sibling `.md` files fail. The app now carries the same `temporary-exception.files.home-relative-path.read-only` entitlement as the Quick Look extensions; `AssetSchemeHandler` still serves only files under the document's folder. Developer ID only (not App Store-compatible).
- **Extra Markdown extensions fixed.** The app exports `com.ferree.proofsheet.markdown-variant` (conforms to `net.daringfireball.markdown`) for `mdown`, `mkd`, `mkdn`, `mdwn`, `mdtext`, `mdtxt`; it's listed in `CFBundleDocumentTypes` and both extensions' `QLSupportedContentTypes`. Verified: `.mdown`/`.mkd` resolve to it, open in Proofsheet and preview in Quick Look.
- **Settings window** is an `NSTabViewController` (toolbar style) hosting SwiftUI forms rather than a SwiftUI `Settings` scene: the app uses the AppKit `NSDocument` lifecycle, and a `Settings` scene needs a SwiftUI `App`. Same look and behavior.
- **Quick Look conflict detection is not possible from the sandbox** (no public API lists other Quick Look extensions or which one wins). The Quick Look tab explains how to resolve a conflict and links to System Settings instead of detecting it.
- **Find** uses the CSS Custom Highlight API in the page (no DOM changes): all matches highlighted, current match emphasized, "n of N" indicator, matches may span inline formatting. `WKWebView.find` has no match count.
- **Open in Editor** URL schemes verified with LaunchServices on this Mac: `vscode://` → Visual Studio Code, `cursor://` → Cursor (opened at the heading's source line via cmark `sourcepos`). BBEdit isn't installed here, so `x-bbedit://` is unverified.
- **Live reload** re-reads the file on `NSFilePresenter` change notifications and restores the scroll position relative to the nearest heading.
- **Pinch** is mapped to page zoom (text reflows) instead of WebKit's bitmap magnification.
- **UI tests take over the screen** (real windows and key presses). Launch arguments of the form `-Key value` must not be passed: AppKit may treat the value as a file to open ("The document "YES" could not be opened"). UI-testing mode disables window restoration in code instead.

## 2026-11-29 · Phase 4 (Mermaid and math)

### Versions
- **Mermaid 12.3.0**, not 12.4.0: 12.4.0 was two days old; 12.3.0 is the newest 12.x with a few weeks in the wild. All 22 diagram types in `Fixtures/mermaid/` render offline with it under the page CSP (no `eval`, no network), `securityLevel: 'strict'`.
- **MathJax 4.1.3** with `@mathjax/mathjax-newcm-font` 4.1.3 (Apache-2.0; glyph data from New Computer Modern, GUST Font License, noted in THIRD_PARTY_NOTICES).
Both newer-than-spec versions passed every requirement, so no fallback was needed (owner decision honored).

### MathJax 4 needed three adjustments
1. **Fonts default to a CDN.** MathJax 4's `loader.paths.fonts` defaults to `https://cdn.jsdelivr.net/npm/@mathjax`. The font is vendored under `vendor/mathjax-fonts/` and the runtime points the path there; tests assert zero CSP violations.
2. **The combined `tex-svg.js` component starts the speech engine in a `blob:` Worker** even with speech disabled; the CSP blocks it (correctly) and MathJax then waits forever. The runtime loads `startup.js` with only `input/tex`, `output/svg` and `a11y/assistive-mml`; `tex-svg.js` is not shipped. VoiceOver gets assistive MathML.
3. **Calling `tex2svgPromise` per formula doesn't install MathJax's SVG stylesheet**, which mispositions fraction bars and radicals. The runtime appends `MathJax.svgStylesheet()` after startup and uses `fontCache: 'local'` (self-contained SVG per formula, which also prints cleanly).
Safety: the `html` and `require` TeX packages are removed, and `\href`/`\url` are redefined to plain text (`\href` is part of MathJax's *base* package, so removing `html` isn't enough). Menu, explorer, speech and braille are off.

### Math detection matches two GitHub quirks
- **Backslash escapes are consumed before math detection** (`\,` → `,`, `\{` → `{`, `\\` → `\`), on GitHub as here; the code-span form `` $`…`$ `` preserves them, as GitHub's docs recommend.
- **Inline math is HTML-escaped twice** in GitHub's HTML (`$a & b$` → `&amp;amp;`); display math and math fences are escaped once. Proofsheet emits the same and the runtime unescapes inline math before typesetting.
- `$\begin{…}…$` (an environment in single-dollar math) is not inline math on GitHub; same here.
- One deliberate difference: GitHub adds a backslash to math-fence lines ending in `\\`; Proofsheet keeps the author's TeX (docs/PARITY.md).

### Mermaid presentation
Diagrams render in document order, each with a 5 s timeout, into a centered block on GitHub's code-block background; wide diagrams scale to the column. Each SVG gets `role="img"` and an `aria-label` from `accTitle`/`accDescr` or "Mermaid <type> diagram". Invalid diagrams show "Unable to render Mermaid diagram" with the parser message, followed by the original source; later diagrams still render. Diagrams re-render when the appearance changes (Mermaid bakes theme colors into the SVG). The "Render Mermaid diagrams" and "Render math" settings leave the source as code/text when off.

### Snapshot tests
`SnapshotTests` renders every Mermaid fixture plus 9 feature pages in light and dark through the production `WebRenderer` and compares them with reviewed baselines in `Tests/Snapshots/` (1× PNGs, 9.2 MB; tolerance 0.5% of pixels). New or changed renders are written to `build/snapshots/`; `scripts/accept-snapshots.sh` promotes reviewed ones. Baselines were reviewed visually before acceptance and are stable across runs. They depend on macOS's fonts and WebKit, so a macOS update may require re-review.

### Measurement (M2 Max, Release, Quick Look)
Five Mermaid diagrams: content visible at 111–233 ms, fully rendered at 435–544 ms (budget 800 ms).

## 2026-11-29 · Owner decisions: publishing plan, custom emoji

- **First push:** the GitHub repository (https://github.com/sirforce/proofsheet, public, Issues and wiki off) stays empty until phases 1–6 are complete (everything except the deferred phase 7 editor). The whole local history is then combined into **one** initial commit and pushed. No `origin` remote is configured until then; local checkpoint commits are fine.
- **GitHub-only emoji** (`:octocat:`, `:shipit:`, …): rendered as GitHub's own image (hot-linked from GitHub, not bundled) when remote images are allowed; otherwise a neutral labeled chip with a tooltip. Never a generic placeholder image.

## 2026-11-29 · Phase 3 (Quick Look)

### WKWebView works in the sandboxed preview extension
The view-based preview hosts `WebRenderer` (a hardened WKWebView) directly; `qlmanage -p` and the extension's own logs confirm the page loads and signals `contentLoaded`/`renderComplete` inside the extension's sandbox on macOS 27.2. `com.apple.security.network.client` stays: it is required for the "Load remote images in Quick Look" setting, so whether WebKit alone needs it doesn't matter.

### Relative images: tier 2 (temporary exception) is required
Tier 1 fails: Quick Look grants the extension the previewed file only; reading `images/orange.png` next to it fails with `NSFileReadNoPermissionError` (257). Tier 2, `com.apple.security.temporary-exception.files.home-relative-path.read-only = ["/"]` on both extensions, works: sibling images load. `AssetSchemeHandler` still only serves files under the document's folder (symlinks resolved), so the exception widens what the process *may* read, not what the page *can* read. Files outside the home folder (external volumes) show placeholders. Acceptable for Developer ID (spec §15); it would not pass App Store review.

### First paint vs. "wait for renderComplete"
Quick Look shows the panel only when `preparePreviewOfFile` returns. Waiting for full highlighting (600–900 ms for a code-heavy README with Shiki's JS engine) would break the 250 ms budget, so the preview waits for `contentLoaded`, then for `renderComplete` only while still inside the 250 ms budget; highlighting that takes longer finishes live in the visible panel. The web view stays hidden until content has loaded, so there is no white flash in dark mode.

### Measurements (Apple **M2 Max**, macOS 27.2.1, Release)
| Metric | Budget | Measured |
| --- | --- | --- |
| Quick Look, 50 KB README, content visible | ≤ 250 ms | 164–183 ms warm; 266 ms on the first (cold) run |
| Quick Look panel shown (content + highlight window) | — | ~250 ms |
| Thumbnail, typical README | ≤ 500 ms | 28–350 ms warm; 650–800 ms cold (first request in a new extension process) |
| 1 MB render (RenderKit only) | ≤ 1.5 s scrollable | ~0.21 s |
The budgets are specified for an M1; no M1 was available. The web view is created in parallel with parsing and pre-warmed with a blank load to start the WebContent process early.

### Thumbnails reuse one warm web view
Finder requests many thumbnails at once from one extension process. `ThumbnailRenderer` keeps a single offscreen window + `WebRenderer` alive and renders requests one at a time; only the first request pays the WebKit start-up. Thumbnails are always light, never load remote images, and render only the first 128 KB of large files. A forced layout + animation frame precedes the snapshot (cold starts otherwise produced a blank image).

### Fallbacks
Binary or undecodable files show a centered message (file name + "The file doesn't contain readable text.") instead of a monospaced dump of garbage; if the web view fails to load within 2 s the source is shown as monospaced text. Files over 10 MB show the first ~1 MB (cut at a line boundary) under a native banner.

### Images that can't load
Missing files, files outside the document folder, and remote images when disallowed become a neutral placeholder showing the alt text. CSP-blocked images don't reliably fire `error` in WebKit, so the runtime also listens for `securitypolicyviolation` and rescans on `load`.

### Extra Markdown extensions don't attach to the system type (open item)
The app's *imported* declaration of `net.daringfireball.markdown` loses to macOS 27's own declaration, which lists only `md`, `markdown` and `text/markdown`. `.mdown`, `.mkd`, `.mkdn`, `.mdwn`, `.mdtext` and `.mdtxt` therefore resolve to dynamic types (`dyn.…`), so neither the Quick Look extensions nor the viewer claim them. Fix in phase 5: export a small Proofsheet-owned type for those extensions that conforms to `net.daringfireball.markdown`, and add it to `QLSupportedContentTypes` and `CFBundleDocumentTypes`.

### Owner's default app
On the owner's Mac, Proofsheet was set as the default app for `net.daringfireball.markdown` (`NSWorkspace.setDefaultApplication`), so Quick Look's button reads "Open with Proofsheet". The app itself still registers as an Alternate viewer for everyone else.

### Not yet verifiable here
- macOS 27.3's built-in Markdown preview (this Mac runs 27.2.1).
- Interactive Finder checks (Space, column view, Get Info, full screen, arrow keys, the "Open with" button, memory across 100 files) need a person at the keyboard; see the checklist in the phase 3 report.

## 2026-11-29 · Licensing and publishing

- **License:** MIT (owner decision), `LICENSE` at the repo root.
- **Third-party notices:** generated, never hand-edited (see ThirdParty/VERSIONS.md). The app ships them as `MarkdownRenderKit.framework/Resources/vendor/THIRD_PARTY_NOTICES.md`; the phase 5 Acknowledgements window renders that file with Proofsheet's own renderer.
- **GPL grammars excluded:** tm-grammars metadata shows that 6 of Shiki's 242 grammars are GPL (ada, ahk2, gnuplot, nginx, org, racket). Bundling GPL grammar files in an MIT-licensed binary would bring GPL obligations, so the generated Shiki entry leaves them out and those fences render as plain code. MPL-2.0 grammars (bird2, hcl, terraform) are kept: MPL is file-level copyleft, the files are unmodified, and the notices give their license and source. Grammars marked NOASSERTION or unknown are kept with the license texts tm-grammars redistributes. Revisit if the owner prefers otherwise.
- **README fixtures:** license texts for each pinned README are in `Fixtures/readmes/LICENSES/` (test data, not shipped).
- **Commit identity:** this repo commits as `26939529+sirforce@users.noreply.github.com` (repo-local config, so work repos on this Mac are unaffected). History was rewritten before any push; file contents are unchanged.
- **No Intel support (owner decision, final):** arm64 only, never universal, even though macOS 26 still runs on some Intel Macs. Closes that part of spec §17's open item. `ARCHS = arm64` in `Config/Base.xcconfig` stays.
- **No support, no warranty (owner decision):** stated in `README.md`; the MIT license's standard "AS IS" clause stays unmodified. Plan to disable GitHub Issues when the repo is published.
- **Display name centralized:** `PRODUCT_DISPLAY_NAME` (Proofsheet) and `PRODUCT_DESCRIPTIVE_NAME` (Proofsheet for Markdown) in `Config/Base.xcconfig` drive the app bundle name, `CFBundleDisplayName`, extension names and menus; runtime code reads `MarkdownRenderKit.displayName`. Renaming means changing those two lines and publishing a release. Bundle IDs, the App Group, target names and internal keys never change.
- **No trademark filing:** the owner decided a USPTO filing isn't worth the cost for a free, non-commercial app. A similarly named photo app (June 2026) exists; the risk is judged low (different product, no sales), and a rename stays cheap.
- **Name:** USPTO shows only a dead, abandoned 2012 application for PROOFSHEET (class 35, not software). Owner to confirm there is no unregistered app of the same name before announcing.

## 2026-11-29 · Owner decision: Mermaid 12.x and MathJax 4.x

The spec named Mermaid 11.x and MathJax 3; the current stable releases are Mermaid 12.4.0 and MathJax 4.1.3. The owner chose the newer versions **provided they cause no problems**. Phase 4 verifies this before pinning: offline ESM bundling under the page CSP (no `eval`, no network), `securityLevel: 'strict'`, light and dark theming, SVG output for print, accessibility labels, and snapshot tests across every diagram type. If either version fails a requirement that the older one meets, fall back to Mermaid 11.x or MathJax 3 and record why here.

## 2026-11-29 · Phase 2

### Parity oracle: two API modes
`POST /markdown` in `gfm` mode renders like an issue comment (every newline is a `<br>`, no heading anchors); `markdown` mode renders file-view headings and soft breaks but skips task lists, alerts and math. Neither alone matches the repository file view the spec targets. The renderer therefore has two profiles that share every filter (`fileView`, used by the app, and `comment`, used only for parity), compared against `gfm` for whole documents and `markdown` for headings. See `docs/PARITY.md`.

### Pipeline mirrors GitHub's: cmark-gfm → HTML5 parse → sanitize → filters
GitHub detects task lists, alerts, math and emoji in the rendered HTML, not in the parser (verified: `markdown` mode returns `<li>[ ] todo</li>`; `$a*b*c$` becomes emphasis). Proofsheet does the same. cmark-gfm's `tasklist` extension is deliberately not enabled. Code blocks use `CMARK_OPT_GITHUB_PRE_LANG` + `FULL_INFO_STRING` (`<pre lang data-meta>`), exactly what GitHub's highlighter consumes.

### HTML parser written in Swift (no new dependency)
Post-processing needs a DOM; the spec allows no extra dependencies. `HTMLParser` is a compact tokenizer plus the HTML5 tree-construction rules that matter for Markdown: implied end tags, list items, implied `tbody`/`tr`, foster parenting, active-formatting reconstruction and the adoption agency. It was tuned against GitHub's output, not just the HTML spec. Behaviors confirmed from API probes:
- ids and `name`s are lowercased and get a `user-content-` prefix; ARIA id references too. Footnote hrefs and definition ids keep their case.
- `<noscript>` content is parsed as normal HTML (GitHub parses with scripting off); `<template>` is unwrapped, not removed.
- A tag cut off by end of input produces nothing; `<![CDATA[` outside SVG/MathML is a bogus comment.
- Rendered HTML is parsed without its trailing newline (otherwise an unclosed inline element would be reopened at the very end).
Named character references come from cmark-gfm's own entity table (BSD), vendored as JSON.

### Sanitizer allowlist derived from GitHub's live behavior
The allowlist in `Sanitizer.swift` was established by sending GitHub's API every candidate element and attribute (probe files in the session scratchpad; results summarized in code comments). Notable rules: `aria-label`/`-describedby`/`-labelledby` only on `a img ol ul table video summary`; `video` keeps `src controls muted`; `href` allows `http https mailto github-windows github-mac x-github-client` + relative; `img src` allows `http https` + relative; `<a>` left without attributes is unwrapped. Links get `rel="nofollow"` unless they point at github.com or `*.github.com`; links inside the footnotes section never get it. A top-level `<img>` from a raw HTML block is wrapped in `<p>`.

### Math detection
`$…$` uses a hand-written scanner (Swift `Regex` has no lookbehind): the opening `$` is not preceded by `$` or `\\` and not followed by whitespace; the closing `$` is the next `$`, not preceded by whitespace and not followed by a digit (so "$5 and $10" is not math). `$$…$$` is display math only when it is the whole block; inside a sentence GitHub renders it inline. `$`…`$` around a code span is inline math.

### Syntax highlighting: Shiki, JavaScript regex engine
Shiki 4.6.0 is bundled with esbuild into code-split ES modules (`vendor/shiki/`, about 8.7 MB). Every grammar is included and loaded only when a document uses it. The JavaScript regex engine avoids WebAssembly, so the CSP needs no `wasm-unsafe-eval`. Themes are `github-light-default`/`github-dark-default` (current github.com). Tokens carry both themes as CSS variables, so switching appearance needs no re-highlighting. Language names map through Linguist v9.7.0 (`languages.yml` → name/alias → TextMate scope → Shiki grammar), matching GitHub's `highlight-source-*` classes.

### Build-time tools for vendoring
`scripts/vendor-assets.sh` uses npm with a lockfile (`scripts/vendor/`). esbuild 0.28.2 (bundling Shiki) and js-yaml 5.5.0 (reading Linguist's YAML) run only at vendor time; nothing from `node_modules` ships. Neither is a runtime dependency, so this stays within the spec's "no dependencies beyond those named" rule, which applies to shipped code.

### Page loading and the `mdv-asset` scheme
The page is loaded with `loadHTMLString` and base URL `mdv-asset://document/<document folder>/`, so relative image paths resolve without rewriting the HTML (the rendered HTML stays location-independent and deterministic). `AssetSchemeHandler` serves `mdv-asset://bundle/…` from the framework and `mdv-asset://document/…` only from the readable roots, after resolving symlinks. Bundle and document hosts are different origins, so bundle responses send `Access-Control-Allow-Origin: *` for module scripts. Appearance follows the web view's `NSAppearance` through `prefers-color-scheme`; both GitHub stylesheets are inlined under media queries.

### Performance
Release build, 1 MB Markdown (the Mermaid README repeated 40 times): full render in about 0.21 s (cmark 9 ms, HTML parse 71 ms, sanitize 19 ms, filters about 90 ms, serialize 24 ms). That is well within the 1.5 s budget (§11). The test bound is 3 s, which also holds for Debug builds.

### Developer ID certificate
The team's existing Developer ID Application certificate (created January 2023) was imported from a `.p12` on 2026-11-29. Keychain Access refused the file because of its legacy RC2-40/3DES encryption; `security import` accepted it. Release builds now sign with it plus `--timestamp`; verified with `codesign --verify --deep --strict` on every nested bundle. **It expires 2027-02-01.** Builds notarized before then keep working; new releases after that date need a new certificate, which only the Account Holder Apple ID can create.

## 2026-11-29 · Phase 1

### Project generation: XcodeGen
`Proofsheet.xcodeproj` is generated from `project.yml` (XcodeGen 2.46.0) and committed so the repo opens without the tool. Never hand-edit the project.

### Markdown UTI on macOS 27.2
- `net.daringfireball.markdown` is **system-declared** on macOS 27.2 (conforms to `public.plain-text`; tags `md`, `markdown`, `text/markdown`). The app still imports it (spec §6) to add the extra extensions (`mdown`, `mkd`, `mkdn`, `mdwn`, `mdtext`, `mdtxt`); the system declaration takes precedence where they overlap.
- `public.markdown` is also declared, but by **Microsoft Word**, not the OS (`lsregister -dump`). It is not listed in `QLSupportedContentTypes`; `.md` resolves to `net.daringfireball.markdown` regardless.

### Competing system thumbnailer
macOS 27.2 ships `/System/Library/ExtensionKit/Extensions/TextThumbnailExtension.appex` (`com.apple.quicklook.thumbnail.secure`), claiming `public.plain-text`. Our extension claims the more specific Markdown type and wins **after** `com.apple.quicklook.ThumbnailsAgent` reloads its extension list. A freshly installed build keeps getting the system text thumbnail until the agent restarts, so `scripts/install-dev.sh` restarts it. End users get the same effect at the next login. Re-check on 27.3, which adds Apple's own Markdown preview (spec §17).

### `qlmanage -t` vs. Finder
`qlmanage -t` (with or without `-x`) returned the legacy `Text.qlgenerator`/system rendering even with our extension enabled. `QLThumbnailGenerator` (the API Finder uses) returned our extension's thumbnail. Verify thumbnails through `QLThumbnailGenerator` or Finder, not `qlmanage -t`.

### Registration location
Extensions run from DerivedData registered but did not serve thumbnails reliably. Installing to `~/Applications` and launching once works. That matches the spec's install behavior (drag to /Applications, launch once).

### Signing (development)
Manual signing with the "Apple Development" identity of team XMPGHYQJ25 and **no provisioning profile**. On macOS, the sandbox and the Team-ID-prefixed App Group (`XMPGHYQJ25.com.ferree.proofsheet`) need no profile, so no App IDs had to be registered in the developer portal for phase 1. Verified: `codesign --verify --deep --strict` passes and the expanded group appears in all three signatures. A Developer ID Application certificate is not installed yet; it is needed for phase 6 distribution.

### App Group identifier
The Team-ID-prefixed form is used and accepted by the macOS 27.2 SDK toolchain. It reaches runtime code through the `ProofsheetAppGroupIdentifier` Info.plist key, expanded from `APP_GROUP_ID`, so it is defined only in `Config/Base.xcconfig`.

### App icon
The app icon is `App/Resources/AppIcon.icon`, an Icon Composer document assembled by hand from `Design/Icons/IconComposer/{light,dark,tinted}/` with the SVGs copied unchanged. It has three groups (Content, Page, Background), each layer specialized for the dark and tinted appearances; glass and translucency are off so the art reads as supplied. `actool` (Xcode 27.2) compiles it with no warnings into `Assets.car` (Aqua, DarkAqua and Tintable renditions) plus a fallback `AppIcon.icns`. The PNG `AppIcon.appiconset` stays in `Design/Icons/` only. `3-content-small.svg` is not used yet: the `.icon` format has no size-specific specialization that's verified to work. Open the file in Icon Composer to fine-tune glass and shadows. `UTTypeIcons` (badge `AppIcon`, text `md`) is declared.

### NSDocument concurrency
Concurrent document reading is off: under Swift 6, `NSDocument` is `@MainActor`, and AppKit's concurrent-read path calls `init` off the main thread, which traps. Revisit in phase 5 for large files.

### Preview extension `network.client`
Kept per spec §10 for WKWebView. Phase 3 verifies whether it is still needed on macOS 27 and removes it if not.
