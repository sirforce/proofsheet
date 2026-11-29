import Foundation

/// Display-only syntax coloring for the editor (spec §18.4). A fast, line-oriented scanner
/// (not a Markdown parser): it returns ranges and kinds, and the editor shows them as TextKit 2
/// rendering attributes, which never touch the text. Front matter and HTML are left uncolored
/// (spec §18.2: treated as plain text).
public enum MarkdownSyntax {
    public enum Kind: Sendable, Equatable, CaseIterable {
        /// Syntax punctuation: `#`, `**`, `` ` ``, `[`, `](`, `>`, fences, table pipes.
        case marker
        case heading
        case code
        case linkText
        case url
        case quote
        case listMarker
    }

    public struct Token: Sendable, Equatable {
        public var range: NSRange
        public var kind: Kind
        public init(_ location: Int, _ length: Int, _ kind: Kind) {
            range = NSRange(location: location, length: length)
            self.kind = kind
        }
    }

    /// Tokens sorted by location. Later tokens may overlap earlier ones and take precedence.
    public static func tokens(in text: String) -> [Token] {
        var scanner = Scanner(units: Array(text.utf16))
        scanner.run()
        return scanner.tokens
    }

    private struct Scanner {
        let units: [UInt16]
        var tokens: [Token] = []
        var fence: (char: UInt16, count: Int)?

        init(units: [UInt16]) { self.units = units }

        // ASCII code units used below.
        static let nl: UInt16 = 0x0A, cr: UInt16 = 0x0D, space: UInt16 = 0x20, tab: UInt16 = 0x09
        static let hash: UInt16 = 0x23, gt: UInt16 = 0x3E, lt: UInt16 = 0x3C, star: UInt16 = 0x2A, underscore: UInt16 = 0x5F
        static let dash: UInt16 = 0x2D, plus: UInt16 = 0x2B, tick: UInt16 = 0x60, tilde: UInt16 = 0x7E, pipe: UInt16 = 0x7C
        static let lbracket: UInt16 = 0x5B, rbracket: UInt16 = 0x5D, lparen: UInt16 = 0x28, rparen: UInt16 = 0x29
        static let bang: UInt16 = 0x21, dot: UInt16 = 0x2E, slash: UInt16 = 0x2F, colon: UInt16 = 0x3A, backslash: UInt16 = 0x5C

        mutating func run() {
            var start = 0
            var lineNumber = 0
            var inFrontMatter = false
            while start < units.count {
                var end = start
                while end < units.count, units[end] != Self.nl, units[end] != Self.cr { end += 1 }
                // Front matter: "---" on the first line until the closing "---" or "...".
                if lineNumber == 0, isLine(start, end, "---") { inFrontMatter = true }
                else if inFrontMatter {
                    if isLine(start, end, "---") || isLine(start, end, "...") { inFrontMatter = false }
                } else {
                    line(start, end)
                }
                // Skip the line ending: CRLF, CR or LF.
                var next = end
                if next < units.count, units[next] == Self.cr {
                    next += 1
                    if next < units.count, units[next] == Self.nl { next += 1 }
                } else if next < units.count, units[next] == Self.nl {
                    next += 1
                }
                if next == end { break } // end of text
                start = next
                lineNumber += 1
            }
        }

        func isLine(_ start: Int, _ end: Int, _ literal: String) -> Bool {
            let chars = Array(literal.utf16)
            var trimmedEnd = end
            while trimmedEnd > start, units[trimmedEnd - 1] == Self.space || units[trimmedEnd - 1] == Self.tab { trimmedEnd -= 1 }
            return trimmedEnd - start == chars.count && Array(units[start..<trimmedEnd]) == chars
        }

        func isSpace(_ index: Int) -> Bool { index >= units.count || index < 0 || units[index] == Self.space || units[index] == Self.tab || units[index] == Self.nl || units[index] == Self.cr }
        func isAlnum(_ index: Int) -> Bool {
            guard index >= 0, index < units.count else { return false }
            let c = units[index]
            return (c >= 0x30 && c <= 0x39) || (c >= 0x41 && c <= 0x5A) || (c >= 0x61 && c <= 0x7A) || c >= 0x80
        }

        mutating func add(_ location: Int, _ length: Int, _ kind: Kind) {
            if length > 0 { tokens.append(Token(location, length, kind)) }
        }

        mutating func line(_ start: Int, _ end: Int) {
            var i = start
            var indent = 0
            while i < end, units[i] == Self.space, indent < 4 { i += 1; indent += 1 }

            // Fenced code blocks.
            if let open = fence {
                var j = i, count = 0
                while j < end, units[j] == open.char { j += 1; count += 1 }
                if count >= open.count, (j..<end).allSatisfy({ units[$0] == Self.space || units[$0] == Self.tab }) {
                    add(start, end - start, .marker)
                    fence = nil
                } else {
                    add(start, end - start, .code)
                }
                return
            }
            if indent < 4, i < end, units[i] == Self.tick || units[i] == Self.tilde {
                let char = units[i]
                var j = i, count = 0
                while j < end, units[j] == char { j += 1; count += 1 }
                if count >= 3, char == Self.tilde || !(j..<end).contains(where: { units[$0] == Self.tick }) {
                    fence = (char, count)
                    add(start, end - start, .marker)
                    return
                }
            }
            // Indented code (4+ spaces or a tab, outside lists: kept simple).
            if indent == 4 || (i < end && units[i] == Self.tab && indent == 0) {
                add(start, end - start, .code)
                return
            }
            // HTML blocks stay plain.
            if i < end, units[i] == Self.lt, i + 1 < end, isAlnum(i + 1) || units[i + 1] == Self.slash || units[i + 1] == Self.bang,
               autolinkEnd(i, end) == nil { return }

            // Headings.
            if i < end, units[i] == Self.hash {
                var j = i
                while j < end, units[j] == Self.hash { j += 1 }
                let level = j - i
                if level <= 6, j == end || units[j] == Self.space || units[j] == Self.tab {
                    add(i, level, .marker)
                    add(j, end - j, .heading)
                    inline(j, end)
                    return
                }
            }
            // Thematic breaks: three or more of -, * or _ (spaces allowed).
            if i < end, units[i] == Self.dash || units[i] == Self.star || units[i] == Self.underscore {
                let char = units[i]
                var count = 0, allMatch = true
                for k in i..<end where units[k] != Self.space && units[k] != Self.tab {
                    if units[k] == char { count += 1 } else { allMatch = false; break }
                }
                if allMatch, count >= 3 { add(start, end - start, .marker); return }
            }
            // Blockquote markers.
            var quoteStart: Int?
            while i < end, units[i] == Self.gt {
                add(i, 1, .marker)
                i += 1
                if i < end, units[i] == Self.space { i += 1 }
                quoteStart = i
                while i < end, units[i] == Self.space { i += 1 }
            }
            if let quoteStart { add(quoteStart, end - quoteStart, .quote) }
            // List markers and task boxes.
            if i < end, units[i] == Self.dash || units[i] == Self.star || units[i] == Self.plus, i + 1 < end, units[i + 1] == Self.space {
                add(i, 1, .listMarker)
                i += 2
                i = taskBox(i, end)
            } else if i < end, units[i] >= 0x30, units[i] <= 0x39 {
                var j = i
                while j < end, units[j] >= 0x30, units[j] <= 0x39, j - i < 9 { j += 1 }
                if j < end, units[j] == Self.dot || units[j] == Self.rparen, j + 1 < end, units[j + 1] == Self.space {
                    add(i, j - i + 1, .listMarker)
                    i = taskBox(j + 2, end)
                }
            }
            // Table pipes.
            if (start..<end).contains(where: { units[$0] == Self.pipe }) {
                let isDelimiterRow = (start..<end).allSatisfy { [Self.pipe, Self.dash, Self.colon, Self.space, Self.tab].contains(units[$0]) }
                if isDelimiterRow { add(start, end - start, .marker); return }
            }
            inline(i, end)
        }

        mutating func taskBox(_ i: Int, _ end: Int) -> Int {
            guard i + 2 < end, units[i] == Self.lbracket, units[i + 2] == Self.rbracket,
                  [Self.space, 0x78, 0x58].contains(units[i + 1]) else { return i }
            add(i, 3, .listMarker)
            return i + 3
        }

        /// Inline syntax within a line.
        mutating func inline(_ from: Int, _ end: Int) {
            var i = from
            while i < end {
                let c = units[i]
                if c == Self.backslash { i += 2; continue } // escaped character
                if c == Self.tick {
                    var run = 0
                    while i + run < end, units[i + run] == Self.tick { run += 1 }
                    if let close = closingTicks(i + run, end, run) {
                        add(i, run, .marker)
                        add(i + run, close - i - run, .code)
                        add(close, run, .marker)
                        i = close + run
                    } else {
                        i += run
                    }
                    continue
                }
                if c == Self.lbracket || (c == Self.bang && i + 1 < end && units[i + 1] == Self.lbracket) {
                    let open = c == Self.bang ? i + 1 : i
                    if let link = linkEnd(open, end) {
                        add(i, open - i + 1, .marker)
                        add(open + 1, link.textEnd - open - 1, .linkText)
                        add(link.textEnd, 2, .marker)
                        add(link.textEnd + 2, link.end - link.textEnd - 2, .url)
                        add(link.end, 1, .marker)
                        inline(open + 1, link.textEnd)
                        i = link.end + 1
                        continue
                    }
                }
                if c == Self.lt, let close = autolinkEnd(i, end) {
                    add(i, close - i + 1, .url)
                    i = close + 1
                    continue
                }
                if c == 0x68, let urlEnd = bareURLEnd(i, end) { // "h" of http(s)://
                    add(i, urlEnd - i, .url)
                    i = urlEnd
                    continue
                }
                if c == Self.star || c == Self.underscore || c == Self.tilde {
                    var run = 0
                    while i + run < end, units[i + run] == c { run += 1 }
                    let opens = !isSpace(i + run), closes = !isSpace(i - 1)
                    // "_" inside a word is not emphasis; a single "~" is not strikethrough.
                    let intraword = c == Self.underscore && isAlnum(i - 1) && isAlnum(i + run)
                    if (opens || closes), !intraword, !(c == Self.tilde && run == 1), run <= 3 {
                        add(i, run, .marker)
                    }
                    i += run
                    continue
                }
                i += 1
            }
        }

        func closingTicks(_ from: Int, _ end: Int, _ run: Int) -> Int? {
            var j = from
            while j < end {
                if units[j] == Self.tick {
                    var count = 0
                    while j + count < end, units[j + count] == Self.tick { count += 1 }
                    if count == run { return j }
                    j += count
                } else { j += 1 }
            }
            return nil
        }

        /// `[text](url)` on one line: returns the index of `]` and of the closing `)`.
        func linkEnd(_ open: Int, _ end: Int) -> (textEnd: Int, end: Int)? {
            var depth = 0, j = open
            while j < end {
                if units[j] == Self.backslash { j += 2; continue }
                if units[j] == Self.lbracket { depth += 1 }
                if units[j] == Self.rbracket { depth -= 1; if depth == 0 { break } }
                j += 1
            }
            guard j < end - 1, units[j] == Self.rbracket, units[j + 1] == Self.lparen else { return nil }
            var k = j + 2, parens = 1
            while k < end {
                if units[k] == Self.lparen { parens += 1 }
                if units[k] == Self.rparen { parens -= 1; if parens == 0 { return (j, k) } }
                k += 1
            }
            return nil
        }

        func autolinkEnd(_ i: Int, _ end: Int) -> Int? {
            var j = i + 1
            var sawColon = false
            while j < end, units[j] != Self.gt {
                if units[j] == Self.space || units[j] == Self.lt { return nil }
                if units[j] == Self.colon || units[j] == 0x40 { sawColon = true } // ":" or "@"
                j += 1
            }
            return j < end && sawColon && j > i + 3 ? j : nil
        }

        func bareURLEnd(_ i: Int, _ end: Int) -> Int? {
            let http = Array("http://".utf16), https = Array("https://".utf16)
            let prefix: [UInt16]
            if i + https.count <= end, Array(units[i..<(i + https.count)]) == https { prefix = https }
            else if i + http.count <= end, Array(units[i..<(i + http.count)]) == http { prefix = http }
            else { return nil }
            guard !isAlnum(i - 1) else { return nil }
            var j = i + prefix.count
            while j < end, !isSpace(j), units[j] != Self.lt, units[j] != Self.gt { j += 1 }
            // Trailing punctuation isn't part of the URL.
            while j > i + prefix.count, [Self.dot, 0x2C, Self.colon, 0x3B, Self.rparen, 0x21, 0x3F].contains(units[j - 1]) { j -= 1 }
            return j > i + prefix.count ? j : nil
        }
    }
}
