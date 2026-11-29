# Acceptance checklist (spec §14) — status after phase 6

✅ verified (automated test or direct measurement) · 👤 needs a person at the keyboard · ⚠️ partial / caveat

## Automated
| Check | Status | Evidence |
| --- | --- | --- |
| GitHub parity ≥ 95% | ✅ 99.5% (733/737); headings 96.7% | `ParityTests`, docs/PARITY.md |
| Sanitizer XSS corpus — zero execution | ✅ | `SanitizerTests`, `WebPageTests.documentCannotRunScript` |
| Mermaid, all diagram types, light/dark snapshots | ✅ 64/64 | `SnapshotTests`, `DiagramMathTests` |
| Math renders offline, assistive MathML | ✅ | `DiagramMathTests` |
| Print: page count, outline, no clipped images/diagrams, headings never end a page | ✅ | `PrintTests` |
| Margins reflow and are honored; scaling; headers/footers toggle | ✅ | `PrintTests` |
| Print preview follows margin and option changes; output equals preview | ✅ | `PrintUITests.testPrintPreviewFollowsMargins`, `PrintTests.panel*` |
| Body, header and footer inside the printer's printable area | ✅ | `PrintTests.printedPagesStayInsideMarginsAndPrintableArea` |
| Export as PDF: selectable text, vector diagrams, bookmarks, metadata, links | ✅ | `PrintTests`, `PrintUITests.testExportAsPDF` |
| Print sheet opens with preview and Proofsheet options | ✅ | `PrintUITests` |
| Print Section… prints only the section | ✅ | `PrintUITests.testPrintSectionFromSidebar` |
| Viewer: open, TOC, zoom, find, Show Source, links, live reload, Settings, appearance | ✅ | `ViewerTests`, `ViewerLifecycleTests` |
| Quick Look budgets (M2 Max): 50 KB content ≤ 250 ms; 5 diagrams ≤ 800 ms; thumbnail ≤ 500 ms | ✅ warm / ⚠️ cold first run | docs/DECISIONS.md (phase 3–4) |
| 1 MB render | ✅ ~0.21 s | `RendererTests` |

## Manual (macOS 27)
| Check | Status |
| --- | --- |
| Space on a `.md` file in Finder shows the rendered preview, light and dark | ✅ owner confirmed (light/dark via the preview's right-click ▸ Appearance) |
| Column-view preview pane and Get Info show the preview | 👤 |
| Finder icon/gallery view thumbnails | ✅ `QLThumbnailGenerator` checks; 👤 visual in Finder |
| Mermaid flowchart/sequence/gantt/class in Quick Look, viewer, print and PDF | ✅ automated for viewer/print/PDF; 👤 Quick Look visual |
| Side-by-side with github.com for 10 real READMEs | ⚠️ 7 READMEs pass HTML parity; 👤 visual comparison |
| "Open with Proofsheet" from Quick Look opens the viewer | ✅ (Proofsheet is the owner's default app) |
| Print all, page range 2–3, selection, Print Section… match the preview | ✅ all/section/selection paths automated; 👤 a real printer run |
| Scale 50% and 150% affect printer and PDF output | ✅ 50% automated; 👤 150% on paper |
| VoiceOver reads headings, tables and diagram labels | ⚠️ semantics verified in code/tests; 👤 VoiceOver pass |
| Five people unfamiliar with the project assume it is built into macOS | 👤 |
| Runs correctly on macOS 26 with Tahoe's look | 👤 no macOS 26 machine available |
