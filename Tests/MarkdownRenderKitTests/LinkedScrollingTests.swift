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

/// Click to type (owner request): a click in the preview places the editor's cursor.
@MainActor
@Suite(.serialized) struct ClickToTypeTests {
    let source = "# Title\n\nSome **bold** text here,\nwrapped onto a second line.\n\n- item one\n- item [link](x) two\n\n```swift\nlet x = 1\n```\n"

    func offset(_ line: Int, _ endLine: Int, _ before: String, _ after: String) -> Int {
        EditorAssist.sourceOffset(in: source, line: line, endLine: endLine, before: before, after: after)
    }

    func position(of marker: String) -> Int { (source as NSString).range(of: marker).location }

    @Test func findsTheClickedSpotInTheSource() {
        #expect(offset(3, 4, "Some bold text ", "here, wrapped") == position(of: "here"))
        #expect(offset(3, 4, "here, wrapped onto a ", "second line.") == position(of: "second"), "across a soft line break")
        #expect(offset(3, 4, "Some ", "bold text") == position(of: "bold"), "inside emphasis markers")
        #expect(offset(6, 7, "item link ", "two") == position(of: "two"), "after a link's syntax")
        #expect(offset(9, 11, "let x = ", "1") == position(of: "1\n```"))
        #expect(offset(3, 4, "zzz", "qqq") == position(of: "Some"), "no match: start of the block")
    }

    @Test func pageReportsTheClickedBlockAndText() async throws {
        let size = CGSize(width: 800, height: 600)
        let window = NSWindow(contentRect: CGRect(origin: .zero, size: size), styleMask: [.borderless], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        let renderer = WebRenderer(configuration: .init(), frame: CGRect(origin: .zero, size: size))
        window.contentView = renderer.webView
        defer { renderer.tearDown(); window.close() }
        let rendered = MarkdownRenderer().render(source)
        renderer.load(page: PageTemplate.page(for: rendered, title: "t"), documentURL: nil)
        _ = await renderer.waitForRenderComplete(timeout: .seconds(10))
        #expect(await renderer.setSourceMap(rendered.blockLines, lineCount: 12))
        let click = try #require(await renderer.sourceClick(forWord: "here"))
        #expect(click.line == 3 && click.endLine >= 4, "\(click)")
        #expect(click.before.hasSuffix("text ") && click.after.hasPrefix("here"), "\(click)")
        let offset = EditorAssist.sourceOffset(in: source, line: click.line, endLine: click.endLine, before: click.before, after: click.after)
        #expect(offset == (source as NSString).range(of: "here").location)
        let inList = try #require(await renderer.sourceClick(forWord: "two"))
        #expect(inList.line == 6, "\(inList)")
    }

    // MARK: Cursor marker (spec §20.2)

    static let markerSource = "# Title\n\n- one\n- two\n  - nested\n\n| a | b |\n|---|---|\n| 1 | 2 |\n| 3 | 4 |\n\n> first\n>\n> second\n\nEnd\n"

    @Test func detailsLocateListItemsRowsAndQuotedParagraphs() {
        let rendered = MarkdownRenderer().render(Self.markerSource)
        #expect(rendered.blockLines == [1, 3, 7, 12, 16], "\(rendered.blockLines)")
        let list = rendered.blockDetails[1].filter { $0.tag == "li" }.map(\.line)
        #expect(list == [3, 4, 5], "\(list)")
        let rows = rendered.blockDetails[2].filter { $0.tag == "tr" }.map(\.line)
        #expect(rows.contains(9) && rows.contains(10), "\(rows)")
        let quoted = rendered.blockDetails[3].filter { $0.tag == "p" }.map(\.line)
        #expect(quoted == [12, 14], "\(quoted)")
        // The HTML is the same with or without the map (it's recorded beside it).
        #expect(!rendered.html.contains("sourcepos"))
    }

    @Test func pageMarksTheInnermostBlockAtTheCursor() async throws {
        let size = CGSize(width: 800, height: 600)
        let window = NSWindow(contentRect: CGRect(origin: .zero, size: size), styleMask: [.borderless], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        let renderer = WebRenderer(configuration: .init(), frame: CGRect(origin: .zero, size: size))
        window.contentView = renderer.webView
        defer { renderer.tearDown(); window.close() }
        let rendered = MarkdownRenderer().render(Self.markerSource)
        renderer.load(page: PageTemplate.page(for: rendered, title: "t"), documentURL: nil)
        _ = await renderer.waitForRenderComplete(timeout: .seconds(10))
        #expect(await renderer.setSourceMap(rendered.blockLines, lineCount: 17, details: rendered.blockDetails))
        #expect(await renderer.markSourceLine(1) == 1)
        #expect(await renderer.markSourceLine(5) == 5, "the nested item, not the list")
        #expect(await renderer.markSourceLine(10) == 10, "the table row")
        #expect(await renderer.markSourceLine(14) == 14, "the second quoted paragraph")
        #expect(await renderer.markSourceLine(13) == 12, "a blank quote line: the paragraph before")
        #expect(await renderer.markSourceLine(nil) == nil)
        let gone = try await renderer.webView.callAsyncJavaScript("return document.getElementById('ps-cursor-marker') === null", arguments: [:], contentWorld: .page)
        #expect(gone as? Bool == true)
    }
}
