# Changelog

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
