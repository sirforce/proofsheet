# Proofsheet for Markdown

<img src="images/proofsheet-icon.png" alt="Proofsheet icon" width="96" align="right">

**Quick Look previews and a Preview-style viewer for Markdown on macOS** — rendered like github.com, fully offline. :rocket:

> [!TIP]
> Press <kbd>Space</kbd> on any Markdown file in Finder to see it rendered, diagrams and math included.

## Features

| Feature | Quick Look | Viewer | Print & PDF |
| :--- | :---: | :---: | :---: |
| GitHub-Flavored Markdown | ✓ | ✓ | ✓ |
| Mermaid diagrams | ✓ | ✓ | ✓ (vector) |
| Math (MathJax) | ✓ | ✓ | ✓ (vector) |
| Syntax highlighting | ✓ | ✓ | ✓ |
| Light / Dark / Auto | ✓ | ✓ | light or dark |

### Roadmap

- [x] GitHub-parity renderer (99.5% of 737 fixtures)
- [x] Quick Look preview and thumbnails
- [x] Viewer with table of contents, find and zoom
- [x] Printing with margins, PDF export with bookmarks
- [x] Native editor with live preview (1.1)

## How it works

```mermaid
flowchart LR
    MD[Markdown file] --> P[cmark-gfm parser]
    P --> S[HTML5 parser + GitHub sanitizer]
    S --> F[GitHub filters: alerts, tasks, emoji, math]
    F --> W[Hardened WKWebView]
    W --> QL[Quick Look]
    W --> V[Viewer]
    W --> PDF[Print & PDF]
```

```mermaid
sequenceDiagram
    participant Finder
    participant Extension as Quick Look extension
    participant Kit as RenderKit
    Finder->>Extension: preparePreviewOfFile
    Extension->>Kit: render (off the main thread)
    Kit-->>Extension: sanitized HTML
    Extension-->>Finder: content visible in under 250 ms
```

## Code

```swift
let document = MarkdownRenderer().render(markdown)
let page = PageTemplate.page(for: document, title: "README")
renderer.load(page: page, documentURL: fileURL)
```

```js
// Shiki highlights client-side with GitHub's light and dark themes
const { tokens } = highlighter.codeToTokens(code, { lang, themes, defaultColor: false })
```

## Math

The Gaussian integral $\int_{-\infty}^{\infty} e^{-x^2} dx = \sqrt{\pi}$ renders inline, and display math works too:

$$
f(x) = \sum_{n=0}^{\infty} \frac{f^{(n)}(a)}{n!} (x-a)^n
$$

> [!NOTE]
> Everything renders offline: no CDN, no tracking, no network access except remote images you allow.

> [!WARNING]
> Document HTML is sanitized with GitHub's allowlist and can never run script.

Made with care for macOS 27.[^1]

[^1]: Personal project, provided as-is. See the LICENSE.
