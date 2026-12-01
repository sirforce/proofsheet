# Project stats

Generated 2026-11-30 by `scripts/project-stats.py` (first-party code only; vendored assets listed separately).

## At a glance

| | |
| --- | --- |
| First-party code (non-blank lines, excl. docs/config) | **27,058** |
| Swift | 24,900 lines in 139 files |
| Automated test cases (unit + integration, executed) | **280** (183 test functions, 8 parameterized → 105 cases) |
| UI tests (XCUITest, real app) | **76** |
| GitHub parity | **99.5%** of 737 documents · headings 96.7% |
| Markdown fixtures | 761 (+ 1474 GitHub reference files, 437 markdownlint test documents) |
| Visual snapshot baselines | 64 (light + dark) |
| XSS payloads neutralized | 32 + 4 security fixtures + whole-corpus check |
| Mermaid diagram types verified | 22 |
| Save crash test (process killed mid-save) | 150 kills per run, 0 partial files |
| Library soak (10 min) | ~111,000 verified saves, ~886,000 edits, 0 corrupted |
| Overnight UI soak (8 h, real app) | 101,518 actions, 4,054 saves verified byte for byte, 0 failures; 480 bytes leaked (TextKit) |
| Folders (2,000 files): scan · Find in Folder · link check | 63 ms · 15–21 ms · 1.4 s (budgets 500 ms · 200 ms · 2 s) |
| Keystroke to screen, 1 MB file with coloring | p95 14.3 ms (budget 16 ms, Debug build) |
| Open Quickly (2,000 files): worst keystroke | ~3 ms optimized (budget 50 ms) |
| Languages recognized for highlighting | 1,358 names/aliases → 198 grammars |
| Emoji shortcodes | 1,913 Unicode + 23 GitHub-only |
| Third-party npm packages bundled (all license-tracked) | 132 |
| Commits · phases · documented decisions | 63 · 10 (1–9, 9b) · 85 |
| App bundle · DMG | 33.9 MB · 13.8 MB |

## Lines of code

| Area | Files | Non-blank lines | Total lines |
| --- | ---: | ---: | ---: |
| Viewer app (Swift) | 35 | 9,261 | 10,248 |
| Quick Look extensions (Swift) | 2 | 324 | 352 |
| RenderKit framework (Swift) | 55 | 9,449 | 10,322 |
| Page runtime (JavaScript) | 1 | 920 | 984 |
| Page styles (CSS) | 1 | 176 | 201 |
| Unit & integration tests (Swift) | 39 | 3,708 | 4,038 |
| UI tests (Swift) | 8 | 2,158 | 2,347 |
| Build & tooling scripts | 15 | 1,062 | 1,138 |
| Project & config (yml, xcconfig, plist, entitlements) | 10 | 529 | 543 |
| Documentation (Markdown) | 20 | 1,980 | 2,587 |

## Fixtures

| Group | Files |
| --- | ---: |
| encoding | 5 |
| export | 1 |
| features | 26 |
| folder | 8 |
| marketing-folder | 8 |
| mermaid | 23 |
| perf | 2 |
| quicklook | 1 |
| readmes | 7 |
| security | 4 |
| showcase | 1 |
| spec | 670 |
| viewer | 5 |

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
