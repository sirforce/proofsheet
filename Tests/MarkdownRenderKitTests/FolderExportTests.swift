import AppKit
import Foundation
import PDFKit
import Testing
@testable import MarkdownRenderKit

/// Export a folder as one document (spec §21.8).
@MainActor
@Suite(.serialized) struct FolderExportTests {
    let root = FixtureCorpus.root.appending(path: "export/folder-book")
    var documents: [(path: String, source: String)] {
        ["README.md", "chapters/guide.md", "reference.md"].map { ($0, (try? String(contentsOf: root.appending(path: $0), encoding: .utf8)) ?? "") }
    }

    @Test func combinesInOrderWithLinksWithinTheDocument() {
        let combined = FolderExport.combine(documents)
        #expect(combined.files.map(\.path) == ["README.md", "chapters/guide.md", "reference.md"])
        #expect(combined.files.map(\.title) == ["Handbook", "Guide", "Reference"])
        #expect(combined.files.map(\.headingCount) == [1, 2, 2])
        let markdown = combined.markdown
        #expect(markdown.hasPrefix("<div id=\"ps-folder-file-1\" title=\"README.md\"></div>\n\n# Handbook"))
        #expect(markdown.contains("[guide](#ps-folder-file-2)"), "a link to a file goes to its start")
        #expect(markdown.contains("[setup steps](#setup)"), "the guide's Setup is the first one")
        #expect(markdown.contains("[reference setup](#setup-1)"), "the reference's Setup is numbered in the whole document")
        #expect(markdown.contains("[top](#guide)"))
        #expect(markdown.contains("[handbook](#ps-folder-file-1)"))
        #expect(markdown.contains("![The same orange](images/orange.png)"), "images from the folder's top")
        #expect(!markdown.contains("title: Reference"), "front matter isn't part of the book")
        #expect(markdown.contains("<https://example.com>"))
        #expect(FolderExport.combine(documents).markdown == markdown, "deterministic")
    }

    @Test func everyLinkResolvesInTheCombinedDocument() {
        let combined = FolderExport.combine(documents)
        let rendered = MarkdownRenderer(options: .init(profile: .fileView, showFrontMatter: false)).render(combined.markdown)
        let ids = Set(rendered.headings.map(\.anchor) + combined.files.map(\.marker))
        let fragments = combined.markdown.matches(of: /\]\(#([^)]+)\)/).map { String($0.1) }
        #expect(!fragments.isEmpty)
        for fragment in fragments { #expect(ids.contains(fragment), "#\(fragment)") }
        #expect(rendered.html.contains("id=\"user-content-ps-folder-file-2\""), "markers keep their ids")
    }

    @Test func epubHasAChapterPerFileAndPassesEPUBCheck() async throws {
        let epub = try await FolderExport.exportEPUB(root: root, documents: documents, metadata: ExportMetadata(title: "folder-book"))
        let checker = EPUBExportTests()
        let result = try checker.check(epub)
        #expect(result.status == 0, "\(result.report)")
        let files = try checker.entries(epub)
        #expect(files.keys.contains("OEBPS/chapter-3.xhtml") && !files.keys.contains("OEBPS/chapter-4.xhtml"), "\(files.keys.sorted())")
        let one = String(decoding: try #require(files["OEBPS/chapter-1.xhtml"]), as: UTF8.self)
        #expect(one.contains("href=\"chapter-2.xhtml#user-content-ps-folder-file-2\""), "links between files point at their chapter")
        #expect(one.contains("href=\"chapter-2.xhtml#user-content-setup\""))
        #expect(files.keys.contains("OEBPS/images/image-1.png"), "the image is embedded once: \(files.keys.sorted())")
        let nav = String(decoding: try #require(files["OEBPS/nav.xhtml"]), as: UTF8.self)
        #expect(nav.contains(">Guide<") && nav.contains(">Reference<"))
        let again = try await FolderExport.exportEPUB(root: root, documents: documents, metadata: ExportMetadata(title: "folder-book"))
        #expect(again == epub, "deterministic")
    }

    @Test func pdfStartsEachFileOnANewPageWithBookmarksPerFileAndHeading() async throws {
        let combined = FolderExport.combine(documents)
        let info = NSPrintInfo()
        info.paperSize = NSSize(width: 612, height: 792)
        let job = PrintJob(content: .page(FolderExport.page(for: combined, title: "folder-book")), title: "folder-book",
                           documentURL: FolderExport.documentURL(in: root), printInfo: info, options: .init(), allowRemoteImages: false)
        #expect(await job.prepare())
        let out = FileManager.default.temporaryDirectory.appending(path: "folder-\(UUID().uuidString).pdf")
        defer { try? FileManager.default.removeItem(at: out) }
        let result = try await PDFExporter.export(job, to: out, documentTitle: "folder-book", files: combined.files)
        let pdf = try #require(PDFDocument(url: out))
        #expect(result.pageCount == 3, "one short file per page")
        let pageOf = { (text: String) -> Int? in pdf.findString(text, withOptions: []).first?.pages.first.map { pdf.index(for: $0) } }
        #expect(pageOf("Start with the") == 0 && pageOf("Read the") == 1 && pageOf("Back to the") == 2)
        let outline = try #require(pdf.outlineRoot)
        let files = (0..<outline.numberOfChildren).compactMap { outline.child(at: $0) }
        #expect(files.map(\.label) == ["README.md", "chapters/guide.md", "reference.md"])
        #expect(files[1].numberOfChildren == 1 && files[1].child(at: 0)?.label == "Guide")
        #expect(files[1].child(at: 0)?.child(at: 0)?.label == "Setup")
        #expect(result.outlineEntries == 8)
        #expect(files[2].destination?.page.map { pdf.index(for: $0) } == 2)
    }
}
