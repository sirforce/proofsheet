# Navigation and editing polish review (phase 9b release gate)

Phase 9b (spec §20) checked against the spec. ✅ = verified (automated where a test is named); 👤 = needs a person; ⏳ = waiting for the full UI run.

## Spec coverage

| Spec | Feature | Status |
| --- | --- | --- |
| 20.1 | Editor header: name, unsaved dot, status, Close Editor (✕, ⇧⌘E) with Save / Don't Save / Cancel | ✅ `EditorUITests.testClosingTheEditorAsksAboutUnsavedChanges` |
| 20.1 | Autosave setting, off by default; switch in the header with status | ✅ `testAutosaveSwitchSavesWhileTyping` |
| 20.1 | Recovery copy with Autosave off; Restore / Compare / Discard after a crash; the file is never written | ✅ `testUnsavedChangesAreRecoveredAfterACrash` (kills the app) |
| 20.2 | Cursor marker: innermost block (list item, table row, quoted paragraph), tint + margin bar, scrolls only when off screen, hidden in print | ✅ `ClickToTypeTests` (source details, page marking), `testPreviewMarksTheCursorsBlock` |
| 20.3 | Find bar: count, previous/next, Match Case · Whole Word · Regex, invalid pattern in red, Replace / Replace All (one Undo) | ✅ `testFindBarInTheEditor`, `testRegexReplaceAllIsOneUndo`, `ViewerTests.testFindCountsAndSteps` |
| 20.3 | Search pane: toggles, Rendered / Source, include / exclude, inline previews, Replace This Match, Dismiss, keyboard, summary, log with Revert | ✅ `FolderSearchTests.includeAndExcludePatterns`, `FolderUITests.testSearchPaneFiltersPreviewsAndReplacesOneMatch`, `testReplaceInFolderPreviewsWritesAndReverts` |
| 20.4 | Open Quickly: files, headings, text; chips, prefixes, `in:`, `:line`; ↩ / ⌥↩ / ⌘↩; recent places; Show all in Search | ✅ `QuickOpenTests`, `FolderUITests.testOpenQuicklyFindsFilesHeadingsAndLines`, `testBackAndForwardAcrossFiles` (recent places); 👤 ⌘↩ and Show all by hand |
| 20.4 | Single-file windows search the file's folder; access asked once, bookmark kept | ✅ `ViewerTests.testOpenQuicklyInASingleFileWindow` (folder readable in tests); 👤 the access sheet in a sandboxed install |
| 20.5 | History: file switches, jumps within a file, the edit position; merge; 100 places; deleted files skipped | ✅ `NavigationHistoryTests`, `testBackAndForwardAcrossFiles`, `testBackReturnsAfterAJumpWithinTheFile`, `EditorUITests.testBackReturnsToTheEditPosition` |
| 20.5 | ⌘[ ⌘], Go menu, Go to Line (⌘L), toolbar buttons with press-and-hold menus | ✅ same tests (toolbar Forward clicked); 👤 the press-and-hold menu |
| 20.5 | Mouse buttons and swipes | ✅ mouse buttons 4/5 and swipe events; two-finger scroll swipes not taken over (docs/DECISIONS.md); 👤 by hand |

## Menus and shortcuts

| Command | Shortcut |
| --- | --- |
| Go ▸ Back / Forward | ⌘[ / ⌘] |
| Go ▸ Open Quickly… | ⇧⌘O |
| Go ▸ Go to Line… | ⌘L |
| Edit ▸ Find ▸ Find… (find bar) / Find and Replace… | ⌘F / ⌥⌘F |
| Edit ▸ Find ▸ Find in Folder… (Search pane) | ⇧⌘F |
| View ▸ Edit / Close Editor | ⇧⌘E |
| View ▸ Show Cursor in Preview | — |

No shortcut assigned twice: ✅ `ReleaseGateUITests.testNoShortcutClashesAndKeyControlsAreLabeled` (now also checks the find bar's labeled Regex toggle).

## Performance (Apple M2 Max)

| Metric | Budget | Measured |
| --- | --- | --- |
| Open Quickly, worst keystroke, 2,000 files / 6,000 headings | 50 ms | ~3 ms optimized; 90–140 ms in the unoptimized Debug build (search runs off the main thread) |
| Keystroke to screen with the cursor marker on, 1 MB file | 16 ms | p95 12.4–13.4 ms; the build before the marker measured 11.6–14.6 ms under the same load, so the marker adds no measurable latency |

## Accessibility

| Item | Status |
| --- | --- |
| Find bar and Search pane: every toggle has a label and tooltip; the count is announced | ✅ labels; 👤 VoiceOver |
| Open Quickly: result count announced as it changes; rows read as kind, name, location | ✅ implementation; 👤 VoiceOver |
| Back / Forward: labeled segments; tooltips name the destination | ✅ |
| Cursor marker: tint plus a bar (not color alone); stronger in Increase Contrast; no animation with Reduce Motion | ✅ CSS |

## For the owner's testing round

- Drag a heading in Contents (Edit mode) to move its section.
- Click the fold chevrons in the gutter.
- VoiceOver: the Issues window, Open Quickly, the find bar, the Search pane.
- Open Quickly in a single-file window outside the home folder (the access sheet), press-and-hold on Back / Forward, mouse buttons and swipes.

## Release gate

| Check | Status |
| --- | --- |
| Unit and integration tests | ✅ 170 passed |
| UI tests, full suite | 69 of 71 passed on the full run. Two failed and were fixed: keystroke latency (a UI-testing hook counted lines across the whole file on every keystroke; never in shipping builds) and the shortcut/label check (still expected the old find panel). Both pass on rerun, with the whole release-gate suite; no crashes; print queue empty |
| Byte fidelity: Close Editor (Don't Save writes nothing), recovery (never writes the file), Replace This Match (one change, safe save, Revert) | ✅ checked byte for byte in the tests above |
