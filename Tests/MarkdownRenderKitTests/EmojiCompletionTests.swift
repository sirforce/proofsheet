import Foundation
import Testing
@testable import MarkdownRenderKit

@Suite struct EmojiCompletionTests {
    func context(_ text: String) -> EmojiCompletion.Context? {
        EmojiCompletion.context(in: text, at: (text as NSString).length)
    }

    @Test func offersAfterAColonAndTwoLetters() {
        #expect(context("Great :sm") == .init(partial: "sm", range: NSRange(location: 6, length: 3)))
        #expect(context(":+1") == nil, "needs letters")
        #expect(context("Great :s") == nil, "two letters at least")
        #expect(context("see http://ex") == nil)
        #expect(context("at 12:30") == nil)
        #expect(context("done :smile: an") == nil)
        #expect(context("word:sm") == nil)
        #expect(context("(:thu")?.partial == "thu")
    }

    @Test func notInsideCode() {
        #expect(context("Use `:sm") == nil)
        #expect(context("Use `x` and :sm") != nil)
        #expect(context("```\nlet a = :sm") == nil)
        #expect(context("```\ncode\n```\n:sm") != nil)
        #expect(context("    :sm") == nil)
    }

    @Test func candidatesPreferPrefixesAndShowTheEmoji() throws {
        let smile = EmojiCompletion.candidates(for: "smil")
        let first = try #require(smile.first)
        #expect(first.name == "smile" && first.emoji == "😄")
        #expect(first.display == "😄  :smile:" && first.shortcode == ":smile:")
        #expect(EmojiCompletion.shortcode(fromDisplay: first.display) == ":smile:")
        #expect(smile.contains { $0.name == "smiley" })
        let thumbs = EmojiCompletion.candidates(for: "up")
        #expect(thumbs.first?.name.hasPrefix("up") == true)
        #expect(thumbs.contains { $0.name == "thumbsup" }, "names containing the letters come after")
        #expect(EmojiCompletion.candidates(for: "zzzzqq").isEmpty)
    }
}
