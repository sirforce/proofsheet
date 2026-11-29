# Project stats

Generated 2026-11-29 by `scripts/project-stats.py` (first-party code only; vendored assets listed separately).

## At a glance

| | |
| --- | --- |
| First-party code (non-blank lines, excl. docs/config) | **8,733** |
| Swift | 7,010 lines in 52 files |
| Automated test cases (unit + integration, executed) | **149** (58 test functions, 7 parameterized → 98 cases) |
| UI tests (XCUITest, real app) | **14** |
| GitHub parity | **99.5%** of 737 documents · headings 96.7% |
| Markdown fixtures | 743 (+ 1474 GitHub reference files) |
| Visual snapshot baselines | 64 (light + dark) |
| XSS payloads neutralized | 32 + 4 security fixtures + whole-corpus check |
| Mermaid diagram types verified | 22 |
| Languages recognized for highlighting | 1,358 names/aliases → 198 grammars |
| Emoji shortcodes | 1,913 Unicode + 23 GitHub-only |
| Third-party npm packages bundled (all license-tracked) | 132 |
| Development commits (published as one) · phases · documented decisions | 46 · 6 · 54 |
| App bundle · DMG | 31.6 MB · 13.0 MB |

## Lines of code

| Area | Files | Non-blank lines | Total lines |
| --- | ---: | ---: | ---: |
| Viewer app (Swift) | 12 | 1,826 | 2,054 |
| Quick Look extensions (Swift) | 2 | 324 | 352 |
| RenderKit framework (Swift) | 23 | 3,187 | 3,543 |
| Page runtime (JavaScript) | 1 | 575 | 624 |
| Page styles (CSS) | 1 | 164 | 188 |
| Unit & integration tests (Swift) | 12 | 1,238 | 1,349 |
| UI tests (Swift) | 3 | 435 | 477 |
| Build & tooling scripts | 12 | 984 | 1,060 |
| Project & config (yml, xcconfig, plist, entitlements) | 10 | 485 | 498 |
| Documentation (Markdown) | 14 | 1,016 | 1,348 |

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
