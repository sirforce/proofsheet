import Foundation

/// "Files to include" and "Files to exclude" in the Search pane (spec §20.3): comma-separated
/// patterns. `*.md` or `notes` (no slash) match a file or folder name anywhere; `docs/**`,
/// `docs/` and `docs/api/*.md` match from the folder's root. Uses git's wildmatch rules.
public struct PathFilter: Sendable {
    private let include: [Pattern]
    private let exclude: [Pattern]

    private struct Pattern: Sendable {
        let bytes: [UInt8]
        let anchored: Bool
    }

    public init(include: String, exclude: String) {
        func parse(_ text: String) -> [Pattern] {
            text.split(separator: ",").compactMap { part in
                var pattern = part.trimmingCharacters(in: .whitespaces)
                guard !pattern.isEmpty else { return nil }
                if pattern.hasPrefix("./") { pattern.removeFirst(2) }
                if pattern.hasPrefix("/") { pattern.removeFirst() }
                if pattern.hasSuffix("/") { pattern += "**" } // a folder: everything in it
                return Pattern(bytes: Array(pattern.utf8), anchored: pattern.contains("/"))
            }
        }
        self.include = parse(include)
        self.exclude = parse(exclude)
    }

    public var isEmpty: Bool { include.isEmpty && exclude.isEmpty }

    /// True when the path (relative to the folder) passes both lists.
    public func matches(_ path: String) -> Bool {
        if !include.isEmpty, !include.contains(where: { Self.matches($0, path) }) { return false }
        return !exclude.contains { Self.matches($0, path) }
    }

    private static func matches(_ pattern: Pattern, _ path: String) -> Bool {
        if pattern.anchored { return GitIgnore.wildmatch(pattern.bytes[...], Array(path.utf8)[...]) }
        // A name: the file's name or any folder on its path.
        return path.split(separator: "/").contains { GitIgnore.wildmatch(pattern.bytes[...], Array($0.utf8)[...]) }
    }
}
