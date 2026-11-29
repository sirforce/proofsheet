import Foundation
import Testing
@testable import MarkdownRenderKit

/// Format menu (spec §18.4): only Markdown markers change, as one edit.
@Suite struct MarkdownFormatTests {
    /// Applies a command to text where «…» marks the selection (or « alone the cursor);
    /// returns the result with the new selection marked the same way.
    func run(_ command: MarkdownFormat.Command, _ marked: String, ending: String = "\n") -> String {
        let ns = marked as NSString
        let open = ns.range(of: "«"), close = ns.range(of: "»")
        let selection = close.location == NSNotFound
            ? NSRange(location: open.location, length: 0)
            : NSRange(location: open.location, length: close.location - open.location - 1)
        let text = marked.replacingOccurrences(of: "«", with: "").replacingOccurrences(of: "»", with: "")
        let edit = MarkdownFormat.apply(command, to: text, selection: selection, lineEnding: ending)
        let result = NSMutableString(string: (text as NSString).replacingCharacters(in: edit.range, with: edit.replacement))
        if edit.selection.length > 0 { result.insert("»", at: NSMaxRange(edit.selection)) }
        result.insert("«", at: edit.selection.location)
        return result as String
    }

    @Test func inlineMarkersWrapAndUnwrap() {
        #expect(run(.bold, "make «this» bold") == "make **«this»** bold")
        #expect(run(.bold, "make **«this»** bold") == "make «this» bold")
        #expect(run(.bold, "make «**this**» bold") == "make «this» bold")
        #expect(run(.italic, "an «idea»") == "an *«idea»*")
        #expect(run(.italic, "an *«idea»*") == "an «idea»")
        #expect(run(.italic, "**«strong»**") == "***«strong»***", "italic inside bold adds markers")
        #expect(run(.strikethrough, "«old»") == "~~«old»~~")
        #expect(run(.inlineCode, "call «f()» now") == "call `«f()»` now")
        #expect(run(.bold, "cursor « here") == "cursor **«** here", "empty selection puts the cursor between markers")
    }

    @Test func linksPutTheCursorWhereTypingContinues() {
        #expect(run(.link, "see «the docs»") == "see [the docs](«)")
        #expect(run(.link, "«https://example.com»") == "[«](https://example.com)")
        #expect(run(.link, "x « y") == "x [](«) y")
    }

    @Test func headingsReplaceOnlyTheLeadingMarker() {
        #expect(run(.heading(2), "Ti«tle\nnext") == "## Title«\nnext")
        #expect(run(.heading(1), "### Ti«tle") == "# Title«")
        #expect(run(.heading(0), "## Ti«tle") == "Title«")
        #expect(run(.heading(3), "«a\r\nb»\r\nc", ending: "\r\n") == "### a\r\n### b«\r\nc")
    }

    @Test func listsAndQuotesToggleOnSelectedLinesOnly() {
        #expect(run(.bulletedList, "intro\n«one\ntwo»\noutro") == "intro\n«- one\n- two»\noutro")
        #expect(run(.bulletedList, "«- one\n- two»") == "«one\ntwo»")
        #expect(run(.numberedList, "«a\nb\nc»") == "«1. a\n2. b\n3. c»")
        #expect(run(.numberedList, "«1. a\n2. b»") == "«a\nb»")
        #expect(run(.bulletedList, "«1. a\n2. b»") == "«- a\n- b»", "switches marker instead of stacking")
        #expect(run(.taskList, "«buy milk»") == "«- [ ] buy milk»")
        #expect(run(.taskList, "«- [x] done»") == "«done»")
        #expect(run(.quote, "«wise\nwords»") == "«> wise\n> words»")
        #expect(run(.quote, "«> wise\n> words»") == "«wise\nwords»")
        #expect(run(.bulletedList, "«one\n\ntwo»") == "«- one\n\n- two»", "blank lines stay blank")
        #expect(run(.bulletedList, "  «nested»") == "«  - nested»", "after indentation")
        #expect(run(.bulletedList, "«a\r\nb»\r\n", ending: "\r\n") == "«- a\r\n- b»\r\n", "line endings untouched")
        #expect(run(.bulletedList, "«one\n»two") == "«- one»\ntwo", "selection ending at a line start excludes that line")
    }

    @Test func codeBlocksUseTheFilesLineEnding() {
        #expect(run(.codeBlock, "«let x = 1»\nafter") == "```\n«let x = 1»\n```\nafter")
        #expect(run(.codeBlock, "«a\r\nb»\r\n", ending: "\r\n") == "```\r\n«a\r\nb»\r\n```\r\n")
        #expect(run(.codeBlock, "«```\ncode\n```»\nafter") == "«code»\nafter")
    }
}

/// Display-only syntax coloring (spec §18.4).
@Suite struct MarkdownSyntaxTests {
    func kinds(_ text: String) -> [(String, MarkdownSyntax.Kind)] {
        MarkdownSyntax.tokens(in: text).map { ((text as NSString).substring(with: $0.range), $0.kind) }
    }

    func has(_ text: String, _ piece: String, _ kind: MarkdownSyntax.Kind) -> Bool {
        kinds(text).contains { $0.0 == piece && $0.1 == kind }
    }

    @Test func blockSyntax() {
        #expect(has("## Title", "##", .marker) && has("## Title", " Title", .heading))
        #expect(has("> quoted text", ">", .marker) && has("> quoted text", "quoted text", .quote))
        #expect(has("- item", "-", .listMarker))
        #expect(has("12. item", "12.", .listMarker))
        #expect(has("- [x] done", "[x]", .listMarker))
        #expect(has("```swift\nlet x = 1\n```", "```swift", .marker))
        #expect(has("```swift\nlet x = 1\n```", "let x = 1", .code))
        #expect(has("text\n\n---\n", "---", .marker))
        #expect(has("| a | b |\n|---|:-:|", "|---|:-:|", .marker))
        #expect(has("    indented code", "    indented code", .code))
    }

    @Test func inlineSyntax() {
        #expect(has("a `code` b", "code", .code) && has("a `code` b", "`", .marker))
        #expect(has("x **bold** y", "**", .marker))
        #expect(has("see [docs](https://a.b/c) now", "docs", .linkText))
        #expect(has("see [docs](https://a.b/c) now", "https://a.b/c", .url))
        #expect(has("![alt](img.png)", "![", .marker))
        #expect(has("<https://example.com>", "<https://example.com>", .url))
        #expect(has("go to https://example.com/x.", "https://example.com/x", .url), "trailing period excluded")
        #expect(!kinds("snake_case_name").contains { $0.1 == .marker }, "intraword underscores aren't emphasis")
        #expect(!kinds("a ~ b").contains { $0.1 == .marker })
    }

    @Test func frontMatterAndHTMLStayPlain() {
        #expect(kinds("---\ntitle: **x**\n---\n").isEmpty)
        #expect(kinds("<div>\n**not colored**\n").count == 2, "only the line after the HTML line")
        #expect(kinds("<details>").isEmpty)
    }

    @Test func handlesEveryLineEndingAndUnicode() {
        let text = "# A\r\n- b\r- c\n> d 😀 `e`"
        let tokens = MarkdownSyntax.tokens(in: text)
        #expect(tokens.allSatisfy { NSMaxRange($0.range) <= (text as NSString).length })
        #expect(has(text, "e", .code) && has(text, "-", .listMarker))
    }

    @Test func oneMegabyteTokenizesQuickly() throws {
        let readme = try String(contentsOf: FixtureCorpus.root.appending(path: "readmes/BurntSushi-ripgrep.md"), encoding: .utf8)
        var big = ""
        while big.utf8.count < 1_000_000 { big += readme }
        let clock = ContinuousClock()
        let elapsed = clock.measure { _ = MarkdownSyntax.tokens(in: big) }
        // Runs off the main thread; even so it should keep up with typing pauses.
        #expect(elapsed < .milliseconds(400), "\(elapsed)")
        print("SYNTAX 1MB: \(elapsed)")
    }
}
