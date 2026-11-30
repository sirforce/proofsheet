import Foundation
import cmark_gfm
import cmark_gfm_extensions

/// Markdown lint (spec §19.9): an in-house rule set modeled on markdownlint, with its rule IDs
/// and aliases. Issues are suggestions; a fix is offered only where it's unambiguous and
/// changes only the issue's characters. Ranges are UTF-16.
public struct LintIssue: Sendable, Equatable {
    public var rule: String
    /// 1-based line.
    public var line: Int
    public var range: NSRange?
    public var message: String
    public var fix: TextSearch.Edit?

    public var alias: String { MarkdownLint.rules.first { $0.id == rule }?.aliases.first ?? "" }
}

public struct LintConfiguration: Sendable, Equatable {
    public var enabled: Set<String>
    /// MD024 compares headings among siblings only (Proofsheet's default, spec §19.9; a
    /// markdownlint config file uses markdownlint's default, the whole document, unless it
    /// sets `siblings_only`).
    public var duplicateHeadingsAmongSiblingsOnly = true
    /// Rules and options in a config file that Proofsheet doesn't know (listed once in the report).
    public var ignored: [String] = []

    public static let standard = LintConfiguration(enabled: Set(MarkdownLint.rules.filter(\.onByDefault).map(\.id)))

    public init(enabled: Set<String>, ignored: [String] = [], duplicateHeadingsAmongSiblingsOnly: Bool = true) {
        self.enabled = enabled
        self.ignored = ignored
        self.duplicateHeadingsAmongSiblingsOnly = duplicateHeadingsAmongSiblingsOnly
    }

    /// `.markdownlint.json`, `.markdownlint.jsonc` or `.markdownlint.yaml` in `folder` (else the defaults).
    public static func load(from folder: URL) -> LintConfiguration {
        for name in [".markdownlint.json", ".markdownlint.jsonc", ".markdownlint.yaml", ".markdownlint.yml"] {
            let url = folder.appending(path: name)
            guard let data = try? Data(contentsOf: url), let text = String(data: data, encoding: .utf8) else { continue }
            return parse(text, yaml: name.hasSuffix("yaml") || name.hasSuffix("yml"))
        }
        return .standard
    }

    static func parse(_ text: String, yaml: Bool) -> LintConfiguration {
        var settings: [String: Any] = [:]
        if yaml {
            for line in text.split(whereSeparator: \.isNewline) where !line.hasPrefix(" ") && !line.hasPrefix("#") {
                let parts = line.split(separator: ":", maxSplits: 1).map { $0.trimmingCharacters(in: .whitespaces) }
                guard parts.count == 2 else { continue }
                let value = parts[1].split(separator: "#").first.map { $0.trimmingCharacters(in: .whitespaces) } ?? ""
                settings[parts[0]] = value == "true" ? true : value == "false" ? false : (value.isEmpty ? ["options": true] : value)
            }
        } else if let data = stripJSONComments(text).data(using: .utf8),
                  let object = try? JSONSerialization.jsonObject(with: data) as? [String: Any] {
            settings = object
        }
        var enabled = (settings["default"] as? Bool) == false ? Set<String>() : Set(MarkdownLint.rules.filter(\.onByDefault).map(\.id))
        var ignored: [String] = []
        var siblingsOnly = false
        for (key, value) in settings.sorted(by: { $0.key < $1.key }) where key != "default" && key != "$schema" && key != "extends" {
            let named = MarkdownLint.rules(named: key)
            guard !named.isEmpty else {
                ignored.append(key)
                continue
            }
            for rule in named {
                if let on = value as? Bool {
                    if on { enabled.insert(rule.id) } else { enabled.remove(rule.id) }
                } else {
                    enabled.insert(rule.id) // an options object turns a rule on; its options aren't used
                }
            }
            if let options = value as? [String: Any] {
                if named.contains(where: { $0.id == "MD024" }), let siblings = options["siblings_only"] as? Bool {
                    siblingsOnly = siblings
                    if options.count > 1 { ignored.append("\(key) options") }
                } else if !options.isEmpty {
                    ignored.append("\(key) options")
                }
            }
        }
        return LintConfiguration(enabled: enabled, ignored: ignored, duplicateHeadingsAmongSiblingsOnly: siblingsOnly)
    }

    static func stripJSONComments(_ text: String) -> String {
        var result = "", inString = false, escaped = false
        var index = text.startIndex
        while index < text.endIndex {
            let c = text[index]
            let next = text.index(after: index) < text.endIndex ? text[text.index(after: index)] : nil
            if inString {
                result.append(c)
                if escaped { escaped = false } else if c == "\\" { escaped = true } else if c == "\"" { inString = false }
                index = text.index(after: index)
            } else if c == "\"" {
                inString = true
                result.append(c)
                index = text.index(after: index)
            } else if c == "/", next == "/" {
                while index < text.endIndex, text[index] != "\n" { index = text.index(after: index) }
            } else if c == "/", next == "*" {
                index = text.index(index, offsetBy: 2)
                while index < text.endIndex, !text[index...].hasPrefix("*/") { index = text.index(after: index) }
                index = text.index(index, offsetBy: 2, limitedBy: text.endIndex) ?? text.endIndex
            } else {
                result.append(c)
                index = text.index(after: index)
            }
        }
        return result
    }
}

public enum MarkdownLint {
    public struct Rule: Sendable, Equatable {
        public var id: String
        public var aliases: [String]
        public var tags: [String]
        public var onByDefault: Bool
        public var summary: String
    }

    public static let rules: [Rule] = [
        Rule(id: "MD001", aliases: ["heading-increment", "header-increment"], tags: ["headings"], onByDefault: true, summary: "Heading levels increase by one"),
        Rule(id: "MD003", aliases: ["heading-style", "header-style"], tags: ["headings"], onByDefault: true, summary: "Consistent heading style"),
        Rule(id: "MD004", aliases: ["ul-style"], tags: ["bullet", "ul"], onByDefault: true, summary: "Consistent bullet marker"),
        Rule(id: "MD009", aliases: ["no-trailing-spaces"], tags: ["whitespace"], onByDefault: true, summary: "Trailing spaces"),
        Rule(id: "MD010", aliases: ["no-hard-tabs"], tags: ["whitespace", "hard_tab"], onByDefault: false, summary: "Hard tabs"),
        Rule(id: "MD012", aliases: ["no-multiple-blanks"], tags: ["whitespace", "blank_lines"], onByDefault: true, summary: "Multiple consecutive blank lines"),
        Rule(id: "MD022", aliases: ["blanks-around-headings", "blanks-around-headers"], tags: ["headings", "blank_lines"], onByDefault: true, summary: "Blank lines around headings"),
        Rule(id: "MD024", aliases: ["no-duplicate-heading", "no-duplicate-header"], tags: ["headings"], onByDefault: true, summary: "Duplicate headings among siblings"),
        Rule(id: "MD025", aliases: ["single-title", "single-h1"], tags: ["headings"], onByDefault: true, summary: "More than one top-level heading"),
        Rule(id: "MD031", aliases: ["blanks-around-fences"], tags: ["code", "blank_lines"], onByDefault: true, summary: "Blank lines around code fences"),
        Rule(id: "MD032", aliases: ["blanks-around-lists"], tags: ["bullet", "ul", "ol", "blank_lines"], onByDefault: true, summary: "Blank lines around lists"),
        Rule(id: "MD034", aliases: ["no-bare-urls"], tags: ["links", "url"], onByDefault: false, summary: "Bare URLs"),
        Rule(id: "MD040", aliases: ["fenced-code-language"], tags: ["code", "language"], onByDefault: true, summary: "Code fence without a language"),
        Rule(id: "MD042", aliases: ["no-empty-links"], tags: ["links"], onByDefault: true, summary: "Empty links"),
        Rule(id: "MD045", aliases: ["no-alt-text"], tags: ["accessibility", "images"], onByDefault: true, summary: "Images without alt text"),
        Rule(id: "MD047", aliases: ["single-trailing-newline"], tags: ["blank_lines"], onByDefault: false, summary: "File should end with a newline"),
    ]

    /// Rules a configuration key names: an ID, an alias or a tag (case-insensitive).
    public static func rules(named key: String) -> [Rule] {
        let key = key.lowercased()
        return rules.filter { $0.id.lowercased() == key || $0.aliases.contains(key) || $0.tags.contains(key) }
    }

    private static let registerExtensions: Void = { cmark_gfm_core_extensions_ensure_registered() }()

    // MARK: The document's structure, once

    struct Block {
        enum Kind { case heading(level: Int, setext: Bool, text: String), fence(info: String), list(marker: Character?), other }
        var kind: Kind
        var startLine: Int
        var endLine: Int
        var isTopLevel: Bool
    }

    struct Model {
        var lines: [String]
        var lineStarts: [Int]
        var endings: [String]
        var blocks: [Block] = []
        /// Lines inside fenced or indented code (1-based).
        var codeLines: Set<Int> = []
        var frontMatterEnd = 0
        var frontMatterTitle = false
        var links: [(text: String, destination: String, line: Int, isImage: Bool)] = []
    }

    static func model(_ text: String) -> Model {
        let ns = text as NSString
        let tableLines = MarkdownTable.lines(of: ns)
        var model = Model(lines: tableLines.map { ns.substring(with: $0.range) }, lineStarts: tableLines.map(\.range.location),
                          endings: tableLines.map(\.ending))
        if let matter = FrontMatterProperties.read(text) {
            model.frontMatterEnd = ns.substring(to: matter.insertionPoint).components(separatedBy: "\n").count
            model.frontMatterTitle = matter.properties.contains { $0.key == "title" }
        }
        let markdown = RenderedText.blankingFrontMatter(text)
        _ = registerExtensions
        guard let parser = cmark_parser_new(CMARK_OPT_DEFAULT | CMARK_OPT_FOOTNOTES) else { return model }
        defer { cmark_parser_free(parser) }
        for name in ["table", "strikethrough", "autolink"] {
            if let ext = cmark_find_syntax_extension(name) { cmark_parser_attach_syntax_extension(parser, ext) }
        }
        cmark_parser_feed(parser, markdown, markdown.utf8.count)
        guard let document = cmark_parser_finish(parser), let iterator = cmark_iter_new(document) else { return model }
        defer { cmark_iter_free(iterator); cmark_node_free(document) }
        var linkStack: [(node: UnsafeMutablePointer<cmark_node>, text: String, line: Int)] = []
        var paragraphLine = 0, softBreaks = 0
        while true {
            let event = cmark_iter_next(iterator)
            if event == CMARK_EVENT_DONE { break }
            guard let node = cmark_iter_get_node(iterator) else { continue }
            let type = cmark_node_get_type(node)
            let start = Int(cmark_node_get_start_line(node)), end = Int(cmark_node_get_end_line(node))
            let isTopLevel = cmark_node_parent(node).map { cmark_node_get_type($0) == CMARK_NODE_DOCUMENT } ?? false
            if event == CMARK_EVENT_ENTER {
                switch type {
                case CMARK_NODE_HEADING:
                    let line = start - 1 < model.lines.count ? unquoted(model.lines[start - 1]).1 : ""
                    let setext = !line.trimmingCharacters(in: .whitespaces).hasPrefix("#")
                    model.blocks.append(Block(kind: .heading(level: Int(cmark_node_get_heading_level(node)), setext: setext,
                                                             text: rawHeadingText(line, setext: setext)), startLine: start, endLine: end, isTopLevel: isTopLevel))
                    paragraphLine = start; softBreaks = 0
                case CMARK_NODE_CODE_BLOCK:
                    let fenced = cmark_node_get_fence_info(node).map { _ in true } ?? false
                    var length: Int32 = 0, offset: Int32 = 0
                    var character: CChar = 0
                    let isFenced = fenced && cmark_node_get_fenced(node, &length, &offset, &character) != 0
                    if end >= start { model.codeLines.formUnion(start...end) }
                    if isFenced {
                        let info = cmark_node_get_fence_info(node).map { String(cString: $0) } ?? ""
                        model.blocks.append(Block(kind: .fence(info: info), startLine: start, endLine: end, isTopLevel: isTopLevel))
                    }
                case CMARK_NODE_LIST:
                    var marker: Character?
                    if cmark_node_get_list_type(node) == CMARK_BULLET_LIST, start - 1 < model.lines.count {
                        marker = unquoted(model.lines[start - 1]).1.trimmingCharacters(in: .whitespaces).first
                    }
                    // Blank lines around lists apply to any list not nested in another list (top level or in a quote).
                    let nested = cmark_node_parent(node).map { cmark_node_get_type($0) == CMARK_NODE_ITEM } ?? false
                    model.blocks.append(Block(kind: .list(marker: marker), startLine: start, endLine: end, isTopLevel: !nested))
                case CMARK_NODE_PARAGRAPH:
                    paragraphLine = start; softBreaks = 0
                case CMARK_NODE_SOFTBREAK, CMARK_NODE_LINEBREAK:
                    softBreaks += 1
                case CMARK_NODE_LINK, CMARK_NODE_IMAGE:
                    linkStack.append((node, "", paragraphLine + softBreaks))
                case CMARK_NODE_TEXT, CMARK_NODE_CODE:
                    if !linkStack.isEmpty { linkStack[linkStack.count - 1].text += cmark_node_get_literal(node).map { String(cString: $0) } ?? "" }
                default: break
                }
            } else if event == CMARK_EVENT_EXIT, type == CMARK_NODE_LINK || type == CMARK_NODE_IMAGE, let open = linkStack.popLast() {
                let url = cmark_node_get_url(node).map { String(cString: $0) } ?? ""
                model.links.append((open.text, url, open.line, type == CMARK_NODE_IMAGE))
                if !linkStack.isEmpty { linkStack[linkStack.count - 1].text += open.text }
            }
        }
        // cmark counts a blank line after a list as part of it; a block ends at its last text.
        for index in model.blocks.indices {
            while model.blocks[index].endLine > model.blocks[index].startLine, model.blocks[index].endLine <= model.lines.count,
                  isBlankLine(model.lines[model.blocks[index].endLine - 1]) {
                model.blocks[index].endLine -= 1
            }
        }
        return model
    }

    /// A heading's text as written (markdownlint compares source text, escapes and link syntax
    /// included): no `#` markers, closing sequence or surrounding spaces.
    static func rawHeadingText(_ line: String, setext: Bool) -> String {
        var text = line.trimmingCharacters(in: .whitespaces)
        guard !setext else { return text }
        text = String(text.drop(while: { $0 == "#" })).trimmingCharacters(in: .whitespaces)
        let hashes = text.reversed().prefix(while: { $0 == "#" }).count
        if hashes > 0 {
            let before = text.dropLast(hashes)
            if before.isEmpty || before.last == " " || before.last == "\t" { text = String(before) }
        }
        return text.trimmingCharacters(in: .whitespaces)
    }

    static func plainText(of node: UnsafeMutablePointer<cmark_node>) -> String {
        var text = ""
        guard let iterator = cmark_iter_new(node) else { return text }
        defer { cmark_iter_free(iterator) }
        while cmark_iter_next(iterator) != CMARK_EVENT_DONE {
            guard let child = cmark_iter_get_node(iterator), child != node, cmark_iter_get_event_type(iterator) == CMARK_EVENT_ENTER else { continue }
            let type = cmark_node_get_type(child)
            if type == CMARK_NODE_TEXT || type == CMARK_NODE_CODE { text += cmark_node_get_literal(child).map { String(cString: $0) } ?? "" }
        }
        return text.trimmingCharacters(in: .whitespaces)
    }

    /// markdownlint's blank line: nothing but whitespace, HTML comments and `>` quote markers.
    static func isBlankLine(_ line: String) -> Bool {
        var text = line.replacingOccurrences(of: "<!--.*?-->", with: "", options: .regularExpression)
        if let open = text.range(of: "<!--") { text = String(text[..<open.lowerBound]) }
        if let close = text.range(of: "-->") { text = String(text[close.upperBound...]) }
        return text.allSatisfy { $0.isWhitespace || $0 == ">" }
    }

    /// A line without its block-quote markers: the prefix's UTF-16 length and the rest.
    static func unquoted(_ line: String) -> (Int, String) {
        var rest = Substring(line)
        var consumed = 0
        while true {
            let spaces = rest.prefix(while: { $0 == " " }).count
            guard spaces < 4, rest.dropFirst(spaces).first == ">" else { break }
            var take = spaces + 1
            if rest.dropFirst(take).first == " " { take += 1 }
            consumed += take
            rest = rest.dropFirst(take)
        }
        return (consumed, String(rest))
    }

    // MARK: Checking

    public static func lint(_ text: String, configuration: LintConfiguration = .standard) -> [LintIssue] {
        let model = model(text)
        let on = configuration.enabled
        var issues: [LintIssue] = []
        func lineRange(_ line: Int) -> NSRange? {
            guard line >= 1, line <= model.lines.count else { return nil }
            return NSRange(location: model.lineStarts[line - 1], length: (model.lines[line - 1] as NSString).length)
        }
        func isBlank(_ line: Int) -> Bool { line < 1 || line > model.lines.count || isBlankLine(model.lines[line - 1]) }
        let dominant = EditableText.dominantLineEnding(in: text).rawValue
        func insertBlankLine(after line: Int) -> TextSearch.Edit? {
            guard let range = lineRange(line) else { return nil }
            let ending = model.endings[line - 1].isEmpty ? dominant : model.endings[line - 1]
            return TextSearch.Edit(range: NSRange(location: NSMaxRange(range) + (model.endings[line - 1] as NSString).length, length: 0), replacement: ending)
        }
        func insertBlankLine(before line: Int) -> TextSearch.Edit? {
            guard let range = lineRange(line) else { return nil }
            let ending = line >= 2 && !model.endings[line - 2].isEmpty ? model.endings[line - 2] : dominant
            return TextSearch.Edit(range: NSRange(location: range.location, length: 0), replacement: ending)
        }
        let headings = model.blocks.compactMap { block -> (level: Int, setext: Bool, text: String, line: Int, top: Bool)? in
            if case .heading(let level, let setext, let text) = block.kind { return (level, setext, text, block.startLine, block.isTopLevel) }
            return nil
        }

        // MD001: levels go up by one.
        if on.contains("MD001") {
            var previous: Int?
            for heading in headings {
                if let previous, heading.level > previous + 1, let range = lineRange(heading.line) {
                    var fix: TextSearch.Edit?
                    if !heading.setext, let hashes = (model.lines[heading.line - 1] as NSString).range(of: "^ {0,3}#+", options: .regularExpression).toOptional {
                        let indent = (model.lines[heading.line - 1] as NSString).substring(to: hashes.location + hashes.length).prefix(while: { $0 == " " })
                        fix = TextSearch.Edit(range: NSRange(location: range.location + indent.count, length: hashes.length - indent.count),
                                              replacement: String(repeating: "#", count: previous + 1))
                    }
                    issues.append(LintIssue(rule: "MD001", line: heading.line, range: range,
                                            message: String(localized: "Heading level jumps from \(previous) to \(heading.level) (expected \(previous + 1))."), fix: fix))
                }
                previous = heading.level
            }
        }
        // MD003: one heading style, set by the first heading: ATX (# H), closed ATX (# H #) or setext.
        if on.contains("MD003") {
            func style(_ heading: (level: Int, setext: Bool, text: String, line: Int, top: Bool)) -> String {
                if heading.setext { return "setext" }
                let text = unquoted(model.lines[heading.line - 1]).1.trimmingCharacters(in: .whitespaces)
                let hashes = text.reversed().prefix(while: { $0 == "#" }).count
                guard hashes > 0, hashes < text.count else { return "atx" }
                let before = text.dropLast(hashes)
                guard let last = before.last, last == " " || last == "\t" else { return "atx" }
                return before.trimmingCharacters(in: .whitespaces).hasSuffix("\\") ? "atx" : "atx_closed"
            }
            if let first = headings.first {
                let expected = style(first)
                for heading in headings where style(heading) != expected {
                    let name = ["atx": "# Heading", "atx_closed": "# Heading #", "setext": String(localized: "underlined")][expected] ?? expected
                    issues.append(LintIssue(rule: "MD003", line: heading.line, range: lineRange(heading.line),
                                            message: String(localized: "Use the same heading style as the first heading (\(name))."), fix: nil))
                }
            }
        }
        // MD004: one bullet marker (the first list sets it).
        if on.contains("MD004") {
            var expected: Character?
            for block in model.blocks {
                guard case .list(let marker?) = block.kind else { continue }
                // Every item line of this list at its own indentation (inside any block quotes).
                let (_, first) = unquoted(model.lines[block.startLine - 1])
                let indent = first.prefix(while: { $0 == " " }).count
                for line in block.startLine...block.endLine where line <= model.lines.count && !model.codeLines.contains(line) {
                    let (quote, text) = unquoted(model.lines[line - 1])
                    guard text.prefix(while: { $0 == " " }).count == indent, let c = text.dropFirst(indent).first, "-*+".contains(c),
                          text.dropFirst(indent + 1).first == " " else { continue }
                    if expected == nil { expected = marker }
                    if let expected, c != expected {
                        let location = model.lineStarts[line - 1] + quote + indent
                        issues.append(LintIssue(rule: "MD004", line: line, range: NSRange(location: location, length: 1),
                                                message: String(localized: "Use “\(String(expected))” for bullets, like the first list."),
                                                fix: TextSearch.Edit(range: NSRange(location: location, length: 1), replacement: String(expected))))
                    }
                }
            }
        }
        // MD009 trailing spaces (two spaces are a hard break), MD010 tabs, MD012 blank runs.
        var blankRun = 0
        for (index, line) in model.lines.enumerated() {
            let number = index + 1
            let inCode = model.codeLines.contains(number)
            if on.contains("MD009"), !inCode, number > model.frontMatterEnd {
                let trailing = line.reversed().prefix(while: { $0 == " " || $0 == "\t" }).count
                let isHardBreak = trailing == 2 && line.hasSuffix("  ") && !line.trimmingCharacters(in: .whitespaces).isEmpty
                if trailing > 0, !isHardBreak {
                    let length = (line as NSString).length
                    let range = NSRange(location: model.lineStarts[index] + length - trailing, length: trailing)
                    issues.append(LintIssue(rule: "MD009", line: number, range: range,
                                            message: String(localized: "\(trailing) trailing spaces (two make a line break)."),
                                            fix: TextSearch.Edit(range: range, replacement: "")))
                }
            }
            if on.contains("MD010"), let tab = (line as NSString).range(of: "\t").toOptional {
                let range = NSRange(location: model.lineStarts[index] + tab.location, length: 1)
                issues.append(LintIssue(rule: "MD010", line: number, range: range, message: String(localized: "Hard tab."),
                                        fix: inCode ? nil : TextSearch.Edit(range: range, replacement: "    ")))
            }
            if line.trimmingCharacters(in: .whitespaces).isEmpty, !inCode, number > model.frontMatterEnd {
                blankRun += 1
                if on.contains("MD012"), blankRun > 1 {
                    let range = NSRange(location: model.lineStarts[index], length: (line as NSString).length + (model.endings[index] as NSString).length)
                    issues.append(LintIssue(rule: "MD012", line: number, range: range, message: String(localized: "More than one blank line."),
                                            fix: TextSearch.Edit(range: range, replacement: "")))
                }
            } else {
                blankRun = 0
            }
        }
        // MD022 headings, MD031 fences, MD032 lists: blank lines around.
        for block in model.blocks {
            let (rule, name): (String, String)
            switch block.kind {
            case .heading: (rule, name) = ("MD022", String(localized: "heading"))
            case .fence: (rule, name) = ("MD031", String(localized: "code fence"))
            case .list: guard block.isTopLevel else { continue }; (rule, name) = ("MD032", String(localized: "list"))
            case .other: continue
            }
            guard on.contains(rule) else { continue }
            if block.startLine > model.frontMatterEnd + 1, !isBlank(block.startLine - 1) {
                issues.append(LintIssue(rule: rule, line: block.startLine, range: lineRange(block.startLine),
                                        message: String(localized: "Add a blank line before this \(name)."), fix: insertBlankLine(before: block.startLine)))
            }
            if block.endLine < model.lines.count, !isBlank(block.endLine + 1) {
                issues.append(LintIssue(rule: rule, line: block.endLine, range: lineRange(block.endLine),
                                        message: String(localized: "Add a blank line after this \(name)."), fix: insertBlankLine(after: block.endLine)))
            }
        }
        // MD024: duplicate heading text, among siblings or in the whole document (markdownlint's
        // algorithm: one list per level, cleared when a shallower heading starts a new branch).
        if on.contains("MD024") {
            var known: [Int: [String]] = [1: []]
            var lastLevel = 1
            var whole: [String] = []
            for heading in headings {
                let duplicate: Bool
                if configuration.duplicateHeadingsAmongSiblingsOnly {
                    while lastLevel < heading.level { lastLevel += 1; known[lastLevel] = [] }
                    while lastLevel > heading.level { known[lastLevel] = []; lastLevel -= 1 }
                    duplicate = known[heading.level, default: []].contains(heading.text)
                    if !duplicate { known[heading.level, default: []].append(heading.text) }
                } else {
                    duplicate = whole.contains(heading.text)
                    if !duplicate { whole.append(heading.text) }
                }
                if duplicate {
                    issues.append(LintIssue(rule: "MD024", line: heading.line, range: lineRange(heading.line),
                                            message: String(localized: "Another heading has the same text."), fix: nil))
                }
            }
        }
        // MD025 (markdownlint's definition): if a front matter title exists, or nothing but blank
        // lines and HTML comments comes before the first H1, every other H1 is an issue.
        if on.contains("MD025") {
            let h1s = headings.filter { $0.level == 1 && !$0.text.contains("](#tab/") } // DocFX tabs aren't headings
            if let first = h1s.first {
                let beforeIsEmpty = (model.frontMatterEnd + 1 ..< first.line).allSatisfy { isBlankLine(model.lines[$0 - 1]) }
                if model.frontMatterTitle || beforeIsEmpty {
                    for heading in h1s.dropFirst(model.frontMatterTitle ? 0 : 1) {
                        issues.append(LintIssue(rule: "MD025", line: heading.line, range: lineRange(heading.line),
                                                message: model.frontMatterTitle ? String(localized: "The front matter title is already the top-level heading.")
                                                    : String(localized: "More than one top-level (#) heading."), fix: nil))
                    }
                }
            }
        }
        // MD034: bare URLs (autolinked without <> or brackets).
        if on.contains("MD034") {
            for link in model.links where !link.isImage && link.text == link.destination && link.destination.hasPrefix("http") {
                if let range = lineRange(link.line), (model.lines[link.line - 1] as NSString).range(of: "<" + link.destination + ">").location == NSNotFound {
                    issues.append(LintIssue(rule: "MD034", line: link.line, range: range, message: String(localized: "Bare URL: put it in <> or a link."), fix: nil))
                }
            }
        }
        // MD040: fences without a language.
        if on.contains("MD040") {
            for block in model.blocks {
                guard case .fence(let info) = block.kind, info.trimmingCharacters(in: .whitespaces).isEmpty else { continue }
                issues.append(LintIssue(rule: "MD040", line: block.startLine, range: lineRange(block.startLine),
                                        message: String(localized: "Name the code's language after the fence (```swift)."), fix: nil))
            }
        }
        // MD042 empty links, MD045 images without alt text.
        for link in model.links {
            if on.contains("MD042"), !link.isImage, link.destination.isEmpty || link.destination == "#" {
                issues.append(LintIssue(rule: "MD042", line: link.line, range: lineRange(link.line), message: String(localized: "Empty link."), fix: nil))
            }
            if on.contains("MD045"), link.isImage, link.text.trimmingCharacters(in: .whitespaces).isEmpty {
                issues.append(LintIssue(rule: "MD045", line: link.line, range: lineRange(link.line),
                                        message: String(localized: "Describe the image in its alt text, for people who can't see it."), fix: nil))
            }
        }
        // MD047: ends with a newline (off by default: adding one is a byte change).
        if on.contains("MD047"), !text.isEmpty, !(text.hasSuffix("\n") || text.hasSuffix("\r")), let last = model.lines.last, !isBlankLine(last) {
            let length = (text as NSString).length
            issues.append(LintIssue(rule: "MD047", line: model.lines.count, range: NSRange(location: length, length: 0),
                                    message: String(localized: "The file doesn't end with a newline."),
                                    fix: TextSearch.Edit(range: NSRange(location: length, length: 0), replacement: dominant)))
        }
        return issues.sorted { ($0.line, $0.rule) < ($1.line, $1.rule) }
    }
}

private extension NSRange {
    var toOptional: NSRange? { location == NSNotFound ? nil : self }
}
