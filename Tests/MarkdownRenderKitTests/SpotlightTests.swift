import CoreSpotlight
import Foundation
import Testing
@testable import MarkdownRenderKit

/// Spotlight metadata (spec §19.13).
@Suite struct SpotlightTests {
    static let source = """
    ---
    title: "Atlas Guide"
    tags: [maps, api]
    author: Ada Example
    description: How Atlas works.
    ---

    # Getting started

    Some **bold** text and a [link](https://example.com).

    ## Install

    ```sh
    brew install atlas
    ```

    """

    @Test func metadataFromFrontMatterAndHeadings() {
        let metadata = MarkdownMetadata.extract(from: Self.source)
        #expect(metadata.title == "Atlas Guide")
        #expect(metadata.headings == ["Getting started", "Install"])
        #expect(metadata.keywords == ["maps", "api"])
        #expect(metadata.authors == ["Ada Example"])
        #expect(metadata.description == "How Atlas works.")
        #expect(metadata.text.contains("Some bold text and a link."))
        #expect(!metadata.text.contains("**") && !metadata.text.contains("https://"), "text without markup or URLs")
        #expect(metadata.words > 5)
        // The same from a document the folder index prepared.
        let fromDocument = MarkdownMetadata.extract(from: SearchDocument(path: "guide.md", source: Self.source))
        #expect(fromDocument == metadata)
    }

    @Test func titleFallsBackToTheFirstHeading() {
        #expect(MarkdownMetadata.extract(from: "Intro\n\n# Real Title\n\n## Next\n").title == "Real Title")
        #expect(MarkdownMetadata.extract(from: "no headings").title == nil)
        #expect(MarkdownMetadata.extract(from: "---\nkeywords: a, b\nauthors: [X, Y]\n---\ntext\n").keywords == ["a", "b"])
    }

    @Test func itemCarriesTheMetadata() {
        let url = URL(fileURLWithPath: "/tmp/docs/guide.md")
        let item = SpotlightItems.item(for: url, metadata: MarkdownMetadata.extract(from: Self.source), domain: SpotlightItems.domain(for: URL(fileURLWithPath: "/tmp/docs")))
        #expect(item.uniqueIdentifier == "/tmp/docs/guide.md")
        #expect(item.domainIdentifier == "folder:/tmp/docs")
        #expect(item.attributeSet.title == "Atlas Guide")
        #expect(item.attributeSet.keywords == ["maps", "api"])
        #expect(item.attributeSet.authorNames == ["Ada Example"])
        #expect(item.attributeSet.headline == "Getting started · Install")
        #expect(item.attributeSet.contentURL == url)
        #expect(item.attributeSet.textContent?.contains("brew install atlas") == true)
    }

    /// Spec §19.13: at most 20 ms for a typical README (front matter and headings; no rendering).
    @Test func typicalReadmeIsFast() throws {
        let readme = try String(contentsOf: FixtureCorpus.root.appending(path: "showcase/README.md"), encoding: .utf8)
        let clock = ContinuousClock()
        var best = Duration.seconds(1)
        for _ in 0..<5 { best = min(best, clock.measure { _ = MarkdownMetadata.extract(from: readme) }) }
        print("PERF spotlight metadata, showcase README: \(best)")
        #if DEBUG
        let budget = Duration.milliseconds(100) // unoptimized build
        #else
        let budget = Duration.milliseconds(20)
        #endif
        #expect(best < budget, "\(best)")
    }
}
