import Foundation

/// Builds the complete HTML page around a rendered document (spec §3 step 5, §10).
public enum PageTemplate {
    public static let scheme = "mdv-asset"
    /// Host serving framework resources (CSS/JS/vendored assets).
    public static let bundleHost = "bundle"
    /// Host serving files next to the document (relative images), as allowed by the scheme handler.
    public static let documentHost = "document"

    public struct Options: Sendable, Equatable {
        public var allowRemoteImages: Bool
        /// Settings → Rendering (spec §13). Off leaves diagrams as code blocks / math as source.
        public var renderMermaid: Bool
        public var renderMath: Bool
        public init(allowRemoteImages: Bool = false, renderMermaid: Bool = true, renderMath: Bool = true) {
            self.allowRemoteImages = allowRemoteImages
            self.renderMermaid = renderMermaid
            self.renderMath = renderMath
        }
    }

    /// Base URL for a document so relative image paths resolve through the scheme handler.
    public static func baseURL(forDocumentAt fileURL: URL?) -> URL {
        guard let fileURL else { return URL(string: "\(scheme)://\(documentHost)/")! }
        var components = URLComponents()
        components.scheme = scheme
        components.host = documentHost
        components.path = fileURL.deletingLastPathComponent().path(percentEncoded: false)
        if !components.path.hasSuffix("/") { components.path += "/" }
        return components.url ?? URL(string: "\(scheme)://\(documentHost)/")!
    }

    static func contentSecurityPolicy(_ options: Options) -> String {
        let images = options.allowRemoteImages ? "\(scheme): data: https:" : "\(scheme): data:"
        return [
            "default-src 'none'",
            "script-src \(scheme):",
            "style-src \(scheme): 'unsafe-inline'",
            "img-src \(images)",
            "media-src \(images)",
            "font-src \(scheme): data:",
            "connect-src 'none'",
            "frame-src 'none'",
            "object-src 'none'",
            "base-uri 'none'",
            "form-action 'none'",
        ].joined(separator: "; ")
    }

    /// GitHub's light and dark stylesheets and Proofsheet's own (also inlined by exports).
    static let lightCSS = VendoredData.css("github-markdown-light")
    static let darkCSS = VendoredData.css("github-markdown-dark")
    static let appCSS: String = {
        guard let url = MarkdownRenderKit.resourceBundle.url(forResource: "proofsheet", withExtension: "css", subdirectory: "web") else { return "" }
        return (try? String(contentsOf: url, encoding: .utf8)) ?? ""
    }()

    private static let stylesheets: String = """
        <style media="(prefers-color-scheme: light)">\(lightCSS)</style>
        <style media="(prefers-color-scheme: dark)">\(darkCSS)</style>
        <style>\(appCSS)</style>
        """

    /// Page for already-rendered body HTML (print selection / section). Mermaid diagrams
    /// re-render in the print appearance when `features.mermaid` is set; other output
    /// (math SVG, highlighted code) is already in the fragment.
    public static func fragmentPage(body: String, title: String, features: RenderedDocument.Features) -> String {
        let document = RenderedDocument(html: body, title: title, headings: [],
                                        features: .init(highlighting: false, mermaid: features.mermaid, math: false))
        return page(for: document, title: title, options: .init(allowRemoteImages: false))
    }

    /// Full page HTML. Deterministic for the same document and options.
    public static func page(for document: RenderedDocument, title: String, options: Options = .init()) -> String {
        var features: [String] = []
        if document.features.highlighting { features.append("highlighting") }
        if document.features.mermaid && options.renderMermaid { features.append("mermaid") }
        if document.features.math && options.renderMath { features.append("math") }
        return """
        <!DOCTYPE html>
        <html lang="en">
        <head>
        <meta charset="utf-8">
        <meta http-equiv="Content-Security-Policy" content="\(HTMLSerializer.escapedAttribute(contentSecurityPolicy(options)))">
        <meta name="color-scheme" content="light dark">
        <meta name="viewport" content="width=device-width, initial-scale=1">
        <title>\(HTMLSerializer.escapedText(title))</title>
        \(stylesheets)
        </head>
        <body data-features="\(features.joined(separator: " "))">
        <article class="markdown-body" id="proofsheet-document">
        \(document.html)
        </article>
        <script type="module" src="\(scheme)://\(bundleHost)/web/runtime.js"></script>
        </body>
        </html>
        """
    }
}
