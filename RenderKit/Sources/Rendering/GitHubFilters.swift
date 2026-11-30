import Foundation

/// GitHub's HTML post-processing filters, applied to the DOM.
///
/// `markFootnotes` runs *before* sanitizing (it records cmark-generated footnote
/// structure that the sanitizer would otherwise erase); everything else runs on
/// sanitized HTML and only ever adds trusted markup.
enum GitHubFilters {
    // MARK: - Pre-sanitize

    static func markFootnotes(_ root: HTMLNode) {
        for sup in root.elements(named: "sup") where sup.attribute("class") == "footnote-ref" {
            for a in sup.children where a.isElement && a.name == "a" && a.hasAttribute("data-footnote-ref") {
                a.marks.insert(.footnoteReference)
            }
        }
        for section in root.elements(named: "section") where section.hasAttribute("data-footnotes") {
            section.marks.insert(.footnoteSection)
            for a in section.elements(named: "a") where a.hasAttribute("data-footnote-backref") {
                a.marks.insert(.footnoteBackref)
            }
            for li in section.elements(named: "li") {
                if let id = li.attribute("id"), id.hasPrefix("fn-") { li.preservedID = id }
            }
        }
    }

    /// GitHub drops inline elements inside paragraph-level content whose start
    /// tag is never closed (e.g. a stray `<a href="…">` in a paragraph), keeping
    /// their text. Elements in raw HTML blocks are closed at end of input instead.
    static func dropUnclosedInline(_ root: HTMLNode) {
        let inlineContainers: Set<String> = ["p", "h1", "h2", "h3", "h4", "h5", "h6", "td", "th"]
        for node in root.descendants() where node.isElement && !node.explicitlyClosed {
            guard !TreeBuilder.voidElements.contains(node.name),
                  !TreeBuilder.special.contains(node.name),
                  !TreeBuilder.impliedEndTags.contains(node.name),
                  node.hasAncestor(inlineContainers) else { continue }
            node.unwrap()
        }
    }

    /// Keeps cmark's source line for every block (the attribute itself is sanitized away, so the
    /// HTML is unchanged).
    static func recordSourceLines(_ root: HTMLNode, lineOffset: Int) {
        for node in root.descendants() where node.isElement {
            guard let pos = node.attribute("data-sourcepos"), let line = Int(pos.prefix(while: { $0.isNumber })) else { continue }
            node.sourceLine = line + lineOffset
        }
    }

    /// Inside each top-level element: the Nth `li`, `tr`, `p`, `pre`, heading or `blockquote`
    /// and its source line (spec §20.2, the cursor marker). Counted per tag within the block, so
    /// it stays valid after the page adds highlighting or math markup (which adds none of these).
    static func blockDetails(_ root: HTMLNode) -> [[RenderedDocument.SourceDetail]] {
        let tags: Set<String> = ["li", "tr", "p", "pre", "h1", "h2", "h3", "h4", "h5", "h6", "blockquote", "dt", "dd"]
        return root.children.filter(\.isElement).map { block in
            var counts: [String: Int] = [:]
            var details: [RenderedDocument.SourceDetail] = []
            for node in block.descendants() where node.isElement && tags.contains(node.name) {
                let ordinal = counts[node.name, default: 0]
                counts[node.name] = ordinal + 1
                if let line = node.sourceLine { details.append(.init(tag: node.name, ordinal: ordinal, line: line)) }
            }
            return details
        }
    }

    /// The source line of each top-level element, in order (-1 when unknown, e.g. raw HTML).
    static func blockLines(_ root: HTMLNode) -> [Int] {
        root.children.filter(\.isElement).map { block in
            block.sourceLine ?? block.descendants().first { $0.isElement && $0.sourceLine != nil }?.sourceLine ?? -1
        }
    }

    // MARK: - Footnotes

    static func footnotes(_ root: HTMLNode) {
        for node in root.descendants() where node.isElement {
            if node.marks.contains(.footnoteReference) {
                let href = node.attribute("href") ?? ""
                let id = node.attribute("id") ?? ""
                node.attributes = [
                    ("href", fragmentWithPrefix(href)),
                    ("id", id),
                    ("data-footnote-ref", ""),
                    ("aria-describedby", "footnote-label"),
                ]
            } else if let id = node.preservedID {
                node.setAttribute("id", Sanitizer.idPrefix + id)
            } else if node.marks.contains(.footnoteSection) {
                node.attributes = [("data-footnotes", ""), ("class", "footnotes")]
                let heading = HTMLNode.element("h2", [("id", "footnote-label"), ("class", "sr-only")], children: [.text("Footnotes")])
                node.insert(heading, at: 0)
            } else if node.marks.contains(.footnoteBackref) {
                let href = node.attribute("href") ?? ""
                let label = node.attribute("aria-label") ?? ""
                node.attributes = [
                    ("href", fragmentWithPrefix(href)),
                    ("data-footnote-backref", ""),
                    ("aria-label", label),
                    ("class", "data-footnote-backref"),
                ]
                // cmark marks repeated references with <sup class="footnote-ref">n</sup>; class is already stripped.
            }
        }
    }

    /// GitHub prefixes footnote fragment links but, unlike ids, keeps their case.
    private static func fragmentWithPrefix(_ href: String) -> String {
        guard href.hasPrefix("#") else { return href }
        let target = href.dropFirst()
        return target.hasPrefix(Sanitizer.idPrefix) ? href : "#" + Sanitizer.idPrefix + target
    }

    // MARK: - Task lists

    private static var taskPattern: Regex<(Substring, Substring)> { /^\[([ xX])\](?=\s)/ }

    static func taskLists(_ root: HTMLNode) {
        for li in root.elements(named: "li") {
            var container = li
            if let first = li.children.first(where: { !($0.isText && $0.text.allSatisfy(\.isWhitespace)) }),
               first.isElement, first.name == "p" {
                container = first
            }
            guard let textNode = container.children.first, textNode.isText,
                  let match = textNode.text.firstMatch(of: taskPattern) else { continue }
            let checked = match.1 != " "
            textNode.text = String(textNode.text[match.range.upperBound...])
            var attributes: [(name: String, value: String)] = [
                ("type", "checkbox"), ("id", ""), ("disabled", ""), ("class", "task-list-item-checkbox"),
                ("aria-label", checked ? "Completed task" : "Incomplete task"),
            ]
            if checked { attributes.append(("checked", "")) }
            container.insert(.element("input", attributes), at: 0)
            if textNode.text.isEmpty { textNode.detach() }
            appendClass("task-list-item", to: li)
            if let list = li.parent, list.isElement, list.name == "ul" || list.name == "ol" {
                if !(list.attribute("class") ?? "").split(separator: " ").contains("contains-task-list") {
                    appendClass("contains-task-list", to: list)
                }
            }
        }
    }

    // MARK: - Alerts

    private static let alertKinds: [(key: String, title: String, icon: String)] = [
        ("note", "Note", "info"), ("tip", "Tip", "light-bulb"), ("important", "Important", "report"),
        ("warning", "Warning", "alert"), ("caution", "Caution", "stop"),
    ]
    private static var alertPattern: Regex<(Substring, Substring)> { /^\[!(?i:(note|tip|important|warning|caution))\][ \t]*/ }

    static func alerts(_ root: HTMLNode) {
        // Only top-level blockquotes become alerts.
        for quote in root.children where quote.isElement && quote.name == "blockquote" {
            guard let p = quote.children.first(where: { !($0.isText && $0.text.allSatisfy(\.isWhitespace)) }),
                  p.isElement, p.name == "p",
                  let textNode = p.children.first, textNode.isText,
                  let match = textNode.text.firstMatch(of: alertPattern) else { continue }
            let rest = textNode.text[match.range.upperBound...]
            // The marker must be alone on its line.
            let nextIsBreak = p.children.count > 1 && p.children[1].isElement && p.children[1].name == "br"
            guard rest.isEmpty ? (nextIsBreak || p.children.count == 1) : rest.hasPrefix("\n") else { continue }
            guard let kind = alertKinds.first(where: { $0.key == match.1.lowercased() }) else { continue }

            textNode.text = String(rest.drop(while: { $0 == "\n" }))
            if textNode.text.isEmpty {
                textNode.detach()
                if let br = p.children.first, br.isElement, br.name == "br" {
                    br.detach()
                    if let after = p.children.first, after.isText {
                        after.text = String(after.text.drop(while: { $0 == "\n" }))
                        if after.text.isEmpty { after.detach() }
                    }
                }
            }
            if p.children.isEmpty || p.textContent.allSatisfy(\.isWhitespace) && p.children.allSatisfy(\.isText) {
                p.detach()
            }

            let title = HTMLNode.element("p", [("class", "markdown-alert-title")], children: [octicon(kind.icon, extraClass: "mr-2"), .text(kind.title)])
            let alert = HTMLNode.element("div", [("class", "markdown-alert markdown-alert-\(kind.key)")])
            alert.append(title)
            var children = quote.children
            while let first = children.first, first.isText, first.text.allSatisfy(\.isWhitespace) { children.removeFirst() }
            for child in children { alert.append(child) }
            quote.replace(with: [alert])
        }
    }

    static func octicon(_ name: String, extraClass: String? = nil) -> HTMLNode {
        let icon = VendoredData.octicons[name]
        let width = icon?.width ?? 16
        var className = "octicon octicon-\(name)"
        if let extraClass { className += " \(extraClass)" }
        let svg = HTMLNode.element("svg", [
            ("data-component", "Octicon"), ("class", className), ("viewBox", "0 0 \(width) 16"), ("version", "1.1"),
            ("width", "\(width)"), ("height", "16"), ("aria-hidden", "true"),
        ])
        if let path = icon?.path {
            for child in HTMLParser.parseFragment(path).children { svg.append(child) }
            // The tokenizer lowercases names; SVG attributes we emit are already lowercase except viewBox.
        }
        return svg
    }

    // MARK: - Code blocks

    struct CodeLanguage {
        let scope: String
        var cssClass: String { "highlight-" + scope.replacingOccurrences(of: ".", with: "-") }
    }

    static func language(for info: String) -> CodeLanguage? {
        let key = info.lowercased()
        guard let scope = VendoredData.linguist.lookup[key] else { return nil }
        return CodeLanguage(scope: scope)
    }

    static func codeBlocks(_ root: HTMLNode, stats: inout RenderedDocument.Features) {
        for pre in root.elements(named: "pre") {
            guard pre.parent != nil else { continue }
            let lang = pre.attribute("lang")
            if let lang, !lang.isEmpty {
                var code = pre.textContent
                if code.hasSuffix("\n") { code.removeLast() }
                if lang.lowercased() == "math" {
                    stats.math = true
                    let math = HTMLNode.element("math-renderer", [("class", "js-display-math"), ("style", "display: block")], children: [.text("$$\(code)$$")])
                    math.sourceLine = pre.sourceLine
                    pre.replace(with: [math])
                    continue
                }
                if let language = language(for: lang) {
                    stats.highlighting = true
                    if language.scope == "source.mermaid" { stats.mermaid = true }
                    let newPre = HTMLNode.element("pre", [("class", "notranslate")], children: [.text(code)])
                    let div = HTMLNode.element("div", [("class", "highlight \(language.cssClass)")], children: [newPre])
                    div.sourceLine = pre.sourceLine
                    pre.replace(with: [div])
                    continue
                }
            }
            appendClass("notranslate", to: pre)
        }
        for code in root.elements(named: "code") {
            appendClass("notranslate", to: code)
        }
    }

    // MARK: - Math

    private static let breakPlaceholder: Character = "\u{E000}"
    private static let skipMathAncestors: Set<String> = ["pre", "code", "tt", "math-renderer", "kbd", "samp"]

    static func math(_ root: HTMLNode, stats: inout RenderedDocument.Features) {
        var found = false
        for element in [root] + root.descendants() where (element.kind == .fragment || element.isElement) {
            if element.isElement, skipMathAncestors.contains(element.name) { continue }
            if element.hasAncestor(skipMathAncestors) { continue }
            if codeSpanMath(in: element) { found = true }
            if delimitedMath(in: element) { found = true }
        }
        if found { stats.math = true }
    }

    /// `$`\sqrt{2}`$` — a code span wrapped in dollar signs.
    private static func codeSpanMath(in element: HTMLNode) -> Bool {
        var found = false
        var index = 0
        while index + 2 < element.children.count {
            let before = element.children[index], code = element.children[index + 1], after = element.children[index + 2]
            if before.isText, before.text.hasSuffix("$"), code.isElement, code.name == "code", after.isText, after.text.hasPrefix("$") {
                before.text.removeLast()
                after.text.removeFirst()
                // GitHub HTML-escapes inline math a second time (its page script unescapes it).
                let math = HTMLNode.element("math-renderer", [("class", "js-inline-math"), ("style", "display: inline-block")], children: [.text(HTMLSerializer.escapedText("$\(code.textContent)$"))])
                code.replace(with: [math])
                found = true
            }
            index += 1
        }
        return found
    }

    private static var displayMath: Regex<(Substring, Substring)> { /\$\$(.+?)\$\$/.dotMatchesNewlines() }

    /// Inline `$…$` ranges: the opening `$` is not preceded by `$` or `\\` and not followed
    /// by whitespace; the closing `$` is the next `$`, not preceded by whitespace and not
    /// followed by a digit; the content stays on one line.
    static func inlineMathRanges(in text: Substring) -> [Range<Substring.Index>] {
        var ranges: [Range<Substring.Index>] = []
        var i = text.startIndex
        while i < text.endIndex {
            guard text[i] == "$" else { i = text.index(after: i); continue }
            let afterOpen = text.index(after: i)
            let previous: Character? = i > text.startIndex ? text[text.index(before: i)] : nil
            guard afterOpen < text.endIndex, previous != "$", previous != "\\",
                  !text[afterOpen].isWhitespace, text[afterOpen] != "$", text[afterOpen] != breakPlaceholder,
                  let close = text[afterOpen...].firstIndex(where: { $0 == "$" || $0 == "\n" || $0 == breakPlaceholder }),
                  text[close] == "$"
            else { i = afterOpen; continue }
            let beforeClose = text[text.index(before: close)]
            let afterClose = text.index(after: close)
            let next: Character? = afterClose < text.endIndex ? text[afterClose] : nil
            if beforeClose.isWhitespace || beforeClose == "\\" || next == "$" || (next?.isNumber ?? false) {
                i = afterOpen
                continue
            }
            // GitHub doesn't treat LaTeX environments as inline math.
            if text[afterOpen..<close].contains("\\begin{") {
                i = afterOpen
                continue
            }
            ranges.append(i..<afterClose)
            i = afterClose
        }
        return ranges
    }

    /// `$…$` and `$$…$$` within runs of text and `<br>` siblings.
    private static func delimitedMath(in element: HTMLNode) -> Bool {
        var found = false
        var runStart = 0
        var index = 0
        let children = element.children
        func flush(_ range: Range<Int>) {
            let run = Array(children[range])
            guard run.contains(where: { $0.isText && $0.text.contains("$") }) else { return }
            var joined = ""
            for node in run { joined += node.isText ? node.text : String(breakPlaceholder) }
            guard joined.contains(displayMath) || !inlineMathRanges(in: joined[...]).isEmpty else { return }
            var nodes: [HTMLNode] = []
            func appendPlain(_ text: Substring) {
                var buffer = ""
                func flushBuffer() {
                    if !buffer.isEmpty { nodes.append(.text(buffer)); buffer = "" }
                }
                var cursor = text.startIndex
                for range in inlineMathRanges(in: text) {
                    buffer += text[cursor..<range.lowerBound]
                    flushBuffer()
                    nodes.append(.element("math-renderer", [("class", "js-inline-math"), ("style", "display: inline-block")], children: [.text(HTMLSerializer.escapedText(String(text[range])))]))
                    cursor = range.upperBound
                }
                buffer += text[cursor...]
                for (i, piece) in buffer.split(separator: breakPlaceholder, omittingEmptySubsequences: false).enumerated() {
                    if i > 0 { nodes.append(.element("br")) }
                    if !piece.isEmpty { nodes.append(.text(String(piece))) }
                }
                buffer = ""
            }
            var cursor = joined.startIndex
            for match in joined.matches(of: displayMath) {
                appendPlain(joined[cursor..<match.range.lowerBound])
                let content = String(joined[match.range]).filter { $0 != breakPlaceholder }
                // `$$…$$` is display math only when it is the whole block; inside a sentence it is inline.
                let isWholeBlock = joined[..<match.range.lowerBound].allSatisfy(\.isWhitespace)
                    && joined[match.range.upperBound...].allSatisfy(\.isWhitespace)
                    && run.count == children.count
                let attributes: [(name: String, value: String)] = isWholeBlock
                    ? [("class", "js-display-math"), ("style", "display: block")]
                    : [("class", "js-inline-math"), ("style", "display: inline-block")]
                nodes.append(.element("math-renderer", attributes, children: [.text(isWholeBlock ? content : HTMLSerializer.escapedText(content))]))
                cursor = match.range.upperBound
            }
            appendPlain(joined[cursor...])
            guard let first = run.first, let parent = first.parent, let insertAt = first.index else { return }
            for node in run { node.detach() }
            for (offset, node) in nodes.enumerated() { parent.insert(node, at: insertAt + offset) }
            found = true
        }
        while index <= children.count {
            let isRunNode = index < children.count && (children[index].isText || (children[index].isElement && children[index].name == "br"))
            if !isRunNode {
                if index > runStart { flush(runStart..<index) }
                runStart = index + 1
            }
            index += 1
        }
        return found
    }

    // MARK: - Emoji

    private static var emojiPattern: Regex<(Substring, Substring)> { /:([a-z0-9_+\-]+):/ }
    private static let skipEmojiAncestors: Set<String> = ["pre", "code", "tt", "math-renderer"]

    static let customEmojiBaseURL = "https://github.githubassets.com/images/icons/emoji/"

    static func emoji(_ root: HTMLNode) {
        let table = VendoredData.emoji
        let custom = VendoredData.customEmoji
        for node in root.descendants() where node.isText && node.text.contains(":") {
            if node.hasAncestor(skipEmojiAncestors) { continue }
            var pieces: [HTMLNode] = []
            var buffer = ""
            var cursor = node.text.startIndex
            for match in node.text.matches(of: emojiPattern) {
                let name = String(match.1)
                buffer += node.text[cursor..<match.range.lowerBound]
                if let unicode = table[name] {
                    buffer += unicode
                } else if custom.contains(name) {
                    // Exactly GitHub's markup; the page runtime swaps in a labeled chip
                    // when remote images are off (spec: custom emoji decision).
                    if !buffer.isEmpty { pieces.append(.text(buffer)); buffer = "" }
                    pieces.append(.element("img", [
                        ("class", "emoji"), ("title", ":\(name):"), ("alt", ":\(name):"),
                        ("src", customEmojiBaseURL + name + ".png"), ("height", "20"), ("width", "20"), ("align", "absmiddle"),
                    ]))
                } else {
                    buffer += match.0
                }
                cursor = match.range.upperBound
            }
            guard !pieces.isEmpty else {
                buffer += node.text[cursor...]
                node.text = buffer
                continue
            }
            buffer += node.text[cursor...]
            if !buffer.isEmpty { pieces.append(.text(buffer)) }
            node.replace(with: pieces)
        }
    }

    // MARK: - Links and images

    static func isRemote(_ url: String) -> Bool {
        if url.hasPrefix("//") { return true }
        guard let scheme = Sanitizer.scheme(of: url) else { return false }
        return scheme != "mailto"
    }

    /// GitHub does not mark links to its own domains as nofollow.
    static func isGitHubHost(_ url: String) -> Bool {
        let withScheme = url.hasPrefix("//") ? "https:" + url : url
        guard let host = URLComponents(string: withScheme)?.host?.lowercased() else { return false }
        return host == "github.com" || host.hasSuffix(".github.com")
    }

    static func links(_ root: HTMLNode) {
        for a in root.elements(named: "a") {
            guard let href = a.attribute("href"), isRemote(href), !isGitHubHost(href), !a.marks.contains(.footnoteReference) else { continue }
            // GitHub's footnote section is assembled after its nofollow pass.
            if a.ancestors.contains(where: { $0.marks.contains(.footnoteSection) }) { continue }
            a.setAttribute("rel", "nofollow")
        }
    }

    static func images(_ root: HTMLNode) {
        for img in root.elements(named: "img") {
            if img.hasAncestor(["picture"]) || img.attribute("class") == "emoji" { continue }
            var style = "max-width: 100%;"
            if let height = img.attribute("height"), let value = Int(height.trimmingCharacters(in: .whitespaces)) {
                style += " height: auto; max-height: \(value)px;"
            }
            img.setAttribute("style", style)
            guard !img.hasAncestor(["a"]) else { continue }
            let src = img.attribute("src") ?? ""
            let rel = isRemote(src) ? "noopener noreferrer nofollow" : "noopener noreferrer"
            let link = HTMLNode.element("a", [("target", "_blank"), ("rel", rel), ("href", src)])
            img.replace(with: [link])
            link.append(img)
            // A top-level image (a raw HTML block) is wrapped in a paragraph on GitHub.
            if let parent = link.parent, parent.kind == .fragment {
                let p = HTMLNode.element("p")
                link.replace(with: [p])
                p.append(link)
            }
        }
    }

    static func pictures(_ root: HTMLNode) {
        for picture in root.elements(named: "picture") {
            let wrapper = HTMLNode.element("themed-picture", [("data-catalyst-inline", "true")])
            picture.replace(with: [wrapper])
            wrapper.append(picture)
        }
    }

    static func tables(_ root: HTMLNode) {
        for table in root.elements(named: "table") {
            table.setAttribute("role", "table")
            let wrapper = HTMLNode.element("markdown-accessiblity-table")
            table.replace(with: [wrapper])
            wrapper.append(table)
        }
    }

    // MARK: - Headings (file view)

    static func headingAnchors(_ root: HTMLNode) -> [RenderedDocument.Heading] {
        var used: Set<String> = []
        var headings: [RenderedDocument.Heading] = []
        for heading in root.elements(named: TreeBuilder.headings) {
            let text = heading.textContent
            // Empty headings and the footnotes' screen-reader heading get no anchor.
            if text.allSatisfy(\.isWhitespace) { continue }
            if heading.ancestors.contains(where: { $0.marks.contains(.footnoteSection) }) { continue }
            let base = slug(text)
            var candidate = base
            var counter = 1
            while used.contains(candidate) {
                candidate = "\(base)-\(counter)"
                counter += 1
            }
            used.insert(candidate)

            appendClass("heading-element", to: heading)
            let anchor = HTMLNode.element("a", [
                ("id", Sanitizer.idPrefix + candidate), ("class", "anchor"),
                ("aria-label", "Permalink: \(text.replacing(/\ {2,}/, with: " "))"), ("href", "#\(candidate)"),
            ], children: [.element("span", [("aria-hidden", "true"), ("class", "octicon octicon-link")])])
            let wrapper = HTMLNode.element("div", [("class", "markdown-heading")])
            heading.replace(with: [wrapper])
            wrapper.append(heading)
            wrapper.append(anchor)

            let level = Int(heading.name.dropFirst()) ?? 1
            headings.append(.init(level: level, text: text.trimmingCharacters(in: .whitespacesAndNewlines), anchor: candidate,
                                  sourceLine: heading.sourceLine))
        }
        return headings
    }

    /// GitHub's heading slug: lowercase, drop everything except letters, marks,
    /// numbers, connector punctuation, `-` and space, then spaces → `-`.
    static func slug(_ text: String) -> String {
        var out = String.UnicodeScalarView()
        for scalar in text.lowercased().unicodeScalars {
            let category = scalar.properties.generalCategory
            switch category {
            case .uppercaseLetter, .lowercaseLetter, .titlecaseLetter, .modifierLetter, .otherLetter,
                 .nonspacingMark, .spacingMark, .enclosingMark,
                 .decimalNumber, .letterNumber, .otherNumber, .connectorPunctuation:
                out.append(scalar)
            default:
                if scalar == "-" { out.append(scalar) } else if scalar == " " { out.append("-") }
            }
        }
        return String(out)
    }

    // MARK: - Helpers

    static func appendClass(_ name: String, to node: HTMLNode) {
        if let existing = node.attribute("class"), !existing.isEmpty {
            node.setAttribute("class", existing + " " + name)
        } else {
            node.setAttribute("class", name)
        }
    }
}
