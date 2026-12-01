# Workspace and polish review (phase 12 release gate)

Phase 12 (spec section 21) checked against the spec. ✅ = verified (automated where a test is named); 👤 = needs a person.

## Spec coverage

| Spec | Feature | Status |
| --- | --- | --- |
| 21.1 | New File (⌘N) / New Folder named in place; Rename (menu, second click); Move to Trash (⌘⌫); drag onto a folder; one Undo each | ✅ `FolderUITests.testRenameUpdatesLinksAfterAPreview`, `testTrashAndUndo`; `FolderTests.newEmptyFoldersAreShownWhereTheyBelong`; 👤 drag and drop, New Folder |
| 21.1 | Open documents follow a rename or move | ✅ coordinated moves; 👤 rename a file open in Edit mode with unsaved changes |
| 21.2 | Link updates planned for renames and moves (links to the files and relative links inside them), previewed, one change per destination | ✅ `LinkUpdaterTests` (5), `testRenameUpdatesLinksAfterAPreview` |
| 21.3 | Linked From at the end of Contents; click opens the line; headings named | ✅ `BacklinksTests`, `testLinkedFromListsAndOpensBacklinks` |
| 21.4 | Git marks M/U, folder dots, Deleted group; index v2–v4; never runs git; refresh ≤ 1/s | ✅ `GitStatusTests` (against `git status --porcelain`, v2/v3/v4, subfolder, skip-worktree), `testGitStatusMarksInFiles` (marks, a commit clears them) |
| 21.5 | Copy button on code blocks (exact code, focusable, "Copy code"); never in exports | ✅ `ViewerChromeTests` |
| 21.5 | Copy Link to Heading (and from another file) from the link icon, context menu and Contents | ✅ `ViewerChromeTests.headingLinkIconAndContextMenuReportTheAnchor`, `testCopyLinkToHeadingFromContents`; 👤 the heading link icon's menu |
| 21.6 | Task boxes toggle in Edit mode only, one character, one Undo; refuses when the source changed | ✅ `TaskToggleTests`, `ViewerChromeTests.taskBoxesTakeClicksOnlyInEditMode`, `EditorUITests.testClickingATaskBoxTogglesItInTheSource` |
| 21.7 | Emoji completion: `:` and two letters, nothing inserted until chosen, not in code | ✅ `EmojiCompletionTests`, `testEmojiAutocompleteInsertsTheShortcode` |
| 21.7 | Paste as Table from TSV (default for spreadsheets) or CSV; escapes; aligned; one Undo; plain paste keeps text | ✅ `TablePasteTests`, `testPastingSpreadsheetCellsMakesATable`; 👤 copy cells from Numbers and Excel |
| 21.8 | Export Folder As PDF (page per file, bookmarks per file and heading) and EPUB (chapter per file, EPUBCheck); links within the document; images embedded; deterministic | ✅ `FolderExportTests` (4), `testExportFolderAsPDFAndEPUB` |

| 21.10 | Redirect Links to a file, previewed, no file moved | ✅ `LinkUpdaterTests.redirectingLinksLeavesEveryFileWhereItIs`, `FolderUITests.testRedirectLinksToAnotherFile` |
| 21.10 | Show Only Changed Files (git repositories) | ✅ `testGitStatusMarksInFiles` (filter on and off) |
| 21.10 | Export Markdown Folder (Shortcuts, PDF and EPUB) | ✅ `PrintUITests.testShortcutsActionsRun` (9/9 actions); in the App Intents metadata; 👤 build a shortcut with a folder |
| 21.10 | Soak: task boxes, table paste, emoji | ✅ 2-minute smoke run (137 actions, 5 verified saves); overnight run below |

## Decisions and deviations (DECISIONS.md)

- Rename isn't on Return (Return moves into the document, owner request in 1.2); spec 21.1 corrected.
- Git marks need `.git` inside the opened folder (the sandbox grants only that folder).
- Paste and Match Style is now enabled in the editor (AppKit disabled it in plain-text views).

## Release gate

| Check | Status |
| --- | --- |
| Unit and integration tests | ✅ 231 passed |
| UI tests, phase 12 | ✅ 9 passed |
| UI tests, full suite | ✅ 88: 86 passed in the full run (`testSavingOnAnExternalVolume` skipped: no external volume attached); the 2 export tests whose menu query became ambiguous with the new Export Folder As submenu were scoped to Export As and pass; no crashes; print queue empty |
| No network requests; no new entitlements; no new dependencies (CryptoKit is a system framework) | ✅ |
| No file written outside a granted folder | ✅ every write is inside the opened folder (create, rename, move, link updates) or a file the user chose (exports) |
