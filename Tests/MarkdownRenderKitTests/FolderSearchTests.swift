import Foundation
import Testing
@testable import MarkdownRenderKit

/// Find and Replace in Folder (spec §19.1.2, §19.18).
@Suite struct FolderSearchTests {
    @Test func renderedTextDropsMarkupAndKeepsSourceLines() {
        let source = """
            ---
            title: Secret Front
            ---
            # Install *now*

            Read the [guide](https://example.com/guide-url) or
            run `make` here.
            ![alt words](pic.png)

            | Name | Value |
            | --- | --- |
            | alpha | **beta** |

            ```swift
            let fenced = 1
            ```
            <div align="center"><b>Raw</b> html</div>
            """
        let lines = RenderedText.lines(of: source)
        #expect(lines.contains(.init(sourceLine: 4, text: "Install now", headingLevel: 1)))
        #expect(lines.contains(.init(sourceLine: 6, text: "Read the guide or")))
        #expect(lines.contains(.init(sourceLine: 7, text: "run make here.")))
        #expect(lines.contains(.init(sourceLine: 12, text: "alpha\tbeta")))
        #expect(lines.contains(.init(sourceLine: 15, text: "let fenced = 1", isCode: true)))
        #expect(lines.contains(.init(sourceLine: 17, text: "Raw html")))
        let all = lines.map(\.text).joined(separator: "\n")
        #expect(!all.contains("guide-url"), "link URLs aren't shown")
        #expect(!all.contains("alt words"), "image alt text isn't shown")
        #expect(!all.contains("Secret Front"), "front matter isn't part of the rendered text")
        #expect(!all.contains("**") && !all.contains("`"))
    }

    @Test func searchFindsMatchesInEitherScopeWithLines() throws {
        let documents = [
            SearchDocument(path: "a.md", source: "# Title\n\nSee [the docs](docs.md) for docs.\r\nLast docs line"),
            SearchDocument(path: "b.md", source: "nothing here\n"),
            SearchDocument(path: "c.md", source: "Docs everywhere: DOCS\n"),
        ]
        let rendered = try FolderSearch.search(documents, query: FolderQuery(text: "docs"))
        #expect(rendered.map(\.path) == ["a.md", "c.md"])
        #expect(rendered[0].matches.map(\.line) == [3, 3, 4], "link text counts; the URL doesn't")
        let source = try FolderSearch.search(documents, query: FolderQuery(text: "docs", scope: .source))
        #expect(source[0].matches.count == 4, "the URL counts in the source")
        #expect(source[0].matches[3].line == 4, "CRLF line endings count as one line")
        let first = source[0].matches[0]
        #expect((first.context as NSString).substring(with: first.highlight).lowercased() == "docs")
        #expect(first.sourceRange == NSRange(location: 18, length: 4))

        let caseSensitive = try FolderSearch.search(documents, query: FolderQuery(text: "DOCS", ignoresCase: false))
        #expect(caseSensitive.map(\.path) == ["c.md"] && caseSensitive[0].matches.count == 1)
        let whole = try FolderSearch.search([SearchDocument(path: "w.md", source: "doc docs document\n")], query: FolderQuery(text: "doc", mode: .wholeWord))
        #expect(whole[0].matches.count == 1)
        let starts = try FolderSearch.search([SearchDocument(path: "s.md", source: "doc docs redoc\n")], query: FolderQuery(text: "doc", mode: .startsWith))
        #expect(starts[0].matches.count == 2)
        let regex = try FolderSearch.search(documents, query: FolderQuery(text: "Do\\w+", isRegularExpression: true))
        #expect(regex.map(\.path) == ["a.md", "c.md"])
        #expect(throws: FolderQuery.InvalidPattern.self) { try FolderSearch.search(documents, query: FolderQuery(text: "(", isRegularExpression: true)) }
    }

    @Test func longLinesAreShortenedAroundTheMatch() throws {
        let long = String(repeating: "word ", count: 80) + "needle" + String(repeating: " tail", count: 80)
        let result = try FolderSearch.search([SearchDocument(path: "l.md", source: long)], query: FolderQuery(text: "needle", scope: .source))
        let match = result[0].matches[0]
        #expect(match.context.hasPrefix("…") && match.context.hasSuffix("…"))
        #expect((match.context as NSString).substring(with: match.highlight) == "needle")
        #expect(match.context.count < 220)
    }

    @Test func replaceChangesOnlyTheMatchedCharacters() throws {
        let text = "Colour one.\r\ncolour two  \n\tcolours\n"
        let documents = [SearchDocument(path: "a.md", source: text)]
        let plan = try FolderReplace.plan(documents, query: FolderQuery(text: "colou?r", ignoresCase: true, isRegularExpression: true, scope: .source), template: "color")
        let changes = try #require(plan["a.md"])
        #expect(changes.count == 3)
        #expect(changes[0].before == "Colour one." && changes[0].after == "color one.")
        #expect(FolderReplace.apply(changes, to: text) == "color one.\r\ncolor two  \n\tcolors\n", "line endings, trailing spaces and tabs stay")
        // Only the chosen changes are applied.
        #expect(FolderReplace.apply([changes[1]], to: text) == "Colour one.\r\ncolor two  \n\tcolours\n")
        // Regex templates.
        let swap = try FolderReplace.plan([SearchDocument(path: "b.md", source: "a=1, b=2")],
                                          query: FolderQuery(text: "(\\w)=(\\d)", isRegularExpression: true, scope: .source), template: "$2=$1")
        #expect(FolderReplace.apply(swap["b.md"]!, to: "a=1, b=2") == "1=a, 2=b")
    }

    @Test func indexReadsFilesAndRefreshesOnlyChangedOnes() async throws {
        let root = FileManager.default.temporaryDirectory.appending(path: "index-\(UUID().uuidString)", directoryHint: .isDirectory)
        defer { try? FileManager.default.removeItem(at: root) }
        try FileManager.default.createDirectory(at: root.appending(path: "docs"), withIntermediateDirectories: true)
        try Data("# One\nalpha\n".utf8).write(to: root.appending(path: "one.md"))
        try Data("# Two\nbeta\n".utf8).write(to: root.appending(path: "docs/two.md"))
        let index = FolderIndex(root: root)
        await index.update(paths: ["one.md", "docs/two.md", "missing.md"])
        #expect(await index.documents().map(\.path) == ["one.md", "docs/two.md"])
        try Data("# One\ngamma changed\n".utf8).write(to: root.appending(path: "one.md"))
        await index.update(paths: ["one.md", "docs/two.md"])
        #expect(await index.documents().map(\.path) == ["one.md", "docs/two.md"], "unchanged files stay, in tree order")
        let results = try FolderSearch.search(await index.documents(), query: FolderQuery(text: "gamma"))
        #expect(results.map(\.path) == ["one.md"])
    }

    /// First results for 2,000 files totaling 20 MB within 200 ms (spec §19.1.2).
    @Test func searchMeetsTheBudget() throws {
        var paragraph = ""
        while paragraph.utf8.count < 10_000 {
            paragraph += "Some *prose* with a [link](https://example.com) and `code` in it, line \(paragraph.count).\n\n"
        }
        let documents = (0..<2000).map { SearchDocument(path: "f\($0).md", source: "# File \($0)\n\n" + paragraph + ($0 % 100 == 0 ? "needle\n" : "")) }
        for scope in FolderQuery.Scope.allCases {
            var best = Duration.seconds(60)
            var found = 0
            for _ in 0..<3 {
                let start = ContinuousClock.now
                found = try FolderSearch.search(documents, query: FolderQuery(text: "needle", scope: scope)).count
                best = min(best, ContinuousClock.now - start)
            }
            #expect(found == 20)
            print("PERF find in folder (\(scope)), 2,000 files / 20 MB: \(best)")
            #expect(best < .milliseconds(200), "\(scope) search took \(best)")
        }
    }

    @Test func includeAndExcludePatterns() {
        let paths = ["README.md", "docs/guide.md", "docs/api/index.md", "notes/2026/plan.md", "drafts/wip.draft.md"]
        func kept(_ include: String, _ exclude: String = "") -> [String] {
            let filter = PathFilter(include: include, exclude: exclude)
            return paths.filter(filter.matches)
        }
        #expect(kept("") == paths)
        #expect(kept("docs/**") == ["docs/guide.md", "docs/api/index.md"])
        #expect(kept("docs/") == ["docs/guide.md", "docs/api/index.md"])
        #expect(kept("docs/*.md") == ["docs/guide.md"], "* stays within a folder")
        #expect(kept("api") == ["docs/api/index.md"], "a folder name anywhere")
        #expect(kept("*.draft.md") == ["drafts/wip.draft.md"])
        #expect(kept("docs/, notes/") == ["docs/guide.md", "docs/api/index.md", "notes/2026/plan.md"])
        #expect(kept("", "*.draft.md, notes") == ["README.md", "docs/guide.md", "docs/api/index.md"])
        #expect(kept("docs/**", "api/") == ["docs/guide.md", "docs/api/index.md"], "api/ is anchored: only a root folder named api; but…")
        #expect(kept("docs/**", "api") == ["docs/guide.md"], "…a name excludes the folder anywhere")
    }
}
