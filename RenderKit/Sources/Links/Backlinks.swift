import Foundation

/// "Linked from" (spec §21.3): the files in a folder that link to one file, each with the
/// link's line, and the heading when the link points at one of the file's headings.
public enum Backlinks {
    public struct Backlink: Sendable, Equatable, Identifiable {
        /// The linking file, folder-relative.
        public var path: String
        /// 1-based source line of the link.
        public var line: Int
        public var range: NSRange
        /// The line's text, trimmed.
        public var lineText: String
        /// The heading the link points to, when it names one of the target's headings.
        public var heading: String?
        public var id: String { "\(path)#\(range.location)" }
    }

    /// Links in `documents` that resolve to `target` (a folder-relative path), in document order.
    /// `headings` are the target's headings (anchor, title) to name linked sections.
    public static func find(to target: String, in documents: [(path: String, source: String)],
                            headings: [(anchor: String, text: String)] = []) -> [Backlink] {
        let titles = Dictionary(headings.map { ($0.anchor.lowercased(), $0.text) }, uniquingKeysWith: { first, _ in first })
        var found: [Backlink] = []
        for document in documents {
            let directory = (document.path as NSString).deletingLastPathComponent
            let text = document.source as NSString
            var lines: SourceLines?
            var seen = Set<Int>()
            for link in LinkExtractor.extract(document.source).links {
                guard let range = link.range, range.length > 0, NSMaxRange(range) <= text.length, seen.insert(range.location).inserted,
                      let destination = LinkUpdater.destination(text.substring(with: range), in: directory),
                      destination.resolved == target else { continue }
                if lines == nil { lines = SourceLines(document.source) }
                let lineText = lines?.lines.first { $0.start <= range.location && range.location <= $0.start + ($0.text as NSString).length }?.text ?? ""
                let heading = destination.fragment.flatMap { fragment in
                    titles[fragment.lowercased()] ?? titles[fragment.lowercased().replacingOccurrences(of: "user-content-", with: "")]
                }
                found.append(Backlink(path: document.path, line: link.line, range: range,
                                      lineText: lineText.trimmingCharacters(in: .whitespaces), heading: heading))
            }
        }
        return found
    }
}
