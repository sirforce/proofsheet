import Foundation
@testable import MarkdownRenderKit

/// Normalizes HTML from GitHub's API and from our renderer so they can be
/// compared exactly. Only differences that are inherent to rendering offline
/// are normalized away (spec §14):
///
/// - whitespace between block elements and runs of whitespace in text;
/// - attribute order;
/// - GitHub's random per-request suffixes (`-<32 hex>` on footnote ids, `data-run-id`);
/// - camo image-proxy URLs (replaced by `data-canonical-src`);
/// - server-side syntax highlighting spans inside `div.highlight pre`
///   (we highlight client-side with Shiki; the code text must still match);
/// - `dir="auto"` (file-view only attribute, not emitted by the API).
enum ParityNormalizer {
    static func normalize(_ html: String) -> String {
        let root = HTMLParser.parseFragment(html)
        for node in root.descendants() where node.isElement {
            node.removeAttribute("data-run-id")
            if node.attribute("dir") == "auto" { node.removeAttribute("dir") }
            // `notranslate` is added by the API's gfm mode but not markdown mode; it has no visual effect.
            if let classes = node.attribute("class") {
                let kept = classes.split(separator: " ").filter { $0 != "notranslate" }.joined(separator: " ")
                if kept.isEmpty { node.removeAttribute("class") } else { node.setAttribute("class", kept) }
            }
            for name in ["id", "href"] {
                if let value = node.attribute(name) {
                    node.setAttribute(name, value.replacing(/-[0-9a-f]{32}$/, with: ""))
                }
            }
            if node.name == "img", let canonical = node.attribute("data-canonical-src") {
                let camo = node.attribute("src")
                node.setAttribute("src", canonical)
                node.removeAttribute("data-canonical-src")
                if let link = node.parent, link.name == "a", link.attribute("href") == camo {
                    link.setAttribute("href", canonical)
                }
            }
            if node.name == "pre", let parent = node.parent, parent.name == "div",
               (parent.attribute("class") ?? "").hasPrefix("highlight") {
                let text = node.textContent
                node.removeAllChildren()
                node.append(.text(text))
            }
            node.attributes.sort { $0.name < $1.name }
        }
        collapseWhitespace(root, preserve: false)
        return HTMLSerializer.serialize(root).trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private static let preserving: Set<String> = ["pre", "code", "math-renderer", "textarea"]

    private static func collapseWhitespace(_ node: HTMLNode, preserve: Bool) {
        for child in node.children {
            if child.isText {
                if !preserve {
                    child.text = child.text.replacing(/\s+/, with: " ")
                    let previous = child.previousSibling, next = child.nextSibling
                    if child.text == " ", isBlock(previous) || isBlock(next) || previous == nil || next == nil {
                        child.detach()
                        continue
                    }
                }
            } else {
                collapseWhitespace(child, preserve: preserve || preserving.contains(child.name))
            }
        }
        if !preserve, let first = node.children.first, first.isText, node.isElement, isBlockName(node.name) {
            first.text = String(first.text.drop(while: { $0 == " " }))
        }
        if !preserve, let last = node.children.last, last.isText, node.isElement, isBlockName(node.name) {
            while last.text.hasSuffix(" ") { last.text.removeLast() }
        }
    }

    private static let blockNames: Set<String> = [
        "p", "div", "ul", "ol", "li", "table", "thead", "tbody", "tr", "td", "th", "blockquote", "pre", "h1", "h2", "h3",
        "h4", "h5", "h6", "hr", "section", "details", "summary", "dl", "dt", "dd", "markdown-accessiblity-table", "br",
    ]
    private static func isBlockName(_ name: String) -> Bool { blockNames.contains(name) }
    private static func isBlock(_ node: HTMLNode?) -> Bool {
        guard let node, node.isElement else { return false }
        return isBlockName(node.name)
    }
}

/// Locates the fixture corpus in the source tree.
enum FixtureCorpus {
    static let root: URL = URL(fileURLWithPath: #filePath)
        .deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
        .appending(path: "Fixtures", directoryHint: .isDirectory)

    static func allMarkdown() -> [URL] {
        let enumerator = FileManager.default.enumerator(at: root, includingPropertiesForKeys: nil)
        var files: [URL] = []
        while let url = enumerator?.nextObject() as? URL {
            if url.path.contains("/Reference/") || url.path.contains("/markdownlint/") { continue } // markdownlint: lint fixtures only
            if url.pathExtension == "md" { files.append(url) }
        }
        return files.sorted { $0.path < $1.path }
    }

    static func relativePath(_ url: URL) -> String {
        String(url.path.dropFirst(root.path.count + 1))
    }

    static func reference(for url: URL, mode: String) -> String? {
        let ref = root.appending(path: "Reference").appending(path: relativePath(url) + ".\(mode).html")
        return try? String(contentsOf: ref, encoding: .utf8)
    }

    static func text(of url: URL) -> String? {
        guard let data = try? Data(contentsOf: url) else { return nil }
        return TextDecoding.decode(data)?.replacingOccurrences(of: "\r\n", with: "\n")
    }
}
