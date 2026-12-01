import Foundation
import Testing
@testable import MarkdownRenderKit

/// Rename and move with link updates (spec §21.2): only link destinations change.
@Suite struct LinkUpdaterTests {
    func apply(_ documents: [(path: String, source: String)], _ moves: [LinkUpdater.Move]) -> [String: String] {
        let updates = LinkUpdater.plan(documents: documents, moves: moves)
        var result: [String: String] = [:]
        for document in documents {
            let mine = updates.filter { $0.path == document.path }
            result[LinkUpdater.mapped(document.path, moves)] = LinkUpdater.apply(mine, to: document.source)
        }
        return result
    }

    @Test func renamingAFileUpdatesLinksToItEverywhere() {
        let readme = "# Docs\n\nSee [the guide](docs/guide.md#install), ![shot](docs/img/a.png) and [api](docs/api.md).\r\n\n[ref]: docs/guide.md \"Guide\"\nUse [ref] too.\n"
        let api = "Back to [guide](guide.md) or [top](../README.md).\n"
        let result = apply([("README.md", readme), ("docs/api.md", api)], [.init(from: "docs/guide.md", to: "docs/getting-started.md")])
        #expect(result["README.md"] == readme.replacingOccurrences(of: "docs/guide.md", with: "docs/getting-started.md"), "inline and reference links; CRLF and the rest untouched")
        #expect(result["docs/api.md"] == "Back to [guide](getting-started.md) or [top](../README.md).\n")
    }

    @Test func movingAFileFixesLinksInsideIt() {
        let guide = "Read [the API](api.md), [home](../README.md#top) and ![x](img/a.png).\n"
        let readme = "[Guide](docs/guide.md)\n"
        let result = apply([("docs/guide.md", guide), ("README.md", readme), ("docs/api.md", "x\n")], [.init(from: "docs/guide.md", to: "guide.md")])
        #expect(result["guide.md"] == "Read [the API](docs/api.md), [home](README.md#top) and ![x](docs/img/a.png).\n")
        #expect(result["README.md"] == "[Guide](guide.md)\n")
        #expect(result["docs/api.md"] == "x\n")
    }

    @Test func movingAFolderMovesEverythingInside() {
        let readme = "[A](docs/a.md), [B](docs/sub/b.md), [dir](docs/), [other](other.md)\n"
        let inside = "[up](../other.md) [sibling](sub/b.md)\n"
        let result = apply([("README.md", readme), ("docs/a.md", inside)], [.init(from: "docs", to: "manual/docs")])
        #expect(result["README.md"] == "[A](manual/docs/a.md), [B](manual/docs/sub/b.md), [dir](manual/docs/), [other](other.md)\n", "\(result["README.md"] ?? "")")
        #expect(result["manual/docs/a.md"] == "[up](../../other.md) [sibling](sub/b.md)\n", "links within the folder stay the same")
    }

    @Test func namesKeepTheirWrittenStyle() {
        let source = "[a](My%20Notes.md) [b](<My Notes.md>) [c](./café.md) [web](https://example.com/My%20Notes.md) [mail](mailto:x@y) [self](#top)\n"
        let result = apply([("index.md", source)], [.init(from: "My Notes.md", to: "Notes 2.md"), .init(from: "café.md", to: "thé.md")])
        #expect(result["index.md"] == "[a](Notes%202.md) [b](<Notes%202.md>) [c](./thé.md) [web](https://example.com/My%20Notes.md) [mail](mailto:x@y) [self](#top)\n")
    }

    @Test func nothingToDoLeavesNoUpdates() {
        #expect(LinkUpdater.plan(documents: [("a.md", "[x](b.md) `[y](c.md)`\n```\n[z](c.md)\n```\n")], moves: [.init(from: "c.md", to: "d.md")]).isEmpty, "code isn't a link")
        #expect(LinkUpdater.mapped("docs/a.md", [.init(from: "doc", to: "x")]) == "docs/a.md", "a prefix of a name isn't a folder")
    }

    @Test func redirectingLinksLeavesEveryFileWhereItIs() {
        let old = "Old notes with [a link](other.md).\n"
        let readme = "[Old](docs/old.md#part) and [web](https://x.test/docs/old.md).\n"
        let documents: [(path: String, source: String)] = [("docs/old.md", old), ("README.md", readme), ("docs/b.md", "[o](old.md?x=1)\n")]
        let updates = LinkUpdater.plan(documents: documents, moves: [.init(from: "docs/old.md", to: "guides/new.md")], filesMove: false)
        #expect(updates.allSatisfy { $0.path == $0.newPath })
        #expect(!updates.contains { $0.path == "docs/old.md" }, "links inside the old file stay as they are")
        #expect(LinkUpdater.apply(updates.filter { $0.path == "README.md" }, to: readme) == "[Old](guides/new.md#part) and [web](https://x.test/docs/old.md).\n")
        #expect(LinkUpdater.apply(updates.filter { $0.path == "docs/b.md" }, to: "[o](old.md?x=1)\n") == "[o](../guides/new.md?x=1)\n")
    }
}
