import Foundation

/// Find and Replace with regular expressions, case and whole-word options (spec §18.4).
/// Ranges are UTF-16 (`NSRange`), as in `NSTextView`.
public struct TextSearch: Sendable, Equatable {
    public var pattern: String
    public var replacement: String
    public var isRegularExpression = false
    public var matchesCase = false
    public var wholeWords = false

    public init(pattern: String, replacement: String = "", isRegularExpression: Bool = false, matchesCase: Bool = false, wholeWords: Bool = false) {
        self.pattern = pattern
        self.replacement = replacement
        self.isRegularExpression = isRegularExpression
        self.matchesCase = matchesCase
        self.wholeWords = wholeWords
    }

    public struct InvalidPattern: Error, Equatable, Sendable {
        public let message: String
    }

    /// The compiled expression (literal text is escaped). Throws for an invalid regex.
    public func expression() throws -> NSRegularExpression {
        var source = isRegularExpression ? pattern : NSRegularExpression.escapedPattern(for: pattern)
        if wholeWords { source = "\\b(?:" + source + ")\\b" }
        var options: NSRegularExpression.Options = [.anchorsMatchLines]
        if !matchesCase { options.insert(.caseInsensitive) }
        do {
            return try NSRegularExpression(pattern: source, options: options)
        } catch {
            throw InvalidPattern(message: String(localized: "Invalid regular expression"))
        }
    }

    /// Every match in `text` (empty matches are skipped: they would replace nothing useful).
    public func matches(in text: String) throws -> [NSRange] {
        guard !pattern.isEmpty else { return [] }
        let regex = try expression()
        let ns = text as NSString
        return regex.matches(in: text, range: NSRange(location: 0, length: ns.length)).map(\.range).filter { $0.length > 0 }
    }

    /// The text a match is replaced with: `$1`-style templates for regular expressions,
    /// the literal replacement otherwise.
    public func replacement(for match: NSRange, in text: String) throws -> String {
        guard isRegularExpression else { return replacement }
        let regex = try expression()
        let ns = text as NSString
        guard let result = regex.firstMatch(in: text, options: [.anchored], range: match) else { return replacement }
        return regex.replacementString(for: result, in: ns as String, offset: 0, template: replacement)
    }

    public struct Edit: Sendable, Equatable {
        public var range: NSRange
        public var replacement: String
    }

    /// Replace All: one edit per match, in document order (apply them from last to first).
    public func replaceAll(in text: String) throws -> [Edit] {
        try matches(in: text).map { Edit(range: $0, replacement: try replacement(for: $0, in: text)) }
    }

    /// The match at or after `location` (wrapping around), or before it when searching backwards.
    public func next(in text: String, from location: Int, backwards: Bool = false) throws -> NSRange? {
        let all = try matches(in: text)
        guard !all.isEmpty else { return nil }
        if backwards { return all.last { $0.location < location } ?? all.last }
        return all.first { $0.location >= location } ?? all.first
    }
}
