# HIG review (spec §9) — phase 5

Checked on macOS 27.2.1 (Apple silicon) against the viewer, Settings and Quick Look. ✅ done · ⚠️ partial / caveat · ⏳ later phase.

## Golden Gate visual language
| Item | Status | Notes |
| --- | --- | --- |
| Unified toolbar, Liquid Glass, sidebar to the window edge | ✅ | Standard `NSToolbar` (`.unified`) + `NSSplitViewController` sidebar item; no custom chrome, blur or glass. Verified in UI-test screenshots. |
| Respects transparency, Reduce Transparency, Increase Contrast, accent color | ✅ / ⚠️ | System controls follow automatically. The page reads `prefers-reduced-motion`; GitHub's high-contrast CSS themes are not yet switched in for Increase Contrast (Shiki high-contrast themes are bundled). |
| macOS 26 fallback | ⚠️ | Same standard APIs; not yet run on a macOS 26 machine. |

## Rules
| Item | Status | Notes |
| --- | --- | --- |
| Typography: SF Pro / SF Mono | ✅ | System fonts in UI; `-apple-system` / `ui-monospace` on the page. |
| Icons: SF Symbols only in UI | ✅ | Toolbar, banner, Settings tabs. App icon is the supplied original art. |
| Color: semantic colors; no seam between web view and window | ✅ | `textBackgroundColor` behind and under the page; CSS uses the system text background. |
| Menus: complete standard menu bar, standard order and shortcuts | ✅ | App, File, Edit (Copy, Select All, Find submenu, Speech), View, Window, Help. Writing Tools/AutoFill appear only where AppKit adds them (not in a read-only viewer). |
| Context menu trimmed (Copy, Look Up, Translate, Search With, Share, Services) | ✅ | `DocumentWebView.willOpenMenu`; no Reload, Back, Inspect Element. Adds "Open in <Editor>". |
| No web tells | ✅ / ⚠️ | No focus ring on the web view, overlay scrollers, Safari-like link hover status, no spinners. Text cursor only over text. Pinch is page zoom, not bitmap zoom. Caveat: first paint of a very large document briefly shows the empty window background (no spinner, as specified). |
| Windows: 900 × 1000 pt, centered first, cascade, Stage Manager/Split View/tiling | ✅ | Per-document frame autosave; tabbing follows "Prefer tabs". |
| Settings window with toolbar tabs | ✅ / ⚠️ | `NSTabViewController` (`.toolbar` style) hosting SwiftUI forms. Deviation: not a SwiftUI `Settings` scene, because the app uses the AppKit `NSDocument` lifecycle; it looks and behaves the same. |
| Help menu search | ✅ | System Help search over menus; "Proofsheet Help" opens the README (no Help Book in v1, allowed by the spec). |

## Accessibility (spot checks; full pass in phase 6)
| Item | Status | Notes |
| --- | --- | --- |
| VoiceOver: web area semantics, TOC outline labeled | ✅ | Sidebar outline "Table of Contents"; diagrams `role="img"` with labels; math has assistive MathML. |
| Keyboard: every command reachable | ✅ | Menus cover all toolbar actions; find works from the search field (⌘G/⇧⌘G/⌘E forwarded). |
| Reduce Motion | ✅ | TOC and anchor jumps scroll without animation when set. |

## Appearance (owner request)
| Item | Status | Notes |
| --- | --- | --- |
| Auto / Light / Dark, remembered, viewer and Quick Look | ✅ | Toolbar menu, View menu, right-click menu (incl. Quick Look), Settings. Applies to the document area; chrome follows the system (Books/Mail pattern). |

## Found and fixed during review
- Find highlight: the current match could paint under the other matches (explicit highlight priority).
- ⌘G/⇧⌘G/⌘E were swallowed while the search field had focus (custom field editor forwards them).
- Split-view autosave overrode "Show sidebar in new windows" (removed; window state restoration covers relaunch).
