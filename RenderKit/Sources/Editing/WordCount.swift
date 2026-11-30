import Foundation
import NaturalLanguage

/// Word count and reading time (spec §19.7): rendered prose only. Markup, link URLs, front
/// matter and code blocks don't count as words; code is reported as lines.
public struct WordCount: Sendable, Equatable {
    public var words: Int
    public var characters: Int
    public var charactersWithoutSpaces: Int
    public var codeLines: Int

    public static func count(markdown source: String) -> WordCount {
        let lines = RenderedText.lines(of: source)
        let prose = lines.filter { !$0.isCode }.map(\.text)
        let text = prose.joined(separator: "\n")
        return WordCount(words: words(in: text),
                         characters: prose.reduce(0) { $0 + $1.count },
                         charactersWithoutSpaces: prose.reduce(0) { $0 + $1.filter { !$0.isWhitespace }.count },
                         codeLines: lines.filter(\.isCode).count)
    }

    /// Words as the NaturalLanguage framework sees them (CJK text is segmented properly).
    public static func words(in text: String) -> Int {
        let tokenizer = NLTokenizer(unit: .word)
        tokenizer.string = text
        var count = 0
        tokenizer.enumerateTokens(in: text.startIndex..<text.endIndex) { _, _ in
            count += 1
            return true
        }
        return count
    }

    /// Whole minutes, rounded up (a non-empty document takes at least a minute).
    public func readingMinutes(wordsPerMinute: Int) -> Int {
        guard words > 0 else { return 0 }
        return (words + max(1, wordsPerMinute) - 1) / max(1, wordsPerMinute)
    }
}
