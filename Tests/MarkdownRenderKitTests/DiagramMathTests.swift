import AppKit
import Foundation
import Testing
@testable import MarkdownRenderKit

/// Mermaid and MathJax in the production page (spec §5, §4 math): offline, strict, error-tolerant.
@MainActor
@Suite(.serialized) struct DiagramMathTests {
    struct Outcome {
        let result: WebRenderer.RenderResult
        let renderer: WebRenderer
        let window: NSWindow
    }

    func render(_ fixture: String, appearance: NSAppearance.Name = .aqua) async throws -> Outcome {
        let url = FixtureCorpus.root.appending(path: fixture)
        guard case .page(let html, _, _) = DocumentLoader.prepare(fileURL: url) else { throw CocoaError(.fileReadCorruptFile) }
        let size = CGSize(width: 900, height: 1100)
        let window = NSWindow(contentRect: CGRect(origin: .zero, size: size), styleMask: [.borderless], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.appearance = NSAppearance(named: appearance)
        let renderer = WebRenderer(configuration: .init(readableRoots: [url.deletingLastPathComponent()]), frame: CGRect(origin: .zero, size: size))
        renderer.webView.appearance = NSAppearance(named: appearance)
        window.contentView = renderer.webView
        renderer.load(page: html, documentURL: url)
        let result = try #require(await renderer.waitForRenderComplete(timeout: .seconds(30)), "no renderComplete for \(fixture)")
        return Outcome(result: result, renderer: renderer, window: window)
    }

    nonisolated static let validDiagrams: [String] = {
        let dir = FixtureCorpus.root.appending(path: "mermaid")
        return ((try? FileManager.default.contentsOfDirectory(atPath: dir.path)) ?? [])
            .filter { $0.hasSuffix(".md") && $0 != "invalid.md" }.sorted().map { "mermaid/\($0)" }
    }()

    @Test(arguments: validDiagrams)
    func diagramRenders(_ fixture: String) async throws {
        let outcome = try await render(fixture)
        defer { outcome.renderer.tearDown(); outcome.window.close() }
        let expected = (try String(contentsOf: FixtureCorpus.root.appending(path: fixture), encoding: .utf8))
            .components(separatedBy: "```mermaid").count - 1
        #expect(outcome.result.diagramsRendered == expected, "\(fixture): \(outcome.result)")
        #expect(outcome.result.diagramsFailed == 0, "\(fixture): \(outcome.result)")
        #expect(outcome.result.errors.isEmpty)
        #expect(outcome.renderer.cspViolations.isEmpty, "\(fixture) tried to load: \(outcome.renderer.cspViolations)")
        // Accessible: every diagram is an image with a label; the source code block is hidden.
        let labels = try await outcome.renderer.webView.evaluateJavaScript(
            "[...document.querySelectorAll('.ps-mermaid > svg')].map(s => s.getAttribute('role') + ':' + (s.getAttribute('aria-label') || '')).join('|')") as? String ?? ""
        #expect(labels.split(separator: "|").allSatisfy { $0.hasPrefix("img:") && $0.count > 4 }, "\(fixture): \(labels)")
        let hiddenSources = try await outcome.renderer.webView.evaluateJavaScript(
            "[...document.querySelectorAll('.highlight-source-mermaid')].every(e => e.hidden)") as? Bool
        #expect(hiddenSources == true)
    }

    @Test func accessibleTitleIsUsedAsLabel() async throws {
        let outcome = try await render("mermaid/accessible.md")
        defer { outcome.renderer.tearDown(); outcome.window.close() }
        let label = try await outcome.renderer.webView.evaluateJavaScript("document.querySelector('.ps-mermaid > svg').getAttribute('aria-label')") as? String
        #expect(label?.hasPrefix("Render pipeline") == true, "\(label ?? "nil")")
    }

    @Test func invalidDiagramShowsErrorAndDoesNotBlockOthers() async throws {
        let outcome = try await render("mermaid/invalid.md")
        defer { outcome.renderer.tearDown(); outcome.window.close() }
        #expect(outcome.result.diagramsFailed == 1)
        #expect(outcome.result.diagramsRendered == 1)
        let state = try await outcome.renderer.webView.evaluateJavaScript("""
            [document.querySelectorAll('.ps-mermaid-error-box').length,
             document.querySelector('.ps-mermaid-error-box strong')?.textContent,
             document.querySelector('.ps-mermaid-error + .highlight-source-mermaid')?.hidden === false].join('|')
            """) as? String
        #expect(state == "1|Unable to render Mermaid diagram|true", "\(state ?? "nil")")
        #expect(outcome.renderer.cspViolations.isEmpty, "\(outcome.renderer.cspViolations)")
    }

    @Test func darkThemeDiagrams() async throws {
        let outcome = try await render("mermaid/flowchart.md", appearance: .darkAqua)
        defer { outcome.renderer.tearDown(); outcome.window.close() }
        #expect(outcome.result.diagramsRendered == 1)
        // Mermaid's dark theme uses a dark node fill.
        let fill = try await outcome.renderer.webView.evaluateJavaScript(
            "getComputedStyle(document.querySelector('.ps-mermaid svg .node rect, .ps-mermaid svg .node polygon')).fill") as? String
        #expect(fill.map { !$0.contains("255, 255, 255") && !$0.contains("236, 236, 255") } == true, "fill: \(fill ?? "nil")")
    }

    @Test func mathRendersOfflineWithAssistiveMathML() async throws {
        let outcome = try await render("features/math.md")
        defer { outcome.renderer.tearDown(); outcome.window.close() }
        #expect(outcome.result.mathRendered >= 6, "\(outcome.result)")
        #expect(outcome.result.mathFailed == 0, "\(outcome.result)")
        #expect(outcome.renderer.cspViolations.isEmpty, "MathJax tried to load: \(outcome.renderer.cspViolations)")
        let state = try await outcome.renderer.webView.evaluateJavaScript("""
            [document.querySelectorAll('math-renderer mjx-container svg').length > 0,
             document.querySelectorAll('math-renderer mjx-assistive-mml math').length > 0,
             document.querySelector('math-renderer.js-display-math mjx-container')?.getAttribute('display')].join('|')
            """) as? String
        #expect(state == "true|true|true", "\(state ?? "nil")")
    }

    @Test func invalidAndBlockedTeXFailGracefully() async throws {
        let outcome = try await render("features/math-advanced.md")
        defer { outcome.renderer.tearDown(); outcome.window.close() }
        #expect(outcome.result.mathRendered >= 5, "\(outcome.result)")
        // `\frac{1}{` is a TeX error; undefined macros render in red like GitHub (not failures).
        #expect(outcome.result.mathFailed >= 1, "\(outcome.result)")
        #expect(outcome.renderer.cspViolations.isEmpty, "\(outcome.renderer.cspViolations)")
        // \href must never produce a link.
        let links = try await outcome.renderer.webView.evaluateJavaScript("document.querySelectorAll('math-renderer a').length") as? Int
        #expect(links == 0)
    }
}
