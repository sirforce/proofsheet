import Foundation
import cmark_gfm
import cmark_gfm_extensions

/// A GFM table in the editor's text (spec §19.4), found with cmark-gfm's own table rules so
/// the editor and the renderer agree. Ranges are UTF-16, as in `NSTextView`. Every command
/// returns edits for one Undo that touch only the lines they must.
public struct MarkdownTable: Sendable, Equatable {
    public struct Row: Sendable, Equatable {
        /// The line without its ending.
        public var range: NSRange
        public var ending: String
        /// Whitespace before the first cell (or before the leading pipe).
        public var prefix: String
        public var leadingPipe: Bool
        public var trailingPipe: Bool
        /// Whitespace after the trailing pipe.
        public var suffix: String
        /// Raw text between pipes, padding included.
        public var segments: [String]
        /// Each segment's range in the document.
        public var segmentRanges: [NSRange]
        public var isDelimiter: Bool

        /// The cell's content range (padding trimmed), or an empty range in its middle.
        public func contentRange(_ column: Int) -> NSRange? {
            guard segmentRanges.indices.contains(column) else { return nil }
            let segment = segments[column] as NSString
            let range = segmentRanges[column]
            var start = 0, end = segment.length
            while start < end, segment.character(at: start) == 0x20 || segment.character(at: start) == 0x09 { start += 1 }
            while end > start, segment.character(at: end - 1) == 0x20 || segment.character(at: end - 1) == 0x09 { end -= 1 }
            if start == end { return NSRange(location: range.location + min(1, segment.length), length: 0) }
            return NSRange(location: range.location + start, length: end - start)
        }

        /// The line rebuilt from its parts (equal to the original until something changes).
        func text(segments: [String]) -> String {
            prefix + (leadingPipe ? "|" : "") + segments.joined(separator: "|") + (trailingPipe ? "|" : "") + suffix
        }
    }

    public enum Alignment: Sendable, Equatable { case none, left, center, right }

    public var rows: [Row]
    /// The whole table, line endings included.
    public var range: NSRange
    public var columnCount: Int { rows.first?.segments.count ?? 0 }
    public var alignments: [Alignment] {
        rows.count > 1 ? rows[1].segments.map(Self.alignment(of:)) : []
    }

    // MARK: Finding the table at a location

    private static let registerExtensions: Void = { cmark_gfm_core_extensions_ensure_registered() }()

    /// The table containing `location`, if the line there belongs to one. Tables at the top
    /// level only (not inside lists or quotes).
    public static func table(in text: String, at location: Int) -> MarkdownTable? {
        let ns = text as NSString
        guard location <= ns.length else { return nil }
        // A table can't contain a blank line: look at the run of non-blank lines around the cursor.
        let lines = Self.lines(of: ns)
        guard let cursorLine = lines.lastIndex(where: { $0.range.location <= location }) else { return nil }
        func isBlank(_ index: Int) -> Bool { ns.substring(with: lines[index].range).trimmingCharacters(in: .whitespaces).isEmpty }
        guard !isBlank(cursorLine) else { return nil }
        var first = cursorLine, last = cursorLine
        while first > 0, !isBlank(first - 1) { first -= 1 }
        while last + 1 < lines.count, !isBlank(last + 1) { last += 1 }
        let block = (first...last).map { ns.substring(with: lines[$0].range) }.joined(separator: "\n")

        // Ask cmark-gfm which lines of the block form a table.
        _ = registerExtensions
        guard let parser = cmark_parser_new(CMARK_OPT_DEFAULT) else { return nil }
        defer { cmark_parser_free(parser) }
        if let table = cmark_find_syntax_extension("table") { cmark_parser_attach_syntax_extension(parser, table) }
        cmark_parser_feed(parser, block, block.utf8.count)
        guard let document = cmark_parser_finish(parser) else { return nil }
        defer { cmark_node_free(document) }
        var child = cmark_node_first_child(document)
        let cursorInBlock = cursorLine - first + 1
        while let node = child {
            let start = Int(cmark_node_get_start_line(node)), end = Int(cmark_node_get_end_line(node))
            if cmark_node_get_type_string(node).map({ String(cString: $0) }) == "table", start <= cursorInBlock, cursorInBlock <= end {
                let tableLines = Array(lines[(first + start - 1)...(first + end - 1)])
                return Self.make(ns, lines: tableLines)
            }
            child = cmark_node_next(node)
        }
        return nil
    }

    struct Line { var range: NSRange; var ending: String }

    static func lines(of ns: NSString) -> [Line] {
        var result: [Line] = []
        var start = 0
        while start <= ns.length {
            var end = start
            while end < ns.length, ns.character(at: end) != 0x0A, ns.character(at: end) != 0x0D { end += 1 }
            var ending = ""
            if end < ns.length {
                ending = ns.character(at: end) == 0x0D && end + 1 < ns.length && ns.character(at: end + 1) == 0x0A ? "\r\n"
                    : ns.substring(with: NSRange(location: end, length: 1))
            }
            result.append(Line(range: NSRange(location: start, length: end - start), ending: ending))
            if ending.isEmpty { break }
            start = end + (ending as NSString).length
        }
        return result
    }

    static func make(_ ns: NSString, lines: [Line]) -> MarkdownTable? {
        var rows: [Row] = []
        for (index, line) in lines.enumerated() {
            rows.append(Self.row(ns, line: line, isDelimiter: index == 1))
        }
        guard let first = lines.first, let last = lines.last else { return nil }
        let end = NSMaxRange(last.range) + (last.ending as NSString).length
        return MarkdownTable(rows: rows, range: NSRange(location: first.range.location, length: end - first.range.location))
    }

    /// Splits a row as GFM does: on every pipe not escaped with a backslash (a pipe inside a
    /// code span still splits unless escaped).
    static func row(_ ns: NSString, line: Line, isDelimiter: Bool) -> Row {
        let text = ns.substring(with: line.range) as NSString
        var start = 0, end = text.length
        while start < end, text.character(at: start) == 0x20 || text.character(at: start) == 0x09 { start += 1 }
        while end > start, text.character(at: end - 1) == 0x20 || text.character(at: end - 1) == 0x09 { end -= 1 }
        let prefix = text.substring(to: start)
        let suffix = text.substring(from: end)
        var pipes: [Int] = []
        var index = start
        while index < end {
            let c = text.character(at: index)
            if c == 0x5C { index += 2; continue } // backslash escape
            if c == 0x7C { pipes.append(index) }
            index += 1
        }
        let leading = pipes.first == start
        // A trailing pipe ends the row (unless it is also the only, leading pipe).
        let trailing = pipes.last == end - 1 && !(leading && pipes.count == 1)
        var boundaries = pipes
        if leading { boundaries.removeFirst() }
        if trailing, !boundaries.isEmpty { boundaries.removeLast() }
        var segments: [String] = [], ranges: [NSRange] = []
        var segmentStart = leading ? start + 1 : start
        for pipe in boundaries + [trailing ? end - 1 : end] {
            let range = NSRange(location: segmentStart, length: max(0, pipe - segmentStart))
            segments.append(text.substring(with: range))
            ranges.append(NSRange(location: line.range.location + range.location, length: range.length))
            segmentStart = pipe + 1
        }
        // The leading whitespace belongs to the prefix only when there's a leading pipe.
        let rowPrefix = leading ? prefix : ""
        if !leading, !segments.isEmpty {
            segments[0] = prefix + segments[0]
            ranges[0] = NSRange(location: line.range.location, length: ranges[0].length + start)
        }
        return Row(range: line.range, ending: line.ending, prefix: rowPrefix, leadingPipe: leading, trailingPipe: trailing,
                   suffix: trailing ? suffix : "", segments: segments, segmentRanges: ranges, isDelimiter: isDelimiter)
    }

    static func alignment(of delimiter: String) -> Alignment {
        let core = delimiter.trimmingCharacters(in: .whitespaces)
        switch (core.hasPrefix(":"), core.hasSuffix(":") && core.count > 1) {
        case (true, true): return .center
        case (true, false): return .left
        case (false, true): return .right
        default: return .none
        }
    }

    // MARK: Positions

    /// Row and column of a location (the nearest cell on that row).
    public func cell(at location: Int) -> (row: Int, column: Int)? {
        guard let row = rows.firstIndex(where: { location >= $0.range.location && location <= NSMaxRange($0.range) }) else { return nil }
        let ranges = rows[row].segmentRanges
        let column = ranges.lastIndex(where: { $0.location <= location }) ?? 0
        return (row, min(column, max(0, ranges.count - 1)))
    }

    /// Body and header cells in reading order (the delimiter row is skipped).
    private var cellOrder: [(row: Int, column: Int)] {
        rows.indices.filter { $0 != 1 }.flatMap { row in rows[row].segments.indices.map { (row, $0) } }
    }

    public enum Move: Equatable {
        /// Select this range.
        case select(NSRange)
        /// Past the last cell: add a row and select its first cell.
        case addRow
    }

    /// Tab (forward) or ⇧Tab from a location.
    public func move(from location: Int, forward: Bool) -> Move? {
        guard let here = cell(at: location) else { return nil }
        let order = cellOrder
        let current = order.firstIndex { $0.row == here.row && $0.column == here.column } ?? (here.row == 1 ? 0 : 0)
        let next = forward ? current + 1 : current - 1
        if forward, next >= order.count { return .addRow }
        guard order.indices.contains(next), let range = rows[order[next].row].contentRange(order[next].column) else { return nil }
        return .select(range)
    }

    /// Return: the same column in the next row (or a new row at the end).
    public func moveDown(from location: Int) -> Move? {
        guard let here = cell(at: location) else { return nil }
        let nextRow = here.row == 0 ? 2 : here.row + 1
        guard nextRow < rows.count else { return .addRow }
        let column = min(here.column, rows[nextRow].segments.count - 1)
        return rows[nextRow].contentRange(column).map { .select($0) }
    }

    // MARK: Editing commands (one Undo each)

    /// Widths of the segments in the header row (new cells match them, so aligned tables stay aligned).
    private var columnWidths: [Int] { rows.first?.segments.map { max(3, DisplayWidth.of($0) - 2) } ?? [] }

    private func emptySegment(_ column: Int, delimiter: Bool) -> String {
        let width = column < columnWidths.count ? columnWidths[column] : 3
        return " " + String(repeating: delimiter ? "-" : " ", count: width) + " "
    }

    private func newRow(like template: Row) -> String {
        let segments = (0..<columnCount).map { emptySegment($0, delimiter: false) }
        var row = template
        row.suffix = ""
        return row.text(segments: segments)
    }

    private var lineEnding: String { rows.first(where: { !$0.ending.isEmpty })?.ending ?? "\n" }

    /// A new row below `row` (or at the end); also used by Tab in the last cell.
    public func insertRow(below row: Int) -> (edit: TextSearch.Edit, firstCell: Int) {
        let index = max(1, min(row, rows.count - 1))
        let after = rows[index]
        let text = newRow(like: rows[0])
        if after.ending.isEmpty {
            // The last line of the file has no ending: the new row goes after a new one.
            let location = NSMaxRange(after.range)
            let insertion = lineEnding + text
            return (TextSearch.Edit(range: NSRange(location: location, length: 0), replacement: insertion),
                    location + (lineEnding as NSString).length + firstCellOffset(in: text))
        }
        let location = NSMaxRange(after.range) + (after.ending as NSString).length
        return (TextSearch.Edit(range: NSRange(location: location, length: 0), replacement: text + after.ending),
                location + firstCellOffset(in: text))
    }

    public func insertRow(above row: Int) -> TextSearch.Edit? {
        guard row >= 2 else { return insertRow(below: 1).edit } // above the header: below it instead
        let location = rows[row].range.location
        // The row it goes above may be the file's last line, without an ending.
        let ending = rows[row].ending.isEmpty ? lineEnding : rows[row].ending
        return TextSearch.Edit(range: NSRange(location: location, length: 0), replacement: newRow(like: rows[0]) + ending)
    }

    private func firstCellOffset(in text: String) -> Int {
        let ns = text as NSString
        var offset = 0
        while offset < ns.length, ns.character(at: offset) == 0x20 || ns.character(at: offset) == 0x7C { offset += 1 }
        return min(offset, max(0, ns.length - 1))
    }

    /// Deletes a body row (never the header or the delimiter row).
    public func deleteRow(_ row: Int) -> TextSearch.Edit? {
        guard row >= 2, rows.indices.contains(row) else { return nil }
        let line = rows[row]
        if line.ending.isEmpty {
            // Last line of the file: remove the ending before it instead, so the file's
            // final-newline state stays as it was.
            let previous = rows[row - 1]
            let start = NSMaxRange(previous.range)
            return TextSearch.Edit(range: NSRange(location: start, length: NSMaxRange(line.range) - start), replacement: "")
        }
        return TextSearch.Edit(range: NSRange(location: line.range.location, length: line.range.length + (line.ending as NSString).length),
                               replacement: "")
    }

    /// A column inserted at `column` (0…count) on every row.
    public func insertColumn(at column: Int) -> [TextSearch.Edit] {
        let at = max(0, min(column, columnCount))
        return rows.enumerated().compactMap { index, row in
            var segments = row.segments
            guard at <= segments.count else { return nil }
            // Before the first cell of a row without a leading pipe: no padding before it.
            let first = at == 0 && !row.leadingPipe
            segments.insert(index == 1 ? (first ? "--- " : " --- ") : (first ? "    " : "     "), at: at)
            return TextSearch.Edit(range: row.range, replacement: row.text(segments: segments))
        }
    }

    public func deleteColumn(_ column: Int) -> [TextSearch.Edit] {
        guard columnCount > 1 else { return [] }
        return rows.compactMap { row in
            guard row.segments.indices.contains(column) else { return nil }
            var segments = row.segments
            segments.remove(at: column)
            return TextSearch.Edit(range: row.range, replacement: row.text(segments: segments))
        }
    }

    /// Changes one column's alignment: only that cell of the delimiter row changes, keeping its width.
    public func align(column: Int, _ alignment: Alignment) -> TextSearch.Edit? {
        guard rows.count > 1, rows[1].segments.indices.contains(column) else { return nil }
        let segment = rows[1].segments[column]
        let leading = segment.prefix(while: { $0 == " " || $0 == "\t" })
        let trailing = String(segment.reversed().prefix(while: { $0 == " " || $0 == "\t" }).reversed())
        let width = max(3, segment.count - leading.count - trailing.count)
        let core: String = switch alignment {
        case .none: String(repeating: "-", count: width)
        case .left: ":" + String(repeating: "-", count: width - 1)
        case .right: String(repeating: "-", count: width - 1) + ":"
        case .center: ":" + String(repeating: "-", count: max(1, width - 2)) + ":"
        }
        return TextSearch.Edit(range: rows[1].segmentRanges[column], replacement: String(leading) + core + trailing)
    }

    /// Pads cells so the pipes line up (display width: CJK and emoji count 2, combining and
    /// zero-width characters 0). Contents, escapes, line endings and pipe style are kept; a
    /// row without a trailing pipe doesn't get trailing spaces.
    public func alignColumns() -> [TextSearch.Edit] {
        let contents = rows.map { row in row.segments.map { $0.trimmingCharacters(in: .whitespaces) } }
        var widths = Array(repeating: 3, count: columnCount)
        for (index, row) in contents.enumerated() where index != 1 {
            for (column, cell) in row.enumerated() where column < widths.count { widths[column] = max(widths[column], DisplayWidth.of(cell)) }
        }
        let alignments = self.alignments
        var edits: [TextSearch.Edit] = []
        for (index, row) in rows.enumerated() {
            var segments: [String] = []
            for (column, cell) in contents[index].enumerated() {
                let width = column < widths.count ? widths[column] : DisplayWidth.of(cell)
                let isLast = column == contents[index].count - 1
                if index == 1 {
                    let alignment = column < alignments.count ? alignments[column] : .none
                    let dashes: String = switch alignment {
                    case .none: String(repeating: "-", count: width)
                    case .left: ":" + String(repeating: "-", count: width - 1)
                    case .right: String(repeating: "-", count: width - 1) + ":"
                    case .center: ":" + String(repeating: "-", count: width - 2) + ":"
                    }
                    segments.append(" " + dashes + (isLast && !row.trailingPipe ? "" : " "))
                } else {
                    let padding = isLast && !row.trailingPipe ? "" : String(repeating: " ", count: max(0, width - DisplayWidth.of(cell))) + " "
                    segments.append(" " + cell + padding)
                }
            }
            if !row.leadingPipe, !segments.isEmpty { segments[0] = String(segments[0].dropFirst()) } // no space before the first cell
            var rebuilt = row
            rebuilt.prefix = row.leadingPipe ? row.prefix : ""
            let text = rebuilt.text(segments: segments)
            if text != rowText(row) { edits.append(TextSearch.Edit(range: row.range, replacement: text)) }
        }
        return edits
    }

    private func rowText(_ row: Row) -> String { row.text(segments: row.segments) }

    /// A new table: a header row (Column 1, Column 2, …), the delimiter row, and empty rows.
    public static func newTable(columns: Int, rows: Int, lineEnding: String) -> String {
        let columns = max(1, columns)
        let header = "| " + (1...columns).map { "Column \($0)" }.joined(separator: " | ") + " |"
        let delimiter = "| " + (1...columns).map { _ in "--------" }.joined(separator: " | ") + " |"
        let empty = "| " + (1...columns).map { _ in "        " }.joined(separator: " | ") + " |"
        return ([header, delimiter] + Array(repeating: empty, count: max(0, rows))).joined(separator: lineEnding)
    }
}

/// Display width of text in a monospaced editor (spec §19.4).
public enum DisplayWidth {
    public static func of(_ text: String) -> Int {
        text.reduce(0) { $0 + width(of: $1) }
    }

    static func width(of character: Character) -> Int {
        guard let first = character.unicodeScalars.first else { return 0 }
        let properties = first.properties
        switch properties.generalCategory {
        case .nonspacingMark, .enclosingMark, .format, .control: return 0
        default: break
        }
        if character.unicodeScalars.contains(where: { $0.value == 0xFE0F }) || properties.isEmojiPresentation { return 2 }
        return isWide(first.value) ? 2 : 1
    }

    /// East Asian Wide and Fullwidth ranges.
    static func isWide(_ v: UInt32) -> Bool {
        (0x1100...0x115F).contains(v) || (0x2E80...0x303E).contains(v) || (0x3041...0x33FF).contains(v)
            || (0x3400...0x4DBF).contains(v) || (0x4E00...0x9FFF).contains(v) || (0xA000...0xA4CF).contains(v)
            || (0xAC00...0xD7A3).contains(v) || (0xF900...0xFAFF).contains(v) || (0xFE30...0xFE4F).contains(v)
            || (0xFF00...0xFF60).contains(v) || (0xFFE0...0xFFE6).contains(v) || (0x20000...0x3FFFD).contains(v)
    }
}
