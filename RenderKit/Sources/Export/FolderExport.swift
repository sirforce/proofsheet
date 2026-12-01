import AppKit
import Foundation

/// Export a folder as one document (spec §21.8): the folder's Markdown files, in the Files
/// pane's order, combined into one Markdown document at the folder's top. Each file starts with
/// a marker (`<div id="ps-folder-file-N">`) that chapters and page breaks follow; links between the files
/// become links within the document (to the file's marker or to the heading's anchor in the
/// combined document), and local images and other files are linked from the folder's top.
public enum FolderExport {
    public struct File: Sendable, Equatable {
        public var path: String
        /// The first heading, or the file name without its extension.
        public var title: String
        /// How many of the combined document's anchored headings belong to this file.
        public var headingCount: Int
        /// The marker's id (without `user-content-`).
        public var marker: String
    }

    public struct Combined: Sendable {
        public var markdown: String
        public var files: [File]
    }

    public static let markerPrefix = "ps-folder-file-"

    public static func combine(_ documents: [(path: String, source: String)]) -> Combined {
        let renderer = MarkdownRenderer(options: .init(profile: .fileView, showFrontMatter: false))
        // Front matter belongs to each file, not the book; line endings as LF.
        let bodies = documents.map { document -> (path: String, body: String) in
            let text = document.source.replacingOccurrences(of: "\r\n", with: "\n").replacingOccurrences(of: "\r", with: "\n")
            return (document.path, FrontMatter.split(text)?.1 ?? text)
        }
        let markers = bodies.indices.map { "\(markerPrefix)\($0 + 1)" }
        func assemble(_ texts: [String]) -> String {
            zip(bodies, zip(markers, texts)).map { file, pair in
                let title = file.path.replacingOccurrences(of: "&", with: "&amp;").replacingOccurrences(of: "\"", with: "&quot;")
                    .replacingOccurrences(of: "<", with: "&lt;")
                var body = pair.1
                while body.hasSuffix("\n") { body.removeLast() }
                return "<div id=\"\(pair.0)\" title=\"\(title)\"></div>\n\n" + body + "\n"
            }.joined(separator: "\n")
        }

        // Each file's own anchors, and the same headings' anchors in the combined document
        // (GitHub numbers repeated slugs across the whole document: install, install-1…).
        let own = bodies.map { renderer.render($0.body).headings }
        let combinedHeadings = renderer.render(assemble(bodies.map(\.body))).headings
        var anchors: [String: [String: String]] = [:] // path → own anchor → combined anchor
        var offset = 0
        for (index, file) in bodies.enumerated() {
            var map: [String: String] = [:]
            for (k, heading) in own[index].enumerated() where offset + k < combinedHeadings.count {
                map[heading.anchor.lowercased()] = map[heading.anchor.lowercased()] ?? combinedHeadings[offset + k].anchor
            }
            anchors[file.path] = map
            offset += own[index].count
        }
        let markerOf = Dictionary(zip(bodies.map(\.path), markers), uniquingKeysWith: { first, _ in first })

        // Rewrite each file's link destinations for its new place.
        let rewritten = bodies.map { file -> String in
            let directory = (file.path as NSString).deletingLastPathComponent
            let text = file.body as NSString
            var edits: [(NSRange, String)] = []
            var seen = Set<Int>()
            for link in LinkExtractor.extract(file.body).links {
                guard let range = link.range, range.length > 0, NSMaxRange(range) <= text.length, seen.insert(range.location).inserted else { continue }
                let written = text.substring(with: range).trimmingCharacters(in: .whitespaces)
                var replacement: String?
                if written.hasPrefix("#") {
                    let fragment = String(written.dropFirst()).removingPercentEncoding ?? String(written.dropFirst())
                    replacement = anchor(fragment, in: anchors[file.path]).map { "#" + $0 }
                } else if let destination = LinkUpdater.destination(written, in: directory) {
                    if let marker = markerOf[destination.resolved] {
                        replacement = "#" + (destination.fragment.flatMap { anchor($0, in: anchors[destination.resolved]) } ?? marker)
                    } else {
                        replacement = LinkUpdater.rewrite(written, from: directory, to: "", moves: [])
                    }
                }
                if let replacement, replacement != written { edits.append((range, replacement)) }
            }
            let mutable = NSMutableString(string: file.body)
            for (range, replacement) in edits.sorted(by: { $0.0.location > $1.0.location }) { mutable.replaceCharacters(in: range, with: replacement) }
            return mutable as String
        }

        let files = bodies.enumerated().map { index, file in
            File(path: file.path,
                 title: own[index].first?.text ?? ((file.path as NSString).lastPathComponent as NSString).deletingPathExtension,
                 headingCount: own[index].count, marker: markers[index])
        }
        return Combined(markdown: assemble(rewritten), files: files)
    }

    static func anchor(_ fragment: String, in map: [String: String]?) -> String? {
        var key = fragment.lowercased()
        if key.hasPrefix("user-content-") { key.removeFirst("user-content-".count) }
        return map?[key]
    }
}

extension FolderExport {
    /// The combined document as a viewer page (rendered like a single file).
    public static func page(for combined: Combined, title: String) -> String {
        let rendered = MarkdownRenderer(options: .init(profile: .fileView, showFrontMatter: false)).render(combined.markdown)
        return PageTemplate.page(for: rendered, title: title)
    }

    /// Where the combined document lives (the folder's top), for images and the renderer's
    /// readable folder. Never written.
    public static func documentURL(in root: URL) -> URL { root.appending(path: ".proofsheet-folder-export.md") }

    /// The folder as one EPUB: a chapter per file (spec §21.8).
    @MainActor
    public static func exportEPUB(root: URL, documents: [(path: String, source: String)], metadata: ExportMetadata) async throws -> Data {
        let combined = combine(documents)
        return try await HTMLExporter.exportEPUB(page: page(for: combined, title: metadata.title), documentURL: documentURL(in: root), metadata: metadata)
    }
}

extension FolderExport {
    /// The folder as one PDF (spec §21.8): a page per file, a bookmark per file and heading.
    @MainActor
    public static func exportPDF(root: URL, documents: [(path: String, source: String)], title: String, printInfo: NSPrintInfo,
                                 options: PrintOptions, allowRemoteImages: Bool, to destination: URL) async throws -> PDFExporter.Result {
        let combined = combine(documents)
        let job = PrintJob(content: .page(page(for: combined, title: title)), title: title, documentURL: documentURL(in: root),
                           printInfo: printInfo, options: options, allowRemoteImages: allowRemoteImages)
        guard await job.prepare() else { throw StandaloneHTML.ExportError.renderFailed }
        return try await PDFExporter.export(job, to: destination, documentTitle: title, files: combined.files)
    }

    /// The Markdown files of a folder as the scanner lists them (folders first, by name; ignored
    /// files left out), read from disk. Files that aren't readable text are skipped.
    public static func documents(inFolder root: URL) -> [(path: String, source: String)] {
        FolderScanner.scan(root).filePaths.compactMap { path in
            guard let data = try? Data(contentsOf: root.appending(path: path)), data.count <= FolderIndex.sizeLimit,
                  let text = TextDecoding.decode(data) else { return nil }
            return (path, text)
        }
    }
}
