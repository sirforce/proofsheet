# Testing

Proofsheet is tested at four levels; all run from the command line (`xcodebuild test`).

| Level | What | Where |
| --- | --- | --- |
| **GitHub parity** | Every fixture rendered by GitHub's `POST /markdown` API and by Proofsheet; normalized HTML must match. 737 documents (670 GFM spec examples, feature, security, Mermaid, encoding fixtures and 7 real READMEs) + heading anchors. | `ParityTests`, `Fixtures/`, `Fixtures/Reference/`, [PARITY.md](PARITY.md) |
| **Unit & integration** | HTML5 parser, entities, sanitizer (32 XSS payloads + whole corpus), renderer determinism, encodings, front matter, document loader, find/scroll host APIs, Mermaid (22 types) and MathJax in a real WKWebView, printing and PDF (margins reflow, scaling, headers/footers, bookmarks, links, nothing clipped, headings never end a page; the print panel's own operation honors margin, paper and option changes; body, header and footer stay inside each printer's printable area). | `Tests/MarkdownRenderKitTests` |
| **Visual snapshots** | 32 fixtures rendered light and dark through the production web view, compared with reviewed baselines (0.5% tolerance). | `SnapshotTests`, `Tests/Snapshots/` |
| **UI (XCUITest)** | The real app: open, table of contents, zoom, find, Show Source, links, live reload, Settings, appearance, print sheet with margins, the print preview following margin changes (measured in the real panel), Print Section, Export as PDF. | `UITests/` |

Screenshots for the README are generated on demand from the same tests:

```sh
TEST_RUNNER_PROOFSHEET_SCREENSHOTS=1 xcodebuild … -scheme Proofsheet test -only-testing:ProofsheetUITests/MarketingScreenshots
TEST_RUNNER_PROOFSHEET_SCREENSHOTS=1 xcodebuild … -scheme MarkdownRenderKit test -only-testing:MarkdownRenderKitTests/MarketingArtifactsTests
```

UI tests drive the app on screen. In UI-testing mode the app uses an isolated settings store and forces every print job to a file, so tests can never change your preferences or reach a printer.

See [STATS.md](STATS.md) for current counts.
