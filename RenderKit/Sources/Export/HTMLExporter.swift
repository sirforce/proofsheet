import AppKit

/// Export as HTML (spec §19.10): renders the page offscreen (independent of the viewer's zoom,
/// find highlights or folds), waits for highlighting, diagrams and math, and writes the result as a
/// static, self-contained file. Rendered in the light appearance so the output doesn't depend on
/// the Mac's setting (exporting twice gives identical bytes).
@MainActor
public enum HTMLExporter {
    public static func export(page: String, documentURL: URL?, metadata: ExportMetadata, options: StandaloneHTML.Options = .init(),
                              allowRemoteImages: Bool = false) async throws -> String {
        let result = try await renderArticle(page: page, documentURL: documentURL, allowRemoteImages: allowRemoteImages)
        var article = result.html
        if options.embedImages, let folder = documentURL?.deletingLastPathComponent() {
            article = StandaloneHTML.embeddingImages(in: article, folder: folder)
        }
        return try StandaloneHTML.make(article: article, mathStyle: result.mathStyle, metadata: metadata, options: options)
    }

    /// Export as EPUB (spec §19.12).
    public static func exportEPUB(page: String, documentURL: URL?, metadata: ExportMetadata, allowRemoteImages: Bool = false) async throws -> Data {
        let (renderer, window) = makeRenderer(documentURL: documentURL, allowRemoteImages: allowRemoteImages)
        defer {
            renderer.tearDown()
            window.close()
        }
        renderer.load(page: page, documentURL: documentURL)
        guard await renderer.waitForRenderComplete(timeout: .seconds(20)) != nil, let book = await renderer.exportEPUB() else {
            throw StandaloneHTML.ExportError.renderFailed
        }
        return try EPUBWriter.make(chapters: book.chapters, headings: book.headings, mathStyle: book.mathStyle, metadata: metadata,
                                   documentFolder: documentURL?.deletingLastPathComponent())
    }

    /// Markdown (e.g. an editor selection) rendered offscreen to a finished fragment.
    public static func renderFragment(markdown: String, documentURL: URL?, allowRemoteImages: Bool = false) async throws -> (html: String, mathStyle: String) {
        let rendered = MarkdownRenderer(options: .init(profile: .fileView)).render(markdown)
        let page = PageTemplate.page(for: rendered, title: "")
        return try await renderArticle(page: page, documentURL: documentURL, allowRemoteImages: allowRemoteImages)
    }

    /// The page rendered offscreen in the light appearance, as a static article.
    static func renderArticle(page: String, documentURL: URL?, allowRemoteImages: Bool) async throws -> (html: String, mathStyle: String) {
        let (renderer, window) = makeRenderer(documentURL: documentURL, allowRemoteImages: allowRemoteImages)
        defer {
            renderer.tearDown()
            window.close()
        }
        renderer.load(page: page, documentURL: documentURL)
        guard await renderer.waitForRenderComplete(timeout: .seconds(20)) != nil,
              let result = await renderer.exportDocument() else {
            throw StandaloneHTML.ExportError.renderFailed
        }
        return result
    }

    /// An offscreen renderer in the light appearance, hosted in a borderless window so layout runs.
    static func makeRenderer(documentURL: URL?, allowRemoteImages: Bool) -> (WebRenderer, NSWindow) {
        let frame = CGRect(x: 0, y: 0, width: 980, height: 1200)
        let window = NSWindow(contentRect: CGRect(x: -10_000, y: 0, width: frame.width, height: frame.height), styleMask: [.borderless],
                              backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.appearance = NSAppearance(named: .aqua)
        let renderer = WebRenderer(configuration: .init(allowRemoteImages: allowRemoteImages,
                                                        readableRoots: documentURL.map { [$0.deletingLastPathComponent()] } ?? []),
                                   frame: frame)
        renderer.webView.appearance = NSAppearance(named: .aqua)
        window.contentView = renderer.webView
        return (renderer, window)
    }
}
