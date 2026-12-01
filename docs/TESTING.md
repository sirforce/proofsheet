# Testing

Proofsheet is tested at four levels; all run from the command line (`xcodebuild test`).

| Level | What | Where |
| --- | --- | --- |
| **GitHub parity** | Every fixture rendered by GitHub's `POST /markdown` API and by Proofsheet; normalized HTML must match. 737 documents (670 GFM spec examples, feature, security, Mermaid, encoding fixtures and 7 real READMEs) + heading anchors. | `ParityTests`, `Fixtures/`, `Fixtures/Reference/`, [PARITY.md](PARITY.md) |
| **Unit & integration** | HTML5 parser, entities, sanitizer (32 XSS payloads + whole corpus), renderer determinism, encodings, front matter, document loader, find/scroll host APIs, Mermaid (22 types) and MathJax in a real WKWebView, printing and PDF (margins reflow, scaling, headers/footers, bookmarks, links, nothing clipped, headings never end a page; the print panel's own operation honors margin, paper and option changes; body, header and footer stay inside each printer's printable area). | `Tests/MarkdownRenderKitTests` |
| **Visual snapshots** | 32 fixtures rendered light and dark through the production web view, compared with reviewed baselines (0.5% tolerance). | `SnapshotTests`, `Tests/Snapshots/` |
| **Folders, links, tables (1.2)** | `.gitignore` matching compared with `git ls-files` on a generated folder; folder scanning; rendered-text extraction and Find/Replace in Folder; the link checker on a folder covering every case in spec §19.2; image naming and never-overwrite placement; table detection, byte-exact row rebuilding, cell movement, every Format ▸ Table command, display widths. Budgets on 2,000 generated files: scan 500 ms, search 200 ms, link check 2 s. | `FolderTests`, `FolderSearchTests`, `LinkCheckerTests`, `ImageInsertionTests`, `MarkdownTableTests` |
| **Writing help (1.2)** | Sections and moving them byte for byte; front matter properties in every quoting and list style; word counts against `NLTokenizer`; link completion; 16 lint rules and their fixes, plus **markdownlint parity**: Proofsheet's rules on markdownlint v0.42.2's own 437 test documents (89% overall, 93% on default rules; `build/lint-parity-report.md`). | `MarkdownSectionsTests`, `FrontMatterPropertiesTests`, `WordCountTests`, `LinkCompletionTests`, `MarkdownLintTests`, `MarkdownlintFixtureTests` |
| **Navigation and polish (1.2)** | The finer source map (list items, table rows, quoted blocks) with HTML unchanged; Open Quickly's prefix and chip parsing, fuzzy matching and ranking, headings and anchors from the folder index, and its budget (50 ms per keystroke on 2,000 files, optimized); include/exclude globs; the back/forward history model (merging, limits, multi-step jumps). | `ClickToTypeTests`, `QuickOpenTests`, `FolderSearchTests`, `NavigationHistoryTests` |
| **UI (XCUITest)** | The real app: open, table of contents, zoom, find, Show Source, links, live reload, Settings, appearance, print sheet with margins, the print preview following margin changes (measured in the real panel), Print Section, Export as PDF. Edit mode, saving, external changes (including `git checkout` and Terminal appends), performance. Folder windows, Find and Replace in Folder with Revert, the Link Report and Fix, pasting images and files, table editing, Acknowledgements. Moving and folding sections, Properties, word count, link completion, the Issues window's Style tab. Closing the editor (Save / Don't Save / Cancel), the Autosave switch, recovery after the app is killed, the cursor marker, the find bar, the Search pane (filters, inline previews, Replace This Match), Open Quickly in folder and single-file windows, back and forward across files, within a file and to the edit position. | `UITests/` |

Screenshots for the README are generated on demand from the same tests:

```sh
TEST_RUNNER_PROOFSHEET_SCREENSHOTS=1 xcodebuild … -scheme Proofsheet test -only-testing:ProofsheetUITests/MarketingScreenshots
TEST_RUNNER_PROOFSHEET_SCREENSHOTS=1 xcodebuild … -scheme MarkdownRenderKit test -only-testing:MarkdownRenderKitTests/MarketingArtifactsTests
```

UI tests drive the app on screen. In UI-testing mode the app uses an isolated settings store and forces every print job to a file, so tests can never change your preferences or reach a printer.

See [STATS.md](STATS.md) for current counts.
