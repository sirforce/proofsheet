import Foundation
import Testing
@testable import MarkdownRenderKit

@Suite struct BacklinksTests {
    let documents: [(path: String, source: String)] = [
        ("README.md", "# Home\n\n- [Guide](docs/guide.md)\n- [Setup](docs/guide.md#set-up)\n- [Web](https://example.com/docs/guide.md)\n"),
        ("docs/api.md", "See the [guide](./guide.md) and [itself](api.md).\n"),
        ("docs/guide.md", "# Guide\n\n## Set up\n\nBack to [top](#guide) and [home](../README.md).\n"),
        ("notes.md", "Ref: [guide](/docs/guide.md?x=1) and [missing](docs/gone.md).\n"),
    ]

    @Test func findsEveryFileLinkingToTheTargetWithLinesAndHeadings() {
        let links = Backlinks.find(to: "docs/guide.md", in: documents, headings: [("guide", "Guide"), ("set-up", "Set up")])
        #expect(links.map(\.path) == ["README.md", "README.md", "docs/api.md", "notes.md"])
        #expect(links.map(\.line) == [3, 4, 1, 1])
        #expect(links[0].lineText == "- [Guide](docs/guide.md)" && links[0].heading == nil)
        #expect(links[1].heading == "Set up")
        #expect(!links.contains { $0.path == "docs/guide.md" }, "a file's links to its own headings aren't backlinks")
    }

    @Test func nothingLinksHere() {
        #expect(Backlinks.find(to: "docs/other.md", in: documents).isEmpty)
        #expect(Backlinks.find(to: "README.md", in: documents).map(\.path) == ["docs/guide.md"])
    }
}
