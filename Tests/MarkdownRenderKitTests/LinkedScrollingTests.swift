import AppKit
import Foundation
import Testing
@testable import MarkdownRenderKit

/// Edit mode's linked scrolling (spec §18.4): source lines of top-level blocks.
@MainActor
@Suite(.serialized) struct LinkedScrollingTests {
    @Test func blockLinesFollowTheSource() {
        let markdown = "# Title\n\nPara one\ncontinues\n\n- a\n- b\n\n```swift\nlet x = 1\n```\n\n| a | b |\n|---|---|\n| 1 | 2 |\n\n> quote\n"
        let document = MarkdownRenderer().render(markdown)
        #expect(document.blockLines == [1, 3, 6, 9, 13, 17], "\(document.blockLines)")
    }

    @Test func frontMatterShiftsLinesAndHasNoLine() {
        let document = MarkdownRenderer().render("---\ntitle: x\n---\n# Heading\n\ntext\n")
        #expect(document.blockLines == [-1, 4, 6], "\(document.blockLines)")
    }

    @Test func linesAreAscending() throws {
        for name in ["readmes/BurntSushi-ripgrep.md", "features/alerts.md", "features/footnotes.md", "showcase/README.md"] {
            let text = try String(contentsOf: FixtureCorpus.root.appending(path: name), encoding: .utf8)
            let lines = MarkdownRenderer().render(text).blockLines.filter { $0 > 0 }
            #expect(lines == lines.sorted(), "\(name)")
        }
    }

    /// The page's top-level blocks must match the map one to one, for every kind of document.
    @Test func mapMatchesRenderedBlocksAndScrollingRoundTrips() async throws {
        let size = CGSize(width: 800, height: 600)
        let window = NSWindow(contentRect: CGRect(origin: .zero, size: size), styleMask: [.borderless], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        let renderer = WebRenderer(configuration: .init(readableRoots: [FixtureCorpus.root]), frame: CGRect(origin: .zero, size: size))
        window.contentView = renderer.webView
        defer { renderer.tearDown(); window.close() }
        let names = (try FileManager.default.contentsOfDirectory(atPath: FixtureCorpus.root.appending(path: "features").path))
            .filter { $0.hasSuffix(".md") }.map { "features/\($0)" } + ["readmes/BurntSushi-ripgrep.md", "showcase/README.md", "viewer/long.md"]
        for name in names {
            let url = FixtureCorpus.root.appending(path: name)
            guard case .page(let html, let rendered, _) = DocumentLoader.prepare(fileURL: url, limits: .unlimited) else { continue }
            renderer.load(page: html, documentURL: url)
            _ = await renderer.waitForRenderComplete(timeout: .seconds(10))
            let lineCount = (try String(contentsOf: url, encoding: .utf8)).split(omittingEmptySubsequences: false, whereSeparator: \.isNewline).count
            let matches = await renderer.setSourceMap(rendered.blockLines, lineCount: lineCount)
            if !matches {
                let tags = try await renderer.webView.callAsyncJavaScript("return Array.from(document.getElementById('proofsheet-document').children).map(e => e.tagName + (e.className ? '.' + e.className.split(' ')[0] : '')).join(' ')", arguments: [:], contentWorld: .page) as? String
                print("MISMATCH \(name) map=\(rendered.blockLines) dom=\(tags ?? "")")
            }
            #expect(matches, "\(name): \(rendered.blockLines.count) blocks in the map")
            // Scroll to a block's line and read it back.
            if name == "viewer/long.md" || name.contains("ripgrep") {
                let target = Double(rendered.blockLines.filter { $0 > 0 }.dropFirst(rendered.blockLines.count / 2).first ?? 1)
                await renderer.scrollToSourceLine(target)
                let top = try #require(await renderer.sourceLineAtTop())
                #expect(abs(top - target) < 1.5, "\(name): asked \(target), top \(top)")
            }
        }
    }
}
