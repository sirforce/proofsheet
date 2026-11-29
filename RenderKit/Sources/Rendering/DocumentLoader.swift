import Foundation

/// Turns a file on disk into something displayable (spec §6 fallbacks, §11 size limits).
/// Pure and `Sendable`; call it off the main thread.
public enum DocumentLoader {
    public struct Limits: Sendable, Equatable {
        /// Files larger than this are truncated (Quick Look) — spec §11: 10 MB+.
        public var truncateAbove: Int
        /// How much to keep when truncating — spec §11: about 1 MB.
        public var truncatedLength: Int
        public init(truncateAbove: Int = 10 * 1024 * 1024, truncatedLength: Int = 1024 * 1024) {
            self.truncateAbove = truncateAbove
            self.truncatedLength = truncatedLength
        }
        /// The viewer renders everything.
        public static let unlimited = Limits(truncateAbove: .max, truncatedLength: .max)
    }

    public enum Prepared: Sendable {
        /// Rendered page, ready to load. `truncated` means only the start of the file is shown.
        case page(html: String, document: RenderedDocument, truncated: Bool)
        /// Not valid Markdown/text we can render; show source text in a monospaced view.
        case plainText(String)
        /// Binary or unreadable.
        case unreadable(reason: String)
    }

    public static func prepare(
        fileURL: URL,
        renderOptions: RenderOptions = .init(),
        pageOptions: PageTemplate.Options = .init(),
        limits: Limits = .init()
    ) -> Prepared {
        let data: Data
        do {
            data = try Data(contentsOf: fileURL, options: .mappedIfSafe)
        } catch {
            return .unreadable(reason: error.localizedDescription)
        }
        return prepare(data: data, title: fileURL.deletingPathExtension().lastPathComponent,
                       renderOptions: renderOptions, pageOptions: pageOptions, limits: limits)
    }

    public static func prepare(
        data: Data,
        title: String,
        renderOptions: RenderOptions = .init(),
        pageOptions: PageTemplate.Options = .init(),
        limits: Limits = .init()
    ) -> Prepared {
        var truncated = false
        var bytes = data
        if data.count > limits.truncateAbove {
            bytes = data.prefix(limits.truncatedLength)
            truncated = true
        }
        guard var text = TextDecoding.decode(bytes) ?? (truncated ? TextDecoding.decode(trimToValidUTF8(bytes)) : nil) else {
            return .unreadable(reason: "The file doesn't contain readable text.")
        }
        if truncated, let lastNewline = text.lastIndex(of: "\n") {
            // Cut at a line boundary so the last block isn't half a line.
            text = String(text[...lastNewline])
        }
        text = text.replacingOccurrences(of: "\r\n", with: "\n")
        let document = MarkdownRenderer(options: renderOptions).render(text)
        let html = PageTemplate.page(for: document, title: document.title ?? title, options: pageOptions)
        return .page(html: html, document: document, truncated: truncated)
    }

    /// Drops a trailing partial UTF-8 sequence left by truncation.
    static func trimToValidUTF8(_ data: Data) -> Data {
        var end = data.endIndex
        var steps = 0
        while end > data.startIndex, steps < 4 {
            if String(data: data[data.startIndex..<end], encoding: .utf8) != nil { return data[data.startIndex..<end] }
            end = data.index(before: end)
            steps += 1
        }
        return data
    }
}
