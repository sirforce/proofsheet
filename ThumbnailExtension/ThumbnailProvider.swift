import AppKit
import MarkdownRenderKit
import QuickLookThumbnailing
import os
import WebKit

/// Finder thumbnails (spec §6): the top of the rendered document as a light page.
final class ThumbnailProvider: QLThumbnailProvider {
    /// Rendered page geometry: US Letter proportions at GitHub's reading width.
    static let pageSize = CGSize(width: 816, height: 1056)

    override func provideThumbnail(for request: QLFileThumbnailRequest, _ handler: @escaping (QLThumbnailReply?, Error?) -> Void) {
        let completion = ReplyBox(handler)
        let url = request.fileURL
        let maximum = request.maximumSize
        Task { @MainActor in
            let image = await ThumbnailRenderer.render(fileURL: url, pageSize: Self.pageSize)
            // Fit a portrait page inside the requested box.
            let aspect = Self.pageSize.width / Self.pageSize.height
            var size = CGSize(width: maximum.height * aspect, height: maximum.height)
            if size.width > maximum.width { size = CGSize(width: maximum.width, height: maximum.width / aspect) }
            guard let image else {
                completion.call(nil, CocoaError(.fileReadCorruptFile))
                return
            }
            let reply = QLThumbnailReply(contextSize: size, currentContextDrawing: { () -> Bool in
                NSColor.white.setFill()
                CGRect(origin: .zero, size: size).fill()
                image.draw(in: CGRect(origin: .zero, size: size))
                return true
            })
            completion.call(reply, nil)
        }
    }
}

/// The Quick Look handler isn't Sendable; it is safe to call exactly once from any thread.
private final class ReplyBox: @unchecked Sendable {
    private let handler: (QLThumbnailReply?, Error?) -> Void
    init(_ handler: @escaping (QLThumbnailReply?, Error?) -> Void) { self.handler = handler }
    func call(_ reply: QLThumbnailReply?, _ error: Error?) { handler(reply, error) }
}

@MainActor
enum ThumbnailRenderer {
    private static let logger = MarkdownRenderKit.logger(category: "thumbnail")
    private static let budget: Duration = .milliseconds(450)
    private static let fullRenderBudget: Duration = .seconds(2)

    /// One warm web view per extension process, reused for consecutive requests
    /// (Finder asks for many thumbnails at once). Requests run one at a time.
    private static var window: NSWindow?
    private static var renderer: WebRenderer?
    private static var queueTail: Task<Void, Never>?

    static func render(fileURL: URL, pageSize: CGSize) async -> NSImage? {
        let previous = queueTail
        let job = Task { @MainActor () -> NSImage? in
            await previous?.value
            return await renderNow(fileURL: fileURL, pageSize: pageSize)
        }
        queueTail = Task { _ = await job.value }
        return await job.value
    }

    private static func sharedRenderer(pageSize: CGSize) -> WebRenderer {
        if let renderer { return renderer }
        let window = NSWindow(contentRect: CGRect(origin: .zero, size: pageSize), styleMask: [.borderless], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false // ARC owns it
        window.appearance = NSAppearance(named: .aqua) // thumbnails are always light (spec §6)
        // Readable root is the user's home (the extension's sandbox exception); the
        // scheme handler is reconfigured per document below.
        let renderer = WebRenderer(configuration: .init(), frame: CGRect(origin: .zero, size: pageSize))
        renderer.webView.appearance = NSAppearance(named: .aqua)
        window.contentView = renderer.webView
        renderer.prewarm()
        self.window = window
        self.renderer = renderer
        return renderer
    }

    private static func renderNow(fileURL: URL, pageSize: CGSize) async -> NSImage? {
        let clock = ContinuousClock()
        let start = clock.now
        let parse = Task.detached(priority: .userInitiated) {
            // Thumbnails never load remote images; only the top of a huge file matters.
            let settings = ProofsheetSettings.load()
            return DocumentLoader.prepare(fileURL: fileURL,
                                   pageOptions: .init(allowRemoteImages: false, renderMermaid: settings.renderMermaid, renderMath: settings.renderMath),
                                   limits: .init(truncateAbove: 256 * 1024, truncatedLength: 128 * 1024))
        }
        let renderer = sharedRenderer(pageSize: pageSize)
        renderer.readableRoots = [fileURL.deletingLastPathComponent()]

        guard case .page(let html, let document, _) = await parse.value else { return nil }
        renderer.load(page: html, documentURL: fileURL)
        guard await renderer.waitForContent(timeout: .seconds(3)) != nil else {
            discardRenderer()
            return nil
        }
        // Diagrams and math must finish, or the thumbnail would show diagram source / blank math.
        let needsFullRender = document.features.mermaid || document.features.math
        let remaining = (needsFullRender ? Self.fullRenderBudget : budget) - (clock.now - start)
        if remaining > .zero { _ = await renderer.waitForRenderComplete(timeout: remaining) }

        // Make sure layout and a paint have happened before snapshotting (cold starts can lag).
        _ = try? await renderer.webView.evaluateJavaScript(
            "new Promise(r => { document.body.offsetHeight; requestAnimationFrame(() => r(1)); setTimeout(() => r(0), 60) })")
        let configuration = WKSnapshotConfiguration()
        configuration.rect = CGRect(origin: .zero, size: pageSize)
        configuration.afterScreenUpdates = true
        // WebKit can return a snapshot before the new page has painted (especially when the
        // warm web view is reused); retry briefly until it isn't blank.
        var image = try? await renderer.webView.takeSnapshot(configuration: configuration)
        var attempts = 0
        while let current = image, Self.isBlank(current), attempts < 5 {
            attempts += 1
            try? await Task.sleep(for: .milliseconds(150))
            image = try? await renderer.webView.takeSnapshot(configuration: configuration)
        }
        let elapsed = clock.now - start
        logger.info("Thumbnail rendered in \(Int(elapsed.components.seconds * 1000 + elapsed.components.attoseconds / 1_000_000_000_000_000), privacy: .public) ms")
        return image
    }

    /// True when a downscaled copy has no visible ink (a page that hasn't painted yet).
    static func isBlank(_ image: NSImage) -> Bool {
        guard let cg = image.cgImage(forProposedRect: nil, context: nil, hints: nil) else { return true }
        let side = 24
        var pixels = [UInt8](repeating: 0, count: side * side * 4)
        guard let context = CGContext(data: &pixels, width: side, height: side, bitsPerComponent: 8, bytesPerRow: side * 4,
                                      space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return false }
        context.interpolationQuality = .medium
        context.draw(cg, in: CGRect(x: 0, y: 0, width: side, height: side))
        let darkest = stride(from: 0, to: pixels.count, by: 4).map { min(pixels[$0], pixels[$0 + 1], pixels[$0 + 2]) }.min() ?? 255
        return darkest > 245
    }

    private static func discardRenderer() {
        renderer?.tearDown()
        window?.close()
        renderer = nil
        window = nil
    }
}
