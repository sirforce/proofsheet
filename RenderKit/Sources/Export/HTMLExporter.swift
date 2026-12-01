import AppKit

/// Export as HTML (spec §19.10): renders the page offscreen (independent of the viewer's zoom,
/// find highlights or folds), waits for highlighting, diagrams and math, and writes the result as a
/// static, self-contained file. Rendered in the light appearance so the output doesn't depend on
/// the Mac's setting (exporting twice gives identical bytes).
@MainActor
public enum HTMLExporter {
    public static func export(page: String, documentURL: URL?, metadata: ExportMetadata, options: StandaloneHTML.Options = .init(),
                              allowRemoteImages: Bool = false) async throws -> String {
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
        defer {
            renderer.tearDown()
            window.close()
        }
        renderer.load(page: page, documentURL: documentURL)
        guard await renderer.waitForRenderComplete(timeout: .seconds(20)) != nil,
              let result = await renderer.exportDocument() else {
            throw StandaloneHTML.ExportError.renderFailed
        }
        var article = result.html
        if options.embedImages, let folder = documentURL?.deletingLastPathComponent() {
            article = StandaloneHTML.embeddingImages(in: article, folder: folder)
        }
        return try StandaloneHTML.make(article: article, mathStyle: result.mathStyle, metadata: metadata, options: options)
    }
}
