import AppKit

/// What Shortcuts actions and Finder services do with a Markdown file (spec §19.14): convert it
/// with the same exporters as File ▸ Export As, or read headings, front matter, link problems and
/// a word count. UI-free; offscreen rendering only.
@MainActor
public enum MarkdownConverter {
    public enum Format: String, Sendable, CaseIterable {
        case pdf, html, word, epub
        public var fileExtension: String {
            switch self { case .pdf: "pdf"; case .html: "html"; case .word: "docx"; case .epub: "epub" }
        }
    }

    public enum ConversionError: LocalizedError {
        case unreadable(String)
        public var errorDescription: String? {
            switch self { case .unreadable(let reason): reason }
        }
    }

    /// A folder as one document (spec §21.10, the Export Markdown Folder action): PDF or EPUB,
    /// made as File ▸ Export Folder As makes it, from the files on disk.
    public static func convertFolder(_ root: URL, to format: Format, settings: ProofsheetSettings = .load()) async throws -> Data {
        let documents = FolderExport.documents(inFolder: root)
        guard !documents.isEmpty else {
            throw ConversionError.unreadable(String(localized: "“\(root.lastPathComponent)” has no Markdown files."))
        }
        let title = root.lastPathComponent
        switch format {
        case .epub:
            return try await FolderExport.exportEPUB(root: root, documents: documents, metadata: ExportMetadata(title: title))
        case .pdf:
            let info = (NSPrintInfo.shared.copy() as? NSPrintInfo) ?? NSPrintInfo()
            let temporary = FileManager.default.temporaryDirectory.appending(path: "convert-\(UUID().uuidString).pdf")
            defer { try? FileManager.default.removeItem(at: temporary) }
            _ = try await FolderExport.exportPDF(root: root, documents: documents, title: title, printInfo: info,
                                                 options: PrintOptions.defaults(from: settings),
                                                 allowRemoteImages: settings.loadRemoteImagesInViewer, to: temporary)
            return try Data(contentsOf: temporary)
        case .html, .word:
            throw ConversionError.unreadable(String(localized: "Folders export as PDF or EPUB."))
        }
    }

    /// The converted bytes, rendered offscreen as in the app (print settings for PDF, Settings ▸
    /// Export for HTML).
    public static func convert(fileURL: URL, to format: Format, settings: ProofsheetSettings = .load()) async throws -> Data {
        guard case .page(let html, let rendered, _) = DocumentLoader.prepare(fileURL: fileURL) else {
            throw ConversionError.unreadable(String(localized: "“\(fileURL.lastPathComponent)” isn't a Markdown document Proofsheet can read."))
        }
        let source = (try? Data(contentsOf: fileURL)).flatMap(TextDecoding.decode) ?? ""
        let metadata = ExportMetadata.make(source: source, firstHeading: rendered.title, fileURL: fileURL)
        let remote = settings.loadRemoteImagesInViewer
        switch format {
        case .html:
            let options = StandaloneHTML.Options(lightOnly: !settings.exportHTMLLightAndDark, embedImages: settings.exportHTMLEmbedImages)
            return Data(try await HTMLExporter.export(page: html, documentURL: fileURL, metadata: metadata, options: options, allowRemoteImages: remote).utf8)
        case .word:
            return try await DOCXExporter.export(page: html, documentURL: fileURL, metadata: metadata, allowRemoteImages: remote)
        case .epub:
            return try await HTMLExporter.exportEPUB(page: html, documentURL: fileURL, metadata: metadata, allowRemoteImages: remote)
        case .pdf:
            let info = (NSPrintInfo.shared.copy() as? NSPrintInfo) ?? NSPrintInfo()
            let job = PrintJob(content: .page(html), title: fileURL.lastPathComponent, documentURL: fileURL, printInfo: info,
                               options: PrintOptions.defaults(from: settings), allowRemoteImages: remote)
            guard await job.prepare() else { throw StandaloneHTML.ExportError.renderFailed }
            let temporary = FileManager.default.temporaryDirectory.appending(path: "convert-\(UUID().uuidString).pdf")
            defer { try? FileManager.default.removeItem(at: temporary) }
            _ = try await PDFExporter.export(job, to: temporary, documentTitle: metadata.title)
            return try Data(contentsOf: temporary)
        }
    }

    /// "level  title  #anchor" per heading.
    nonisolated public static func headings(of source: String) -> [String] {
        SearchDocument(path: "", source: source).headings.map { "\($0.level)\t\($0.text)\t#\($0.anchor)" }
    }

    /// Front matter as key → value (lists joined with ", "), in file order.
    nonisolated public static func frontMatter(of source: String) -> [(key: String, value: String)] {
        (FrontMatterProperties.read(source)?.properties ?? []).compactMap { property in
            switch property.value {
            case .scalar(let scalar): (property.key, scalar.value)
            case .flowList(let items, _), .blockList(let items, _, _): (property.key, items.map(\.value).joined(separator: ", "))
            default: nil
            }
        }
    }

    /// "line N: problem" for each link problem (the file's folder is the root, as for a single file).
    nonisolated public static func linkProblems(fileURL: URL, source: String) -> [String] {
        let checker = LinkChecker(root: fileURL.deletingLastPathComponent())
        return checker.check(path: fileURL.lastPathComponent, source: source).problems.map { "line \($0.line): \($0.message)" }
    }

    nonisolated public static func words(in source: String) -> Int { WordCount.count(markdown: source).words }
}
