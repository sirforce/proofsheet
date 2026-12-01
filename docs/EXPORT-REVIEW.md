# Content in and out review (phase 10 release gate)

Phase 10 (spec §19.10–19.12) checked against the spec. ✅ = verified (automated where a test is named); 👤 = needs a person.

## Spec coverage

| Spec | Feature | Status |
| --- | --- | --- |
| 19.10 | Export as HTML: one self-contained file to any user-chosen location | ✅ `HTMLExportTests`, `PrintUITests.testExportAsHTML` |
| 19.10 | GitHub's CSS inlined, light and dark via `prefers-color-scheme`, or light only | ✅ `exportIsStaticAndSelfContained`, `lightOnlyAndLinkedImages` |
| 19.10 | Images embedded as `data:` URIs, or linked relative | ✅ `onlyImagesInsideTheDocumentFolderAreEmbedded`, `lightOnlyAndLinkedImages` |
| 19.10 | Mermaid as inline SVG, math as MathJax SVG, code highlighted, all already rendered | ✅ `exportIsStaticAndSelfContained` |
| 19.10 | No JavaScript; deterministic; `<title>` from front matter, first H1, file name | ✅ `scriptsAreDetected`, `exportingTwiceGivesIdenticalBytes`, `metadataPrefersFrontMatterThenHeadingThenFileName` |
| 19.10 | Remote images stay remote `<img>` tags | ✅ `onlyImagesInsideTheDocumentFolderAreEmbedded` |
| 19.11 | Copy as Rich Text (⌥⌘C) from the preview or the editor selection | ✅ `PrintUITests.testCopyAsRichTextFromThePreview`, `EditorUITests.testCopyAsRichTextFromTheEditor` |
| 19.11 | HTML with inline styles, RTF, plain text, Markdown source | ✅ `RichTextCopyTests` |
| 19.11 | Diagrams and math as PNG at 2× with alt text; task boxes ☐/☑ | ✅ `RichTextCopyTests` (decodes each PNG: 2× size, drawn content) |
| 19.11 | Plain ⌘C keeps the standard behavior | ✅ unchanged; 👤 pasting into Mail, Pages, Notes and Slack |
| 19.12 | Word: heading styles, tables, lists, images, code, links (owner decision: in-house writer) | ✅ `DOCXExportTests` (XML parses, `textutil`, AppKit's reader, Quick Look); 👤 open in Microsoft Word and Pages |
| 19.12 | EPUB 3: chapters at H1/H2, CSS, images, navigation, front matter metadata | ✅ `EPUBExportTests` |
| 19.12 | Passes `epubcheck` | ✅ EPUBCheck 5.4.0: 0 errors, 0 warnings on both test books |
| 19.12 | Deterministic: fixed ZIP timestamps and metadata (except a user `date`) | ✅ `exportingTwiceGivesIdenticalBytes` (EPUB, Word), `ZipWriterTests` |
| 19.16 | Settings ▸ Export: HTML embed images / light and dark | ✅ Export tab; the save panel overrides per export |
| 19.17 | Exported HTML and EPUB keep heading structure, alt text, `lang`, table header cells; MathJax assistive MathML in HTML | ✅ by construction (the rendered article; `lang` from front matter); EPUB math is a labeled SVG |

## Decisions and deviations

All in docs/DECISIONS.md:
- **Word is written in-house** (owner decision after the spike showed AppKit's writer drops tables, heading styles, images and numbering).
- **Exports render in the light appearance** so diagrams and bytes don't depend on the Mac's setting.
- **EPUB:** front matter becomes book metadata, not a chapter; links to local files and remote images become text (EPUB can't reference them); GitHub CSS rules EPUBCheck rejects are dropped from the EPUB stylesheet.
- **Copy as Rich Text, Markdown flavor from the preview:** the source of the whole top-level blocks the selection touches.

## Menus and shortcuts

| Command | Shortcut |
| --- | --- |
| File ▸ Export As ▸ PDF… / HTML… / EPUB… / Word Document… | — |
| Edit ▸ Copy as Rich Text | ⌥⌘C |

## Release gate

| Check | Status |
| --- | --- |
| Unit and integration tests | ✅ 186 passed (280 cases) |
| UI tests, full suite | ✅ 74 of 76 passed in the full run; the other two (closing the editor, Keep My Version) failed while a release build and an AirDrop sheet competed for the screen, and pass when rerun on a quiet screen. Keystroke p95 12.9 ms; no crashes; print queue empty |
| No network requests; no new entitlements; no new dependencies (EPUBCheck is a test-time tool) | ✅ |
| Byte fidelity: exports and copies never write the source document | ✅ they read the rendered page only |
