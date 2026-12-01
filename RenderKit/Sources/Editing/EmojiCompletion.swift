import Foundation

/// Emoji autocomplete (spec §21.7): typing `:` and two or more letters offers gemoji shortcodes,
/// as link completion does (19.8). Not inside code.
public enum EmojiCompletion {
    public struct Context: Sendable, Equatable {
        /// The letters typed after `:`, and the range of `:` and the letters.
        public var partial: String
        public var range: NSRange
    }

    public struct Candidate: Sendable, Equatable {
        public var name: String
        public var emoji: String
        /// What the completion list shows: the emoji, then the shortcode.
        public var display: String { "\(emoji)  :\(name):" }
        /// What is inserted.
        public var shortcode: String { ":\(name):" }
    }

    static func isNameCharacter(_ c: unichar) -> Bool {
        (0x61...0x7A).contains(c) || (0x41...0x5A).contains(c) || (0x30...0x39).contains(c) || c == 0x5F || c == 0x2B || c == 0x2D // a-z A-Z 0-9 _ + -
    }

    /// The shortcode being typed just before `location`, if any.
    public static func context(in text: String, at location: Int) -> Context? {
        let ns = text as NSString
        guard location <= ns.length else { return nil }
        var start = location
        while start > 0, isNameCharacter(ns.character(at: start - 1)), location - start < 40 { start -= 1 }
        guard start > 0, ns.character(at: start - 1) == 0x3A, location - start >= 2 else { return nil } // ":"
        let colon = start - 1
        // The colon starts a word (not "http:" or "12:30" or a second colon of ":smile:").
        if colon > 0 {
            let before = ns.character(at: colon - 1)
            if isNameCharacter(before) || before == 0x3A || before == 0x2F { return nil }
        }
        let partial = ns.substring(with: NSRange(location: start, length: location - start))
        guard partial.contains(where: \.isLetter) else { return nil }
        guard !isInCode(ns, at: colon) else { return nil }
        return Context(partial: partial, range: NSRange(location: colon, length: location - colon))
    }

    /// Inside a fenced or indented code block, or an inline code span on the line.
    static func isInCode(_ ns: NSString, at location: Int) -> Bool {
        let lineRange = ns.lineRange(for: NSRange(location: location, length: 0))
        let line = ns.substring(with: NSRange(location: lineRange.location, length: location - lineRange.location))
        if line.hasPrefix("    ") || line.hasPrefix("\t") { return true }
        if line.filter({ $0 == "`" }).count % 2 == 1 { return true }
        // Fences above: an odd number of ``` / ~~~ lines before this one.
        var fence: String?
        ns.substring(to: lineRange.location).enumerateLines { text, _ in
            let trimmed = text.drop(while: { $0 == " " })
            if let open = fence {
                if trimmed.hasPrefix(open), trimmed.drop(while: { $0 == open.first }).allSatisfy(\.isWhitespace) { fence = nil }
            } else if trimmed.hasPrefix("```") || trimmed.hasPrefix("~~~") {
                fence = String(trimmed.prefix(while: { $0 == trimmed.first }))
            }
        }
        return fence != nil
    }

    /// Matching shortcodes: names starting with the letters first (shortest first), then names
    /// containing them; ties alphabetical.
    public static func candidates(for partial: String, limit: Int = 40) -> [Candidate] {
        let query = partial.lowercased()
        var prefix: [String] = []
        var inside: [String] = []
        for name in VendoredData.emoji.keys {
            if name.hasPrefix(query) { prefix.append(name) } else if name.contains(query) { inside.append(name) }
        }
        let order: (String, String) -> Bool = { $0.count != $1.count ? $0.count < $1.count : $0 < $1 }
        return (prefix.sorted(by: order) + inside.sorted(by: order)).prefix(limit).compactMap { name in
            VendoredData.emoji[name].map { Candidate(name: name, emoji: $0) }
        }
    }

    /// The shortcode for a completion list entry (its display string).
    public static func shortcode(fromDisplay display: String) -> String {
        guard let colon = display.firstIndex(of: ":") else { return display }
        return String(display[colon...])
    }
}
