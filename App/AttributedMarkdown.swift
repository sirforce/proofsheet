import AppKit

/// Rich text (RTF from TextEdit, Notes, Pages…) to Markdown for Paste as Markdown, when the
/// pasteboard has no HTML: bold, italic, strikethrough, links and monospaced text; one
/// paragraph per line, list paragraphs as "- " items.
enum AttributedMarkdown {
    static func markdown(from text: NSAttributedString) -> String {
        var paragraphs: [String] = []
        let ns = text.string as NSString
        ns.enumerateSubstrings(in: NSRange(location: 0, length: ns.length), options: .byParagraphs) { _, range, _, _ in
            var line = ""
            text.enumerateAttributes(in: range) { attributes, run, _ in
                var piece = escape(ns.substring(with: run))
                guard !piece.trimmingCharacters(in: .whitespaces).isEmpty else { line += piece; return }
                let font = attributes[.font] as? NSFont
                let traits = font.map { NSFontManager.shared.traits(of: $0) } ?? []
                if font?.isFixedPitch == true { piece = "`" + ns.substring(with: run) + "`" }
                else {
                    if (attributes[.strikethroughStyle] as? Int ?? 0) != 0 { piece = "~~" + piece + "~~" }
                    if traits.contains(.italicFontMask) { piece = "*" + piece + "*" }
                    if traits.contains(.boldFontMask) { piece = "**" + piece + "**" }
                }
                if let link = attributes[.link] {
                    let url = (link as? URL)?.absoluteString ?? (link as? String) ?? ""
                    if !url.isEmpty { piece = "[" + piece + "](" + url + ")" }
                }
                line += piece
            }
            if let style = text.attribute(.paragraphStyle, at: range.location, effectiveRange: nil) as? NSParagraphStyle,
               !style.textLists.isEmpty, !line.isEmpty {
                // List items keep their own line ("\t•\t" markers from TextEdit are dropped).
                let body = line.replacingOccurrences(of: "^\\s*([•◦▪\\-–]|\\d+[.)])\\s*", with: "", options: .regularExpression)
                paragraphs.append(String(repeating: "  ", count: max(0, style.textLists.count - 1)) + "- " + body)
            } else {
                paragraphs.append(line)
            }
        }
        // Blank lines between ordinary paragraphs; list items stay together.
        var result = ""
        for (index, paragraph) in paragraphs.enumerated() {
            if index > 0 {
                let previousIsItem = paragraphs[index - 1].trimmingCharacters(in: .whitespaces).hasPrefix("- ")
                let isItem = paragraph.trimmingCharacters(in: .whitespaces).hasPrefix("- ")
                result += previousIsItem && isItem ? "\n" : "\n\n"
            }
            result += paragraph
        }
        while result.contains("\n\n\n") { result = result.replacingOccurrences(of: "\n\n\n", with: "\n\n") }
        return result.trimmingCharacters(in: .newlines)
    }

    static func escape(_ text: String) -> String {
        var result = ""
        for char in text {
            if "\\`*_[]<>|".contains(char) { result.append("\\") }
            result.append(char)
        }
        return result
    }
}
