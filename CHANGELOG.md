# Changelog

## Unreleased — 1.2 (phase 8: folders)

**Folders: open a whole docs folder or repository in one window.** File ▸ Open accepts folders (also Open Recent and the Dock icon).

- **Files sidebar:** the folder's Markdown files and the folders that contain them; `.gitignore`, hidden folders and dependency folders (`node_modules`, `Pods`, …) are skipped unless View ▸ Show Ignored Files is on. The README opens first. Each file keeps its own scroll, zoom, Edit mode and unsaved edits while you switch; links to files in the folder open in the same window; the list follows changes on disk, including git and Terminal.
- **Panes and browsing:** Files and Contents are separate panes, stacked or side by side, each resizable and hideable. Arrow through the Files list to read file after file without leaving the keyboard (Return moves into the document). Sort by name, date modified or size, with folders on top.
- **Find in Folder (⇧⌘F):** searches what the reader sees (link text, not URLs or markup) or the raw source, with Contains / Starts With / Whole Word, Ignore Case and regular expressions; click a result to go to it. Unsaved edits are searched as typed.
- **Replace in Folder:** every change shown with a checkbox before anything is written; open files change in their editor (one Undo each); other files are saved safely and can be reverted from the log.
- **Link checking:** missing files and images, file names whose case differs (fine on a Mac, broken on github.com), missing headings in this or other files, undefined references and unused definitions. Underlined in the editor (dotted errors, dashed warnings) with the reason on hover; **Window ▸ Link Report (⌥⌘L)** for the file or the whole folder, with **Fix…** when there's one obvious correction, and export as Markdown or CSV. Web links are listed, never fetched.
- **Paste and drop images:** saved next to the document (in the folder its images already use, else `images/`) and linked at the cursor; never overwrites; pasted PNGs keep their exact bytes. Files inside the folder are linked where they are; files from outside are copied in.
- **Tables:** Tab and ⇧Tab between cells (Tab past the last cell adds a row), Return down a row, ⌥Return for `<br>`; Format ▸ Table to insert tables, rows and columns, set a column's alignment, and **Align Columns** (CJK and emoji measured correctly).
- **Changes nobody announces:** files and folders on network drives are checked every few seconds; open files and folders are rechecked when Proofsheet becomes active.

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
