import AppKit
import Foundation
import PDFKit
import Testing
import WebKit
@testable import MarkdownRenderKit

/// Generates README/portfolio artifacts (PDF sample, diagram galleries). Runs only with
/// PROOFSHEET_SCREENSHOTS=1 in the test runner environment (TEST_RUNNER_PROOFSHEET_SCREENSHOTS=1).
@MainActor
@Suite(.serialized, .enabled(if: ProcessInfo.processInfo.environment["PROOFSHEET_SCREENSHOTS"] == "1"))
struct MarketingArtifactsTests {
    static let repo = FixtureCorpus.root.deletingLastPathComponent()
    static let images = repo.appending(path: "docs/images", directoryHint: .isDirectory)
    static let marketing = repo.appending(path: "build/marketing", directoryHint: .isDirectory)

    func png(_ image: NSImage, to url: URL) throws {
        let rep = try #require(image.tiffRepresentation.flatMap(NSBitmapImageRep.init(data:)))
        try #require(rep.representation(using: .png, properties: [:])).write(to: url)
    }

    @Test func showcasePDF() async throws {
        try FileManager.default.createDirectory(at: Self.marketing, withIntermediateDirectories: true)
        let url = FixtureCorpus.root.appending(path: "showcase/README.md")
        guard case .page(let html, _, _) = DocumentLoader.prepare(fileURL: url, limits: .unlimited) else { return }
        let info = NSPrintInfo()
        info.paperSize = NSSize(width: 612, height: 792)
        let job = PrintJob(content: .page(html), title: "README.md", documentURL: url, printInfo: info, options: .init(), allowRemoteImages: false)
        #expect(await job.prepare())
        let pdfURL = Self.marketing.appending(path: "Proofsheet-showcase.pdf")
        let result = try await PDFExporter.export(job, to: pdfURL, documentTitle: "Proofsheet for Markdown")
        print("MARKETING pdf pages=\(result.pageCount) bookmarks=\(result.outlineEntries)")
        let pdf = try #require(PDFDocument(url: pdfURL))

        // Pages side by side on a soft background.
        let count = min(3, pdf.pageCount)
        let pageSize = NSSize(width: 612 * 0.9, height: 792 * 0.9)
        let pad = 40.0
        let canvas = NSSize(width: pad + Double(count) * (pageSize.width + pad), height: pageSize.height + pad * 2)
        let image = NSImage(size: canvas)
        image.lockFocus()
        NSColor(calibratedRed: 0.93, green: 0.94, blue: 0.96, alpha: 1).setFill()
        NSRect(origin: .zero, size: canvas).fill()
        for index in 0..<count {
            let page = pdf.page(at: index)!
            let thumb = page.thumbnail(of: NSSize(width: pageSize.width * 2, height: pageSize.height * 2), for: .mediaBox)
            let rect = NSRect(x: pad + Double(index) * (pageSize.width + pad), y: pad, width: pageSize.width, height: pageSize.height)
            NSGraphicsContext.saveGraphicsState()
            let shadow = NSShadow()
            shadow.shadowBlurRadius = 14
            shadow.shadowOffset = NSSize(width: 0, height: -4)
            shadow.shadowColor = NSColor(white: 0, alpha: 0.2)
            shadow.set()
            NSColor.white.setFill()
            rect.fill()
            NSGraphicsContext.restoreGraphicsState()
            thumb.draw(in: rect)
        }
        image.unlockFocus()
        try png(image, to: Self.images.appending(path: "15-pdf-export.png"))
    }

    /// Renders a fixture and snapshots just its first Mermaid diagram.
    func diagram(_ fixture: String, dark: Bool) async throws -> NSImage? {
        let url = FixtureCorpus.root.appending(path: fixture)
        guard case .page(let html, _, _) = DocumentLoader.prepare(fileURL: url, limits: .unlimited) else { return nil }
        let size = CGSize(width: 900, height: 1100)
        let window = NSWindow(contentRect: CGRect(origin: .zero, size: size), styleMask: [.borderless], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        let appearance = NSAppearance(named: dark ? .darkAqua : .aqua)
        window.appearance = appearance
        let renderer = WebRenderer(configuration: .init(), frame: CGRect(origin: .zero, size: size))
        renderer.webView.appearance = appearance
        window.contentView = renderer.webView
        defer { renderer.tearDown(); window.close() }
        renderer.load(page: html, documentURL: url)
        _ = await renderer.waitForRenderComplete(timeout: .seconds(20))
        let frame = try await renderer.webView.callAsyncJavaScript(
            "const r = document.querySelector('.ps-mermaid')?.getBoundingClientRect(); return r ? [r.x, r.y, r.width, r.height] : null",
            arguments: [:], contentWorld: .page) as? [Double]
        guard let frame, frame.count == 4 else { return nil }
        let config = WKSnapshotConfiguration()
        config.rect = CGRect(x: frame[0], y: frame[1], width: frame[2], height: frame[3])
        config.afterScreenUpdates = true
        return try await renderer.webView.takeSnapshot(configuration: config)
    }

    @Test(arguments: [false, true])
    func mermaidGallery(dark: Bool) async throws {
        let fixtures = ["flowchart", "sequence", "class", "state", "er", "gantt", "pie", "mindmap", "gitgraph", "timeline", "architecture", "journey"]
        var tiles: [(String, NSImage)] = []
        for name in fixtures {
            if let image = try await diagram("mermaid/\(name).md", dark: dark) { tiles.append((name, image)) }
        }
        let cols = 4
        let cell = NSSize(width: 420, height: 300)
        let pad = 24.0
        let rows = Int(ceil(Double(tiles.count) / Double(cols)))
        let canvas = NSSize(width: pad + Double(cols) * (cell.width + pad), height: pad + Double(rows) * (cell.height + pad + 26))
        let background = dark ? NSColor(calibratedWhite: 0.11, alpha: 1) : NSColor(calibratedWhite: 0.97, alpha: 1)
        let text = dark ? NSColor(calibratedWhite: 0.85, alpha: 1) : NSColor(calibratedWhite: 0.25, alpha: 1)
        let image = NSImage(size: canvas)
        image.lockFocus()
        background.setFill()
        NSRect(origin: .zero, size: canvas).fill()
        for (index, (name, tile)) in tiles.enumerated() {
            let col = index % cols, row = index / cols
            let x = pad + Double(col) * (cell.width + pad)
            let top = canvas.height - pad - Double(row) * (cell.height + pad + 26)
            let scale = min(cell.width / tile.size.width, cell.height / tile.size.height, 1)
            let w = tile.size.width * scale, h = tile.size.height * scale
            tile.draw(in: NSRect(x: x + (cell.width - w) / 2, y: top - cell.height + (cell.height - h) / 2, width: w, height: h))
            let label = NSAttributedString(string: name, attributes: [.font: NSFont.systemFont(ofSize: 14, weight: .medium), .foregroundColor: text])
            label.draw(at: NSPoint(x: x + (cell.width - label.size().width) / 2, y: top - cell.height - 22))
        }
        image.unlockFocus()
        try png(image, to: Self.images.appending(path: dark ? "17-mermaid-gallery-dark.png" : "16-mermaid-gallery-light.png"))
        print("MARKETING gallery dark=\(dark) tiles=\(tiles.count)")
    }
}
