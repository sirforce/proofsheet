# Changelog

## Unreleased — 1.3.1

**Fixed:** Document Info opened off the screen's right edge beside a wide window; it now opens on whichever side has room and stays on screen (README screenshot retaken).

## 1.3.0 — 2026-12-01 (phases 10–12: content in and out, Mac integration, workspace)

**Export and copy, with nothing lost on the way out.** File ▸ Export As now offers PDF, HTML, EPUB and Word.

- **Export as HTML:** one static, self-contained file. Highlighted code, Mermaid diagrams and math are already drawn (inline SVG); GitHub's styles are inlined with light and dark appearance (or light only); images are embedded (or linked). No scripts at all, and a strict content security policy, so the file is safe wherever it's opened. Defaults in the new **Settings ▸ Export** tab.
- **Copy as Rich Text (⌥⌘C):** from the preview or the editor selection. Paste into Mail, Pages, Notes or Slack with headings, tables, code fonts and quotes intact; diagrams and math arrive as sharp images with alt text; task boxes as ☐/☑. The pasteboard also carries plain text and the Markdown source.
- **Export as EPUB:** an EPUB 3 book with chapters split at H1 (or H2), a table of contents, images, and title, author, language and date from front matter. Passes W3C EPUBCheck with no errors or warnings.
- **Export as Word:** a real Word document, written by Proofsheet itself: Word heading styles (the navigation pane works), numbered and bulleted lists, native tables with header rows, embedded images, diagrams and math as images, code in a monospaced font, working links.
- Every export is deterministic: exporting the same document twice gives identical bytes.

**Mac integration (phase 11):**

- **Spotlight:** the Markdown files of folders you open, and files you open, become searchable by title, headings, tags, authors and text; results open in Proofsheet. Settings ▸ General can turn it off and remove everything Proofsheet added.
- **Shortcuts:** Convert Markdown to PDF, HTML, Word or EPUB; Get Markdown Headings; Get Front Matter; Check Markdown Links; Count Markdown Words. They run without opening a window and return files.
- **Finder:** right-click Markdown files ▸ Quick Actions (or Services) ▸ **Convert to PDF / HTML with Proofsheet**.
- **Compare With… (File menu):** compare the current text with the **last git commit**, a saved **Version**, or any other file, line by line or **rendered side by side** with changed blocks tinted and linked scrolling. Proofsheet reads the repository itself (it never runs git or changes anything in it).

**Workspace and polish (phase 12):**

- **Manage files in the folder window:** New File (⌘N) and New Folder, named in place; Rename from the context menu or a second click; Move to Trash (⌘⌫); drag a file or folder onto another folder. Each is one Undo, and open documents follow their files.
- **Links follow renames and moves:** after a rename or move, Proofsheet lists every link that needs to change (links to the files and relative links inside them) and updates them when you confirm.
- **Linked From:** the end of the Contents pane lists the files that link to the current one, with the line; click to go there.
- **Git status in Files:** modified (M), added or untracked (U) and deleted files, with a dot on folders that hold changes. Read directly from the repository; Proofsheet never runs git.
- **Copy buttons** on code blocks, and **Copy Link to Heading** (`#anchor`, or `path/file.md#anchor` for other files) from a heading's link icon, its context menu or the Contents pane.
- **Tick task boxes** in the preview while editing: one character changes in the source.
- **Emoji autocomplete:** type `:` and two letters for a list of shortcodes with their emoji.
- **Paste as Table:** cells copied from Numbers, Excel or Google Sheets paste as an aligned Markdown table; Edit ▸ Paste as Table converts tab-separated or CSV text. Paste and Match Style keeps the text as is.
- **Export Folder As PDF or EPUB:** the whole folder as one document, a page or chapter per file, links between files working inside it, with bookmarks per file and heading. Also a Shortcuts action, **Export Markdown Folder**.
- **Redirect Links to a file:** right-click a file in Files to point every link to it at another file (for links left behind when files moved outside Proofsheet), with the same preview.
- **Show Only Changed Files:** in the Files sort menu, for folders in a git repository.

**Fixed:** Paste and Match Style (⌥⇧⌘V) did nothing in the editor; PDF bookmarks could land on an earlier lower-case mention of a heading's words.

## 1.2.0 — 2026-11-30

**Folders: open a whole docs folder or repository in one window.** File ▸ Open accepts folders (also Open Recent and the Dock icon).

- **Files sidebar:** the folder's Markdown files and the folders that contain them; `.gitignore`, hidden folders and dependency folders (`node_modules`, `Pods`, …) are skipped unless View ▸ Show Ignored Files is on. The README opens first. Each file keeps its own scroll, zoom, Edit mode and unsaved edits while you switch; links to files in the folder open in the same window; the list follows changes on disk, including git and Terminal.
- **Panes and browsing:** Files and Contents are separate panes, stacked or side by side, each resizable and hideable. Arrow through the Files list to read file after file without leaving the keyboard (Return moves into the document). Sort by name, date modified or size, with folders on top.
- **Search pane (⇧⌘F):** its own pane between Files and Contents, so Files stays in view; searches what the reader sees (link text, not URLs or markup) or the raw source, with Match Case, Whole Word and Regular Expression toggles, and files to include or exclude (`docs/**`, `*.draft.md`). Results are grouped by file with counts; ↑↓ to move, ↩ to open, ⌥↩ in a new window, ⌘⌫ to dismiss. Unsaved edits are searched as typed.
- **Replace in Folder:** type a replacement and every result shows the change inline (old text struck through, new text beside it); Replace This Match on hover, or **Replace All…** with every change listed with a checkbox before anything is written. Open files change in their editor (one Undo each); other files are saved safely and can be reverted from the log.
- **Link checking:** missing files and images, file names whose case differs (fine on a Mac, broken on github.com), missing headings in this or other files, undefined references and unused definitions. Underlined in the editor (dotted errors, dashed warnings) with the reason on hover; **Window ▸ Issues (⌥⌘L)** for the file or the whole folder, with **Fix…** when there's one obvious correction, and export as Markdown or CSV. Web links are listed, never fetched.
- **Paste and drop images:** saved next to the document (in the folder its images already use, else `images/`) and linked at the cursor; never overwrites; pasted PNGs keep their exact bytes. Files inside the folder are linked where they are; files from outside are copied in.
- **Tables:** Tab and ⇧Tab between cells (Tab past the last cell adds a row), Return down a row, ⌥Return for `<br>`; Format ▸ Table to insert tables, rows and columns, set a column's alignment, and **Align Columns** (CJK and emoji measured correctly).
- **Changes nobody announces:** files and folders on network drives are checked every few seconds; open files and folders are rechecked when Proofsheet becomes active.

**Writing help (phase 9):**

- **Outline:** Contents follows the cursor while editing; Format ▸ Section ▸ Move Section Up/Down (⌃⌘↑/↓) or drag a heading in Contents to move a section with everything under it; Fold Section (⌥⌘← / ⌥⌘→, or the chevrons in the gutter), display only.
- **Properties** (⌥⌘P): front matter as editable rows; editing changes only that value and keeps its quoting and list style.
- **Word count and reading time** (View ▸ Show Word Count, and Document Info): prose only, code as lines, the selection when there is one.
- **Link autocomplete:** typing `](` offers this document's headings, nearby files, another file's headings after `#`, and images.
- **Markdown lint:** 16 markdownlint rules, configured by your `.markdownlint.json`, checked against markdownlint's own tests; suggestions are underlined and listed in **Window ▸ Issues** (Links and Style), with a Fix where one is unambiguous. On in folder windows by default.

**Navigation and editing polish (phase 9b):**

- **Editor header:** the file name with an unsaved-changes dot, save status, and **Close Editor** (✕ or ⇧⌘E), which asks Save / Don't Save / Cancel when there are changes.
- **Autosave is now a choice, off by default** (Settings, or the switch in the editor header). With it off, ⌘S saves and closing a window or quitting asks about unsaved changes. A **recovery copy** of unsaved edits is kept outside the file: after a crash, reopening the file offers Restore, Compare… or Discard.
- **Cursor in the preview:** while editing, the preview marks the block the cursor is in (list item, table row, paragraph) with a tint and a margin bar. View ▸ Show Cursor in Preview turns it off.
- **Find bar:** ⌘F opens a bar under the toolbar with a match count, previous / next, Match Case, Whole Word and Regular Expression, and in Edit mode Replace and Replace All (one Undo). It replaces the find panel and the separate regular-expression panel.
- **Open Quickly (⇧⌘O):** jump to any file, heading or text in the folder. Letters in order are enough (`gde` finds `guide.md`); chips (All · Files · Headings · Text, Tab cycles) and prefixes (`/` files, `#` headings, `>` text, `in:docs/`, `:42` a line) narrow it; recent places and files before you type. ↩ opens here, ⌥↩ in a new window, ⌘↩ shows the file in Files. A single-file window searches its file's folder (asked once).
- **Back and forward (⌘[ / ⌘]):** each window remembers file switches, jumps within a file (Contents, heading links, Open Quickly, Go to Line, search results) and where you were typing. Toolbar buttons with press-and-hold lists, mouse buttons and swipes. New **Go** menu with **Go to Line… (⌘L)**.

**Fixed:** Proofsheet ▸ Acknowledgements could crash (also in 1.1).

## 1.1.0 — 2026-11-30

**Edit mode: a native Markdown editor beside the live preview.** View ▸ Edit (⇧⌘E). Files still open read-only; editing starts only when you choose it.

- **Byte-exact saving.** A file is editable only if it can be written back byte for byte (UTF-8 with or without BOM, UTF-16 with BOM, up to 20 MB); anything else opens read-only with the reason. Saving changes only what you typed: line endings, trailing spaces, tabs, final newline, Unicode and file metadata (permissions, tags, extended attributes, symlinks, hard links) are kept. Safe save (temporary file, atomic replace, verified), backup before the first save, autosave and Versions.
- **Typing:** no automatic substitutions; Return continues lists with the file's own line ending; Tab follows the file's indentation; plain-text paste.
- **Format menu:** bold, italic, strikethrough, code, link, headings, lists, task lists, quote, code block, Convert Line Endings; each adds or removes only Markdown markers, one undo each.
- **Syntax coloring** (display only), **Show Invisibles** (tabs, trailing spaces, LF/CRLF/CR), **Document Info** panel, editor font and size settings.
- **Linked scrolling** between source and preview, **click to type** (click the preview to place the cursor), hide either pane.
- **Changed by another app:** with unsaved edits, a bar offers Keep My Version, Use Other Version and side-by-side **Compare…**; without, the update is announced and undoable. Works for editors, sync clients and `git checkout`.
- **Revert to Original Version** (the file as it was before you started editing, kept 7 days).
- **Paste as Markdown** (⌃⌘V): web pages and rich text become clean Markdown, sanitized like the renderer.
- **Find and Replace with regular expressions**, case and whole-word options, `$1` templates; Replace All is one undo.
- Standard Edit menu additions: Spelling and Grammar, Transformations.

**Also new**
- **External and network drives:** images and links next to Markdown files on any mounted volume now load in Quick Look, thumbnails and the viewer.
- **Export as PDF** to any location you choose, including other drives.

**Quality:** crash tests (a saving process killed at random points: always the complete old or new file), race tests against git-style writers, a 10-minute library soak with every save verified, an 8-hour overnight soak of the real app (101,518 actions, 4,054 verified saves, 0 failures), keystroke latency p95 14 ms on a 1 MB file.

## 1.0.0 — 2026-11-29

First release.

- Quick Look preview and Finder thumbnails for Markdown (`.md`, `.markdown`, `.mdown`, `.mkd`, `.mkdn`, `.mdwn`, `.mdtext`, `.mdtxt`).
- GitHub-parity rendering: GFM tables, task lists, strikethrough, autolinks, footnotes, alerts, emoji, heading anchors, front matter; 99.5% HTML parity with GitHub's renderer on 737 documents.
- Mermaid diagrams (all types), MathJax math and Shiki syntax highlighting, bundled and offline.
- Viewer: table of contents, find with match count, page zoom, live reload, links, Show Source, Open in Editor, Light / Dark / Auto.
- Printing with a live preview that matches the output, adjustable and remembered margins, headers and footers inside the printer's printable area, section and selection printing; Export as PDF with bookmarks and links.
- Sandboxed, hardened runtime, Developer ID signed and notarized; no telemetry.
