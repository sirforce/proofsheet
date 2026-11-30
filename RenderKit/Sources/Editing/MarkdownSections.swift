import Foundation
import cmark_gfm

/// Sections of a Markdown document (spec §19.5): a heading and everything up to the next
/// heading of the same or a higher level. Only top-level headings start sections (not
/// headings inside lists or quotes); headings in code never count. Ranges are UTF-16.
public enum MarkdownSections {
    public struct Section: Sendable, Equatable {
        public var level: Int
        /// 1-based line of the heading.
        public var line: Int
        /// From the start of the heading line to the start of the next same-or-higher heading
        /// (or the end of the text), line endings included.
        public var range: NSRange
    }

    public static func sections(in text: String) -> [Section] {
        let markdown = RenderedText.blankingFrontMatter(text)
        guard let parser = cmark_parser_new(CMARK_OPT_DEFAULT) else { return [] }
        defer { cmark_parser_free(parser) }
        cmark_parser_feed(parser, markdown, markdown.utf8.count)
        guard let document = cmark_parser_finish(parser) else { return [] }
        defer { cmark_node_free(document) }
        var headings: [(level: Int, line: Int)] = []
        var child = cmark_node_first_child(document)
        while let node = child {
            if cmark_node_get_type(node) == CMARK_NODE_HEADING {
                headings.append((Int(cmark_node_get_heading_level(node)), Int(cmark_node_get_start_line(node))))
            }
            child = cmark_node_next(node)
        }
        let starts = SearchDocument.lineStarts(text)
        let length = (text as NSString).length
        func offset(ofLine line: Int) -> Int { line - 1 < starts.count ? starts[line - 1] : length }
        return headings.enumerated().map { index, heading in
            let end = headings[(index + 1)...].first(where: { $0.level <= heading.level }).map { offset(ofLine: $0.line) } ?? length
            let start = offset(ofLine: heading.line)
            return Section(level: heading.level, line: heading.line, range: NSRange(location: start, length: end - start))
        }
    }

    /// The section whose heading is at or above `location` (nil before the first heading).
    public static func section(containing location: Int, in text: String) -> Section? {
        sections(in: text).last { $0.range.location <= location }
    }

    /// The section's siblings: same level, same parent section, in order (itself included).
    static func siblings(of section: Section, in all: [Section]) -> [Section] {
        let parentStart = all.last { $0.level < section.level && $0.range.location < section.range.location }?.range.location ?? -1
        let parentEnd = all.first { $0.level < section.level && $0.range.location > section.range.location }?.range.location ?? Int.max
        return all.filter { $0.level == section.level && $0.range.location > parentStart && $0.range.location < parentEnd }
    }

    /// Moves the section at `line` up (negative) or down (positive) among its siblings, as one
    /// edit. Bytes are kept; one line ending moves at each boundary, so the file's final-newline
    /// state stays as it was. Nil when it can't move that far.
    public static func move(sectionAt line: Int, by steps: Int, in text: String) -> TextSearch.Edit? {
        moved(sectionAt: line, by: steps, in: text)?.edit
    }

    /// The move and the line its heading ends up on.
    public static func moved(sectionAt line: Int, by steps: Int, in text: String) -> (edit: TextSearch.Edit, line: Int)? {
        guard steps != 0 else { return nil }
        var working = text
        var currentLine = line
        for _ in 0..<abs(steps) {
            let all = sections(in: working)
            guard let section = all.first(where: { $0.line == currentLine }) else { return nil }
            let siblings = siblings(of: section, in: all)
            guard let index = siblings.firstIndex(of: section) else { return nil }
            let otherIndex = steps < 0 ? index - 1 : index + 1
            guard siblings.indices.contains(otherIndex) else { return nil }
            let (first, second) = steps < 0 ? (siblings[otherIndex], section) : (section, siblings[otherIndex])
            let swapped = swap(first, second, in: working)
            working = swapped.text
            // Follow the moved section's heading to its new line.
            currentLine = lineNumber(at: steps < 0 ? first.range.location : swapped.newStartOfFirst, in: working)
        }
        return edit(from: text, to: working).map { ($0, currentLine) }
    }

    /// Steps to move the section at `line` so it sits before the sibling at `beforeLine` (nil:
    /// after the last sibling). Nil when they aren't siblings.
    public static func steps(moving line: Int, before beforeLine: Int?, in text: String) -> Int? {
        let all = sections(in: text)
        guard let section = all.first(where: { $0.line == line }) else { return nil }
        let siblings = siblings(of: section, in: all)
        guard let from = siblings.firstIndex(of: section) else { return nil }
        var to = siblings.count
        if let beforeLine {
            guard let target = siblings.firstIndex(where: { $0.line == beforeLine }) else { return nil }
            to = target
        }
        let steps = to > from ? to - from - 1 : to - from
        return steps == 0 ? nil : steps
    }

    /// The line number of a UTF-16 offset (1-based).
    static func lineNumber(at offset: Int, in text: String) -> Int {
        SearchDocument.line(of: offset, in: SearchDocument.lineStarts(text)) + 1
    }

    /// Swaps two adjacent sections (`a` directly before `b`): the contents trade places while
    /// the line endings between and after them stay where they are, so the gap between the
    /// sections and the file's final-newline state are exactly as before.
    static func swap(_ a: Section, _ b: Section, in text: String) -> (text: String, newStartOfFirst: Int) {
        let ns = text as NSString
        let aText = ns.substring(with: a.range), bText = ns.substring(with: b.range)
        let aRun = trailingLineEndings(aText), bRun = trailingLineEndings(bText)
        let aBody = (aText as NSString).substring(to: (aText as NSString).length - (aRun as NSString).length)
        let bBody = (bText as NSString).substring(to: (bText as NSString).length - (bRun as NSString).length)
        let swapped = bBody + aRun + aBody + bRun
        let union = NSRange(location: a.range.location, length: NSMaxRange(b.range) - a.range.location)
        let newStart = a.range.location + (bBody as NSString).length + (aRun as NSString).length
        return (ns.replacingCharacters(in: union, with: swapped), newStart)
    }

    /// The run of line endings (and the blank lines they make) at the end of a section.
    static func trailingLineEndings(_ text: String) -> String {
        let units = Array(text.utf16)
        var start = units.count
        while start > 0, units[start - 1] == 0x0A || units[start - 1] == 0x0D { start -= 1 }
        return String(decoding: units[start...], as: UTF16.self)
    }

    /// One edit turning `old` into `new`: the changed middle between the common prefix and suffix.
    static func edit(from old: String, to new: String) -> TextSearch.Edit? {
        let a = Array(old.utf16), b = Array(new.utf16)
        guard a != b else { return nil }
        var prefix = 0
        while prefix < a.count, prefix < b.count, a[prefix] == b[prefix] { prefix += 1 }
        var suffix = 0
        while suffix < a.count - prefix, suffix < b.count - prefix, a[a.count - 1 - suffix] == b[b.count - 1 - suffix] { suffix += 1 }
        let replacement = String(decoding: b[prefix..<(b.count - suffix)], as: UTF16.self)
        return TextSearch.Edit(range: NSRange(location: prefix, length: a.count - prefix - suffix), replacement: replacement)
    }
}
