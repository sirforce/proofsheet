import Foundation

/// Text rules for typing in the editor (spec §18.2, §18.3). Pure functions over the current
/// line, so they are unit-testable; the text view applies the result as one undoable edit.
public enum EditorAssist {
    /// What Return does on a line.
    public enum NewlineAction: Equatable, Sendable {
        /// Insert this text at the insertion point (line ending + continued marker).
        case insert(String)
        /// The line is an empty list item: remove its marker (length in UTF-16 units from the
        /// line start), ending the list. Nothing else changes.
        case endList(markerLength: Int)
    }

    /// Return in a list continues the marker on the new line only (bullets, task boxes, the next
    /// number, blockquote `>`); it never renumbers other lines. Return on an empty item ends the list.
    /// `lineBeforeCursor` is the current line's text up to the insertion point.
    public static func newline(lineBeforeCursor: String, lineEnding: String, continueLists: Bool) -> NewlineAction {
        guard continueLists, let marker = listMarker(in: lineBeforeCursor) else { return .insert(lineEnding) }
        // An empty item holds only its marker: remove the whole line's text before the cursor.
        if marker.isEmptyItem { return .endList(markerLength: lineBeforeCursor.utf16.count) }
        return .insert(lineEnding + marker.next)
    }

    struct Marker {
        /// The marker for the next line.
        var next: String
        /// The line holds only the marker.
        var isEmptyItem: Bool
    }

    static func listMarker(in line: String) -> Marker? {
        let chars = Array(line)
        var index = 0
        var prefix = ""
        // Blockquote prefixes ("> ", ">> ", "> > ") with optional leading indentation.
        func consumeSpaces() { while index < chars.count, chars[index] == " " || chars[index] == "\t" { prefix.append(chars[index]); index += 1 } }
        consumeSpaces()
        var quote = false
        while index < chars.count, chars[index] == ">" {
            quote = true
            prefix.append(">"); index += 1
            consumeSpaces()
        }
        let quotePrefix = prefix
        let rest = String(chars[index...])
        // Bullet list: "-", "*" or "+" followed by a space, optionally a task box.
        if let first = rest.first, "-*+".contains(first), rest.dropFirst().first == " " {
            var after = rest.dropFirst(2)
            var next = String(first) + " "
            if let box = taskBox(in: after) {
                after = after.dropFirst(box.count)
                next += "[ ] "
            }
            // A thematic break like "* * *" or "- - -" is not a list item.
            if rest.hasPrefix("- - ") || rest.hasPrefix("* * ") || rest.hasPrefix("+ + ") { return nil }
            let isEmpty = after.allSatisfy { $0 == " " || $0 == "\t" }
            return Marker(next: quotePrefix + next, isEmptyItem: isEmpty)
        }
        // Ordered list: digits (1–9 of them) then "." or ")" then a space.
        let digits = rest.prefix { $0.isASCII && $0.isNumber }
        if !digits.isEmpty, digits.count <= 9, let number = Int(digits) {
            let afterDigits = rest.dropFirst(digits.count)
            if let delimiter = afterDigits.first, delimiter == "." || delimiter == ")", afterDigits.dropFirst().first == " " {
                var after = afterDigits.dropFirst(2)
                var nextBox = ""
                if let box = taskBox(in: after) { after = after.dropFirst(box.count); nextBox = "[ ] " }
                let isEmpty = after.allSatisfy { $0 == " " || $0 == "\t" }
                return Marker(next: quotePrefix + "\(number + 1)\(delimiter) " + nextBox, isEmptyItem: isEmpty)
            }
        }
        // A plain blockquote line continues the quote; an empty quote line ends it.
        if quote {
            let isEmpty = rest.allSatisfy { $0 == " " || $0 == "\t" }
            return Marker(next: quotePrefix.hasSuffix(" ") ? quotePrefix : quotePrefix + " ", isEmptyItem: isEmpty)
        }
        return nil
    }

    private static func taskBox(in text: Substring) -> String? {
        for box in ["[ ] ", "[x] ", "[X] "] where text.hasPrefix(box) { return box }
        return nil
    }

    // MARK: Click to type (a click in the preview places the editor's cursor)

    /// Where in the source (UTF-16 offset) a click in the preview belongs. `line`…`endLine` are
    /// the clicked block's 1-based source lines; `before`/`after` are the rendered text around
    /// the click. The text is searched for in the block, whitespace-insensitively (the preview
    /// collapses line breaks), with shorter pieces when Markdown syntax interrupts it; without
    /// a match the cursor goes to the start of the block.
    public static func sourceOffset(in text: String, line: Int, endLine: Int, before: String, after: String) -> Int {
        let ns = text as NSString
        var starts = [0]
        let units = Array(text.utf16)
        var index = 0
        while index < units.count {
            let unit = units[index]
            if unit == 0x0D, index + 1 < units.count, units[index + 1] == 0x0A { index += 2; starts.append(index); continue }
            index += 1
            if unit == 0x0A || unit == 0x0D { starts.append(index) }
        }
        let first = min(max(1, line), starts.count) - 1
        let last = min(max(line, endLine), starts.count)
        let regionStart = starts[first]
        let regionEnd = last < starts.count ? starts[last] : ns.length
        let region = NSRange(location: regionStart, length: max(0, regionEnd - regionStart))

        // The preview shows text without Markdown syntax, so emphasis markers, brackets and link
        // targets may sit between any two characters of the source.
        let markup = "(?:[*_~`\\[\\]]|\\]\\([^)\\s]*\\))*"
        func pattern(_ snippet: String) -> String {
            var result = ""
            var inSpace = false
            for char in snippet {
                if char.isWhitespace {
                    if !inSpace { result += "\\s+" + markup }
                    inSpace = true
                } else {
                    result += NSRegularExpression.escapedPattern(for: String(char)) + markup
                    inSpace = false
                }
            }
            return result
        }
        /// Cursor offset for the first match of `prefix` immediately followed by `suffix`.
        func find(_ prefix: String, _ suffix: String) -> Int? {
            guard !(prefix + suffix).trimmingCharacters(in: .whitespaces).isEmpty,
                  let regex = try? NSRegularExpression(pattern: "(" + pattern(prefix) + ")(" + pattern(suffix) + ")"),
                  let match = regex.firstMatch(in: text, range: region) else { return nil }
            return NSMaxRange(match.range(at: 1))
        }
        let tries: [(String, String)] = [
            (before, after),
            (String(before.suffix(12)), String(after.prefix(12))),
            (String(before.suffix(6)), String(after.prefix(6))),
            (String(before.suffix(16)), ""), ("", String(after.prefix(16))),
            (String(before.suffix(6)), ""), ("", String(after.prefix(6))),
        ]
        for (prefix, suffix) in tries {
            if let offset = find(prefix, suffix) { return offset }
        }
        return regionStart
    }

    // MARK: Invisibles (spec §18.4: View ▸ Show Invisibles)

    /// Where to draw invisible-character marks in one paragraph: tabs (→), trailing spaces (·)
    /// and the line ending (␊ LF, ␍␊ CRLF, ␍ CR). Indexes are UTF-16 offsets.
    public static func invisibleMarks(in paragraph: String) -> [(Int, String)] {
        let units = Array(paragraph.utf16)
        var contentEnd = units.count
        while contentEnd > 0, units[contentEnd - 1] == 0x0A || units[contentEnd - 1] == 0x0D { contentEnd -= 1 }
        var trailingStart = contentEnd
        while trailingStart > 0, units[trailingStart - 1] == 0x20 || units[trailingStart - 1] == 0x09 { trailingStart -= 1 }
        var marks: [(Int, String)] = []
        for index in 0..<contentEnd {
            if units[index] == 0x09 { marks.append((index, "→")) }
            else if units[index] == 0x20, index >= trailingStart { marks.append((index, "·")) }
        }
        let ending = Array(units[contentEnd...])
        if ending == [0x0D, 0x0A] { marks.append((contentEnd, "␍␊")) }
        else if ending == [0x0D] { marks.append((contentEnd, "␍")) }
        else if ending == [0x0A] { marks.append((contentEnd, "␊")) }
        return marks
    }

    // MARK: Indentation (spec §18.2: Tab inserts a tab unless the file indents with spaces)

    public enum Indentation: Equatable, Sendable {
        case tabs
        case spaces(Int)

        public var text: String {
            switch self {
            case .tabs: "\t"
            case .spaces(let width): String(repeating: " ", count: width)
            }
        }
    }

    /// The file's indentation style: spaces (with their usual width) when lines are indented
    /// with spaces and none with tabs; tabs otherwise.
    public static func indentation(of text: String) -> Indentation {
        var tabLines = 0, spaceLines = 0
        var widths: [Int: Int] = [:]
        for line in text.split(omittingEmptySubsequences: true, whereSeparator: { $0 == "\n" || $0 == "\r" || $0 == "\r\n" }) {
            guard let first = line.first else { continue }
            if first == "\t" { tabLines += 1; continue }
            guard first == " " else { continue }
            let leading = line.prefix { $0 == " " }.count
            guard leading >= 2, line.count > leading else { continue }
            spaceLines += 1
            for width in [2, 4] where leading.isMultiple(of: width) { widths[width, default: 0] += 1 }
        }
        guard spaceLines > 0, spaceLines > tabLines else { return .tabs }
        // Prefer 4 when every indented line is a multiple of 4; otherwise 2.
        return (widths[4] ?? 0) == (widths[2] ?? 0) ? .spaces(4) : .spaces(2)
    }
}
