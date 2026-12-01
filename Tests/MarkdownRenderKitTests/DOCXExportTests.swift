import AppKit
import Foundation
import Testing
@testable import MarkdownRenderKit

/// Export as Word (spec §19.12, §19.18: opens with textutil; heading styles), written in-house.
@MainActor
@Suite(.serialized) struct DOCXExportTests {
    func export(_ fixture: String) async throws -> Data {
        let url = FixtureCorpus.root.appending(path: fixture)
        guard case .page(let html, _, _) = DocumentLoader.prepare(fileURL: url) else { throw CocoaError(.fileReadCorruptFile) }
        let source = try String(contentsOf: url, encoding: .utf8)
        let rendered = MarkdownRenderer(options: .init(profile: .fileView)).render(source)
        return try await DOCXExporter.export(page: html, documentURL: url, metadata: ExportMetadata.make(source: source, firstHeading: rendered.title, fileURL: url))
    }

    func parts(_ docx: Data) throws -> (folder: URL, files: [String: Data]) {
        let folder = FileManager.default.temporaryDirectory.appending(path: "docx-\(UUID().uuidString)", directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        try docx.write(to: folder.appending(path: "out.docx"))
        let unzip = Process()
        unzip.executableURL = URL(fileURLWithPath: "/usr/bin/unzip")
        unzip.arguments = ["-q", folder.appending(path: "out.docx").path, "-d", folder.appending(path: "x").path]
        try unzip.run()
        unzip.waitUntilExit()
        var files: [String: Data] = [:]
        let root = folder.appending(path: "x")
        for path in FileManager.default.subpaths(atPath: root.path) ?? [] {
            var isDirectory: ObjCBool = false
            guard FileManager.default.fileExists(atPath: root.appending(path: path).path, isDirectory: &isDirectory), !isDirectory.boolValue else { continue }
            files[path] = try Data(contentsOf: root.appending(path: path))
        }
        return (folder, files)
    }

    func textutil(_ arguments: [String]) throws -> String {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/usr/bin/textutil")
        process.arguments = arguments
        let pipe = Pipe()
        process.standardOutput = pipe
        process.standardError = pipe
        try process.run()
        let output = pipe.fileHandleForReading.readDataToEndOfFile()
        process.waitUntilExit()
        return String(decoding: output, as: UTF8.self)
    }

    @Test func bookHasHeadingStylesTablesListsAndImages() async throws {
        let docx = try await export("export/book.md")
        let (folder, files) = try parts(docx)
        defer { try? FileManager.default.removeItem(at: folder) }
        // Every XML part is well-formed.
        for (path, data) in files where path.hasSuffix(".xml") || path.hasSuffix(".rels") {
            #expect(throws: Never.self, "\(path)") { _ = try XMLDocument(data: data) }
        }
        let document = String(decoding: try #require(files["word/document.xml"]), as: UTF8.self)
        let styles = String(decoding: try #require(files["word/styles.xml"]), as: UTF8.self)
        #expect(document.components(separatedBy: #"<w:pStyle w:val="Heading1"/>"#).count - 1 == 3, "three parts, Heading 1")
        #expect(document.contains(#"<w:pStyle w:val="Heading2"/>"#))
        #expect(styles.contains(#"<w:name w:val="heading 1"/>"#) && styles.contains(#"<w:outlineLvl w:val="0"/>"#), "Word's built-in heading style, in the navigation pane")
        #expect(document.contains("<w:tbl>") && document.contains("<w:tblHeader/>"), "a native table with a header row")
        #expect(document.contains(#"<w:jc w:val="right"/>"#), "column alignment")
        #expect(document.contains("<w:numPr>"), "list numbering")
        #expect(document.contains("☑") && document.contains("☐"))
        #expect(document.contains(#"<w:pStyle w:val="Code"/>"#) && styles.contains("Menlo"))
        #expect(document.components(separatedBy: "<w:drawing>").count - 1 == 2, "inline and display math as images")
        #expect(document.contains("w:anchor=\"h_part_two\"") && document.contains("w:name=\"h_part_two\""), "in-document links go to bookmarks")
        #expect(!document.contains("other.md"), "local file links are plain text")
        #expect(document.contains("r:id=\"rIdLink1\""), "web links are hyperlinks")
        let rels = String(decoding: try #require(files["word/_rels/document.xml.rels"]), as: UTF8.self)
        #expect(rels.contains(#"Target="https://example.com" TargetMode="External""#))
        #expect(files.keys.contains("word/media/image1.png"))
        let core = String(decoding: try #require(files["docProps/core.xml"]), as: UTF8.self)
        #expect(core.contains("<dc:title>A Small Book</dc:title>") && core.contains("<dc:creator>Ada Example</dc:creator>"))
        // Other readers open it: textutil, and AppKit's own Word reader (table structure, images).
        let file = folder.appending(path: "out.docx")
        #expect(try textutil(["-info", file.path]).contains("Office Open XML"))
        let text = try textutil(["-convert", "txt", "-stdout", file.path])
        #expect(text.contains("Part Two") && text.contains("Configure"))
        let attributed = try NSAttributedString(url: file, options: [.documentType: NSAttributedString.DocumentType.officeOpenXML], documentAttributes: nil)
        var tables = 0, attachments = 0
        attributed.enumerateAttributes(in: NSRange(location: 0, length: attributed.length)) { attributes, _, _ in
            if let style = attributes[.paragraphStyle] as? NSParagraphStyle, style.textBlocks.contains(where: { $0 is NSTextTableBlock }) { tables += 1 }
            if attributes[.attachment] != nil { attachments += 1 }
        }
        #expect(tables > 0, "AppKit reads the table back as a table")
        _ = attachments // AppKit's Word importer doesn't load DrawingML pictures; images are checked in the package above
    }

    @Test func showcaseEmbedsImagesAndDiagrams() async throws {
        let docx = try await export("showcase/README.md")
        let (folder, files) = try parts(docx)
        defer { try? FileManager.default.removeItem(at: folder) }
        let document = String(decoding: try #require(files["word/document.xml"]), as: UTF8.self)
        let images = files.keys.filter { $0.hasPrefix("word/media/") }
        #expect(images.count >= 3, "the icon and the diagrams: \(images.sorted())")
        #expect(document.contains("descr=\"Proofsheet icon\""), "alt text kept")
    }

    @Test func exportingTwiceGivesIdenticalBytes() async throws {
        let first = try await export("export/book.md")
        let second = try await export("export/book.md")
        #expect(first == second)
    }
}
