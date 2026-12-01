import AppKit
import Foundation
import Testing
import WebKit
@testable import MarkdownRenderKit

/// Export as HTML (spec §19.10, §19.18 export tests).
@MainActor
@Suite(.serialized) struct HTMLExportTests {
    func export(_ fixture: String, options: StandaloneHTML.Options = .init()) async throws -> String {
        let url = FixtureCorpus.root.appending(path: fixture)
        guard case .page(let html, _, _) = DocumentLoader.prepare(fileURL: url) else { throw CocoaError(.fileReadCorruptFile) }
        let source = try String(contentsOf: url, encoding: .utf8)
        let rendered = MarkdownRenderer(options: .init(profile: .fileView)).render(source)
        let metadata = ExportMetadata.make(source: source, firstHeading: rendered.title, fileURL: url)
        return try await HTMLExporter.export(page: html, documentURL: url, metadata: metadata, options: options)
    }

    @Test func metadataPrefersFrontMatterThenHeadingThenFileName() {
        let url = URL(fileURLWithPath: "/tmp/notes.md")
        let front = ExportMetadata.make(source: "---\ntitle: \"Front Title\"\nauthor: Ada\nlang: fr\ndate: 2026-11-30\n---\n# Heading\n", firstHeading: "Heading", fileURL: url)
        #expect(front == ExportMetadata(title: "Front Title", author: "Ada", language: "fr", date: "2026-11-30"))
        #expect(ExportMetadata.make(source: "# Heading\n", firstHeading: "Heading", fileURL: url).title == "Heading")
        #expect(ExportMetadata.make(source: "text\n", firstHeading: nil, fileURL: url) == ExportMetadata(title: "notes"))
    }

    @Test func onlyImagesInsideTheDocumentFolderAreEmbedded() throws {
        let folder = FileManager.default.temporaryDirectory.appending(path: "embed-\(UUID().uuidString)/docs", directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: folder.appending(path: "img"), withIntermediateDirectories: true)
        try Data([0x89, 0x50]).write(to: folder.appending(path: "img/a b.png"))
        try Data("secret".utf8).write(to: folder.deletingLastPathComponent().appending(path: "outside.png"))
        let html = #"<img src="img/a%20b.png" alt="a"><img src="../outside.png"><img src="https://example.com/x.png"><img src="missing.png">"#
        let out = StandaloneHTML.embeddingImages(in: html, folder: folder)
        #expect(out.contains(#"src="data:image/png;base64,iVA=""#))
        #expect(out.contains(#"src="../outside.png""#), "outside the folder: left alone")
        #expect(out.contains(#"src="https://example.com/x.png""#))
        #expect(out.contains(#"src="missing.png""#))
    }

    @Test func scriptsAreDetected() {
        #expect(StandaloneHTML.containsScript("<p>x</p><SCRIPT>alert(1)</SCRIPT>"))
        #expect(StandaloneHTML.containsScript("<img src=x onerror=\"alert(1)\">"))
        #expect(!StandaloneHTML.containsScript("<p>use &lt;script&gt; carefully; onion=good</p>"))
        #expect(throws: StandaloneHTML.ExportError.containsScript) {
            try StandaloneHTML.make(article: "<script>1</script>", metadata: ExportMetadata(title: "t"))
        }
    }

    /// Diagrams, math and highlighting arrive rendered; images are embedded; nothing can run.
    @Test func exportIsStaticAndSelfContained() async throws {
        let html = try await export("showcase/README.md")
        #expect(!StandaloneHTML.containsScript(html))
        #expect(html.contains("Content-Security-Policy"))
        #expect(html.contains("<title>Proofsheet for Markdown</title>"))
        #expect(html.contains("class=\"ps-mermaid\""), "Mermaid as inline SVG")
        #expect(html.components(separatedBy: "<svg").count > 2)
        #expect(html.contains("mjx-container"), "math rendered by MathJax")
        #expect(html.range(of: #"<pre[^>]*class="[^"]*\bshiki\b"#, options: .regularExpression) != nil, "code highlighted")
        #expect(html.contains("src=\"data:image/png;base64,"), "the icon is embedded")
        #expect(!html.contains("mdv-asset:"), "no viewer-only URLs")
        #expect(html.contains("media=\"(prefers-color-scheme: dark)\""))
    }

    @Test func exportingTwiceGivesIdenticalBytes() async throws {
        let first = try await export("showcase/README.md")
        let second = try await export("showcase/README.md")
        #expect(first == second)
    }

    @Test func lightOnlyAndLinkedImages() async throws {
        let html = try await export("showcase/README.md", options: .init(lightOnly: true, embedImages: false))
        var context = ""
        if let dark = html.range(of: "prefers-color-scheme: dark") {
            let start = html.index(dark.lowerBound, offsetBy: -160, limitedBy: html.startIndex) ?? html.startIndex
            context = String(html[start..<dark.upperBound])
        }
        #expect(context.isEmpty, "no dark stylesheet or dark rules: \(context)")
        #expect(html.contains("src=\"images/proofsheet-icon.png\""), "linked relative, as in the source")
        #expect(!html.contains("data:image/png"))
    }

    /// The exported file renders like the viewer (spec §19.18).
    @Test func exportRendersLikeTheViewer() async throws {
        let fixture = "features/tables.md"
        let viewer = try await SnapshotTests().render(fixture, appearance: .aqua)
        let html = try await export(fixture)
        let file = FileManager.default.temporaryDirectory.appending(path: "export-\(UUID().uuidString).html")
        try Data(html.utf8).write(to: file)
        defer { try? FileManager.default.removeItem(at: file) }
        let size = SnapshotTests.size
        let window = NSWindow(contentRect: CGRect(origin: .zero, size: size), styleMask: [.borderless], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.appearance = NSAppearance(named: .aqua)
        let webView = WKWebView(frame: CGRect(origin: .zero, size: size))
        webView.appearance = NSAppearance(named: .aqua)
        window.contentView = webView
        defer { window.close() }
        webView.loadFileURL(file, allowingReadAccessTo: file.deletingLastPathComponent())
        for _ in 0..<100 where webView.isLoading { try await Task.sleep(for: .milliseconds(50)) }
        try await Task.sleep(for: .milliseconds(300))
        let config = WKSnapshotConfiguration()
        config.afterScreenUpdates = true
        config.snapshotWidth = NSNumber(value: Double(size.width))
        let image = try await webView.takeSnapshot(configuration: config)
        let exported = try #require(image.cgImage(forProposedRect: nil, context: nil, hints: nil))
        let difference = SnapshotTests.difference(viewer, exported)
        #expect(difference < 0.01, "exported page differs from the viewer in \(difference * 100)% of pixels")
    }
}
