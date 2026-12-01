# Mac integration review (phase 11 release gate)

Phase 11 (spec §19.13–19.15) checked against the spec. ✅ = verified (automated where a test is named); 👤 = needs a person.

## Spec coverage

| Spec | Feature | Status |
| --- | --- | --- |
| 19.13 | Spike: third-party Spotlight importer on macOS 27 | ✅ done: registered but never called, also notarized (DECISIONS.md) |
| 19.13 | Owner decision: index from the app (Core Spotlight) | ✅ `FolderUITests.testOpenedFolderIsSearchableInSpotlight` (a real query finds the README by title) |
| 19.13 | Title, headings, keywords, authors, description, text, words | ✅ `SpotlightTests` |
| 19.13 | ≤ 20 ms per typical README, no rendering | ✅ about 1 ms (Debug) |
| 19.13 | Only new or changed files; deleted files removed; off switch and Remove from Spotlight | ✅ implementation (modification dates remembered; folder index reports removals); 👤 search in Spotlight and open a result |
| 19.14 | App Intents: Convert to PDF/HTML/Word/EPUB, Get Headings, Get Front Matter, Check Links, Count Words | ✅ `MarkdownConverterTests`, `PrintUITests.testShortcutsActionsRun` (all 8 `perform()` succeed); all 8 in the App Intents metadata; 👤 build a shortcut in Shortcuts |
| 19.14 | Spike: Finder Quick Actions through App Intents | ✅ done: no such API on macOS 27; Services instead (DECISIONS.md) |
| 19.14 | Finder: Convert to PDF / HTML with Proofsheet | ✅ registered (`pbs -dump_pboard`); 👤 right-click a file in Finder |
| 19.14 | No window, no network, outputs returned (not written beside the input) | ✅ by construction; services ask where to save |
| 19.15 | Compare With… other file, Versions, last commit (HEAD) | ✅ `FolderUITests.testCompareWithLastCommit` |
| 19.15 | Rendered comparison, tinted blocks, linked scrolling | ✅ `BlockDiffTests`, `testCompareWithLastCommit` (rendered tints) |
| 19.15 | In-house git reader: .git/gitdir, HEAD, loose/packed refs, tree walk, loose objects, packs with OFS/REF deltas | ✅ `GitReaderTests` (every object vs `git cat-file`; this repository too) |
| 19.15 | Never runs git, never writes in .git; unsupported cases with a reason | ✅ read-only by construction; `unsupportedCasesHaveReasons` |
| 19.15 | Single file: repository access asked once | ✅ implementation ("Last Commit (HEAD)…" asks for the top folder, keeps a bookmark); 👤 in a single-file window |

## Decisions and deviations (DECISIONS.md)

- Spotlight is indexed from the app (Core Spotlight), not by an import extension; it covers folders and files Proofsheet has opened.
- Finder Quick Actions are Services; they ask where to save.
- Get Front Matter returns JSON text (no dictionary output in App Intents).

## Release gate

| Check | Status |
| --- | --- |
| Unit and integration tests | ✅ 202 passed (296 cases) |
| UI tests, full suite | ✅ 79 passed, 0 failed; keystroke p95 12.5 ms; preview refresh 49 ms; no crashes; print queue empty |
| No network requests; no new entitlements; no new dependencies | ✅ (git is used only by tests) |
