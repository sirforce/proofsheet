import Foundation
import UniformTypeIdentifiers

/// A self-contained, static HTML file (spec §19.10): GitHub's CSS inlined (light and dark via
/// `prefers-color-scheme`, or light only), the rendered article, and no JavaScript. A strict
/// content security policy makes the file safe whatever opens it.
public enum StandaloneHTML {
    public struct Options: Sendable, Equatable {
        public var lightOnly = false
        public var embedImages = true
        public init(lightOnly: Bool = false, embedImages: Bool = true) {
            self.lightOnly = lightOnly
            self.embedImages = embedImages
        }
    }

    public enum ExportError: Error, Equatable {
        /// The page contained script after export (never expected; the file isn't written).
        case containsScript
        case renderFailed
    }

    static let contentSecurityPolicy = "default-src 'none'; img-src data: https: http:; style-src 'unsafe-inline'; font-src data:; base-uri 'none'; form-action 'none'"

    public static func make(article: String, mathStyle: String = "", metadata: ExportMetadata, options: Options = .init()) throws -> String {
        let styles: String
        if options.lightOnly {
            styles = "<style>\(PageTemplate.lightCSS)</style>"
        } else {
            styles = """
            <style media="(prefers-color-scheme: light)">\(PageTemplate.lightCSS)</style>
            <style media="(prefers-color-scheme: dark)">\(PageTemplate.darkCSS)</style>
            """
        }
        let page = """
        <!DOCTYPE html>
        <html lang="\(HTMLSerializer.escapedAttribute(metadata.language))">
        <head>
        <meta charset="utf-8">
        <meta http-equiv="Content-Security-Policy" content="\(HTMLSerializer.escapedAttribute(contentSecurityPolicy))">
        <meta name="color-scheme" content="\(options.lightOnly ? "light" : "light dark")">
        <meta name="viewport" content="width=device-width, initial-scale=1">
        <meta name="generator" content="Proofsheet">
        <title>\(HTMLSerializer.escapedText(metadata.title))</title>
        \(styles)
        <style>\(options.lightOnly ? removingDarkMedia(PageTemplate.appCSS) + "\n:root { color-scheme: light; }" : PageTemplate.appCSS)</style>
        \(mathStyle.isEmpty ? "" : "<style>\(options.lightOnly ? removingDarkMedia(mathStyle) : mathStyle)</style>")
        </head>
        <body>
        <article class="markdown-body" id="proofsheet-document">
        \(article)
        </article>
        </body>
        </html>

        """
        guard !containsScript(page) else { throw ExportError.containsScript }
        return page
    }

    /// Local images (relative `src` inside the document's folder, symlinks resolved, as the viewer
    /// allows) become `data:` URIs; anything else (remote, outside the folder, missing) is left as is.
    static func embeddingImages(in html: String, folder: URL, limit: Int = 20 * 1024 * 1024) -> String {
        let base = folder.standardizedFileURL.resolvingSymlinksInPath()
        let basePath = base.path(percentEncoded: false).hasSuffix("/") ? base.path(percentEncoded: false) : base.path(percentEncoded: false) + "/"
        guard let regex = try? NSRegularExpression(pattern: #"(<img\b[^>]*?\bsrc=")([^"]*)(")"#, options: [.caseInsensitive]) else { return html }
        let text = html as NSString
        var result = ""
        var last = 0
        for match in regex.matches(in: html, range: NSRange(location: 0, length: text.length)) {
            let valueRange = match.range(at: 2)
            result += text.substring(with: NSRange(location: last, length: valueRange.location - last))
            let raw = text.substring(with: valueRange)
            result += dataURI(for: HTMLEntities.decode(raw), basePath: basePath, base: base, limit: limit) ?? raw
            last = NSMaxRange(valueRange)
        }
        result += text.substring(from: last)
        return result
    }

    private static func dataURI(for src: String, basePath: String, base: URL, limit: Int) -> String? {
        guard !src.isEmpty, !src.hasPrefix("//"), src.range(of: #"^[A-Za-z][A-Za-z0-9+.-]*:"#, options: .regularExpression) == nil else { return nil }
        let path = src.split(separator: "#", maxSplits: 1).first.map(String.init) ?? src
        let decoded = path.removingPercentEncoding ?? path
        let file = URL(fileURLWithPath: decoded, relativeTo: base).standardizedFileURL.resolvingSymlinksInPath()
        guard file.path(percentEncoded: false).hasPrefix(basePath),
              let size = (try? file.resourceValues(forKeys: [.fileSizeKey]))?.fileSize, size <= limit,
              let data = try? Data(contentsOf: file) else { return nil }
        let type = UTType(filenameExtension: file.pathExtension)?.preferredMIMEType ?? "application/octet-stream"
        return "data:\(type);base64,\(data.base64EncodedString())"
    }

    /// Light only: drops `@media (prefers-color-scheme: dark) { … }` blocks.
    static func removingDarkMedia(_ css: String) -> String {
        var out = css
        while let start = out.range(of: "@media (prefers-color-scheme: dark)") {
            guard let open = out[start.upperBound...].firstIndex(of: "{") else { break }
            var depth = 0
            var index = open
            var end: String.Index?
            while index < out.endIndex {
                if out[index] == "{" { depth += 1 }
                if out[index] == "}" { depth -= 1; if depth == 0 { end = out.index(after: index); break } }
                index = out.index(after: index)
            }
            guard let end else { break }
            out.removeSubrange(start.lowerBound..<end)
        }
        return out
    }

    /// True when the file has no script (the export guarantee; for checks and UI tests).
    public static func isStatic(_ html: String) -> Bool { !containsScript(html) }

    /// `<script` elements or inline event handlers (`onload=` and the like) anywhere in the markup.
    static func containsScript(_ html: String) -> Bool {
        let lower = html.lowercased()
        if lower.contains("<script") { return true }
        return lower.range(of: #"<[^>]*\son[a-z]+\s*="#, options: .regularExpression) != nil
    }
}
