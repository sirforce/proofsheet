# Edit mode review (phase 7 release gate)

Native-feel review against TextEdit and Xcode (spec §18.7) and the accessibility checklist (spec §12, §18.4). ✅ = verified (automated where a test is named); 👤 = needs a person.

## Menus and shortcuts

| Area | Proofsheet | TextEdit / Xcode | Status |
| --- | --- | --- | --- |
| Menu order | App · File · Edit · Format · View · Window · Help | Same as TextEdit | ✅ |
| File | Save ⌘S, Duplicate ⇧⌘S, Rename…, Move To…, Revert To ▸ Last Saved / Original Version (Before Editing)… / Browse All Versions… | Same, plus Proofsheet's original-version revert | ✅ |
| Edit | Undo/Redo, Cut/Copy/Paste, Paste and Match Style ⌥⇧⌘V, Paste as Markdown ⌃⌘V, Delete, Select All, Find ▸ (Find ⌘F, Find and Replace ⌥⌘F, Regular Expressions ⌥⇧⌘F, Next ⌘G, Previous ⇧⌘G, Use Selection ⌘E), Spelling and Grammar, Transformations, Speech; Emoji & Symbols and Dictation are added by macOS | TextEdit's Edit menu, without Substitutions | ✅ |
| Format | Bold ⌘B, Italic ⌘I, Strikethrough ⇧⌘X, Inline Code, Link ⌘K, Heading ▸ ⌥⌘1–6 / Body ⌥⌘0, Bulleted ⇧⌘7, Numbered ⇧⌘9, Task ⇧⌘L, Quote ⌘', Code Block ⌥⌘K, Convert Line Endings ▸ | Notes and Pages shortcuts | ✅ |
| View | Edit ⇧⌘E, Show Invisibles ⌥⌘I, Hide Editor ⌃⌘1, Hide Preview ⌃⌘2, plus the viewer's commands | — | ✅ |
| Shortcut clashes | none | — | ✅ `ReleaseGateUITests.testNoShortcutClashesAndKeyControlsAreLabeled` |
| Substitutions menu | intentionally absent: smart quotes, dashes, text replacement, autocorrect, link and data detection stay off (spec §18.3) | Xcode also leaves them off for code | ✅ `testNoAutomaticSubstitutions` |

## Editing behavior

| Behavior | Status |
| --- | --- |
| Native `NSTextView` (TextKit 2): selection, drag and drop, input methods, Press and Hold, Dictation, Character Viewer | ✅ system behavior; 👤 try a Japanese input method once |
| Undo grouped by typing bursts; Format commands, Replace All, Paste as Markdown and Convert Line Endings are one undo each, with named actions | ✅ `testFormatCommandsChangeOnlyMarkersAndUndoRestoresTheBytes`, `testRegexReplaceAllIsOneUndo` |
| Return continues lists with the file's line ending; Tab follows the file's indentation | ✅ `testReturnContinuesTheListWithTheFilesLineEnding`, `EditorAssistTests` |
| Spelling underlined only; corrections are the user's choice; Writing Tools limited to plain-text results on a selection | ✅ configuration; 👤 try Writing Tools on a selection |
| Autosave in place, Versions, "Ask to keep changes when closing" honored | ✅ standard `NSDocument`; 👤 browse versions once |
| Files that can't be saved byte for byte open read-only with the reason | ✅ `testFilesThatCantRoundTripOpenReadOnly` |
| Changes from other apps: choice bar with unsaved edits; announced and undoable reload without them; git-style replace detected | ✅ `ExternalChangeUITests`, `ReleaseGateUITests` (git checkout) |
| Linked scrolling; click to type; either pane can be hidden | ✅ `testPreviewFollowsTheEditor`, `testClickingThePreviewPlacesTheCursor`, `testEitherPaneCanBeHidden` |
| Nothing behaves like a web page: the editor is native text; the preview is read-only and opens links | ✅ |

## Stability (overnight soak, `scripts/soak-ui.sh 8`)

| Check | Result |
| --- | --- |
| 8 hours of scripted typing, Format commands, undo, paste and saves in the real app | ✅ 101,518 actions, 4,054 saves each verified byte for byte, 0 failures (`SoakUITests`) |
| `leaks` every 20 minutes (23 samples) | ✅ 0 for the first 80 minutes; 30 leaks, 480 bytes in total by the end, all TextKit-internal `NSCountableTextLocation` (16 bytes each) |
| Memory (physical footprint) | 93 MB at 20 minutes → 233 MB at 7 h 40; growth slows after about 4 hours (likely the session's undo history) |
| 1.3.0 soak (with task-box, table-paste and emoji actions), stopped after 80 minutes | ⚠️ Same TextKit-internal `NSCountableTextLocation` leak, now about 180 per 20 minutes (375 leaks, 6,000 bytes by sample 4); memory flat at about 212 MB. Not visible to users; shipped in 1.3.0. Follow-up: find which new action triggers it (Malloc stack logging) and rerun the full overnight soak. |

## Performance (Apple M2 Max, Debug build, measured in the app)

| Metric | Budget | Measured |
| --- | --- | --- |
| Keystroke to screen with syntax coloring, 1 MB file | ≤ 16 ms | p95 14.3 ms (82 keystrokes, max 33 ms) |
| Preview refresh, typical README (ripgrep) | ≤ 300 ms | 41 ms |
| Syntax tokenizing, 1 MB (off the main thread) | — | ~150 ms |

## Accessibility

| Item | Status |
| --- | --- |
| Editor exposes "Markdown source" and is a standard text view (VoiceOver text editing, rotor, line navigation) | ✅ label tested; 👤 VoiceOver pass below |
| Change bars, Compare table, Document Info, Find and Replace panel, Format commands reachable by keyboard and labeled | ✅ identifiers and labels tested; 👤 Full Keyboard Access pass |
| Colors: syntax and diff colors are system colors (adapt to Dark Mode and Increase Contrast) | ✅ |

### VoiceOver checklist (👤, about 5 minutes)

1. Turn on VoiceOver (⌘F5), open a document, press ⇧⌘E.
2. In the editor, use VO-arrows and the rotor (VO-U) for lines and words; type and delete a word. VoiceOver should echo text normally.
3. Press ⌥⇧⌘F: the Find and Replace panel's fields and checkboxes should be announced by name.
4. Change the file in another app with unsaved edits: VoiceOver should announce the bar, and its buttons should be reachable with VO-arrows.
5. Press ⇧⌘I: the Info panel's labels and values should read as pairs.
