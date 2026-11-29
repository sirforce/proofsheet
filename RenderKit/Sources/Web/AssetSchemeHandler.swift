import Foundation
import UniformTypeIdentifiers
import WebKit
import os

/// Serves everything the page loads through `mdv-asset://` so Swift, not WebKit,
/// decides what is readable (spec §10). No `file://` URLs ever reach the page.
///
/// - `mdv-asset://bundle/<path>` → MarkdownRenderKit resources (CSS, JS, vendored assets).
/// - `mdv-asset://document/<absolute path>` → files under `readableRoots` only
///   (the document's folder), for relative images.
@MainActor
public final class AssetSchemeHandler: NSObject, WKURLSchemeHandler {
    /// Directories whose contents relative images may load from.
    public var readableRoots: [URL]
    /// Upper bound for a single served file.
    public var maximumFileSize = 64 * 1024 * 1024

    private let logger = MarkdownRenderKit.logger(category: "assets")
    private let resourceRoot: URL

    public init(readableRoots: [URL] = []) {
        self.readableRoots = readableRoots.map { $0.standardizedFileURL.resolvingSymlinksInPath() }
        self.resourceRoot = MarkdownRenderKit.resourceBundle.resourceURL!.standardizedFileURL.resolvingSymlinksInPath()
    }

    public func webView(_ webView: WKWebView, start task: any WKURLSchemeTask) {
        guard let url = task.request.url, let file = resolve(url) else {
            fail(task, code: NSURLErrorFileDoesNotExist)
            return
        }
        let data: Data
        do {
            data = try Data(contentsOf: file, options: .mappedIfSafe)
        } catch {
            logger.info("Could not read asset (\((error as NSError).code, privacy: .public)): \(file.lastPathComponent, privacy: .private)")
            fail(task, code: NSURLErrorNoPermissionsToReadFile)
            return
        }
        guard data.count <= maximumFileSize else {
            fail(task, code: NSURLErrorDataLengthExceedsMaximum)
            return
        }
        let mime = UTType(filenameExtension: file.pathExtension)?.preferredMIMEType ?? "application/octet-stream"
        let headers = [
            "Content-Type": file.pathExtension == "js" || file.pathExtension == "mjs" ? "text/javascript" : mime,
            "Content-Length": "\(data.count)",
            // Bundle and document hosts are distinct origins; module scripts need CORS.
            "Access-Control-Allow-Origin": "*",
            "Cache-Control": "no-store",
        ]
        let response = HTTPURLResponse(url: url, statusCode: 200, httpVersion: "HTTP/1.1", headerFields: headers)!
        task.didReceive(response)
        task.didReceive(data)
        task.didFinish()
    }

    public func webView(_ webView: WKWebView, stop task: any WKURLSchemeTask) {}

    /// Maps a request URL to a readable file, or nil when it is outside the allowed roots.
    func resolve(_ url: URL) -> URL? {
        guard url.scheme == PageTemplate.scheme else { return nil }
        let path = url.path(percentEncoded: false)
        let candidate: URL
        let roots: [URL]
        switch url.host {
        case PageTemplate.bundleHost:
            candidate = resourceRoot.appending(path: String(path.drop(while: { $0 == "/" })))
            roots = [resourceRoot]
        case PageTemplate.documentHost:
            candidate = URL(fileURLWithPath: path)
            roots = readableRoots
        default:
            return nil
        }
        let resolved = candidate.standardizedFileURL.resolvingSymlinksInPath()
        let allowed = roots.contains { root in
            let rootPath = root.path(percentEncoded: false)
            let base = rootPath.hasSuffix("/") ? rootPath : rootPath + "/"
            return resolved.path(percentEncoded: false).hasPrefix(base)
        }
        var isDirectory: ObjCBool = false
        guard allowed, FileManager.default.fileExists(atPath: resolved.path, isDirectory: &isDirectory), !isDirectory.boolValue else {
            logger.info("Refused asset request outside readable roots: \(url.path(percentEncoded: false), privacy: .private)")
            return nil
        }
        return resolved
    }

    private func fail(_ task: any WKURLSchemeTask, code: Int) {
        task.didFailWithError(NSError(domain: NSURLErrorDomain, code: code))
    }
}
