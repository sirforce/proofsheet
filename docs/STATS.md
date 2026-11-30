# Project stats

Generated 2026-11-29 by `scripts/project-stats.py` (first-party code only; vendored assets listed separately).

## At a glance

| | |
| --- | --- |
| First-party code (non-blank lines, excl. docs/config) | **13,394** |
| Swift | 11,544 lines in 78 files |
| Automated test cases (unit + integration, executed) | **203** (106 test functions, 8 parameterized → 105 cases) |
| UI tests (XCUITest, real app) | **33** |
| GitHub parity | **99.5%** of 737 documents · headings 96.7% |
| Markdown fixtures | 743 (+ 1474 GitHub reference files) |
| Visual snapshot baselines | 64 (light + dark) |
| XSS payloads neutralized | 32 + 4 security fixtures + whole-corpus check |
| Mermaid diagram types verified | 22 |
| Save crash test (process killed mid-save) | 150 kills per run, 0 partial files |
| Library soak (10 min) | ~111,000 verified saves, ~886,000 edits, 0 corrupted |
| Keystroke to screen, 1 MB file with coloring | p95 14.3 ms (budget 16 ms, Debug build) |
| Languages recognized for highlighting | 1,358 names/aliases → 198 grammars |
| Emoji shortcodes | 1,913 Unicode + 23 GitHub-only |
| Third-party npm packages bundled (all license-tracked) | 132 |
| Development commits (published as one) · phases · documented decisions | 15 · 7 · 64 |
| App bundle · DMG | 31.6 MB · 13.0 MB |

## Lines of code

| Area | Files | Non-blank lines | Total lines |
| --- | ---: | ---: | ---: |
| Viewer app (Swift) | 20 | 3,506 | 3,885 |
| Quick Look extensions (Swift) | 2 | 324 | 352 |
| RenderKit framework (Swift) | 31 | 4,751 | 5,240 |
| Page runtime (JavaScript) | 1 | 695 | 751 |
| Page styles (CSS) | 1 | 164 | 188 |
| Unit & integration tests (Swift) | 20 | 2,046 | 2,235 |
| UI tests (Swift) | 5 | 917 | 994 |
| Build & tooling scripts | 12 | 991 | 1,067 |
| Project & config (yml, xcconfig, plist, entitlements) | 10 | 517 | 531 |
| Documentation (Markdown) | 14 | 1,123 | 1,485 |

## Fixtures

| Group | Files |
| --- | ---: |
| encoding | 5 |
| features | 26 |
| mermaid | 23 |
| perf | 2 |
| quicklook | 1 |
| readmes | 7 |
| security | 4 |
| showcase | 1 |
| spec | 670 |
| viewer | 4 |

## Vendored components (third party, pinned)

| Component | Files | Size |
| --- | ---: | ---: |
| entities | 2 | 0.0 MB |
| gemoji | 3 | 0.0 MB |
| github-markdown-css | 3 | 0.0 MB |
| linguist | 3 | 0.0 MB |
| mathjax | 67 | 1.8 MB |
| mathjax-fonts | 42 | 11.0 MB |
| mermaid | 107 | 5.4 MB |
| octicons | 2 | 0.0 MB |
| shiki | 319 | 8.0 MB |

## Performance (Apple M2 Max, macOS 27.2, Release)

| Metric | Result | Budget |
| --- | --- | --- |
| Quick Look, 50 KB README, content visible | 164–183 ms warm | 250 ms |
| Quick Look, 5 Mermaid diagrams, fully rendered | 435–544 ms | 800 ms |
| Thumbnail | 28–350 ms warm | 500 ms |
| Render 1 MB of Markdown | ~210 ms | 1.5 s |
| Export a document as PDF (with bookmarks) | ~340 ms | — |
| Edit mode: keystroke to screen, 1 MB file, syntax coloring (Debug) | p95 14.3 ms, max 33 ms | 16 ms |
| Edit mode: preview refresh, typical README (Debug) | 41 ms | 300 ms |
