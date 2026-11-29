import Foundation

/// Format menu commands (spec §18.4). Each one inserts or removes only Markdown markers around
/// the selection or on the selected lines, and returns a single replacement so the editor applies
/// it as one undoable edit. Ranges are UTF-16 (`NSRange`), as in `NSTextView`.
public enum MarkdownFormat {
    public enum Command: Sendable, Equatable {
        case bold, italic, strikethrough, inlineCode
        case link
        /// 0 removes the heading marker (body text).
        case heading(Int)
        case bulletedList, numberedList, taskList, quote
        case codeBlock
    }

    /// One edit: replace `range` with `replacement`, then select `selection`.
    public struct Edit: Equatable, Sendable {
        public var range: NSRange
        public var replacement: String
        public var selection: NSRange
    }

    public static func apply(_ command: Command, to text: String, selection: NSRange, lineEnding: String = "\n") -> Edit {
        let ns = text as NSString
        switch command {
        case .bold: return toggleInline("**", ns, selection)
        case .italic: return toggleInline("*", ns, selection)
        case .strikethrough: return toggleInline("~~", ns, selection)
        case .inlineCode: return toggleInline("`", ns, selection)
        case .link: return link(ns, selection)
        case .heading(let level): return heading(level, ns, selection)
        case .bulletedList: return togglePrefix(ns, selection) { _ in "- " } matches: { bulletPrefix($0) }
        case .taskList: return togglePrefix(ns, selection) { _ in "- [ ] " } matches: { taskPrefix($0) }
        case .numberedList: return togglePrefix(ns, selection) { index in "\(index + 1). " } matches: { numberPrefix($0) }
        case .quote: return togglePrefix(ns, selection) { _ in "> " } matches: { $0.hasPrefix("> ") ? 2 : ($0.hasPrefix(">") ? 1 : nil) }
        case .codeBlock: return codeBlock(ns, selection, lineEnding)
        }
    }

    // MARK: Inline markers

    private static func toggleInline(_ marker: String, _ text: NSString, _ selection: NSRange) -> Edit {
        let m = (marker as NSString).length
        let selected = text.substring(with: selection)
        // Markers inside the selection: "**bold**" selected → "bold".
        if selection.length >= 2 * m, selected.hasPrefix(marker), selected.hasSuffix(marker),
           !(marker == "*" && selected.hasPrefix("**") && !selected.hasPrefix("***")) {
            let inner = (selected as NSString).substring(with: NSRange(location: m, length: selection.length - 2 * m))
            return Edit(range: selection, replacement: inner, selection: NSRange(location: selection.location, length: (inner as NSString).length))
        }
        // Markers just outside the selection: **[bold]** → bold.
        let before = NSRange(location: selection.location - m, length: m)
        let after = NSRange(location: NSMaxRange(selection), length: m)
        if before.location >= 0, NSMaxRange(after) <= text.length,
           text.substring(with: before) == marker, text.substring(with: after) == marker,
           !(marker == "*" && isDoubled("*", text, before, after)) {
            let outer = NSRange(location: before.location, length: selection.length + 2 * m)
            return Edit(range: outer, replacement: selected, selection: NSRange(location: before.location, length: selection.length))
        }
        // Add markers; with no selection the cursor lands between them.
        return Edit(range: selection, replacement: marker + selected + marker,
                    selection: NSRange(location: selection.location + m, length: selection.length))
    }

    /// For italic, "**x**" around the selection is bold, not italic.
    private static func isDoubled(_ marker: String, _ text: NSString, _ before: NSRange, _ after: NSRange) -> Bool {
        let outerBefore = before.location - 1, outerAfter = NSMaxRange(after)
        let doubledBefore = outerBefore >= 0 && text.substring(with: NSRange(location: outerBefore, length: 1)) == marker
        let doubledAfter = outerAfter < text.length && text.substring(with: NSRange(location: outerAfter, length: 1)) == marker
        return doubledBefore && doubledAfter
    }

    private static func link(_ text: NSString, _ selection: NSRange) -> Edit {
        let selected = text.substring(with: selection)
        let trimmed = selected.trimmingCharacters(in: .whitespaces)
        if let url = URL(string: trimmed), let scheme = url.scheme, ["http", "https", "mailto"].contains(scheme.lowercased()), !trimmed.contains(" ") {
            // A URL is selected: make it the target and put the cursor in the label.
            return Edit(range: selection, replacement: "[](\(trimmed))", selection: NSRange(location: selection.location + 1, length: 0))
        }
        let label = "[" + selected + "]("
        let labelLength = (label as NSString).length
        return Edit(range: selection, replacement: label + ")", selection: NSRange(location: selection.location + labelLength, length: 0))
    }

    // MARK: Line prefixes

    /// The full lines touched by the selection (without their line endings) and their range.
    private static func lines(_ text: NSString, _ selection: NSRange) -> (range: NSRange, lines: [String], endings: [String]) {
        // A selection that ends right after a line break doesn't include the next line.
        var effective = selection
        if selection.length > 0 {
            let last = text.character(at: NSMaxRange(selection) - 1)
            if last == 0x0A || last == 0x0D { effective.length -= 1 }
        }
        let range = text.lineRange(for: effective)
        var lines: [String] = [], endings: [String] = []
        var location = range.location
        while location < NSMaxRange(range) {
            var start = 0, end = 0, contentsEnd = 0
            text.getLineStart(&start, end: &end, contentsEnd: &contentsEnd, for: NSRange(location: location, length: 0))
            lines.append(text.substring(with: NSRange(location: start, length: contentsEnd - start)))
            endings.append(text.substring(with: NSRange(location: contentsEnd, length: end - contentsEnd)))
            location = end
            if end == start { break }
        }
        if lines.isEmpty { lines = [""]; endings = [""] }
        return (range, lines, endings)
    }

    private static func indentation(_ line: String) -> String { String(line.prefix { $0 == " " || $0 == "\t" }) }

    /// Adds `prefix` (after indentation) to every selected line, or removes it when every
    /// non-empty line already has it. Lines outside the selection are never touched.
    private static func togglePrefix(_ text: NSString, _ selection: NSRange, prefix: (Int) -> String, matches: (Substring) -> Int?) -> Edit {
        let (range, lines, endings) = lines(text, selection)
        let content = lines.enumerated().filter { !$0.element.trimmingCharacters(in: .whitespaces).isEmpty || lines.count == 1 }
        let allHave = !content.isEmpty && content.allSatisfy { matches($0.element.dropFirst(indentation($0.element).count)) != nil }
        var result = ""
        var number = 0
        for (index, line) in lines.enumerated() {
            let indent = indentation(line)
            let body = line.dropFirst(indent.count)
            if allHave, let length = matches(body) {
                result += indent + body.dropFirst(length)
            } else if !allHave, !line.trimmingCharacters(in: .whitespaces).isEmpty || lines.count == 1 {
                // Replace a different list/quote marker rather than stacking markers.
                let existing = bulletPrefix(body) ?? numberPrefix(body) ?? 0
                result += indent + prefix(number) + body.dropFirst(existing)
                number += 1
            } else {
                result += line
            }
            result += endings[index]
        }
        let length = (result as NSString).length
        let trailing = endings.last.map { ($0 as NSString).length } ?? 0
        return Edit(range: range, replacement: result, selection: NSRange(location: range.location, length: max(0, length - trailing)))
    }

    static func bulletPrefix(_ body: Substring) -> Int? {
        if taskPrefix(body) != nil { return taskPrefix(body) }
        guard let first = body.first, "-*+".contains(first), body.dropFirst().first == " " else { return nil }
        return 2
    }

    static func taskPrefix(_ body: Substring) -> Int? {
        guard let first = body.first, "-*+".contains(first) else { return nil }
        for box in [" [ ] ", " [x] ", " [X] "] where body.dropFirst().hasPrefix(box) { return 1 + box.count }
        return nil
    }

    static func numberPrefix(_ body: Substring) -> Int? {
        let digits = body.prefix { $0.isASCII && $0.isNumber }
        guard !digits.isEmpty, digits.count <= 9 else { return nil }
        let rest = body.dropFirst(digits.count)
        guard let delimiter = rest.first, delimiter == "." || delimiter == ")", rest.dropFirst().first == " " else { return nil }
        return digits.count + 2
    }

    // MARK: Headings and code blocks

    private static func heading(_ level: Int, _ text: NSString, _ selection: NSRange) -> Edit {
        let (range, lines, endings) = lines(text, selection)
        var result = ""
        for (index, line) in lines.enumerated() {
            let hashes = line.prefix { $0 == "#" }.count
            var body = Substring(line)
            if (1...6).contains(hashes), line.dropFirst(hashes).first == " " || line.count == hashes {
                body = line.dropFirst(hashes).drop { $0 == " " }
            }
            let marker = level > 0 ? String(repeating: "#", count: min(level, 6)) + " " : ""
            result += marker + body + endings[index]
        }
        let length = (result as NSString).length
        let trailing = endings.last.map { ($0 as NSString).length } ?? 0
        return Edit(range: range, replacement: result, selection: NSRange(location: range.location + length - trailing, length: 0))
    }

    private static func codeBlock(_ text: NSString, _ selection: NSRange, _ lineEnding: String) -> Edit {
        let (range, lines, endings) = lines(text, selection)
        // Already a fenced block (first and last selected lines are fences): remove the fences.
        if lines.count >= 2, let first = lines.first, let last = lines.last,
           first.trimmingCharacters(in: .whitespaces).hasPrefix("```"), last.trimmingCharacters(in: .whitespaces) == "```" {
            // The inner lines keep their own endings; the last one takes the closing fence's ending.
            var result = ""
            for index in 1..<(lines.count - 1) {
                result += lines[index] + (index == lines.count - 2 ? endings[lines.count - 1] : endings[index])
            }
            let trailing = lines.count > 2 ? (endings[lines.count - 1] as NSString).length : 0
            return Edit(range: range, replacement: result, selection: NSRange(location: range.location, length: max(0, (result as NSString).length - trailing)))
        }
        var inner = ""
        for (index, line) in lines.enumerated() {
            inner += line + (index < lines.count - 1 ? endings[index] : "")
        }
        let trailing = endings.last ?? ""
        let replacement = "```" + lineEnding + inner + lineEnding + "```" + trailing
        let fence = ("```" + lineEnding as NSString).length
        return Edit(range: range, replacement: replacement, selection: NSRange(location: range.location + fence, length: (inner as NSString).length))
    }
}
