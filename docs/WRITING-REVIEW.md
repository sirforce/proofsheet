# Writing help review (phase 9 release gate)

Phase 9 (spec §19.5–19.9) checked against the spec. ✅ = verified (automated where a test is named); 👤 = needs a person.

## Spec coverage

| Spec | Feature | Status |
| --- | --- | --- |
| 19.5 | Contents follows the cursor while editing | ✅ implementation (120 ms after the cursor settles) |
| 19.5 | Move Section Up/Down (⌃⌘↑/↓): one Undo, bytes and final-newline state kept | ✅ `MarkdownSectionsTests`, `EditorUITests.testMoveSectionUpIsOneUndoAndKeepsTheFinalNewlineState` |
| 19.5 | Drag a heading in Contents (Edit mode) | ✅ same code path as the menu command (`MarkdownSections.steps`); 👤 drag by hand |
| 19.5 | Fold Section (⌥⌘←/→, gutter chevrons): display only; Find/selection opens a fold | ✅ `testFoldingIsDisplayOnly` (saves with a fold, compares bytes); 👤 the gutter by mouse |
| 19.6 | Properties (⌥⌘P): scalars and lists edited in place, styles kept; read-only rows; add | ✅ `FrontMatterPropertiesTests`, `testPropertiesEditOnlyTheValue` |
| 19.7 | Word count, characters, code lines, reading time; selection; Document Info | ✅ `WordCountTests`, `testWordCountCountsProseAndTheSelection` |
| 19.8 | Link completion: anchors, files, another file's anchors, images; nothing inserted until chosen | ✅ `LinkCompletionTests`, `FolderUITests.testTypingALinkOffersAnchorsAndFiles` |
| 19.9 | Lint: 16 rules, config files, underlines, Issues ▸ Style, Fix per issue | ✅ `MarkdownLintTests`, `MarkdownlintFixtureTests` (markdownlint parity), `FolderUITests.testStyleIssuesListAndFix` |

## Menus and shortcuts

| Command | Shortcut |
| --- | --- |
| Format ▸ Section ▸ Move Section Up / Down | ⌃⌘↑ / ⌃⌘↓ |
| Format ▸ Section ▸ Fold / Unfold Section, Unfold All | ⌥⌘← / ⌥⌘→ |
| View ▸ Show Properties | ⌥⌘P |
| View ▸ Show Word Count | — |
| Window ▸ Issues (was Link Report) | ⌥⌘L |

No shortcut is assigned twice: ✅ `ReleaseGateUITests.testNoShortcutClashesAndKeyControlsAreLabeled`.

## markdownlint parity

Proofsheet's 16 rules on markdownlint v0.42.2's own test documents (389 compared, 48 skipped for inline enable/disable comments or unsupported options): **89% overall, 93% on the rules on by default**. Details and remaining differences: `build/lint-parity-report.md` after `MarkdownlintFixtureTests`; decisions in docs/DECISIONS.md.

## Performance (Apple M2 Max, Debug build)

| Metric | Budget | Measured |
| --- | --- | --- |
| Keystroke to screen, 1 MB file, coloring + link check + lint | 16 ms | p95 13.6 ms |
| Preview refresh, typical README | 300 ms | 44 ms |

## Accessibility

| Item | Status |
| --- | --- |
| Lint underlines: dotted grey, under link underlines (patterns, not only color); tooltip; "Style Issues" rotor | ✅ implementation; 👤 VoiceOver |
| Properties panel: fields labeled by key; read-only rows say "edit in source" | ✅ labels |
| Fold gutter: labeled; folding also from the keyboard (⌥⌘←/→) | ✅ |

## Release gate

| Check | Status |
| --- | --- |
| Unit and integration tests | ✅ 158 passed |
| UI tests, full suite | ✅ 60 passed, 0 failed, 7 on-demand skipped |
| Byte fidelity: every new command changes exactly the text it names | ✅ section moves, property edits, lint fixes, link completion and folding are checked byte for byte |
