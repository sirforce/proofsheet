import Foundation

/// Edit ▸ Paste as Markdown (spec §18.4, §18.6): converts copied HTML to Markdown locally,
/// after running it through the same GitHub sanitizer as the renderer (no scripts, styles or
/// unsafe URLs survive). The result is inserted at the cursor only.
public enum PasteAsMarkdown {
    /// Markdown for an HTML fragment or document (as browsers put on the pasteboard).
    public static func markdown(fromHTML html: String, lineEnding: String = "\n") -> String {
        let root = HTMLParser.parseFragment(stripNonContent(html))
        preserveBeforeSanitizing(root)
        Sanitizer.sanitize(root)
        var writer = Writer()
        let blocks = writer.blocks(root.children, depth: 0)
        var text = blocks.joined(separator: "\n\n")
        // No runs of more than one blank line, no leading or trailing blank lines.
        while text.contains("\n\n\n") { text = text.replacingOccurrences(of: "\n\n\n", with: "\n\n") }
        text = text.trimmingCharacters(in: .newlines)
        return lineEnding == "\n" ? text : text.replacingOccurrences(of: "\n", with: lineEnding)
    }

    /// The sanitizer drops `class` and `<input>`; keep what they mean for Markdown: a code block's
    /// language (as `lang`, which survives) and task-list checkboxes (as a text marker).
    static func preserveBeforeSanitizing(_ root: HTMLNode) {
        for pre in root.elements(named: "pre") where pre.attribute("lang") == nil {
            let classes = [pre.attribute("class"), pre.children.first { $0.isElement && $0.name == "code" }?.attribute("class")]
            for case let value? in classes {
                if let range = value.range(of: "language-") {
                    pre.attributes.append(("lang", String(value[range.upperBound...].prefix { !$0.isWhitespace })))
                    break
                }
            }
        }
        for input in root.elements(named: "input") where input.attribute("type")?.lowercased() == "checkbox" {
            input.replace(with: [.text(input.attribute("checked") != nil ? taskChecked : taskUnchecked)])
        }
    }

    static let taskChecked = "\u{E000}x\u{E000}", taskUnchecked = "\u{E000} \u{E000}"

    /// Removes what is never content: the head, styles, scripts, comments; keeps the body.
    static func stripNonContent(_ html: String) -> String {
        var text = html
        for pattern in ["(?is)<!--.*?-->", "(?is)<head\\b.*?</head\\s*>", "(?is)<style\\b.*?</style\\s*>", "(?is)<script\\b.*?</script\\s*>"] {
            text = text.replacingOccurrences(of: pattern, with: "", options: .regularExpression)
        }
        if let body = text.range(of: "(?is)<body\\b[^>]*>(.*)</body\\s*>", options: .regularExpression) {
            text = String(text[body])
                .replacingOccurrences(of: "(?is)^<body\\b[^>]*>", with: "", options: .regularExpression)
                .replacingOccurrences(of: "(?is)</body\\s*>$", with: "", options: .regularExpression)
        }
        return text
    }

    private struct Writer {
        static let blockNames: Set<String> = ["p", "div", "h1", "h2", "h3", "h4", "h5", "h6", "ul", "ol", "li", "blockquote",
                                              "pre", "hr", "table", "section", "article", "header", "footer", "main", "aside",
                                              "nav", "figure", "figcaption", "dl", "dt", "dd", "details", "summary"]

        /// Block-level output for a list of nodes: one string per block.
        mutating func blocks(_ nodes: [HTMLNode], depth: Int) -> [String] {
            var result: [String] = []
            var inline: [HTMLNode] = []
            func flushInline() {
                let text = self.inline(inline).trimmingCharacters(in: .whitespaces)
                if !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty { result.append(text) }
                inline = []
            }
            for node in nodes {
                if node.isElement, Self.blockNames.contains(node.name) || (node.name == "a" && containsBlock(node)) {
                    flushInline()
                    result += block(node, depth: depth)
                } else {
                    inline.append(node)
                }
            }
            flushInline()
            return result
        }

        mutating func block(_ node: HTMLNode, depth: Int) -> [String] {
            switch node.name {
            case "h1", "h2", "h3", "h4", "h5", "h6":
                let level = Int(node.name.dropFirst()) ?? 1
                let text = inline(node.children).trimmingCharacters(in: .whitespacesAndNewlines)
                return text.isEmpty ? [] : [String(repeating: "#", count: level) + " " + text.replacingOccurrences(of: "\n", with: " ")]
            case "hr":
                return ["---"]
            case "pre":
                let code = node.textContent.hasSuffix("\n") ? String(node.textContent.dropLast()) : node.textContent
                let language = codeLanguage(node)
                let fence = String(repeating: "`", count: max(3, longestRun(of: "`", in: code) + 1))
                return [fence + language + "\n" + code + "\n" + fence]
            case "blockquote":
                let inner = blocks(node.children, depth: depth).joined(separator: "\n\n")
                return [inner.split(separator: "\n", omittingEmptySubsequences: false).map { $0.isEmpty ? ">" : "> " + $0 }.joined(separator: "\n")]
            case "ul", "ol":
                return [list(node, depth: depth)]
            case "table":
                return table(node).map { [$0] } ?? blocks(node.children, depth: depth)
            case "a":
                return linkedBlocks(node, depth: depth)
            default:
                return blocks(node.children, depth: depth)
            }
        }

        func containsBlock(_ node: HTMLNode) -> Bool {
            node.descendants().contains { $0.isElement && Self.blockNames.contains($0.name) }
        }

        /// A link around whole blocks (a "card": image, badge, title, description): Markdown links
        /// can't hold paragraphs, so each piece gets its own paragraph; the first text piece and
        /// an image that stands alone link to the target.
        mutating func linkedBlocks(_ node: HTMLNode, depth: Int) -> [String] {
            let parts = blocks(node.children, depth: depth)
            guard let href = node.attribute("href"), !href.isEmpty, !href.hasPrefix("#") else { return parts }
            let target = href.replacingOccurrences(of: " ", with: "%20")
            let isPlainLine = { (part: String) in !part.contains("\n") && !part.contains("](") }
            // Link the card's heading (its title) if it has one, otherwise its first line of text.
            let headingIndex = parts.firstIndex { $0.hasPrefix("#") && isPlainLine($0) }
            let textIndex = headingIndex ?? parts.firstIndex { isPlainLine($0) && !$0.hasPrefix("-") && !$0.hasPrefix(">") }
            return parts.enumerated().map { index, part in
                let isImage = part.hasPrefix("![") && part.hasSuffix(")") && !part.contains("\n") && part.components(separatedBy: "](").count == 2
                if isImage { return "[\(part)](\(target))" }
                guard index == textIndex else { return part }
                if part.hasPrefix("#"), let space = part.firstIndex(of: " ") {
                    return String(part[..<space]) + " [" + part[part.index(after: space)...] + "](\(target))"
                }
                return "[\(part)](\(target))"
            }
        }

        mutating func list(_ node: HTMLNode, depth: Int) -> String {
            let ordered = node.name == "ol"
            var number = Int(node.attribute("start") ?? "") ?? 1
            var lines: [String] = []
            for item in node.children where item.isElement && item.name == "li" {
                var marker = ordered ? "\(number). " : "- "
                number += 1
                var content = blocks(item.children, depth: depth + 1)
                // Task list item: a checkbox (kept as a private marker through sanitizing).
                if let first = content.first?.trimmingCharacters(in: .whitespaces) {
                    for (box, markdown) in [(PasteAsMarkdown.taskChecked, "[x] "), (PasteAsMarkdown.taskUnchecked, "[ ] ")] where first.hasPrefix(box) {
                        marker += markdown
                        content[0] = String(first.dropFirst(box.count)).trimmingCharacters(in: .whitespaces)
                    }
                }
                let indent = String(repeating: " ", count: marker.count)
                var first = true
                for block in content {
                    for line in block.split(separator: "\n", omittingEmptySubsequences: false) {
                        if first { lines.append(marker + line); first = false }
                        else { lines.append(line.isEmpty ? "" : indent + line) }
                    }
                }
                if first { lines.append(marker.trimmingCharacters(in: .whitespaces)) }
            }
            return lines.joined(separator: "\n")
        }

        mutating func table(_ node: HTMLNode) -> String? {
            let rows = node.descendants().filter { $0.isElement && $0.name == "tr" }
            guard let header = rows.first else { return nil }
            func cells(_ row: HTMLNode) -> [HTMLNode] { row.children.filter { $0.isElement && ($0.name == "td" || $0.name == "th") } }
            let columns = rows.map { cells($0).count }.max() ?? 0
            guard columns > 0 else { return nil }
            func render(_ row: HTMLNode) -> String {
                var texts = cells(row).map { inline($0.children).trimmingCharacters(in: .whitespacesAndNewlines)
                    .replacingOccurrences(of: "\n", with: " ") } // "|" in text is already escaped
                while texts.count < columns { texts.append("") }
                return "| " + texts.joined(separator: " | ") + " |"
            }
            let alignments = cells(header).map { cell -> String in
                let align = (cell.attribute("align") ?? cell.attribute("style") ?? "").lowercased()
                if align.contains("center") { return ":---:" }
                if align.contains("right") { return "---:" }
                if align.contains("left") { return ":---" }
                return "---"
            } + Array(repeating: "---", count: max(0, columns - cells(header).count))
            return ([render(header), "| " + alignments.joined(separator: " | ") + " |"] + rows.dropFirst().map(render)).joined(separator: "\n")
        }

        func codeLanguage(_ pre: HTMLNode) -> String {
            let candidates = [pre.attribute("lang"), pre.children.first { $0.isElement && $0.name == "code" }?.attribute("class"), pre.attribute("class")]
            for case let value? in candidates {
                if let range = value.range(of: "language-") { return String(value[range.upperBound...].prefix { !$0.isWhitespace }) }
                if !value.isEmpty, !value.contains(" "), value.allSatisfy({ $0.isLetter || $0.isNumber || $0 == "-" || $0 == "+" }) { return value }
            }
            return ""
        }

        // MARK: Inline

        /// Inline formatting that is meant to touch neighboring text ("un*believ*able").
        static let formatting: Set<String> = ["b", "strong", "i", "em", "u", "s", "del", "strike", "code", "kbd",
                                              "samp", "tt", "sup", "sub", "mark", "abbr", "small", "q", "cite"]

        mutating func inline(_ nodes: [HTMLNode]) -> String {
            var result = ""
            var previousIsBoundary = false
            for node in nodes {
                let piece = inline(node)
                guard !piece.isEmpty else { continue }
                // Pages often lay out neighboring elements (spans, links, images) with CSS and no
                // space in the HTML: "App Store" + "Tiltakai" would read "App StoreTiltakai" and
                // "[A](x)[B](y)" would run together. Add a space where two words would be glued.
                let isBoundary = node.isElement && !Self.formatting.contains(node.name)
                if previousIsBoundary || isBoundary, let last = result.last, let first = piece.first,
                   Self.endsWord(last), Self.startsWord(first) {
                    result += " "
                }
                result += piece
                if !piece.allSatisfy(\.isWhitespace) { previousIsBoundary = isBoundary }
            }
            return result
        }

        static func endsWord(_ char: Character) -> Bool {
            char.isLetter || char.isNumber || ").]!?:→".contains(char)
        }

        static func startsWord(_ char: Character) -> Bool {
            char.isLetter || char.isNumber || "[!".contains(char)
        }

        mutating func inline(_ node: HTMLNode) -> String {
            if node.isText { return escape(collapseWhitespace(node.text)) }
            guard node.isElement else { return inline(node.children) }
            switch node.name {
            case "strong", "b":
                return wrap("**", inline(node.children))
            case "em", "i":
                return wrap("*", inline(node.children))
            case "del", "s", "strike":
                return wrap("~~", inline(node.children))
            case "code", "kbd", "samp", "tt":
                let code = node.textContent
                let ticks = String(repeating: "`", count: longestRun(of: "`", in: code) + 1)
                let padding = code.hasPrefix("`") || code.hasSuffix("`") ? " " : ""
                return code.isEmpty ? "" : ticks + padding + code + padding + ticks
            case "br":
                return "\\\n"
            case "a":
                let text = inline(node.children).trimmingCharacters(in: .whitespaces)
                guard let href = node.attribute("href"), !href.isEmpty, !href.hasPrefix("#") else { return text }
                if text.isEmpty { return "<\(href)>" }
                return "[\(text)](\(href.replacingOccurrences(of: " ", with: "%20")))"
            case "img":
                guard let src = node.attribute("src"), !src.isEmpty else { return "" }
                return "![\(escape(node.attribute("alt") ?? ""))](\(src.replacingOccurrences(of: " ", with: "%20")))"
            default:
                if Self.blockNames.contains(node.name) {
                    // A block inside inline content (e.g. a <div> in a table cell): keep it on one line.
                    return inline(node.children) + " "
                }
                return inline(node.children)
            }
        }

        /// Puts emphasis markers around text, outside its leading and trailing spaces.
        func wrap(_ marker: String, _ text: String) -> String {
            // Any whitespace (incl. no-break and zero-width spaces, line breaks) inside the markers
            // would stop them from being emphasis: "** text **".
            let isSpace: (Character) -> Bool = { $0.isWhitespace || $0 == "\u{200B}" || $0 == "\u{FEFF}" }
            let trimmed = String(text.drop(while: isSpace).reversed().drop(while: isSpace).reversed())
                .replacingOccurrences(of: "\\\n", with: " ")
            guard !trimmed.isEmpty else { return text }
            let leading = text.first.map(isSpace) == true ? " " : "", trailing = text.last.map(isSpace) == true ? " " : ""
            return leading + marker + trimmed + marker + trailing
        }

        func collapseWhitespace(_ text: String) -> String {
            var result = ""
            var lastWasSpace = false
            for char in text {
                if char == " " || char == "\t" || char == "\n" || char == "\r" {
                    if !lastWasSpace { result.append(" ") }
                    lastWasSpace = true
                } else {
                    result.append(char)
                    lastWasSpace = false
                }
            }
            return result
        }

        /// Escapes characters that would otherwise become Markdown syntax.
        func escape(_ text: String) -> String {
            var result = ""
            for char in text {
                if "\\`*_[]<>|".contains(char) { result.append("\\") }
                result.append(char)
            }
            return result
        }

        func longestRun(of character: Character, in text: String) -> Int {
            var longest = 0, current = 0
            for char in text {
                if char == character { current += 1; longest = max(longest, current) } else { current = 0 }
            }
            return longest
        }
    }
}
