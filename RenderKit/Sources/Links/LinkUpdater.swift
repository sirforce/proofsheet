import Foundation

/// Rename and move with link updates (spec §21.2): which link destinations in a folder's Markdown
/// files must change when files or folders move, so links keep resolving. Only the destinations
/// change (byte fidelity); `#anchors` and `?queries` are kept.
public enum LinkUpdater {
    /// A move, as folder-relative paths ("docs/guide.md" → "guide/start.md"; folders too).
    public struct Move: Sendable, Equatable {
        public var from: String
        public var to: String
        public init(from: String, to: String) {
            self.from = from
            self.to = to
        }
    }

    public struct Update: Sendable, Equatable, Identifiable {
        /// The document's path before the move (the file to read).
        public var path: String
        /// Its path after the move (the file to write).
        public var newPath: String
        public var line: Int
        public var range: NSRange
        public var old: String
        public var new: String
        public var lineText: String
        public var id: String { "\(path)#\(range.location)" }
    }

    /// Where `path` is after the moves (unchanged when nothing moved it).
    public static func mapped(_ path: String, _ moves: [Move]) -> String {
        for move in moves {
            if path == move.from { return move.to }
            if path.hasPrefix(move.from + "/") { return move.to + path.dropFirst(move.from.count) }
        }
        return path
    }

    /// `filesMove`: the files themselves moved (rename/move); false when only links are redirected
    /// to another file (spec §21.10), so every document stays where it is.
    public static func plan(documents: [(path: String, source: String)], moves: [Move], filesMove: Bool = true) -> [Update] {
        var updates: [Update] = []
        for document in documents {
            let newPath = filesMove ? mapped(document.path, moves) : document.path
            let directory = (document.path as NSString).deletingLastPathComponent
            let newDirectory = (newPath as NSString).deletingLastPathComponent
            let text = document.source as NSString
            let lines = SourceLines(document.source)
            var seen = Set<Int>()
            for link in LinkExtractor.extract(document.source).links {
                guard let range = link.range, range.length > 0, NSMaxRange(range) <= text.length, seen.insert(range.location).inserted else { continue }
                let written = text.substring(with: range)
                guard let rewritten = rewrite(written, from: directory, to: newDirectory, moves: moves), rewritten != written else { continue }
                let lineText = lines.lines.first { $0.start <= range.location && range.location <= $0.start + ($0.text as NSString).length }?.text ?? ""
                updates.append(Update(path: document.path, newPath: newPath, line: link.line, range: range, old: written, new: rewritten,
                                      lineText: lineText.trimmingCharacters(in: .whitespaces)))
            }
        }
        return updates
    }

    /// A local link destination, parsed: the folder-relative path it points to, and how it was written.
    struct Destination {
        /// The path as written, without `?query` / `#fragment`.
        var target: String
        /// `?query` and/or `#fragment`, exactly as written.
        var suffix: String
        /// The folder-relative path it resolves to.
        var resolved: String
        var rootRelative: Bool
        var trailingSlash: Bool
        /// The fragment (anchor), decoded, without `#`.
        var fragment: String? {
            guard let hash = suffix.firstIndex(of: "#") else { return nil }
            let raw = String(suffix[suffix.index(after: hash)...])
            return raw.removingPercentEncoding ?? raw
        }
    }

    /// Parses a destination written in a file in `directory` (nil when it isn't a local path).
    static func destination(_ written: String, in directory: String) -> Destination? {
        let destination = written.trimmingCharacters(in: .whitespaces)
        let lower = destination.lowercased()
        guard !destination.isEmpty, !destination.hasPrefix("#"), !lower.hasPrefix("//"), !LinkChecker.hasScheme(lower) else { return nil }
        var target = destination
        var suffix = ""
        if let index = target.firstIndex(where: { $0 == "?" || $0 == "#" }) {
            suffix = String(target[index...])
            target = String(target[..<index])
        }
        guard !target.isEmpty else { return nil }
        let rootRelative = target.hasPrefix("/")
        let decoded = target.removingPercentEncoding ?? target
        guard let resolved = LinkChecker.normalize(rootRelative ? String(decoded.dropFirst()) : (directory.isEmpty ? decoded : directory + "/" + decoded)) else { return nil }
        return Destination(target: target, suffix: suffix, resolved: resolved, rootRelative: rootRelative,
                           trailingSlash: target.hasSuffix("/") && target.count > 1)
    }

    /// A destination as written, rewritten for the moves (nil when it isn't a local path).
    static func rewrite(_ written: String, from directory: String, to newDirectory: String, moves: [Move]) -> String? {
        guard let parsed = destination(written, in: directory) else { return nil }
        let target = parsed.target
        let newTarget = mapped(parsed.resolved, moves)
        if newTarget == parsed.resolved && newDirectory == directory { return nil }
        let encoded = target.contains("%")
        var rewritten: String
        if parsed.rootRelative {
            rewritten = "/" + newTarget.split(separator: "/").map { encode(String($0), encoded) }.joined(separator: "/")
        } else {
            rewritten = relative(from: newDirectory, to: newTarget, encoded: encoded)
            if target.hasPrefix("./") && !rewritten.hasPrefix("../") { rewritten = "./" + rewritten }
        }
        if parsed.trailingSlash && !rewritten.hasSuffix("/") { rewritten += "/" }
        return rewritten + parsed.suffix
    }

    /// A relative path between folder-relative paths, encoding names the way the link was written
    /// (percent-encoded when it used encoding; spaces always, as Markdown needs).
    static func relative(from directory: String, to file: String, encoded: Bool) -> String {
        let from = directory.split(separator: "/").map(String.init)
        let to = file.split(separator: "/").map(String.init)
        var common = 0
        while common < from.count, common < to.count, from[common] == to[common] { common += 1 }
        if common == to.count, common == from.count { return "." }
        let ups = Array(repeating: "..", count: from.count - common)
        let rest = to[common...].map { encode($0, encoded) }
        return (ups + rest).joined(separator: "/")
    }

    static func encode(_ name: String, _ always: Bool) -> String {
        if always || name.contains(" ") || name.contains("(") || name.contains(")") || name.contains("<") || name.contains(">") {
            var allowed = CharacterSet.urlPathAllowed
            allowed.remove(charactersIn: "()")
            return name.addingPercentEncoding(withAllowedCharacters: allowed) ?? name
        }
        return name
    }

    /// The text with the updates applied (ranges from `plan`, for one document).
    public static func apply(_ updates: [Update], to text: String) -> String {
        let mutable = NSMutableString(string: text)
        for update in updates.sorted(by: { $0.range.location > $1.range.location }) where NSMaxRange(update.range) <= mutable.length {
            mutable.replaceCharacters(in: update.range, with: update.new)
        }
        return mutable as String
    }
}
