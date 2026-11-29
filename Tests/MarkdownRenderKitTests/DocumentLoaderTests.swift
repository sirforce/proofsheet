import Foundation
import Testing
@testable import MarkdownRenderKit

@Suite struct DocumentLoaderTests {
    @Test func rendersNormalFiles() {
        guard case .page(let html, let document, let truncated) = DocumentLoader.prepare(data: Data("# Title\n\nBody".utf8), title: "file") else {
            Issue.record("expected a page"); return
        }
        #expect(!truncated)
        #expect(document.title == "Title")
        #expect(html.contains("<title>Title</title>"))
        #expect(html.contains("Content-Security-Policy"))
    }

    @Test func truncatesHugeFilesAtLineBoundary() {
        let line = "Line of text that repeats — with UTF-8 ✓\n"
        let big = Data(String(repeating: line, count: 400).utf8)
        let limits = DocumentLoader.Limits(truncateAbove: 4000, truncatedLength: 1000)
        guard case .page(_, let document, let truncated) = DocumentLoader.prepare(data: big, title: "big", limits: limits) else {
            Issue.record("expected a page"); return
        }
        #expect(truncated)
        // Every rendered line is complete (no half line or broken UTF-8 at the cut).
        #expect(document.html.contains("✓"))
        #expect(!document.html.contains("\u{FFFD}"))
    }

    @Test func viewerLimitsNeverTruncate() {
        let big = Data(String(repeating: "x\n", count: 10_000).utf8)
        guard case .page(_, _, let truncated) = DocumentLoader.prepare(data: big, title: "t", limits: .unlimited) else {
            Issue.record("expected a page"); return
        }
        #expect(!truncated)
    }

    @Test func binaryIsUnreadable() {
        let png = Data([0x89, 0x50, 0x4E, 0x47, 0x0D, 0x0A, 0x1A, 0x0A, 0x00, 0x00, 0x00, 0x0D, 0x49, 0x48, 0x44, 0x52])
        guard case .unreadable = DocumentLoader.prepare(data: png, title: "image") else {
            Issue.record("expected unreadable"); return
        }
    }

    @Test func missingFileIsUnreadable() {
        guard case .unreadable = DocumentLoader.prepare(fileURL: URL(fileURLWithPath: "/nonexistent/\(UUID()).md")) else {
            Issue.record("expected unreadable"); return
        }
    }

    @Test func remoteImagePolicyFollowsOptions() {
        let off = DocumentLoader.prepare(data: Data("x".utf8), title: "t", pageOptions: .init(allowRemoteImages: false))
        let on = DocumentLoader.prepare(data: Data("x".utf8), title: "t", pageOptions: .init(allowRemoteImages: true))
        if case .page(let htmlOff, _, _) = off, case .page(let htmlOn, _, _) = on {
            #expect(!htmlOff.contains("data: https:"))
            #expect(htmlOn.contains("data: https:"))
        } else {
            Issue.record("expected pages")
        }
    }
}
