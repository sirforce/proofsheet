import Foundation
import Testing
@testable import MarkdownRenderKit

@Suite struct RendererTests {
    @Test func renderingIsDeterministic() {
        let renderer = MarkdownRenderer()
        for url in FixtureCorpus.allMarkdown().prefix(200) {
            guard let text = FixtureCorpus.text(of: url) else { continue }
            #expect(renderer.render(text) == renderer.render(text), "non-deterministic: \(url.lastPathComponent)")
        }
    }

    @Test func fileViewHeadingsAndTitle() {
        let doc = MarkdownRenderer().render("# Hello World!\n\n## Hello World!\n\n### Ünïcode & `code`\n")
        #expect(doc.title == "Hello World!")
        #expect(doc.headings.map(\.anchor) == ["hello-world", "hello-world-1", "ünïcode--code"])
        #expect(doc.headings.map(\.level) == [1, 2, 3])
        #expect(doc.html.contains("<div class=\"markdown-heading\"><h1 class=\"heading-element\">Hello World!</h1><a id=\"user-content-hello-world\""))
    }

    @Test func fileViewUsesSoftBreaks() {
        let html = MarkdownRenderer().render("one\ntwo").html
        #expect(html == "<p>one\ntwo</p>")
        let comment = MarkdownRenderer(options: .init(profile: .comment)).render("one\ntwo").html
        #expect(comment == "<p>one<br>\ntwo</p>")
    }

    @Test func featureDetection() {
        let plain = MarkdownRenderer().render("Just text.").features
        #expect(plain == .init())
        let rich = MarkdownRenderer().render("```swift\nlet a = 1\n```\n\n```mermaid\ngraph TD; A-->B\n```\n\n$x^2$\n").features
        #expect(rich.highlighting && rich.mermaid && rich.math)
    }

    @Test func codeBlockLanguages() {
        let html = MarkdownRenderer().render("```Swift\nlet a = 1\n```\n\n```nope\nx\n```\n").html
        #expect(html.contains("<div class=\"highlight highlight-source-swift\"><pre class=\"notranslate\">let a = 1</pre></div>"))
        #expect(html.contains("<pre lang=\"nope\" class=\"notranslate\"><code class=\"notranslate\">x\n</code></pre>"))
    }

    @Test func frontMatterRendersAsTable() {
        let doc = MarkdownRenderer().render("---\ntitle: Hi\ntags: [a, b]\n---\n# Body\n")
        #expect(doc.html.hasPrefix("<table class=\"front-matter\"><thead><tr><th>title</th><th>tags</th></tr></thead>"))
        #expect(doc.html.contains("<td><div><table><tbody><tr><td><div>a</div></td><td><div>b</div></td></tr></tbody></table></div></td>"))
        #expect(doc.title == "Body")
        let hidden = MarkdownRenderer(options: .init(showFrontMatter: false)).render("---\ntitle: Hi\n---\n# Body\n")
        #expect(!hidden.html.contains("<table"))
    }

    @Test func largeDocumentPerformance() {
        let readme = (try? String(contentsOf: FixtureCorpus.root.appending(path: "readmes/mermaid-js-mermaid.md"), encoding: .utf8)) ?? ""
        let big = String(repeating: readme + "\n\n", count: 40) // ~1 MB
        let clock = ContinuousClock()
        let elapsed = clock.measure { _ = MarkdownRenderer().render(big) }
        #expect(elapsed < .seconds(3), "1 MB render took \(elapsed)")
    }
}

@Suite struct TextDecodingTests {
    static func fixture(_ name: String) -> Data {
        (try? Data(contentsOf: FixtureCorpus.root.appending(path: "encoding").appending(path: name))) ?? Data()
    }

    @Test func detectsEncodings() throws {
        #expect(TextDecoding.detect(Self.fixture("utf8-bom.md"))?.encoding == .utf8(bom: true))
        #expect(TextDecoding.detect(Self.fixture("utf16le-bom.md"))?.encoding == .utf16LittleEndian(bom: true))
        #expect(TextDecoding.detect(Self.fixture("utf16be-bom.md"))?.encoding == .utf16BigEndian(bom: true))
        #expect(TextDecoding.detect(Self.fixture("latin1.md"))?.encoding == .windowsLatin1)
        #expect(TextDecoding.decode(Self.fixture("latin1.md"))?.contains("Café") == true)
        #expect(TextDecoding.decode(Self.fixture("utf16le-bom.md"))?.contains("日本語") == true)
    }

    @Test func detectsBOMlessUTF16() {
        let data = "# Heading\n\nText".data(using: .utf16LittleEndian)!
        #expect(TextDecoding.detect(data)?.encoding == .utf16LittleEndian(bom: false))
    }

    @Test func rejectsBinary() {
        var bytes = [UInt8](repeating: 0x41, count: 100)
        bytes[10] = 0
        bytes[50] = 0xFF
        bytes[51] = 0x00
        #expect(TextDecoding.decode(Data(bytes)) == nil)
        let png = Data([0x89, 0x50, 0x4E, 0x47, 0x0D, 0x0A, 0x1A, 0x0A, 0x00, 0x00, 0x00, 0x0D, 0x49, 0x48, 0x44, 0x52])
        #expect(TextDecoding.decode(png) == nil)
    }
}

@Suite struct HTMLParserTests {
    static func roundTrip(_ html: String) -> String { HTMLSerializer.serialize(HTMLParser.parseFragment(html)) }

    @Test func treeConstruction() {
        #expect(Self.roundTrip("<p>a<b>b<i>c</b>d</i>e</p>") == "<p>a<b>b<i>c</i></b><i>d</i>e</p>")
        #expect(Self.roundTrip("<table><tr><td>1</td></tr><td>2</td></table>") == "<table><tbody><tr><td>1</td></tr><tr><td>2</td></tr></tbody></table>")
        #expect(Self.roundTrip("<ul><li>a<li>b</ul><p>x<div>y</div>") == "<ul><li>a</li><li>b</li></ul><p>x</p><div>y</div>")
        #expect(Self.roundTrip("<dl><dt>t<dd>d</dl>") == "<dl><dt>t</dt><dd>d</dd></dl>")
        #expect(Self.roundTrip("<div>x<table>stray<tr><td>c</td></tr></table></div>") == "<div>xstray<table><tbody><tr><td>c</td></tr></tbody></table></div>")
        #expect(Self.roundTrip("<b>1<p>2</b>3</p>") == "<b>1</b><p><b>2</b>3</p>")
    }

    @Test func entitiesAndEscaping() {
        #expect(Self.roundTrip("&copy; &amp; &lt; &#169; &#x1F600; &bogus; &#0;") == "© &amp; &lt; © 😀 &amp;bogus; \u{FFFD}")
        #expect(Self.roundTrip("<p title='a \"q\" <b> &amp;'>x</p>") == "<p title=\"a &quot;q&quot; &lt;b&gt; &amp;\">x</p>")
    }

    @Test func dropsCommentsAndUnterminatedTags() {
        #expect(Self.roundTrip("a<!-- c -->b<!---->c<!DOCTYPE html>d") == "abcd")
        #expect(Self.roundTrip("x<div id=\"foo\"\n*hi*") == "x")
        #expect(Self.roundTrip("foo <![CDATA[>&<]]>") == "foo &amp;&lt;]]&gt;")
    }
}
