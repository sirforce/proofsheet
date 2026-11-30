# Folders review (phase 8 release gate)

Phase 8 (spec §19.1–19.4) checked against the spec, the native-feel rules and the accessibility checklist (§19.17). ✅ = verified (automated where a test is named); 👤 = needs a person; ⏳ = pending.

## Spec coverage

| Spec | Feature | Status |
| --- | --- | --- |
| 19.1 | File ▸ Open accepts folders; Open Recent; the Dock icon | ✅ Dock and Open Recent paths through `ProofsheetDocumentController`; 👤 the Open panel itself (UI tests can't drive it), fixed in preview 1.2.0 (6) after an owner report |
| 19.1 | Files sidebar: Markdown files and their folders, README first; Files and Contents panes, stacked or side by side, hideable (owner request) | ✅ `testFilesAndContentsPanesCanBeArrangedAndHidden` |
| — | Keyboard browsing: arrow keys show files with focus kept in the list; Return moves to the document; sorting with folders on top (owner request) | ✅ `testArrowKeysBrowseFilesAndReturnMovesToTheDocument`, `FolderTests.sortsByNameDateOrSizeWithOrWithoutFoldersFirst` |
| 19.1 | (first-version check) README first | ✅ `FolderUITests.testFolderWindowListsMarkdownFilesAndOpensTheReadme`, `testSelectingFilesShowsThemInTheSameWindow` |
| 19.1 | Each file keeps its state and unsaved edits; edited dot | ✅ `testEditsSurviveSwitchingFiles` |
| 19.1 | Links to files in the folder open in the same window | ✅ `testLinksToFilesInTheFolderOpenInTheSameWindow` |
| 19.1 | Skips hidden, dependency and `.gitignore`d files; View ▸ Show Ignored Files | ✅ `FolderTests` (agrees with `git ls-files`), `testShowIgnoredFilesRevealsThem` |
| 19.1 | Live tree (git, Terminal, editors); 20,000-file limit with a notice | ✅ `FolderTests`; file-system events (docs/DECISIONS.md) |
| 19.1.2 | Find in Folder: rendered text or source, options, results by file, open the match | ✅ `FolderSearchTests`, `testFindInFolderSearchesWhatTheReaderSeesAndOpensTheMatch` |
| 19.1.2 | Replace in Folder: preview with checkboxes, safe writes, Undo in open editors, log with Revert | ✅ `testReplaceInFolderPreviewsWritesAndReverts`, `FolderSearchTests.replaceChangesOnlyTheMatchedCharacters` |
| 19.2 | Link checking (every row of the spec's table), underlines, tooltip, rotor | ✅ `LinkCheckerTests`; 👤 VoiceOver rotor |
| 19.2 | Link Report: file or folder, jump, Fix…, export | ✅ `testLinkReportListsProblemsAndJumpsToThem`, `testFixChangesOnlyTheDestination` |
| 19.3 | Paste images and files: folder, names, never overwrite, Undo keeps the file | ✅ `ImageInsertionTests`, `testPastingAnImageSavesItNextToTheDocument`, `testPastingAFileCopiesItInAndReusesIdenticalCopies` |
| 19.3 | Drag and drop from Finder and browsers | 👤 same code path as paste; dragging can't be automated reliably |
| 19.3 | Asking for write access to a single file's folder | 👤 needs a file opened outside any granted folder |
| 19.3 | Unused images in folder Link Reports | ✅ `LinkCheckerTests.listsImagesNoDocumentUses` |
| 19.4 | Tab / ⇧Tab / Return / ⌥Return; Format ▸ Table commands; Align Columns by display width | ✅ `MarkdownTableTests`, `testTableTabAddsRowsAndAlignColumnsIsOneUndo` |
| 19.16 | Settings: Files sidebar, ignored files, check links, image folder, pasted image format | ✅ Settings ▸ General and Editor |
| — | Changes on network drives (polled) and after sleep (recheck on activation) | ✅ in-place Terminal append: `testTerminalAppendWithoutUnsavedEditsIsAnnouncedAndUndoable`; 👤 a real network share |
| — | Acknowledgements crash (owner report) | ✅ `ViewerTests.testAcknowledgementsOpensAndReopens` |

Deviations from the spec, each with its reason, are in docs/DECISIONS.md: file-system events instead of a folder presenter, folder windows reopened from Open Recent rather than restored, files inside the folder linked in place and files from outside copied in, pipes in code spans splitting cells (as GFM does), Return on an empty last row ending a table.

## Menus and shortcuts

| Command | Shortcut | Where |
| --- | --- | --- |
| Find in Folder… | ⇧⌘F | Edit ▸ Find (folder windows) |
| Link Report | ⌥⌘L | Window |
| Show Ignored Files | — | View (folder windows) |
| Table ▸ Insert Table…, rows, columns, alignment, Align Columns | — | Format |

No shortcut is assigned twice: ✅ `ReleaseGateUITests.testNoShortcutClashesAndKeyControlsAreLabeled`.

## Performance (Apple M2 Max, Debug build)

Measured with other apps using about 2 CPU cores (Task Manager, Screen Sharing, Teams).

| Metric | Budget | Measured |
| --- | --- | --- |
| Folder scan, 2,000 files | 500 ms | 63 ms |
| Find in Folder, 2,000 files / 20 MB, rendered text | 200 ms | 15 ms |
| Find in Folder, same, source | 200 ms | 21 ms |
| Link check, 2,000 files / 20,000 links | 2 s | 1.4 s |
| Keystroke to screen, 1 MB file (spec §18.7) | 16 ms | p95 13.6–13.9 ms on quieter runs; 16.0–17.3 ms under heavy load, the same for the group 1 build in an A/B run |

## Accessibility (§19.17)

| Item | Status |
| --- | --- |
| Files sidebar is an outline; rows read name, "ignored", "edited" | ✅ labels |
| Search results read "file, line N: text"; Link Report rows are table cells | ✅ labels |
| Link underlines use patterns (dotted, dashed, dash-dot), not only color; tooltip; "Link Problems" rotor | ✅ implementation; 👤 VoiceOver |
| Table navigation announces "Header, column 2" / "Row 3, column 2" | ✅ implementation (when VoiceOver is on); 👤 VoiceOver |

### VoiceOver checklist (👤, about 5 minutes)

1. Open a folder, turn on VoiceOver (⌘F5), move through the Files sidebar: names, folders and "edited" are read.
2. ⇧⌘F, search for a word, move through the results: each reads its file and line.
3. Open `Fixtures/folder/docs/links.md`, press ⇧⌘E, open the rotor (VO-U): a "Link Problems" rotor lists the three problems.
4. In a table, press Tab: VoiceOver says the row and column.

## Release gate

| Check | Status |
| --- | --- |
| Unit and integration tests | ✅ 140 passed |
| UI tests, full suite | ⏳ the last full run before the group 6 changes passed apart from one file-change test that passed on reruns; the final run is pending the owner's go-ahead |
| Byte fidelity: every new command changes exactly the text it names | ✅ table, replace, Fix and paste tests compare exact bytes |
| No network requests; no writes outside user-granted folders | ✅ by design (web links never fetched; writes only to the folder window's folder, the document's folder after asking, or the app container) |
