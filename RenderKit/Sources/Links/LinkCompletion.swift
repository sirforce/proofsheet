import Foundation

/// Link entry (spec §19.8): completing the destination of a Markdown link with this document's
/// anchors, files in the folder, another file's anchors, or images. Only the chosen completion
/// is inserted.
public enum LinkCompletion {
    public struct Context: Sendable, Equatable {
        /// The destination typed so far (after `](`), and its range in the text.
        public var partial: String
        public var range: NSRange
        /// The link is an image: `![…](`.
        public var isImage: Bool
    }

    /// The link destination being typed at `location`, if the cursor is just after `](` or
    /// inside an unfinished destination on the same line.
    public static func context(in text: String, at location: Int) -> Context? {
        let ns = text as NSString
        guard location <= ns.length else { return nil }
        let lineStart = ns.lineRange(for: NSRange(location: min(location, max(0, ns.length - 1)), length: 0)).location
        let before = ns.substring(with: NSRange(location: lineStart, length: location - lineStart)) as NSString
        let open = before.range(of: "](", options: .backwards)
        guard open.location != NSNotFound else { return nil }
        let partial = before.substring(from: NSMaxRange(open))
        guard !partial.contains(")"), !partial.contains(" "), !partial.contains("\t") else { return nil }
        // The "[" that starts this link, and whether "!" comes before it.
        let head = before.substring(to: open.location) as NSString
        let bracket = head.range(of: "[", options: .backwards)
        guard bracket.location != NSNotFound else { return nil }
        let isImage = bracket.location > 0 && head.character(at: bracket.location - 1) == 0x21 // !
        return Context(partial: partial, range: NSRange(location: lineStart + NSMaxRange(open), length: (partial as NSString).length), isImage: isImage)
    }

    /// Completions for a context, best first.
    /// - Parameters:
    ///   - anchors: this document's anchors.
    ///   - files: Markdown files (paths relative to `root`).
    ///   - images: image files (paths relative to `root`).
    ///   - anchorsOfFile: anchors of another Markdown file, by its path relative to `root`.
    public static func candidates(for context: Context, documentPath: String, anchors: [String], files: [String], images: [String],
                                  anchorsOfFile: (String) -> [String], limit: Int = 200) -> [String] {
        let partial = context.partial.removingPercentEncoding ?? context.partial
        let directory = (documentPath as NSString).deletingLastPathComponent
        func relative(_ path: String) -> String {
            LinkChecker.relativePath(from: directory, to: path)
        }
        if let hash = partial.firstIndex(of: "#") {
            let path = String(partial[..<hash]), fragment = String(partial[partial.index(after: hash)...]).lowercased()
            let fileAnchors: [String]
            if path.isEmpty {
                fileAnchors = anchors
            } else {
                guard let target = LinkChecker.normalize(directory.isEmpty ? path : directory + "/" + path) else { return [] }
                fileAnchors = anchorsOfFile(target)
            }
            let prefix = context.partial[..<(context.partial.firstIndex(of: "#") ?? context.partial.endIndex)]
            return Array(fileAnchors.filter { $0.hasPrefix(fragment) }.map { prefix + "#" + $0 }.prefix(limit))
        }
        let lower = partial.lowercased()
        func matches(_ candidate: String) -> Bool {
            lower.isEmpty || candidate.lowercased().hasPrefix(lower)
                || (candidate as NSString).lastPathComponent.lowercased().hasPrefix(lower)
                || (candidate.removingPercentEncoding ?? candidate).lowercased().hasPrefix(lower)
        }
        let paths = (context.isImage ? images : files.filter { $0 != documentPath }).map(relative)
            .sorted { a, b in
                // Nearer files first: this folder, then its subfolders, then parent folders.
                let distance = { (path: String) -> Int in
                    let parts = path.split(separator: "/")
                    let ups = parts.filter { $0 == ".." }.count
                    return ups * 100 + (parts.count - 1 - ups)
                }
                return distance(a) != distance(b) ? distance(a) < distance(b) : a.localizedStandardCompare(b) == .orderedAscending
            }
            .filter(matches)
        let ownAnchors = context.isImage || !(lower.isEmpty) ? [] : anchors.map { "#" + $0 }
        return Array((ownAnchors + paths).prefix(limit))
    }

    /// The anchors of a Markdown file on disk, as the renderer makes them.
    public static func anchors(ofFileAt url: URL) -> [String] {
        guard let data = try? Data(contentsOf: url), let text = TextDecoding.decode(data) else { return [] }
        return anchors(in: text)
    }

    /// Heading anchors of a document, in order (footnote anchors left out).
    public static func anchors(in text: String) -> [String] {
        MarkdownRenderer(options: .init(profile: .fileView)).render(text).headings.map(\.anchor)
    }
}
