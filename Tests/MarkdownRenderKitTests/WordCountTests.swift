import Foundation
import NaturalLanguage
import Testing
@testable import MarkdownRenderKit

/// Word count and reading time (spec §19.7, §19.18).
@Suite struct WordCountTests {
    @Test func countsRenderedProseOnly() {
        let source = """
            ---
            title: Not counted at all
            ---
            # Hello world

            Read the [guide](https://example.com/very/long/url) **now**, please.

            ```swift
            let notCounted = "words in code"
            print(notCounted)
            ```
            """
        let count = WordCount.count(markdown: source)
        #expect(count.words == 7, "Hello world / Read the guide now please")
        #expect(count.codeLines == 2)
        #expect(count.characters == "Hello world".count + "Read the guide now, please.".count)
        #expect(count.charactersWithoutSpaces == "Helloworld".count + "Readtheguidenow,please.".count)
    }

    @Test func matchesNaturalLanguageForOtherScripts() {
        for text in ["日本語の文章を数えます。", "Ça va très bien, merci !", "Привет мир, как дела?"] {
            let tokenizer = NLTokenizer(unit: .word)
            tokenizer.string = text
            let reference = tokenizer.tokens(for: text.startIndex..<text.endIndex).count
            #expect(WordCount.count(markdown: text).words == reference, "\(text)")
        }
    }

    @Test func readingTimeRoundsUp() {
        let count = WordCount(words: 231, characters: 0, charactersWithoutSpaces: 0, codeLines: 0)
        #expect(count.readingMinutes(wordsPerMinute: 230) == 2)
        #expect(WordCount(words: 1, characters: 0, charactersWithoutSpaces: 0, codeLines: 0).readingMinutes(wordsPerMinute: 230) == 1)
        #expect(WordCount(words: 0, characters: 0, charactersWithoutSpaces: 0, codeLines: 0).readingMinutes(wordsPerMinute: 230) == 0)
    }
}
