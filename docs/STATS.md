# Project stats

Generated 2026-12-01 by `scripts/project-stats.py` (first-party code only; vendored assets listed separately).

## At a glance

| | |
| --- | --- |
| First-party code (non-blank lines, excl. docs/config) | **30,989** |
| Swift | 28,702 lines in 167 files |
| Automated test cases (unit + integration, executed) | **327** (228 test functions, 9 parameterized → 108 cases) |
| UI tests (XCUITest, real app) | **88** |
| GitHub parity | **99.5%** of 737 documents · headings 96.7% |
| Markdown fixtures | 764 (+ 1474 GitHub reference files, 437 markdownlint test documents) |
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
| Commits · phases · documented decisions | 87 · 13 (1–12, 9b) · 89 |
| App bundle · DMG | 34.5 MB · 15.5 MB |

## Lines of code

| Area | Files | Non-blank lines | Total lines |
| --- | ---: | ---: | ---: |
| Viewer app (Swift) | 39 | 10,766 | 11,900 |
| Quick Look extensions (Swift) | 2 | 324 | 352 |
| RenderKit framework (Swift) | 67 | 10,788 | 11,753 |
| Page runtime (JavaScript) | 1 | 1,015 | 1,086 |
| Page styles (CSS) | 1 | 210 | 239 |
| Unit & integration tests (Swift) | 51 | 4,416 | 4,813 |
| UI tests (Swift) | 8 | 2,408 | 2,617 |
| Build & tooling scripts | 15 | 1,062 | 1,138 |
| Project & config (yml, xcconfig, plist, entitlements) | 10 | 569 | 583 |
| Documentation (Markdown) | 22 | 2,139 | 2,799 |

## Fixtures

| Group | Files |
| --- | ---: |
| encoding | 5 |
| export | 4 |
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
