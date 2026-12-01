import Foundation
import Testing
@testable import MarkdownRenderKit

/// Export as EPUB (spec §19.12, §19.18: passes epubcheck; deterministic).
@MainActor
@Suite(.serialized) struct EPUBExportTests {
    static let epubcheck = FixtureCorpus.root.deletingLastPathComponent().appending(path: "build/tools/epubcheck-5.4.0/epubcheck.jar")

    func export(_ fixture: String) async throws -> Data {
        let url = FixtureCorpus.root.appending(path: fixture)
        guard case .page(let html, _, _) = DocumentLoader.prepare(fileURL: url) else { throw CocoaError(.fileReadCorruptFile) }
        let source = try String(contentsOf: url, encoding: .utf8)
        let rendered = MarkdownRenderer(options: .init(profile: .fileView)).render(source)
        let metadata = ExportMetadata.make(source: source, firstHeading: rendered.title, fileURL: url)
        return try await HTMLExporter.exportEPUB(page: html, documentURL: url, metadata: metadata)
    }

    /// Runs W3C EPUBCheck (test-time tool: scripts/fetch-epubcheck.sh); returns its messages.
    func check(_ epub: Data) throws -> (status: Int32, report: String) {
        guard FileManager.default.fileExists(atPath: Self.epubcheck.path) else {
            Issue.record("EPUBCheck missing: run scripts/fetch-epubcheck.sh")
            return (-1, "")
        }
        let file = FileManager.default.temporaryDirectory.appending(path: "check-\(UUID().uuidString).epub")
        try epub.write(to: file)
        defer { try? FileManager.default.removeItem(at: file) }
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/usr/bin/env")
        process.arguments = ["java", "-jar", Self.epubcheck.path, file.path]
        let pipe = Pipe()
        process.standardOutput = pipe
        process.standardError = pipe
        try process.run()
        let output = pipe.fileHandleForReading.readDataToEndOfFile()
        process.waitUntilExit()
        return (process.terminationStatus, String(decoding: output, as: UTF8.self))
    }

    func entries(_ epub: Data) throws -> [String: Data] {
        let folder = FileManager.default.temporaryDirectory.appending(path: "epub-\(UUID().uuidString)", directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        try epub.write(to: folder.appending(path: "book.epub"))
        let unzip = Process()
        unzip.executableURL = URL(fileURLWithPath: "/usr/bin/unzip")
        unzip.arguments = ["-q", folder.appending(path: "book.epub").path, "-d", folder.appending(path: "x").path]
        try unzip.run()
        unzip.waitUntilExit()
        var result: [String: Data] = [:]
        let root = folder.appending(path: "x")
        for path in FileManager.default.subpaths(atPath: root.path) ?? [] {
            var isDirectory: ObjCBool = false
            guard FileManager.default.fileExists(atPath: root.appending(path: path).path, isDirectory: &isDirectory), !isDirectory.boolValue else { continue }
            result[path] = try Data(contentsOf: root.appending(path: path))
        }
        return result
    }

    @Test func bookPassesEPUBCheckWithChaptersNavigationAndMetadata() async throws {
        let epub = try await export("export/book.md")
        let result = try check(epub)
        #expect(result.status == 0, "\(result.report)")
        let files = try entries(epub)
        #expect(files.keys.contains("OEBPS/chapter-3.xhtml") && !files.keys.contains("OEBPS/chapter-4.xhtml"), "split at H1: \(files.keys.sorted())")
        let opf = String(decoding: try #require(files["OEBPS/content.opf"]), as: UTF8.self)
        #expect(opf.contains("<dc:title>A Small Book</dc:title>"))
        #expect(opf.contains("<dc:creator>Ada Example</dc:creator>"))
        #expect(opf.contains("<dc:date>2026-11-30</dc:date>"))
        #expect(opf.contains("2026-11-30T00:00:00Z"))
        let nav = String(decoding: try #require(files["OEBPS/nav.xhtml"]), as: UTF8.self)
        #expect(nav.contains("Part Two") && nav.contains("chapter-1.xhtml#") && nav.contains(">Setup<"))
        let one = String(decoding: try #require(files["OEBPS/chapter-1.xhtml"]), as: UTF8.self)
        #expect(one.contains("href=\"chapter-2.xhtml#"), "a link to another chapter points at its file")
        #expect(one.contains("<table") && one.contains("text-align: right"), "table alignment as CSS")
        let two = String(decoding: try #require(files["OEBPS/chapter-2.xhtml"]), as: UTF8.self)
        #expect(two.contains("<svg") && two.contains("aria-label"), "math as labeled SVG")
        #expect(!two.contains("other.md"), "links to local files become text")
        #expect(two.contains("https://example.com"))
        #expect(opf.contains("properties=\"svg\""))
    }

    @Test func showcasePassesEPUBCheckWithImagesAndDiagrams() async throws {
        let epub = try await export("showcase/README.md")
        let result = try check(epub)
        #expect(result.status == 0, "\(result.report)")
        let files = try entries(epub)
        #expect(files.keys.contains("OEBPS/images/image-1.png"), "the icon is in the book: \(files.keys.sorted())")
        let chapters = files.filter { $0.key.hasPrefix("OEBPS/chapter-") }.map { String(decoding: $0.value, as: UTF8.self) }
        #expect(chapters.contains { $0.contains("class=\"ps-mermaid\"") }, "diagrams as SVG")
    }

    @Test func exportingTwiceGivesIdenticalBytes() async throws {
        let first = try await export("export/book.md")
        let second = try await export("export/book.md")
        #expect(first == second)
    }
}
