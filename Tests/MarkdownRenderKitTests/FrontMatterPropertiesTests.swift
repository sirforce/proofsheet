import Foundation
import Testing
@testable import MarkdownRenderKit

/// Front matter properties (spec §19.6, §19.18): each quoting and list style.
@Suite struct FrontMatterPropertiesTests {
    let doc = """
        ---
        title: Plain title # a comment
        subtitle: "Double \\"quoted\\""
        author: 'O''Brien'
        draft: false
        date: 2026-11-30
        tags: [swift, "mac os", markdown]
        aliases:
          - one
          - 'two'
        nested:
          key: value
        summary: |
          line one
          line two
        anchor: &a value
        ---
        # Body
        """

    func apply(_ edit: TextSearch.Edit?, _ text: String) -> String? {
        edit.map { (text as NSString).replacingCharacters(in: $0.range, with: $0.replacement) }
    }

    func property(_ key: String, in matter: FrontMatterProperties) throws -> FrontMatterProperties.Property {
        try #require(matter.properties.first { $0.key == key }, "\(key)")
    }

    @Test func readsScalarsListsAndReadOnlyValues() throws {
        let matter = try #require(FrontMatterProperties.read(doc))
        #expect(matter.properties.map(\.key) == ["title", "subtitle", "author", "draft", "date", "tags", "aliases", "nested", "summary", "anchor"])
        guard case .scalar(let title) = try property("title", in: matter).value else { Issue.record("title"); return }
        #expect(title.value == "Plain title" && title.quoting == .plain, "the comment isn't part of the value")
        guard case .scalar(let subtitle) = try property("subtitle", in: matter).value else { Issue.record("subtitle"); return }
        #expect(subtitle.value == "Double \"quoted\"" && subtitle.quoting == .double)
        guard case .scalar(let author) = try property("author", in: matter).value else { Issue.record("author"); return }
        #expect(author.value == "O'Brien" && author.quoting == .single)
        guard case .flowList(let tags, _) = try property("tags", in: matter).value else { Issue.record("tags"); return }
        #expect(tags.map(\.value) == ["swift", "mac os", "markdown"])
        guard case .blockList(let aliases, _, let indent) = try property("aliases", in: matter).value else { Issue.record("aliases"); return }
        #expect(aliases.map(\.value) == ["one", "two"] && indent == "  ")
        for key in ["nested", "summary", "anchor"] {
            guard case .readOnly = try property(key, in: matter).value else { Issue.record("\(key) should be read-only"); continue }
        }
        #expect(try property("tags", in: matter).line == 7)
        #expect(FrontMatterProperties.read("# No front matter\n") == nil)
    }

    @Test func editsChangeOnlyTheValueAndKeepItsStyle() throws {
        let matter = try #require(FrontMatterProperties.read(doc))
        let title = try #require(apply(matter.setScalar(try property("title", in: matter), to: "New: title"), doc))
        #expect(title.contains("title: \"New: title\" # a comment\n"), "quoted only because it needs it; the comment stays")
        let plain = try #require(apply(matter.setScalar(try property("title", in: matter), to: "Simple"), doc))
        #expect(plain.contains("title: Simple # a comment\n"))
        let subtitle = try #require(apply(matter.setScalar(try property("subtitle", in: matter), to: "Say \"hi\""), doc))
        #expect(subtitle.contains("subtitle: \"Say \\\"hi\\\"\"\n"))
        let author = try #require(apply(matter.setScalar(try property("author", in: matter), to: "D'Arcy"), doc))
        #expect(author.contains("author: 'D''Arcy'\n"))
        let tags = try #require(apply(matter.setList(try property("tags", in: matter), to: ["swift", "mac os", "new, tag"]), doc))
        #expect(tags.contains("tags: [swift, \"mac os\", \"new, tag\"]\n"))
        let aliases = try #require(apply(matter.setList(try property("aliases", in: matter), to: ["one", "two", "three"]), doc))
        #expect(aliases.contains("aliases:\n  - one\n  - 'two'\n  - three\nnested:"))
        let added = try #require(apply(matter.add(key: "lang", value: "en"), doc))
        #expect(added.contains("anchor: &a value\nlang: en\n---\n"))
        // Everything else is byte for byte the same.
        #expect(plain.replacingOccurrences(of: "title: Simple # a comment", with: "title: Plain title # a comment") == doc)
    }

    @Test func keepsCRLFAndReadsTOMLReadOnly() throws {
        let crlf = "---\r\ntitle: A\r\ntags:\r\n- x\r\n---\r\nBody"
        let matter = try #require(FrontMatterProperties.read(crlf))
        #expect(apply(matter.setList(try property("tags", in: matter), to: ["x", "y"]), crlf) == "---\r\ntitle: A\r\ntags:\r\n- x\r\n- y\r\n---\r\nBody")
        #expect(apply(matter.add(key: "lang", value: "en"), crlf) == "---\r\ntitle: A\r\ntags:\r\n- x\r\nlang: en\r\n---\r\nBody")
        let toml = try #require(FrontMatterProperties.read("+++\ntitle = \"Hugo\"\n+++\n"))
        #expect(toml.format == .toml)
        guard case .readOnly(let value) = try property("title", in: toml).value else { Issue.record("toml"); return }
        #expect(value == "\"Hugo\"")
        #expect(toml.add(key: "x", value: "y") == nil, "TOML is read-only in 1.2")
    }
}
