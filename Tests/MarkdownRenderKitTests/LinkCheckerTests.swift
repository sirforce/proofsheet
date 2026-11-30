import Foundation
import Testing
@testable import MarkdownRenderKit

/// Link checking (spec §19.2, §19.18): every row of the spec's table on a generated folder.
@Suite struct LinkCheckerTests {
    let readme = """
        # Project

        [Setup](docs/Setup.md) and [Guide](docs/guide.md#install) and [Guide typo](docs/guide.md#instal).
        [Gone](docs/gone.md) and [Moved](notes.md).
        ![Logo](img/logo.png) ![Missing](img/nope.png)
        <img src="img/LOGO.png" alt="x">
        [Same](#project) and [Same typo](#projekt) and [Line](docs/guide.md#L10-L12).
        [Web](https://example.com/page) [Mail](mailto:a@example.com) [Root](/docs/guide.md) [Up](../../outside-root.md)
        `[Code](missing-in-code.md)` and [Ref][known] and [Broken][nope]

        ```
        [Fenced](missing-in-fence.md)
        ```

        [known]: docs/guide.md
        [unused]: docs/guide.md
        """

    func makeFolder() throws -> URL {
        let root = FileManager.default.temporaryDirectory.appending(path: "links-\(UUID().uuidString)/inner", directoryHint: .isDirectory)
        for (path, text) in [("README.md", readme), ("docs/setup.md", "# Setup\n"), ("docs/guide.md", "# Guide\n\n## Install\n"),
                             ("archive/notes.md", "# Notes\n"), ("img/logo.png", "png")] {
            let url = root.appending(path: path)
            try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
            try Data(text.utf8).write(to: url)
        }
        return root
    }

    @Test func reportsEachKindOfProblemWithFixes() throws {
        let root = try makeFolder()
        defer { try? FileManager.default.removeItem(at: root.deletingLastPathComponent()) }
        let result = LinkChecker(root: root).check(path: "README.md", source: readme)
        let byDestination = Dictionary(result.problems.map { ($0.destination, $0) }, uniquingKeysWith: { first, _ in first })

        #expect(byDestination["docs/Setup.md"]?.kind == .caseMismatch(actual: "setup.md"))
        #expect(byDestination["docs/Setup.md"]?.severity == .warning)
        #expect(byDestination["docs/Setup.md"]?.fix == "docs/setup.md")
        #expect(byDestination["img/LOGO.png"]?.kind == .caseMismatch(actual: "logo.png"), "raw HTML images are checked")
        #expect(byDestination["docs/guide.md#instal"]?.kind == .missingAnchor)
        #expect(byDestination["docs/guide.md#instal"]?.fix == "docs/guide.md#install")
        #expect(byDestination["docs/gone.md"]?.kind == .missingFile)
        #expect(byDestination["docs/gone.md"]?.fix == nil)
        #expect(byDestination["notes.md"]?.kind == .missingFile)
        #expect(byDestination["notes.md"]?.fix == "archive/notes.md", "a file moved within the folder")
        #expect(byDestination["img/nope.png"]?.kind == .missingImage)
        #expect(byDestination["#projekt"]?.kind == .missingAnchor)
        #expect(byDestination["#projekt"]?.fix == "#project")
        #expect(byDestination["nope"]?.kind == .undefinedReference)
        #expect(byDestination["unused"]?.kind == .unusedDefinition)
        #expect(byDestination["unused"]?.severity == .note)
        #expect(byDestination["../../outside-root.md"]?.kind == .notChecked)

        // Working links aren't reported; code never counts.
        for fine in ["docs/guide.md#install", "#project", "docs/guide.md#L10-L12", "/docs/guide.md", "img/logo.png", "known",
                     "mailto:a@example.com", "missing-in-code.md", "missing-in-fence.md"] {
            #expect(byDestination[fine] == nil, "\(fine) shouldn't be reported")
        }
        #expect(result.problems.count == 10, "\(result.problems.map(\.destination))")
        #expect(result.webLinks.map(\.url) == ["https://example.com/page"])
    }

    @Test func problemsPointAtTheDestinationInTheSource() throws {
        let root = try makeFolder()
        defer { try? FileManager.default.removeItem(at: root.deletingLastPathComponent()) }
        let result = LinkChecker(root: root).check(path: "README.md", source: readme)
        let ns = readme as NSString
        for problem in result.problems where problem.kind != .notChecked {
            let range = try #require(problem.range, "\(problem.destination) has a range")
            let text = ns.substring(with: range)
            switch problem.kind {
            case .undefinedReference, .unusedDefinition: #expect(text == problem.destination)
            default: #expect(text == problem.destination, "range covers the destination as written")
            }
            #expect(problem.line == ns.substring(to: range.location).filter { $0 == "\n" }.count + 1, "line of \(problem.destination)")
        }
    }

    @Test func listsImagesNoDocumentUses() throws {
        let root = try makeFolder()
        defer { try? FileManager.default.removeItem(at: root.deletingLastPathComponent()) }
        for name in ["img/unused.png", "img/Other.JPG", "node_modules/pkg/logo.png", ".hidden/x.png"] {
            let url = root.appending(path: name)
            try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
            try Data("x".utf8).write(to: url)
        }
        let unused = LinkChecker(root: root).unusedImages(in: [("README.md", readme)])
        #expect(unused.map(\.path) == ["img/Other.JPG", "img/unused.png"], "logo.png is used; dependencies and hidden folders are skipped")
        #expect(unused.allSatisfy { $0.kind == .unusedImage && $0.severity == .note })
    }

    @Test func anchorsMatchTheRenderer() {
        let source = "# Hello World\n## Hello World\n### Café & *Crème*\n<a name=\"Custom\"></a>\n\nText[^1]\n\n[^1]: Note\n"
        let anchors = Anchors.collect(in: source)
        let headings = Set(MarkdownRenderer().render(source).headings.map(\.anchor))
        #expect(headings.isSubset(of: anchors))
        #expect(anchors.isSuperset(of: ["hello-world", "hello-world-1", "café--crème", "custom"]))
    }

    @Test func normalizesAndRelatesPaths() {
        #expect(LinkChecker.normalize("docs/./a/../b.md") == "docs/b.md")
        #expect(LinkChecker.normalize("../x.md") == nil)
        #expect(LinkChecker.relativePath(from: "docs/api", to: "archive/notes.md") == "../../archive/notes.md")
        #expect(LinkChecker.relativePath(from: "", to: "my notes/a b.md") == "my%20notes/a%20b.md")
        #expect(LinkChecker.isLineAnchor("L10") && LinkChecker.isLineAnchor("L1C2-L3C4") && !LinkChecker.isLineAnchor("Lx"))
    }

    /// A 2,000-file folder is checked within 2 seconds (spec §19.2).
    @Test func checksAFolderWithinTheBudget() throws {
        let root = FileManager.default.temporaryDirectory.appending(path: "links-big-\(UUID().uuidString)", directoryHint: .isDirectory)
        defer { try? FileManager.default.removeItem(at: root) }
        var collected: [(String, String)] = []
        for folder in 0..<20 {
            let directory = root.appending(path: "section-\(folder)")
            try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
            for file in 0..<100 {
                var text = "# Page \(file)\n\n## Details\n\n"
                for link in 0..<10 { text += "See [page \(link)](page-\((file + link) % 100).md#details) and [web](https://example.com/\(link)).\n" }
                try Data(text.utf8).write(to: directory.appending(path: "page-\(file).md"))
                collected.append(("section-\(folder)/page-\(file).md", text))
            }
        }
        let sources = collected
        let checker = LinkChecker(root: root)
        let start = ContinuousClock.now
        let problems = UnsafeCount()
        DispatchQueue.concurrentPerform(iterations: sources.count) { index in
            problems.add(checker.check(path: sources[index].0, source: sources[index].1).problems.count)
        }
        let elapsed = ContinuousClock.now - start
        #expect(problems.value == 0)
        print("PERF link check, 2,000 files / 20,000 links: \(elapsed)")
        #expect(elapsed < .seconds(2), "checked in \(elapsed)")
    }

    final class UnsafeCount: @unchecked Sendable {
        private let lock = NSLock()
        private var count = 0
        func add(_ n: Int) { lock.withLock { count += n } }
        var value: Int { lock.withLock { count } }
    }
}
