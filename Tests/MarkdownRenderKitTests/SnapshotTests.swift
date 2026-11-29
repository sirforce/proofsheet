import AppKit
import CoreGraphics
import Foundation
import Testing
import WebKit
@testable import MarkdownRenderKit

/// Visual regression tests (spec §14): fixtures rendered through the production
/// WebRenderer in light and dark, compared with reviewed baselines in
/// Tests/Snapshots/. A missing or changed baseline fails and writes the new image to
/// build/snapshots/ for review; `scripts/accept-snapshots.sh` promotes reviewed images.
@MainActor
@Suite(.serialized) struct SnapshotTests {
    static let repo = FixtureCorpus.root.deletingLastPathComponent()
    static let baselines = repo.appending(path: "Tests/Snapshots", directoryHint: .isDirectory)
    static let output = repo.appending(path: "build/snapshots", directoryHint: .isDirectory)
    static let size = CGSize(width: 900, height: 1100)

    nonisolated static let diagramFixtures: [String] = {
        let dir = FixtureCorpus.root.appending(path: "mermaid")
        return ((try? FileManager.default.contentsOfDirectory(atPath: dir.path)) ?? [])
            .filter { $0.hasSuffix(".md") }.sorted().map { "mermaid/\($0)" }
    }()

    nonisolated static let pageFixtures = [
        "features/alerts.md", "features/code.md", "features/tables.md", "features/tasklists.md", "features/headings.md",
        "features/emoji.md", "features/math.md", "features/math-advanced.md", "quicklook/relative-image.md",
    ]

    func render(_ fixture: String, appearance: NSAppearance.Name) async throws -> CGImage {
        let url = FixtureCorpus.root.appending(path: fixture)
        guard case .page(let html, _, _) = DocumentLoader.prepare(fileURL: url) else { throw CocoaError(.fileReadCorruptFile) }
        let window = NSWindow(contentRect: CGRect(origin: .zero, size: Self.size), styleMask: [.borderless], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.appearance = NSAppearance(named: appearance)
        let renderer = WebRenderer(configuration: .init(readableRoots: [url.deletingLastPathComponent()]), frame: CGRect(origin: .zero, size: Self.size))
        renderer.webView.appearance = NSAppearance(named: appearance)
        window.contentView = renderer.webView
        defer { renderer.tearDown(); window.close() }
        renderer.load(page: html, documentURL: url)
        _ = try #require(await renderer.waitForRenderComplete(timeout: .seconds(30)))
        _ = try? await renderer.webView.evaluateJavaScript("new Promise(r => requestAnimationFrame(() => requestAnimationFrame(() => r(1))))")
        let config = WKSnapshotConfiguration()
        config.afterScreenUpdates = true
        config.snapshotWidth = NSNumber(value: Double(Self.size.width)) // 1× for compact baselines
        let image = try await renderer.webView.takeSnapshot(configuration: config)
        return try #require(image.cgImage(forProposedRect: nil, context: nil, hints: nil))
    }

    /// Fraction of pixels whose channels differ by more than `threshold` (0–255).
    static func difference(_ a: CGImage, _ b: CGImage, threshold: Int = 24) -> Double {
        guard a.width == b.width, a.height == b.height else { return 1 }
        func pixels(_ image: CGImage) -> [UInt8] {
            var data = [UInt8](repeating: 0, count: image.width * image.height * 4)
            let context = CGContext(data: &data, width: image.width, height: image.height, bitsPerComponent: 8,
                                    bytesPerRow: image.width * 4, space: CGColorSpace(name: CGColorSpace.sRGB)!,
                                    bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
            context.draw(image, in: CGRect(x: 0, y: 0, width: image.width, height: image.height))
            return data
        }
        let pa = pixels(a), pb = pixels(b)
        var different = 0
        for i in stride(from: 0, to: pa.count, by: 4) {
            if abs(Int(pa[i]) - Int(pb[i])) > threshold || abs(Int(pa[i + 1]) - Int(pb[i + 1])) > threshold
                || abs(Int(pa[i + 2]) - Int(pb[i + 2])) > threshold { different += 1 }
        }
        return Double(different) / Double(a.width * a.height)
    }

    static func png(_ image: CGImage) -> Data? {
        NSBitmapImageRep(cgImage: image).representation(using: .png, properties: [:])
    }

    func check(_ fixture: String) async throws {
        try FileManager.default.createDirectory(at: Self.output, withIntermediateDirectories: true)
        for (name, appearance) in [("light", NSAppearance.Name.aqua), ("dark", .darkAqua)] {
            let file = fixture.replacingOccurrences(of: "/", with: "-").replacingOccurrences(of: ".md", with: "-\(name).png")
            let image = try await render(fixture, appearance: appearance)
            try Self.png(image)?.write(to: Self.output.appending(path: file))
            let baselineURL = Self.baselines.appending(path: file)
            guard let source = CGImageSourceCreateWithURL(baselineURL as CFURL, nil),
                  let baseline = CGImageSourceCreateImageAtIndex(source, 0, nil) else {
                Issue.record("No baseline for \(file); review build/snapshots/\(file), then run scripts/accept-snapshots.sh")
                continue
            }
            let diff = Self.difference(image, baseline)
            #expect(diff <= 0.005, "\(file) differs from its baseline in \(String(format: "%.2f", diff * 100))% of pixels; see build/snapshots/\(file)")
        }
    }

    @Test(arguments: diagramFixtures)
    func diagram(_ fixture: String) async throws { try await check(fixture) }

    @Test(arguments: pageFixtures)
    func page(_ fixture: String) async throws { try await check(fixture) }
}
