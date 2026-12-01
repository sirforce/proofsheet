import Foundation
import cmark_gfm
import cmark_gfm_extensions

/// Find in Folder (spec §19.1.2): what to look for.
public struct FolderQuery: Sendable, Equatable {
    public enum Mode: String, Sendable, CaseIterable {
        case contains, startsWith, wholeWord
    }

    /// Rendered: what the reader sees (no markup; link text, not URLs). Source: the raw text,
    /// front matter included.
    public enum Scope: String, Sendable, CaseIterable {
        case rendered, source
    }

    public var text: String
    public var mode: Mode
    public var ignoresCase: Bool
    public var isRegularExpression: Bool
    public var scope: Scope

    public init(text: String, mode: Mode = .contains, ignoresCase: Bool = true, isRegularExpression: Bool = false, scope: Scope = .rendered) {
        self.text = text
        self.mode = mode
        self.ignoresCase = ignoresCase
        self.isRegularExpression = isRegularExpression
        self.scope = scope
    }

    public struct InvalidPattern: Error, Equatable, Sendable {
        public let message: String
    }

    public func expression() throws -> NSRegularExpression {
        var source = isRegularExpression ? text : NSRegularExpression.escapedPattern(for: text)
        switch mode {
        case .contains: break
        case .startsWith: source = "\\b(?:" + source + ")"
        case .wholeWord: source = "\\b(?:" + source + ")\\b"
        }
        var options: NSRegularExpression.Options = [.anchorsMatchLines]
        if ignoresCase { options.insert(.caseInsensitive) }
        do {
            return try NSRegularExpression(pattern: source, options: options)
        } catch {
            throw InvalidPattern(message: String(localized: "Invalid regular expression"))
        }
    }
}

/// One file prepared for searching: its source and the text it renders to, with lines mapped
/// back to source lines.
public struct SearchDocument: Sendable {
    public let path: String
    public let source: String
    let sourceLineStarts: [Int]
    let renderedText: String
    let renderedLineStarts: [Int]
    /// Source line (1-based) of each rendered line.
    let renderedLineSources: [Int]
    /// The file's headings with their anchors (Open Quickly, spec §20.4).
    public let headings: [SearchHeading]

    public init(path: String, source: String) {
        self.path = path
        self.source = source
        sourceLineStarts = Self.lineStarts(source)
        let lines = RenderedText.lines(of: source)
        renderedText = lines.map(\.text).joined(separator: "\n")
        renderedLineStarts = Self.lineStarts(renderedText)
        renderedLineSources = lines.map(\.sourceLine)
        var used: Set<String> = []
        var headings: [SearchHeading] = []
        for line in lines where line.headingLevel > 0 {
            // The renderer's anchors: GitHub's slug, numbered when repeated.
            let base = GitHubFilters.slug(line.text)
            var anchor = base
            var counter = 1
            while used.contains(anchor) { anchor = "\(base)-\(counter)"; counter += 1 }
            used.insert(anchor)
            headings.append(SearchHeading(level: line.headingLevel, text: line.text, line: line.sourceLine, anchor: anchor))
        }
        self.headings = headings
    }

    /// The rendered text, for substring search (Open Quickly).
    public var text: String { renderedText }

    /// Source line of a UTF-16 offset in `text`.
    public func sourceLine(ofTextOffset offset: Int) -> Int {
        let index = Self.line(of: offset, in: renderedLineStarts)
        return index < renderedLineSources.count ? renderedLineSources[index] : 1
    }

    /// UTF-16 offset where each line starts (LF, CRLF or CR end a line).
    static func lineStarts(_ text: String) -> [Int] {
        var starts = [0]
        var offset = 0
        var previousCR = false
        for unit in text.utf16 {
            offset += 1
            if unit == 0x0A {
                if previousCR { starts[starts.count - 1] = offset } else { starts.append(offset) }
                previousCR = false
            } else if unit == 0x0D {
                starts.append(offset)
                previousCR = true
            } else {
                previousCR = false
            }
        }
        return starts
    }

    /// Index of the line containing a UTF-16 offset.
    static func line(of offset: Int, in starts: [Int]) -> Int {
        var low = 0, high = starts.count - 1
        while low < high {
            let mid = (low + high + 1) / 2
            if starts[mid] <= offset { low = mid } else { high = mid - 1 }
        }
        return low
    }
}

public struct SearchHeading: Sendable, Equatable {
    public var level: Int
    public var text: String
    /// 1-based source line.
    public var line: Int
    /// Anchor without the `user-content-` prefix.
    public var anchor: String
}

public struct FolderMatch: Sendable, Equatable {
    /// Source line, 1-based.
    public var line: Int
    /// The line the match is on (shortened around the match when long).
    public var context: String
    /// The match within `context`.
    public var highlight: NSRange
    /// The match in the source text (Source scope only).
    public var sourceRange: NSRange?
}

public struct FolderFileMatches: Sendable, Equatable {
    public var path: String
    public var matches: [FolderMatch]
}

public enum FolderSearch {
    static let contextLimit = 160

    /// Searches every document (in parallel). Results keep the documents' order; files without
    /// matches are left out. `isCancelled` is checked between files.
    public static func search(_ documents: [SearchDocument], query: FolderQuery,
                              isCancelled: @Sendable () -> Bool = { false }) throws -> [FolderFileMatches] {
        guard !query.text.isEmpty else { return [] }
        _ = try query.expression() // report an invalid pattern up front
        let results = UnsafeResults(count: documents.count)
        let chunk = max(1, documents.count / (ProcessInfo.processInfo.activeProcessorCount * 4))
        let chunks = (documents.count + chunk - 1) / chunk
        DispatchQueue.concurrentPerform(iterations: chunks) { index in
            guard let regex = try? query.expression() else { return } // one per worker
            for position in (index * chunk)..<min(documents.count, (index + 1) * chunk) {
                if isCancelled() { return }
                let matches = self.matches(in: documents[position], regex: regex, scope: query.scope)
                if !matches.isEmpty { results.set(position, FolderFileMatches(path: documents[position].path, matches: matches)) }
            }
        }
        return results.values()
    }

    static func matches(in document: SearchDocument, regex: NSRegularExpression, scope: FolderQuery.Scope) -> [FolderMatch] {
        let text = scope == .source ? document.source : document.renderedText
        let starts = scope == .source ? document.sourceLineStarts : document.renderedLineStarts
        let ns = text as NSString
        var result: [FolderMatch] = []
        for match in regex.matches(in: text, range: NSRange(location: 0, length: ns.length)) where match.range.length > 0 {
            let lineIndex = SearchDocument.line(of: match.range.location, in: starts)
            let lineStart = starts[lineIndex]
            var lineEnd = lineIndex + 1 < starts.count ? starts[lineIndex + 1] : ns.length
            while lineEnd > lineStart, [0x0A, 0x0D].contains(ns.character(at: lineEnd - 1)) { lineEnd -= 1 }
            let (context, highlight) = Self.context(ns, line: NSRange(location: lineStart, length: lineEnd - lineStart), match: match.range)
            let sourceLine = scope == .source ? lineIndex + 1 : document.renderedLineSources[lineIndex]
            result.append(FolderMatch(line: sourceLine, context: context, highlight: highlight,
                                      sourceRange: scope == .source ? match.range : nil))
        }
        return result
    }

    /// The line around the match: leading whitespace trimmed, long lines shortened with "…".
    static func context(_ text: NSString, line: NSRange, match: NSRange) -> (String, NSRange) {
        var start = line.location
        let end = line.location + line.length
        while start < match.location, let scalar = Unicode.Scalar(text.character(at: start)), scalar.properties.isWhitespace { start += 1 }
        var prefix = ""
        if match.location - start > 40 {
            start = match.location - 30
            if start > line.location, UTF16.isTrailSurrogate(text.character(at: start)) { start -= 1 }
            prefix = "…"
        }
        var stop = min(end, max(match.location + match.length, start + contextLimit))
        var suffix = ""
        if stop < end {
            if UTF16.isTrailSurrogate(text.character(at: stop)) { stop += 1 }
            suffix = "…"
        }
        let body = text.substring(with: NSRange(location: start, length: stop - start))
        let visibleEnd = min(match.location + match.length, stop)
        let highlight = NSRange(location: (prefix as NSString).length + match.location - start, length: max(0, visibleEnd - match.location))
        return (prefix + body + suffix, highlight)
    }

    /// Thread-safe slots for parallel results.
    private final class UnsafeResults: @unchecked Sendable {
        private var slots: [FolderFileMatches?]
        private let lock = NSLock()
        init(count: Int) { slots = Array(repeating: nil, count: count) }
        func set(_ index: Int, _ value: FolderFileMatches) { lock.withLock { slots[index] = value } }
        func values() -> [FolderFileMatches] { lock.withLock { slots.compactMap { $0 } } }
    }
}

// MARK: Replace in Folder (spec §19.1.2)

public struct FolderReplacement: Sendable, Equatable, Identifiable {
    public var path: String
    public var line: Int
    /// The range in the source text and what replaces it.
    public var range: NSRange
    public var replacement: String
    /// The line before and after, for the preview.
    public var before: String
    public var after: String
    public var id: String { "\(path)#\(range.location)" }

    public init(path: String, line: Int, range: NSRange, replacement: String, before: String, after: String) {
        self.path = path
        self.line = line
        self.range = range
        self.replacement = replacement
        self.before = before
        self.after = after
    }
}

public enum FolderReplace {
    /// Every replacement, per file, for a Source-scope query (regex templates like `$1` apply).
    public static func plan(_ documents: [SearchDocument], query: FolderQuery, template: String) throws -> [String: [FolderReplacement]] {
        guard !query.text.isEmpty else { return [:] }
        precondition(query.scope == .source, "Replace in Folder works on the source text only")
        let regex = try query.expression()
        var result: [String: [FolderReplacement]] = [:]
        for document in documents {
            let text = document.source
            let ns = text as NSString
            var changes: [FolderReplacement] = []
            for match in regex.matches(in: text, range: NSRange(location: 0, length: ns.length)) where match.range.length > 0 {
                let replacement = query.isRegularExpression
                    ? regex.replacementString(for: match, in: text, offset: 0, template: template)
                    : template
                let lineIndex = SearchDocument.line(of: match.range.location, in: document.sourceLineStarts)
                let lineStart = document.sourceLineStarts[lineIndex]
                var lineEnd = lineIndex + 1 < document.sourceLineStarts.count ? document.sourceLineStarts[lineIndex + 1] : ns.length
                while lineEnd > lineStart, [0x0A, 0x0D].contains(ns.character(at: lineEnd - 1)) { lineEnd -= 1 }
                let lineRange = NSRange(location: lineStart, length: lineEnd - lineStart)
                let (before, highlight) = FolderSearch.context(ns, line: lineRange, match: match.range)
                let after = (before as NSString).replacingCharacters(in: highlight, with: replacement)
                changes.append(FolderReplacement(path: document.path, line: lineIndex + 1, range: match.range,
                                                 replacement: replacement, before: before, after: after))
            }
            if !changes.isEmpty { result[document.path] = changes }
        }
        return result
    }

    /// Applies chosen replacements to a file's text (they must come from the same text).
    public static func apply(_ changes: [FolderReplacement], to text: String) -> String {
        let result = NSMutableString(string: text)
        for change in changes.sorted(by: { $0.range.location > $1.range.location }) {
            result.replaceCharacters(in: change.range, with: change.replacement)
        }
        return result as String
    }
}

// MARK: Rendered text

/// The text a document shows when rendered, line by line with source lines: block text from
/// cmark's tree, link text without URLs, no markup, raw HTML without tags, no front matter.
enum RenderedText {
    struct Line: Equatable {
        var sourceLine: Int
        var text: String
        /// A line of a code block (word counts leave these out).
        var isCode = false
        /// 1–6 for a heading's line, 0 otherwise.
        var headingLevel = 0
    }

    static func lines(of source: String) -> [Line] {
        let markdown = blankingFrontMatter(source)
        _ = registerExtensions
        guard let parser = cmark_parser_new(CMARK_OPT_FOOTNOTES | CMARK_OPT_VALIDATE_UTF8) else { return [] }
        defer { cmark_parser_free(parser) }
        for name in ["table", "strikethrough", "autolink"] {
            if let ext = cmark_find_syntax_extension(name) { cmark_parser_attach_syntax_extension(parser, ext) }
        }
        var utf8 = Array(markdown.utf8)
        utf8.withUnsafeMutableBufferPointer { buffer in
            buffer.baseAddress.map { base in
                base.withMemoryRebound(to: CChar.self, capacity: buffer.count) { cmark_parser_feed(parser, $0, buffer.count) }
            }
        }
        guard let document = cmark_parser_finish(parser) else { return [] }
        defer { cmark_node_free(document) }
        guard let iterator = cmark_iter_new(document) else { return [] }
        defer { cmark_iter_free(iterator) }

        var lines: [Line] = []
        var current = ""
        var currentLine = 0
        var inBlock = false
        var skipDepth = 0 // inside an image: its alt text isn't shown
        var headingLevel = 0

        func flush() {
            let trimmed = current.trimmingCharacters(in: .whitespaces)
            if !trimmed.isEmpty {
                lines.append(Line(sourceLine: currentLine, text: trimmed, headingLevel: headingLevel))
                headingLevel = 0 // a heading on several lines: its first line names it
            }
            current = ""
        }

        while true {
            let event = cmark_iter_next(iterator)
            if event == CMARK_EVENT_DONE { break }
            guard let node = cmark_iter_get_node(iterator) else { continue }
            let type = cmark_node_get_type(node)
            let typeName = cmark_node_get_type_string(node).map { String(cString: $0) } ?? ""
            let isTextBlock = type == CMARK_NODE_PARAGRAPH || type == CMARK_NODE_HEADING || typeName == "table_row"

            if event == CMARK_EVENT_ENTER {
                if type == CMARK_NODE_IMAGE { skipDepth += 1; continue }
                if isTextBlock {
                    flush()
                    inBlock = true
                    currentLine = Int(cmark_node_get_start_line(node))
                    headingLevel = type == CMARK_NODE_HEADING ? Int(cmark_node_get_heading_level(node)) : 0
                    continue
                }
                guard skipDepth == 0 else { continue }
                switch type {
                case CMARK_NODE_TEXT, CMARK_NODE_CODE:
                    if inBlock { current += literal(node) }
                case CMARK_NODE_SOFTBREAK, CMARK_NODE_LINEBREAK:
                    flush()
                    currentLine += 1
                case CMARK_NODE_CODE_BLOCK, CMARK_NODE_HTML_BLOCK:
                    flush()
                    // cmark writes the fence's length, offset and character through these pointers.
                    var fenceLength: Int32 = 0, fenceOffset: Int32 = 0
                    var fenceCharacter: CChar = 0
                    let isFenced = type == CMARK_NODE_CODE_BLOCK && cmark_node_get_fenced(node, &fenceLength, &fenceOffset, &fenceCharacter) != 0
                    var line = Int(cmark_node_get_start_line(node)) + (isFenced ? 1 : 0)
                    var content = literal(node)
                    if type == CMARK_NODE_HTML_BLOCK { content = stripTags(content) }
                    for text in content.split(separator: "\n", omittingEmptySubsequences: false) {
                        let trimmed = text.trimmingCharacters(in: .whitespaces)
                        if !trimmed.isEmpty { lines.append(Line(sourceLine: line, text: trimmed, isCode: type == CMARK_NODE_CODE_BLOCK)) }
                        line += 1
                    }
                default:
                    if typeName == "table_cell", !current.isEmpty { current += "\t" }
                }
            } else if event == CMARK_EVENT_EXIT {
                if type == CMARK_NODE_IMAGE { skipDepth -= 1; continue }
                if isTextBlock { flush(); inBlock = false; headingLevel = 0 }
            }
        }
        flush()
        return lines
    }

    private static let registerExtensions: Void = { cmark_gfm_core_extensions_ensure_registered() }()

    private static func literal(_ node: UnsafeMutablePointer<cmark_node>) -> String {
        cmark_node_get_literal(node).map { String(cString: $0) } ?? ""
    }

    private static func stripTags(_ html: String) -> String {
        html.replacingOccurrences(of: "<[^>]*>", with: "", options: .regularExpression)
    }

    /// Front matter isn't part of the rendered text; its lines become blank so line numbers stay.
    static func blankingFrontMatter(_ source: String) -> String {
        guard FrontMatter.split(source) != nil else { return source }
        var lines = source.components(separatedBy: "\n")
        guard let end = lines.indices.dropFirst().first(where: {
            let line = lines[$0].trimmingCharacters(in: .whitespacesAndNewlines)
            return line == "---" || line == "..."
        }) else { return source }
        for index in 0...end { lines[index] = "" }
        return lines.joined(separator: "\n")
    }
}
