import Foundation

/// HTML fragment parser: a compact tokenizer plus the parts of the HTML5 tree
/// construction algorithm that matter for Markdown output (implied end tags,
/// list items, tables with implied `tbody`/`tr` and foster parenting, active
/// formatting reconstruction and the adoption agency for misnested inline tags).
///
/// GitHub parses with an HTML5 parser before sanitizing; matching its tree shape
/// is what makes sanitized output comparable byte-for-byte.
struct HTMLParser {
    static func parseFragment(_ html: String) -> HTMLNode {
        var builder = TreeBuilder()
        var tokenizer = Tokenizer(html)
        while let token = tokenizer.next() {
            builder.process(token)
            if case .startTag(let name, _, _) = token, TreeBuilder.rawTextElements.contains(name) {
                if let raw = tokenizer.consumeRawText(until: name) { builder.process(.text(raw)) }
            } else if case .startTag("plaintext", _, _) = token {
                builder.process(.text(tokenizer.consumeRest()))
            }
        }
        return builder.finish()
    }
}

// MARK: - Tokens

enum HTMLToken {
    case startTag(String, [(name: String, value: String)], selfClosing: Bool)
    case endTag(String)
    case text(String)
}

// MARK: - Tokenizer

struct Tokenizer {
    private let s: [Unicode.Scalar]
    private var i = 0

    init(_ html: String) { s = Array(html.unicodeScalars) }

    private func isAlpha(_ c: Unicode.Scalar) -> Bool { c.isASCII && c.properties.isAlphabetic }
    private func isSpace(_ c: Unicode.Scalar) -> Bool { c == " " || c == "\n" || c == "\t" || c == "\r" || c == "\u{0C}" }

    mutating func next() -> HTMLToken? {
        guard i < s.count else { return nil }
        if s[i] == "<", i + 1 < s.count {
            let n = s[i + 1]
            if isAlpha(n) { return startTag() ?? next() }
            if n == "/", i + 2 < s.count, isAlpha(s[i + 2]) { return endTag() }
            if n == "/", i + 2 < s.count, s[i + 2] == ">" { i += 3; return next() }
            if n == "!" || n == "?" || n == "/" {
                skipCommentLike()
                return next()
            }
        }
        return text()
    }

    private mutating func text() -> HTMLToken {
        var out = String.UnicodeScalarView()
        // Always consume at least one scalar (a lone "<" is text).
        repeat {
            if s[i] == "&", let (decoded, nextIndex) = HTMLEntities.decodeReference(in: s, at: i) {
                out.append(contentsOf: decoded.unicodeScalars)
                i = nextIndex
            } else if s[i] == "\r" {
                out.append("\n")
                i += (i + 1 < s.count && s[i + 1] == "\n") ? 2 : 1
            } else if s[i] == "\0" {
                i += 1
            } else {
                out.append(s[i])
                i += 1
            }
        } while i < s.count && s[i] != "<"
        return .text(String(out))
    }

    private mutating func readTagName() -> String {
        var name = String.UnicodeScalarView()
        while i < s.count, !isSpace(s[i]), s[i] != "/", s[i] != ">" {
            let c = s[i]
            name.append(c.isASCII ? Unicode.Scalar(UInt8(ascii: c).lowercasedASCII) : c)
            i += 1
        }
        return String(name)
    }

    private mutating func startTag() -> HTMLToken? {
        i += 1 // <
        let name = readTagName()
        var attributes: [(name: String, value: String)] = []
        var selfClosing = false
        var terminated = false
        while i < s.count {
            while i < s.count, isSpace(s[i]) { i += 1 }
            guard i < s.count else { break }
            if s[i] == ">" { i += 1; terminated = true; break }
            if s[i] == "/" {
                i += 1
                if i < s.count, s[i] == ">" { selfClosing = true; terminated = true; i += 1; break }
                continue
            }
            // Attribute name
            var attrName = String.UnicodeScalarView()
            repeat {
                let c = s[i]
                attrName.append(c.isASCII ? Unicode.Scalar(UInt8(ascii: c).lowercasedASCII) : c)
                i += 1
            } while i < s.count && !isSpace(s[i]) && s[i] != "/" && s[i] != ">" && s[i] != "="
            while i < s.count, isSpace(s[i]) { i += 1 }
            var value = ""
            if i < s.count, s[i] == "=" {
                i += 1
                while i < s.count, isSpace(s[i]) { i += 1 }
                if i < s.count, s[i] == "\"" || s[i] == "'" {
                    let quote = s[i]
                    i += 1
                    let start = i
                    while i < s.count, s[i] != quote { i += 1 }
                    value = String(String.UnicodeScalarView(s[start..<i]))
                    if i < s.count { i += 1 }
                } else {
                    let start = i
                    while i < s.count, !isSpace(s[i]), s[i] != ">" { i += 1 }
                    value = String(String.UnicodeScalarView(s[start..<i]))
                }
                value = HTMLEntities.decode(value).replacingOccurrences(of: "\r\n", with: "\n")
            }
            let key = String(attrName)
            if !attributes.contains(where: { $0.name == key }) {
                attributes.append((key, value))
            }
        }
        // A tag cut off by end of input is discarded (HTML5 "EOF in tag").
        guard terminated else { return nil }
        return .startTag(name, attributes, selfClosing: selfClosing)
    }

    private mutating func endTag() -> HTMLToken {
        i += 2 // </
        let name = readTagName()
        while i < s.count, s[i] != ">" { i += 1 }
        if i < s.count { i += 1 }
        return .endTag(name)
    }

    private mutating func skipCommentLike() {
        if i + 3 < s.count, s[i + 1] == "!", s[i + 2] == "-", s[i + 3] == "-" {
            // <!-- ... -->  (also handles <!--> and <!--->)
            var j = i + 4
            if j < s.count, s[j] == ">" { i = j + 1; return }
            if j + 1 < s.count, s[j] == "-", s[j + 1] == ">" { i = j + 2; return }
            while j + 2 < s.count, !(s[j] == "-" && s[j + 1] == "-" && s[j + 2] == ">") { j += 1 }
            i = min(s.count, j + 3)
            return
        }
        // Anything else (<!DOCTYPE, <?pi, <![CDATA[ outside foreign content) is a bogus comment up to '>'.
        while i < s.count, s[i] != ">" { i += 1 }
        if i < s.count { i += 1 }
    }

    /// Raw text content for script/style-like elements, up to the matching end tag.
    mutating func consumeRawText(until name: String) -> String? {
        let start = i
        let needle = Array("</\(name)".unicodeScalars)
        while i < s.count {
            if s[i] == "<", i + needle.count <= s.count {
                var match = true
                for (k, c) in needle.enumerated() where Character(s[i + k]).lowercased() != Character(c).lowercased() {
                    match = false
                    break
                }
                if match {
                    let raw = String(String.UnicodeScalarView(s[start..<i]))
                    return raw.isEmpty ? nil : raw
                }
            }
            i += 1
        }
        let raw = String(String.UnicodeScalarView(s[start..<i]))
        return raw.isEmpty ? nil : raw
    }

    mutating func consumeRest() -> String {
        let raw = String(String.UnicodeScalarView(s[i...]))
        i = s.count
        return raw
    }
}

private extension UInt8 {
    var lowercasedASCII: UInt8 { (65...90).contains(self) ? self + 32 : self }
}

// MARK: - Tree builder

struct TreeBuilder {
    static let voidElements: Set<String> = ["area", "base", "basefont", "bgsound", "br", "col", "embed", "hr", "img", "input", "keygen", "link", "meta", "param", "source", "track", "wbr"]
    static let rawTextElements: Set<String> = ["script", "style", "xmp", "iframe", "noembed", "noframes", "textarea", "title"]
    static let formattingElements: Set<String> = ["a", "b", "big", "code", "em", "font", "i", "nobr", "s", "small", "strike", "strong", "tt", "u"]
    static let headings: Set<String> = ["h1", "h2", "h3", "h4", "h5", "h6"]
    static let special: Set<String> = [
        "address", "applet", "area", "article", "aside", "base", "basefont", "bgsound", "blockquote", "body", "br", "button",
        "caption", "center", "col", "colgroup", "dd", "details", "dir", "div", "dl", "dt", "embed", "fieldset", "figcaption",
        "figure", "footer", "form", "frame", "frameset", "h1", "h2", "h3", "h4", "h5", "h6", "head", "header", "hgroup", "hr",
        "html", "iframe", "img", "input", "keygen", "li", "link", "listing", "main", "marquee", "menu", "meta", "nav", "noembed",
        "noframes", "noscript", "object", "ol", "p", "param", "plaintext", "pre", "script", "section", "select", "source", "style",
        "summary", "table", "tbody", "td", "template", "textarea", "tfoot", "th", "thead", "title", "tr", "track", "ul", "wbr", "xmp",
    ]
    static let closesParagraph: Set<String> = [
        "address", "article", "aside", "blockquote", "center", "details", "dialog", "dir", "div", "dl", "fieldset", "figcaption",
        "figure", "footer", "header", "hgroup", "main", "menu", "nav", "ol", "p", "section", "summary", "ul", "pre", "listing",
        "form", "hr", "table", "xmp", "plaintext", "h1", "h2", "h3", "h4", "h5", "h6", "li", "dd", "dt",
    ]
    static let blockEndTags: Set<String> = [
        "address", "article", "aside", "blockquote", "button", "center", "details", "dialog", "dir", "div", "dl",
        "fieldset", "figcaption", "figure", "footer", "header", "hgroup", "listing", "main", "menu", "nav", "ol",
        "pre", "section", "summary", "ul",
    ]
    static let impliedEndTags: Set<String> = ["dd", "dt", "li", "optgroup", "option", "p", "rb", "rp", "rt", "rtc"]
    static let scopeBoundary: Set<String> = ["applet", "caption", "html", "table", "td", "th", "marquee", "object", "template"]
    static let tableContext: Set<String> = ["table", "tbody", "thead", "tfoot", "tr"]

    private enum FormattingEntry {
        case marker
        case element(HTMLNode)
    }

    private let root = HTMLNode.fragment()
    private var stack: [HTMLNode] = []
    private var formatting: [FormattingEntry] = []
    private var skipLeadingNewline = false

    init() { stack = [root] }

    private var current: HTMLNode { stack.last! }

    mutating func finish() -> HTMLNode { root }

    // MARK: Scope helpers

    private func inScope(_ names: Set<String>, extraBoundary: Set<String> = []) -> Bool {
        for node in stack.reversed() where node !== root {
            if names.contains(node.name) { return true }
            if TreeBuilder.scopeBoundary.contains(node.name) || extraBoundary.contains(node.name) { return false }
        }
        return false
    }

    private func inTableScope(_ names: Set<String>) -> Bool {
        for node in stack.reversed() where node !== root {
            if names.contains(node.name) { return true }
            if node.name == "table" || node.name == "html" || node.name == "template" { return false }
        }
        return false
    }

    private mutating func generateImpliedEndTags(except: String? = nil) {
        while current !== root, TreeBuilder.impliedEndTags.contains(current.name), current.name != except {
            stack.removeLast()
        }
    }

    private mutating func popUntil(_ names: Set<String>, explicit: Bool = false) {
        while current !== root {
            let popped = stack.removeLast()
            if names.contains(popped.name) {
                if explicit { popped.explicitlyClosed = true }
                break
            }
        }
    }

    private mutating func closeParagraphIfInButtonScope() {
        if inScope(["p"], extraBoundary: ["button"]) {
            generateImpliedEndTags(except: "p")
            popUntil(["p"])
        }
    }

    // MARK: Insertion

    private var lastTable: HTMLNode? { stack.last(where: { $0.name == "table" }) }

    private var shouldFosterParent: Bool { TreeBuilder.tableContext.contains(current.name) }

    static let tableStructure: Set<String> = ["caption", "colgroup", "col", "thead", "tbody", "tfoot", "tr", "td", "th"]

    private mutating func insert(_ node: HTMLNode) {
        if shouldFosterParent, !TreeBuilder.tableStructure.contains(node.name), let table = lastTable, let tableParent = table.parent {
            tableParent.insert(node, before: table)
        } else {
            current.append(node)
        }
    }

    @discardableResult
    private mutating func insertElement(_ name: String, _ attributes: [(name: String, value: String)]) -> HTMLNode {
        let node = HTMLNode.element(name, attributes)
        insert(node)
        if !TreeBuilder.voidElements.contains(name) { stack.append(node) }
        return node
    }

    private mutating func insertText(_ text: String) {
        var text = text
        if skipLeadingNewline {
            skipLeadingNewline = false
            if text.hasPrefix("\n") { text.removeFirst() }
        }
        guard !text.isEmpty else { return }
        let whitespaceOnly = text.allSatisfy { $0 == " " || $0 == "\n" || $0 == "\t" || $0 == "\u{0C}" }
        if TreeBuilder.tableContext.contains(current.name), whitespaceOnly {
            appendText(text, to: current)
            return
        }
        reconstructFormatting()
        if shouldFosterParent, let table = lastTable, let tableParent = table.parent {
            if let previous = table.previousSibling, previous.isText {
                previous.text += text
            } else {
                tableParent.insert(.text(text), before: table)
            }
        } else {
            appendText(text, to: current)
        }
    }

    private func appendText(_ text: String, to parent: HTMLNode) {
        if let last = parent.children.last, last.isText {
            last.text += text
        } else {
            parent.append(.text(text))
        }
    }

    private mutating func reconstructFormatting() {
        guard let lastIndex = formatting.indices.last else { return }
        if case .marker = formatting[lastIndex] { return }
        if case .element(let node) = formatting[lastIndex], stack.contains(where: { $0 === node }) { return }
        var index = lastIndex
        // Rewind to the earliest entry that is not on the stack.
        while index > 0 {
            let previous = formatting[index - 1]
            if case .marker = previous { break }
            if case .element(let node) = previous, stack.contains(where: { $0 === node }) { break }
            index -= 1
        }
        while index <= lastIndex {
            if case .element(let original) = formatting[index] {
                let copy = HTMLNode.element(original.name, original.attributes)
                insert(copy)
                stack.append(copy)
                formatting[index] = .element(copy)
            }
            index += 1
        }
    }

    private mutating func pushFormatting(_ node: HTMLNode) {
        formatting.append(.element(node))
    }

    private mutating func clearFormattingToMarker() {
        while let last = formatting.popLast() {
            if case .marker = last { break }
        }
    }

    // MARK: Token processing

    mutating func process(_ token: HTMLToken) {
        switch token {
        case .text(let text):
            insertText(text)
        case .startTag(let name, let attributes, let selfClosing):
            skipLeadingNewline = false
            startTag(name, attributes, selfClosing: selfClosing)
        case .endTag(let name):
            skipLeadingNewline = false
            endTag(name)
        }
    }

    private mutating func startTag(_ name: String, _ attributes: [(name: String, value: String)], selfClosing: Bool) {
        switch name {
        case "html", "body", "head", "frameset":
            return
        case "table":
            closeParagraphIfInButtonScope()
            insertElement(name, attributes)
            formatting.append(.marker)
        case "caption", "colgroup", "thead", "tbody", "tfoot":
            guard inTableScope(["table"]) else { return }
            popUntilTableContext(["table"])
            insertElement(name, attributes)
            if name == "caption" { formatting.append(.marker) }
        case "col":
            guard inTableScope(["table"]) else { return }
            insertElement(name, attributes)
        case "tr":
            guard inTableScope(["table"]) else { return }
            popUntilTableContext(["table", "tbody", "thead", "tfoot"])
            if current.name == "table" { insertElement("tbody", []) }
            insertElement(name, attributes)
        case "td", "th":
            guard inTableScope(["table"]) else { return }
            popUntilTableContext(["table", "tbody", "thead", "tfoot", "tr"])
            if current.name == "table" { insertElement("tbody", []) }
            if current.name != "tr" { insertElement("tr", []) }
            insertElement(name, attributes)
            formatting.append(.marker)
        case _ where TreeBuilder.headings.contains(name):
            closeParagraphIfInButtonScope()
            if TreeBuilder.headings.contains(current.name) { stack.removeLast() }
            insertElement(name, attributes)
        case "li", "dd", "dt":
            let siblings: Set<String> = name == "li" ? ["li"] : ["dd", "dt"]
            for node in stack.reversed() where node !== root {
                if siblings.contains(node.name) {
                    generateImpliedEndTags(except: node.name)
                    popUntil([node.name])
                    break
                }
                if TreeBuilder.special.contains(node.name), !["address", "div", "p"].contains(node.name) { break }
            }
            closeParagraphIfInButtonScope()
            insertElement(name, attributes)
        case "pre", "listing", "textarea":
            if name != "textarea" { closeParagraphIfInButtonScope() }
            insertElement(name, attributes)
            skipLeadingNewline = true
        case "a":
            if let existing = activeFormattingElement(named: "a") {
                adoptionAgency("a")
                formatting.removeAll(where: { if case .element(let n) = $0 { return n === existing } else { return false } })
                stack.removeAll(where: { $0 === existing })
            }
            reconstructFormatting()
            pushFormatting(insertElement(name, attributes))
        case "nobr":
            reconstructFormatting()
            pushFormatting(insertElement(name, attributes))
        case _ where TreeBuilder.formattingElements.contains(name):
            reconstructFormatting()
            pushFormatting(insertElement(name, attributes))
        case "applet", "marquee", "object":
            reconstructFormatting()
            insertElement(name, attributes)
            formatting.append(.marker)
        case "hr":
            closeParagraphIfInButtonScope()
            insertElement(name, attributes)
        case "image":
            startTag("img", attributes, selfClosing: selfClosing)
        case _ where TreeBuilder.closesParagraph.contains(name):
            closeParagraphIfInButtonScope()
            insertElement(name, attributes)
        default:
            reconstructFormatting()
            let node = insertElement(name, attributes)
            // Self-closing syntax on non-void (e.g. <svg/> foreign content) closes immediately.
            if selfClosing, !TreeBuilder.voidElements.contains(name), stack.last === node { stack.removeLast() }
        }
    }

    private mutating func popUntilTableContext(_ names: Set<String>) {
        while current !== root, !names.contains(current.name) {
            if current.name == "td" || current.name == "th" || current.name == "caption" { clearFormattingToMarker() }
            stack.removeLast()
        }
    }

    private func activeFormattingElement(named name: String) -> HTMLNode? {
        for entry in formatting.reversed() {
            switch entry {
            case .marker: return nil
            case .element(let node) where node.name == name: return node
            default: continue
            }
        }
        return nil
    }

    private mutating func endTag(_ name: String) {
        switch name {
        case "html", "body", "head":
            return
        case "p":
            if !inScope(["p"], extraBoundary: ["button"]) {
                insertElement("p", [])
            }
            generateImpliedEndTags(except: "p")
            popUntil(["p"], explicit: true)
        case "li":
            guard inScope(["li"], extraBoundary: ["ol", "ul"]) else { return }
            generateImpliedEndTags(except: "li")
            popUntil(["li"], explicit: true)
        case "dd", "dt":
            guard inScope([name]) else { return }
            generateImpliedEndTags(except: name)
            popUntil([name], explicit: true)
        case _ where TreeBuilder.headings.contains(name):
            guard inScope(TreeBuilder.headings) else { return }
            generateImpliedEndTags()
            popUntil(TreeBuilder.headings, explicit: true)
        case "table":
            guard inTableScope(["table"]) else { return }
            popUntilTableContext(["table"])
            stack.removeLast()
            clearFormattingToMarker()
        case "tbody", "thead", "tfoot", "tr", "caption", "colgroup":
            guard inTableScope([name]) else { return }
            popUntilTableContext([name])
            stack.removeLast()
            if name == "caption" { clearFormattingToMarker() }
        case "td", "th":
            guard inTableScope([name]) else { return }
            generateImpliedEndTags()
            popUntil([name], explicit: true)
            clearFormattingToMarker()
        case "br":
            reconstructFormatting()
            insertElement("br", [])
        case _ where TreeBuilder.blockEndTags.contains(name):
            guard inScope([name]) else { return }
            generateImpliedEndTags()
            popUntil([name], explicit: true)
        case "applet", "marquee", "object":
            guard inScope([name]) else { return }
            generateImpliedEndTags()
            popUntil([name])
            clearFormattingToMarker()
        case _ where TreeBuilder.formattingElements.contains(name):
            adoptionAgency(name)
        default:
            anyOtherEndTag(name)
        }
    }

    private mutating func anyOtherEndTag(_ name: String) {
        for node in stack.reversed() where node !== root {
            if node.name == name {
                generateImpliedEndTags(except: name)
                while let popped = stack.popLast(), popped !== node {}
                node.explicitlyClosed = true
                return
            }
            if TreeBuilder.special.contains(node.name) { return }
        }
    }

    /// The HTML5 adoption agency algorithm (handles `<b>1<i>2</b>3</i>` etc.).
    private mutating func adoptionAgency(_ subject: String) {
        if current.name == subject, !formatting.contains(where: { if case .element(let n) = $0 { return n === current } else { return false } }) {
            stack.removeLast().explicitlyClosed = true
            return
        }
        for _ in 0..<8 {
            guard let formattingElement = activeFormattingElement(named: subject) else {
                anyOtherEndTag(subject)
                return
            }
            guard let stackIndex = stack.firstIndex(where: { $0 === formattingElement }) else {
                removeFormatting(formattingElement)
                return
            }
            guard inScope([subject]) else { return }

            let furthestBlock = stack[(stackIndex + 1)...].first(where: { TreeBuilder.special.contains($0.name) })
            guard let furthestBlock else {
                stack.removeSubrange(stackIndex...)
                removeFormatting(formattingElement)
                formattingElement.explicitlyClosed = true
                return
            }

            let commonAncestor = stack[stackIndex - 1]
            var bookmark = formattingIndex(of: formattingElement)!
            var node = furthestBlock
            var lastNode = furthestBlock
            var nodeIndex = stack.firstIndex(where: { $0 === furthestBlock })!
            var inner = 0
            while true {
                inner += 1
                nodeIndex -= 1
                node = stack[nodeIndex]
                if node === formattingElement { break }
                if inner > 3, let fi = formattingIndex(of: node) {
                    formatting.remove(at: fi)
                    if fi < bookmark { bookmark -= 1 }
                }
                guard let fi = formattingIndex(of: node) else {
                    stack.remove(at: nodeIndex)
                    continue
                }
                let replacement = HTMLNode.element(node.name, node.attributes)
                formatting[fi] = .element(replacement)
                stack[nodeIndex] = replacement
                node = replacement
                if lastNode === furthestBlock { bookmark = fi + 1 }
                node.append(lastNode)
                lastNode = node
            }

            if TreeBuilder.tableContext.contains(commonAncestor.name), let table = lastTable, let parent = table.parent {
                parent.insert(lastNode, before: table)
            } else {
                commonAncestor.append(lastNode)
            }

            let newElement = HTMLNode.element(formattingElement.name, formattingElement.attributes)
            formattingElement.explicitlyClosed = true
            newElement.explicitlyClosed = true
            for child in furthestBlock.children { newElement.append(child) }
            furthestBlock.append(newElement)

            if let fi = formattingIndex(of: formattingElement) {
                formatting.remove(at: fi)
                if fi < bookmark { bookmark -= 1 }
            }
            formatting.insert(.element(newElement), at: min(bookmark, formatting.count))

            stack.removeAll(where: { $0 === formattingElement })
            if let fbIndex = stack.firstIndex(where: { $0 === furthestBlock }) {
                stack.insert(newElement, at: fbIndex + 1)
            }
        }
    }

    private func formattingIndex(of node: HTMLNode) -> Int? {
        formatting.firstIndex(where: { if case .element(let n) = $0 { return n === node } else { return false } })
    }

    private mutating func removeFormatting(_ node: HTMLNode) {
        if let index = formattingIndex(of: node) { formatting.remove(at: index) }
    }
}
