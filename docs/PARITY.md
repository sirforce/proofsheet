# GitHub parity

Measured by `ParityTests` (spec §14) against GitHub's `POST /markdown` API. References are in `Fixtures/Reference/` (fetched 2026-11-29 with `scripts/fetch-github-reference.sh`). A full report with diffs is written to `build/parity-report.md` on every test run; `scripts/parity-diff.sh <fixture>` shows one diff.

## How it is measured

GitHub's API has no mode that matches the repository file view exactly:

| Mode | Line breaks | Heading anchors | Task lists, alerts, math |
| --- | --- | --- | --- |
| `gfm` | every newline → `<br>` (comment style) | none | yes |
| `markdown` | soft (file view) | yes (file-view markup) | no |

So there are two checks:

1. **Full documents:** the renderer's `comment` profile against `gfm` mode, for every fixture.
2. **Headings:** the `fileView` profile (the one the app uses) against `markdown` mode, comparing every `div.markdown-heading` (slugs, de-duplication, `aria-label`).

The two profiles share every filter. They differ only in hard breaks, heading anchors and front matter.

The normalizer ignores only differences inherent to rendering offline: whitespace between blocks, attribute order, GitHub's random `-<32 hex>` id suffixes and `data-run-id`, camo image-proxy URLs (replaced by `data-canonical-src`), server-side highlighting spans (Shiki highlights client-side; the code text must still match), `notranslate` classes, and `dir="auto"`.

## Results (2026-11-29)

| Check | Result |
| --- | --- |
| Full documents (`gfm`) | **712 / 715 (99.6%)** |
| — GFM spec examples | 669 / 670 |
| — Feature fixtures | 23 / 24 |
| — Real READMEs | 6 / 7 |
| — Security corpus | 3 / 4 |
| — Mermaid, encoding | 10 / 10 |
| Heading anchors (`markdown`) | **55 / 57 (96.5%)** |

## Known differences

| Fixture | Difference | Reason |
| --- | --- | --- |
| `features/emoji.md` | GitHub wraps a few emoji (e.g. `:warning:`) in a `<g-emoji>` element. We emit plain Unicode. GitHub-only emoji (`:octocat:`, `:shipit:`) match GitHub's markup exactly; when remote images are off they show as a labeled chip. | `<g-emoji>` is a client-side fallback for emoji fonts that macOS doesn't need. |
| `readmes/mermaid-js-mermaid.md` | GitHub adds `data-hovercard-*` attributes to links to GitHub issues. | Server-side enrichment that needs GitHub's servers (spec §1 non-goals). |
| `security/malformed.md` | After a paragraph that leaves an `<a href>` unclosed, an HTML5 parser reopens the link in following paragraphs; GitHub's parser doesn't. | Malformed input only. The output is safe either way; not worth a parser special case. |
| `spec/0652` (disallowed raw HTML) | `<strong> <title> <style> <em>` left unclosed before a blockquote: GitHub reopens the formatting elements before the blockquote, we reopen them inside it. | Malformed input; equivalent rendering. |
| `features/math-advanced.md` | In a ```` ```math ```` fence, GitHub turns a line-ending `\\` into `\\\` (one extra backslash). We keep the author's TeX unchanged. | Copying the quirk would change how the formula typesets; the unchanged TeX is what the author wrote. |
| `features/front-matter.md` (headings) | The API renders YAML front matter as a thematic break plus a heading. The file view (and Proofsheet) render it as a table. | The API doesn't render front matter; github.com does. |
| `readmes/mermaid-js-mermaid.md` (headings) | One heading where image badges leave trailing spaces: GitHub's `aria-label` keeps a single trailing space; whitespace handling differs slightly. | Cosmetic (`aria-label` only); the slug matches. |

Math escaping matches GitHub, including two quirks: backslash escapes (`\,`, `\{`, `\\`) are consumed by Markdown before math is detected (use `` $`…`$ `` to avoid it, as GitHub's docs recommend), and inline math is HTML-escaped a second time (the page runtime unescapes it, like github.com's script).

Not covered by the API at all (verified elsewhere): Mermaid rendering (snapshot tests, phase 4), math typesetting (phase 4), syntax-highlighting colors (`WebPageTests`; Shiki with GitHub's light/dark-default themes).
