import Foundation
import Testing
@testable import MarkdownRenderKit

/// Paste as Markdown (spec §18.4, §18.6).
@Suite struct PasteAsMarkdownTests {
    func md(_ html: String, _ ending: String = "\n") -> String { PasteAsMarkdown.markdown(fromHTML: html, lineEnding: ending) }

    @Test func inlineFormatting() {
        #expect(md("Some <b>bold</b>, <em>italic</em>, <del>gone</del> and <code>code</code>.") == "Some **bold**, *italic*, ~~gone~~ and `code`.")
        #expect(md("<a href=\"https://example.com\">a link</a>") == "[a link](https://example.com)")
        #expect(md("<img src=\"https://example.com/i.png\" alt=\"pic\">") == "![pic](https://example.com/i.png)")
        #expect(md("tick ` inside <code>a`b</code>") == "tick \\` inside ``a`b``")
        #expect(md("a<br>b") == "a\\\nb")
        // Owner report: navigation links laid out by CSS have no text between them.
        #expect(md("<div><a href=\"https://e.com/#games\">Play</a><a href=\"https://e.com/projects\">All projects</a><a href=\"https://e.com/writing\">Writing</a></div>")
                == "[Play](https://e.com/#games) [All projects](https://e.com/projects) [Writing](https://e.com/writing)")
        #expect(md("<a href=\"x\">A</a>, <a href=\"y\">B</a>") == "[A](x), [B](y)", "existing text between links is untouched")
        #expect(md("<p>© 2026 Brent Ferree<a href=\"https://e.com/privacy\">Site privacy</a></p>") == "© 2026 Brent Ferree [Site privacy](https://e.com/privacy)")
        #expect(md("<p><span>1200 BAUD CONNECT</span><span>READY.</span></p>") == "1200 BAUD CONNECT READY.")
        #expect(md("<p><strong>\u{00A0}THE LOOSE WIRE\u{00A0}</strong></p>") == "**THE LOOSE WIRE**")
        #expect(md("<p>un<b>believ</b>able</p>") == "un**believ**able", "formatting inside a word stays attached")
    }

    @Test func blocks() {
        #expect(md("<h2>Title</h2><p>One</p><p>Two</p>") == "## Title\n\nOne\n\nTwo")
        #expect(md("<ul><li>a</li><li>b<ul><li>c</li></ul></li></ul>") == "- a\n- b\n  - c")
        #expect(md("<ol start=\"3\"><li>x</li><li>y</li></ol>") == "3. x\n4. y")
        #expect(md("<ul><li><input type=\"checkbox\" checked> done</li><li><input type=\"checkbox\"> todo</li></ul>") == "- [x] done\n- [ ] todo")
        #expect(md("<blockquote><p>quoted</p><p>more</p></blockquote>") == "> quoted\n>\n> more")
        #expect(md("<pre><code class=\"language-swift\">let x = 1\n</code></pre>") == "```swift\nlet x = 1\n```")
        #expect(md("<p>a</p><hr><p>b</p>") == "a\n\n---\n\nb")
    }

    /// Owner report: a card (a link wrapping an image, badge, title and text) lost its line breaks.
    @Test func linkCardsBecomeParagraphs() {
        let card = """
        <a href="https://e.com/tiltakai"><img src="https://e.com/t.webp" alt=""><div><span>On the App Store</span><h3>Tiltakai</h3><p>Tilt to roll. Sixty floors.</p><span>See Tiltakai →</span></div></a>
        """
        #expect(md(card) == "[![](https://e.com/t.webp)](https://e.com/tiltakai)\n\nOn the App Store\n\n### [Tiltakai](https://e.com/tiltakai)\n\nTilt to roll. Sixty floors.\n\nSee Tiltakai →")
        #expect(md("<a href=\"https://e.com/x\"><div>First line</div><div>Second</div></a>") == "[First line](https://e.com/x)\n\nSecond", "no heading: first text")
    }

    @Test func tables() {
        let html = "<table><thead><tr><th>Name</th><th align=\"right\">Qty</th></tr></thead><tbody><tr><td>a|b</td><td>2</td></tr></tbody></table>"
        #expect(md(html) == "| Name | Qty |\n| --- | ---: |\n| a\\|b | 2 |")
    }

    @Test func dangerousContentIsSanitizedAndTextEscaped() {
        #expect(md("<script>alert(1)</script><p onclick=\"x()\">safe</p>") == "safe")
        #expect(md("<style>p{}</style><a href=\"javascript:alert(1)\">click</a>") == "click")
        #expect(md("1 * 2 and _x_ [y] &lt;z&gt;") == "1 \\* 2 and \\_x\\_ \\[y\\] \\<z\\>")
    }

    @Test func browserClipboardDocumentsAndLineEndings() {
        let clip = "<html><head><meta charset=\"utf-8\"><style>b{}</style></head><body><!--StartFragment--><p>Hi <b>there</b></p><p>Bye</p><!--EndFragment--></body></html>"
        #expect(md(clip) == "Hi **there**\n\nBye")
        #expect(md("<p>a</p><p>b</p>", "\r\n") == "a\r\n\r\nb")
    }
}

/// Find and Replace with regex, case and whole-word options (spec §18.4).
@Suite struct TextSearchTests {
    let text = "Cat cat category CAT.\nThe cat sat."

    func found(_ search: TextSearch) throws -> [String] {
        try search.matches(in: text).map { (text as NSString).substring(with: $0) }
    }

    @Test func caseAndWholeWords() throws {
        #expect(try found(TextSearch(pattern: "cat")) == ["Cat", "cat", "cat", "CAT", "cat"])
        #expect(try found(TextSearch(pattern: "cat", matchesCase: true)) == ["cat", "cat", "cat"])
        #expect(try found(TextSearch(pattern: "cat", wholeWords: true)) == ["Cat", "cat", "CAT", "cat"])
        #expect(try found(TextSearch(pattern: "a.c")) == [], "literal search escapes regex characters")
    }

    @Test func regularExpressionsAndTemplates() throws {
        let search = TextSearch(pattern: "(\\w+) sat", replacement: "$1 stood", isRegularExpression: true)
        let edits = try search.replaceAll(in: text)
        #expect(edits.count == 1 && edits[0].replacement == "cat stood")
        #expect(try found(TextSearch(pattern: "^The", isRegularExpression: true)) == ["The"], "anchors match lines")
        #expect(throws: TextSearch.InvalidPattern.self) { try TextSearch(pattern: "(unclosed", isRegularExpression: true).matches(in: text) }
        #expect(try TextSearch(pattern: "$1", replacement: "$1").replacement(for: NSRange(location: 0, length: 1), in: "$1") == "$1",
                "literal mode doesn't expand templates")
    }

    @Test func nextAndPreviousWrapAround() throws {
        let search = TextSearch(pattern: "cat", matchesCase: true)
        #expect(try search.next(in: text, from: 5)?.location == 8, "inside \"category\" too")
        #expect(try search.next(in: text, from: 40)?.location == 4, "wraps to the first")
        #expect(try search.next(in: text, from: 4, backwards: true)?.location == 26, "wraps to the last")
    }
}
