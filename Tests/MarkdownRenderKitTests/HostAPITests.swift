import AppKit
import Foundation
import Testing
@testable import MarkdownRenderKit

@MainActor
@Suite(.serialized) struct HostAPITests {
    func load(_ fixture: String) async throws -> (WebRenderer, NSWindow) {
        let url = FixtureCorpus.root.appending(path: fixture)
        guard case .page(let html, _, _) = DocumentLoader.prepare(fileURL: url, limits: .unlimited) else { throw CocoaError(.fileReadCorruptFile) }
        let size = CGSize(width: 900, height: 800)
        let window = NSWindow(contentRect: CGRect(origin: .zero, size: size), styleMask: [.borderless], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        let renderer = WebRenderer(configuration: .init(readableRoots: [url.deletingLastPathComponent()]), frame: CGRect(origin: .zero, size: size))
        window.contentView = renderer.webView
        renderer.load(page: html, documentURL: url)
        _ = try #require(await renderer.waitForRenderComplete(timeout: .seconds(10)))
        return (renderer, window)
    }

    /// A reused renderer (thumbnails) must not count the previous page's late messages
    /// as the new load's events, or it snapshots the wrong document.
    @Test func reusedRendererIgnoresPreviousPageEvents() async throws {
        let size = CGSize(width: 816, height: 1056)
        let window = NSWindow(contentRect: CGRect(origin: .zero, size: size), styleMask: [.borderless], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        let renderer = WebRenderer(configuration: .init(readableRoots: [FixtureCorpus.root]), frame: CGRect(origin: .zero, size: size))
        window.contentView = renderer.webView
        defer { renderer.tearDown(); window.close() }
        func page(_ fixture: String) throws -> (String, URL) {
            let url = FixtureCorpus.root.appending(path: fixture)
            guard case .page(let html, _, _) = DocumentLoader.prepare(fileURL: url, limits: .unlimited) else { throw CocoaError(.fileReadCorruptFile) }
            return (html, url)
        }
        let steps = [("features/math-advanced.md", "Quadratic formula"), ("features/tables.md", "Header only"), ("features/alerts.md", "Useful information")]
        for (fixture, marker) in steps {
            // The current page keeps reporting "done" until it is replaced, like a slow page whose
            // renderComplete arrives after the next load has started.
            let (busy, busyURL) = try page("showcase/README.md")
            renderer.load(page: busy, documentURL: busyURL)
            _ = await renderer.waitForContent(timeout: .seconds(5))
            _ = try await renderer.webView.evaluateJavaScript(
                "setInterval(() => webkit.messageHandlers.proofsheet.postMessage({type: 'renderComplete'}), 1); 0")
            try await Task.sleep(for: .milliseconds(20))
            let (html, url) = try page(fixture)
            renderer.load(page: html, documentURL: url)
            _ = try #require(await renderer.waitForRenderComplete(timeout: .seconds(10)))
            let text = try await renderer.webView.callAsyncJavaScript("return document.body.innerText", arguments: [:], contentWorld: .page) as? String
            #expect(text?.contains(marker) == true, "\(fixture) showed: \(text?.prefix(80) ?? "nil")")
        }
    }

    @Test func findCountsStepsAndClears() async throws {
        let (renderer, window) = try await load("viewer/navigation.md")
        defer { renderer.tearDown(); window.close() }
        let first = await renderer.find("zebra")
        #expect(first.count == 3, "\(first)")
        #expect(first.index == 1)
        let second = await renderer.find("zebra", direction: .next)
        #expect(second.index == 2)
        let back = await renderer.find("zebra", direction: .previous)
        #expect(back.index == 1)
        let wrap = await renderer.find("zebra", direction: .previous)
        #expect(wrap.index == 3)
        // The "current" highlight is the third match ("The final zebra").
        let current = try await renderer.webView.callAsyncJavaScript(
            "const h = CSS.highlights.get('ps-find-current'); const r = h && [...h][0]; return r ? r.startContainer.data : null",
            arguments: [:], contentWorld: .page) as? String
        #expect(current?.contains("final") == true, "\(current ?? "nil")")
        let priorities = try await renderer.webView.callAsyncJavaScript(
            "return [CSS.highlights.get('ps-find').priority, CSS.highlights.get('ps-find-current').priority].join(',')",
            arguments: [:], contentWorld: .page) as? String
        #expect(priorities == "0,1", "\(priorities ?? "nil")")
        let none = await renderer.find("quokka")
        #expect(none.count == 0 && none.index == 0)
        await renderer.clearFind()
    }

    @Test func headingNavigationAndScrollAnchors() async throws {
        let (renderer, window) = try await load("viewer/long.md")
        defer { renderer.tearDown(); window.close() }
        #expect(await renderer.scrollToHeading("section-20", smooth: false))
        try await Task.sleep(for: .milliseconds(100))
        #expect(await renderer.currentSection() == "section-20")
        let anchor = try #require(await renderer.scrollAnchor())
        #expect(anchor["id"] as? String == "section-20")
        _ = await renderer.scrollToHeading("section-2", smooth: false)
        await renderer.restoreScrollAnchor(anchor)
        #expect(await renderer.currentSection() == "section-20")
    }
}
