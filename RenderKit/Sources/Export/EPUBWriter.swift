import CryptoKit
import Foundation
import UniformTypeIdentifiers

/// EPUB 3 (spec §19.12): XHTML chapters, a navigation document from the headings, GitHub's light
/// CSS, the document's images as files, and metadata from front matter, in a stored ZIP with
/// `mimetype` first. Deterministic: fixed ZIP timestamps, an identifier derived from the content,
/// and `dcterms:modified` from the front matter `date` (else a fixed date).
public enum EPUBWriter {
    public struct Heading: Sendable, Equatable {
        public var chapter: Int
        public var id: String
        public var level: Int
        public var text: String
        public init(chapter: Int, id: String, level: Int, text: String) {
            self.chapter = chapter
            self.id = id
            self.level = level
            self.text = text
        }
    }

    public static func make(chapters: [(title: String, xhtml: String)], headings: [Heading], mathStyle: String,
                            metadata: ExportMetadata, documentFolder: URL?) throws -> Data {
        var entries = [ZipWriter.Entry(path: "mimetype", data: Data("application/epub+zip".utf8))]
        entries.append(.init(path: "META-INF/container.xml", data: Data("""
        <?xml version="1.0" encoding="UTF-8"?>
        <container version="1.0" xmlns="urn:oasis:names:tc:opendocument:xmlns:container">
          <rootfiles>
            <rootfile full-path="OEBPS/content.opf" media-type="application/oebps-package+xml"/>
          </rootfiles>
        </container>

        """.utf8)))

        // Images: copied in as files (only from inside the document's folder), in first-use order.
        var images: [(source: String, name: String, type: String, data: Data)] = []
        var chapterFiles: [(name: String, title: String, xhtml: String)] = []
        for (index, chapter) in chapters.enumerated() {
            var xhtml = chapter.xhtml
            xhtml = replaceImages(in: xhtml) { src in
                if let existing = images.first(where: { $0.source == src }) { return "images/" + existing.name }
                guard let folder = documentFolder, let file = localFile(src, in: folder),
                      let data = try? Data(contentsOf: file),
                      let type = UTType(filenameExtension: file.pathExtension), type.conforms(to: .image),
                      let mime = type.preferredMIMEType, ["image/png", "image/jpeg", "image/gif", "image/svg+xml", "image/webp"].contains(mime) else { return nil }
                let name = "image-\(images.count + 1).\(file.pathExtension.lowercased())"
                images.append((src, name, mime, data))
                return "images/" + name
            }
            let title = chapter.title.isEmpty ? (index == 0 ? metadata.title : "Part \(index + 1)") : chapter.title
            chapterFiles.append(("chapter-\(index + 1).xhtml", title, xhtml))
        }

        let language = metadata.language
        for file in chapterFiles {
            entries.append(.init(path: "OEBPS/" + file.name, data: Data(xhtmlPage(title: file.title, language: language, body: file.xhtml).utf8)))
        }
        entries.append(.init(path: "OEBPS/nav.xhtml", data: Data(navigation(chapters: chapterFiles.map { ($0.name, $0.title) }, headings: headings,
                                                                               language: language, title: metadata.title).utf8)))
        entries.append(.init(path: "OEBPS/style.css", data: Data(stylesheet(mathStyle: mathStyle).utf8)))
        for image in images { entries.append(.init(path: "OEBPS/images/" + image.name, data: image.data)) }

        // Package document
        let identifier = bookIdentifier(metadata: metadata, chapters: chapterFiles.map(\.xhtml))
        var manifest = [
            #"<item id="nav" href="nav.xhtml" media-type="application/xhtml+xml" properties="nav"/>"#,
            #"<item id="css" href="style.css" media-type="text/css"/>"#,
        ]
        for (index, file) in chapterFiles.enumerated() {
            var properties: [String] = []
            if file.xhtml.contains("<svg") { properties.append("svg") }
            if file.xhtml.contains("<math") { properties.append("mathml") }
            let attribute = properties.isEmpty ? "" : " properties=\"\(properties.joined(separator: " "))\""
            manifest.append(#"<item id="chapter-\#(index + 1)" href="\#(file.name)" media-type="application/xhtml+xml"\#(attribute)/>"#)
        }
        for (index, image) in images.enumerated() {
            manifest.append(#"<item id="image-\#(index + 1)" href="images/\#(image.name)" media-type="\#(image.type)"/>"#)
        }
        let spine = chapterFiles.indices.map { #"<itemref idref="chapter-\#($0 + 1)"/>"# }
        var meta = [
            #"<dc:identifier id="book-id">urn:uuid:\#(identifier)</dc:identifier>"#,
            "<dc:title>\(escape(metadata.title))</dc:title>",
            "<dc:language>\(escape(language))</dc:language>",
        ]
        if let author = metadata.author { meta.append("<dc:creator>\(escape(author))</dc:creator>") }
        let day = metadata.date.flatMap(validDay)
        if let day { meta.append("<dc:date>\(day)</dc:date>") }
        meta.append(#"<meta property="dcterms:modified">\#(day ?? "2000-01-01")T00:00:00Z</meta>"#)
        let opf = """
        <?xml version="1.0" encoding="UTF-8"?>
        <package xmlns="http://www.idpf.org/2007/opf" version="3.0" unique-identifier="book-id" xml:lang="\(escape(language))">
          <metadata xmlns:dc="http://purl.org/dc/elements/1.1/">
            \(meta.joined(separator: "\n    "))
          </metadata>
          <manifest>
            \(manifest.joined(separator: "\n    "))
          </manifest>
          <spine>
            \(spine.joined(separator: "\n    "))
          </spine>
        </package>

        """
        entries.insert(.init(path: "OEBPS/content.opf", data: Data(opf.utf8)), at: 2)
        return try ZipWriter.archive(entries)
    }

    // MARK: Pieces

    static func xhtmlPage(title: String, language: String, body: String) -> String {
        """
        <?xml version="1.0" encoding="UTF-8"?>
        <!DOCTYPE html>
        <html xmlns="http://www.w3.org/1999/xhtml" xmlns:epub="http://www.idpf.org/2007/ops" lang="\(escape(language))" xml:lang="\(escape(language))">
        <head>
        <meta charset="UTF-8"/>
        <title>\(escape(title))</title>
        <link rel="stylesheet" type="text/css" href="style.css"/>
        </head>
        <body>
        <article class="markdown-body">
        \(body)
        </article>
        </body>
        </html>

        """
    }

    static func navigation(chapters: [(name: String, title: String)], headings: [Heading], language: String, title: String) -> String {
        var items: [String] = []
        for (index, chapter) in chapters.enumerated() {
            let inChapter = headings.filter { $0.chapter == index + 1 && !$0.id.isEmpty }
            // The chapter's first heading is the chapter itself; the next level down are its entries.
            let top = inChapter.map(\.level).min() ?? 1
            let children = inChapter.dropFirst().filter { $0.level == top + 1 || ($0.level > top && inChapter.first?.level != top) }
            var item = #"<li><a href="\#(chapter.name)">\#(escape(chapter.title))</a>"#
            if !children.isEmpty {
                item += "<ol>" + children.map { #"<li><a href="\#(chapter.name)#\#(escape($0.id))">\#(escape($0.text))</a></li>"# }.joined() + "</ol>"
            }
            items.append(item + "</li>")
        }
        return """
        <?xml version="1.0" encoding="UTF-8"?>
        <!DOCTYPE html>
        <html xmlns="http://www.w3.org/1999/xhtml" xmlns:epub="http://www.idpf.org/2007/ops" lang="\(escape(language))" xml:lang="\(escape(language))">
        <head>
        <meta charset="UTF-8"/>
        <title>\(escape(title))</title>
        </head>
        <body>
        <nav epub:type="toc" id="toc">
        <h1>Contents</h1>
        <ol>
        \(items.joined(separator: "\n"))
        </ol>
        </nav>
        </body>
        </html>

        """
    }

    static func stylesheet(mathStyle: String) -> String {
        """
        \(epubSafeCSS(PageTemplate.lightCSS))
        .markdown-body { box-sizing: border-box; max-width: 980px; margin: 0 auto; padding: 1em; }
        .markdown-body .ps-mermaid { margin: 16px 0; text-align: center; }
        .markdown-body .ps-mermaid > svg { max-width: 100%; height: auto; }
        .markdown-body .math svg { vertical-align: middle; }
        .markdown-body .math.display { display: block; text-align: center; margin: 0 0 16px; }
        \(epubSafeCSS(StandaloneHTML.removingDarkMedia(mathStyle)))
        """
    }

    /// GitHub's stylesheet, minus what EPUB doesn't allow or EPUBCheck can't parse: `direction`
    /// declarations (CSS-001), `data:` image URLs (RSC-020: GitHub's octicon masks), and rules
    /// whose selectors use `:has(>…)` (link-card styles for github.com's UI).
    static func epubSafeCSS(_ css: String) -> String {
        var out = css.replacingOccurrences(of: #"(?m)^[ \t]*direction:[^;}]*;?[ \t]*\n"#, with: "", options: .regularExpression)
        out = out.replacingOccurrences(of: #"(?m)^[^\n{}]*url\("data:[^\n]*\n"#, with: "", options: .regularExpression)
        while let has = out.range(of: ":has(") {
            // The rule's selector starts after the previous block boundary.
            let start = out[..<has.lowerBound].lastIndex(where: { $0 == "}" || $0 == "{" }).map { out.index(after: $0) } ?? out.startIndex
            guard let open = out[has.upperBound...].firstIndex(of: "{") else { break }
            var depth = 0
            var index = open
            var end: String.Index?
            while index < out.endIndex {
                if out[index] == "{" { depth += 1 }
                if out[index] == "}" { depth -= 1; if depth == 0 { end = out.index(after: index); break } }
                index = out.index(after: index)
            }
            guard let end else { break }
            out.removeSubrange(start..<end)
        }
        return out
    }

    /// Rewrites `<img … src="…" …/>`: `replacement` returns the new path, or nil to replace the
    /// image with its alt text (a missing or outside image can't be in the book).
    static func replaceImages(in xhtml: String, _ replacement: (String) -> String?) -> String {
        guard let regex = try? NSRegularExpression(pattern: #"<img\b[^>]*?/>"#, options: [.caseInsensitive]) else { return xhtml }
        let text = xhtml as NSString
        var result = ""
        var last = 0
        for match in regex.matches(in: xhtml, range: NSRange(location: 0, length: text.length)) {
            result += text.substring(with: NSRange(location: last, length: match.range.location - last))
            let tag = text.substring(with: match.range)
            let src = attribute("src", in: tag).map(HTMLEntities.decode) ?? ""
            if let path = replacement(src) {
                result += tag.replacingOccurrences(of: #"src="[^"]*""#, with: "src=\"\(escape(path))\"", options: .regularExpression)
            } else {
                result += "<span>\(escape(attribute("alt", in: tag).map(HTMLEntities.decode) ?? ""))</span>"
            }
            last = NSMaxRange(match.range)
        }
        result += text.substring(from: last)
        return result
    }

    static func attribute(_ name: String, in tag: String) -> String? {
        guard let range = tag.range(of: "\\b\(name)=\"([^\"]*)\"", options: .regularExpression) else { return nil }
        return String(tag[range].dropFirst(name.count + 2).dropLast())
    }

    static func localFile(_ src: String, in folder: URL) -> URL? {
        guard !src.isEmpty, !src.hasPrefix("//"), src.range(of: #"^[A-Za-z][A-Za-z0-9+.-]*:"#, options: .regularExpression) == nil else { return nil }
        let base = folder.standardizedFileURL.resolvingSymlinksInPath()
        let basePath = base.path(percentEncoded: false).hasSuffix("/") ? base.path(percentEncoded: false) : base.path(percentEncoded: false) + "/"
        let path = src.split(separator: "#", maxSplits: 1).first.map(String.init) ?? src
        let file = URL(fileURLWithPath: path.removingPercentEncoding ?? path, relativeTo: base).standardizedFileURL.resolvingSymlinksInPath()
        return file.path(percentEncoded: false).hasPrefix(basePath) ? file : nil
    }

    /// A UUID derived from the book's content (same book, same identifier).
    static func bookIdentifier(metadata: ExportMetadata, chapters: [String]) -> String {
        var hasher = SHA256()
        hasher.update(data: Data(metadata.title.utf8))
        for chapter in chapters { hasher.update(data: Data(chapter.utf8)) }
        var bytes = Array(hasher.finalize().prefix(16))
        bytes[6] = (bytes[6] & 0x0F) | 0x50 // version 5 style (name-based)
        bytes[8] = (bytes[8] & 0x3F) | 0x80
        let hex = bytes.map { String(format: "%02x", $0) }.joined()
        let parts = [hex.prefix(8), hex.dropFirst(8).prefix(4), hex.dropFirst(12).prefix(4), hex.dropFirst(16).prefix(4), hex.dropFirst(20)]
        return parts.map(String.init).joined(separator: "-")
    }

    /// `YYYY-MM-DD` from a front matter date (also accepts a full timestamp's day part).
    static func validDay(_ value: String) -> String? {
        let day = String(value.prefix(10))
        return day.range(of: #"^\d{4}-\d{2}-\d{2}$"#, options: .regularExpression) != nil ? day : nil
    }

    static func escape(_ text: String) -> String {
        text.replacingOccurrences(of: "&", with: "&amp;").replacingOccurrences(of: "<", with: "&lt;")
            .replacingOccurrences(of: ">", with: "&gt;").replacingOccurrences(of: "\"", with: "&quot;")
    }
}
