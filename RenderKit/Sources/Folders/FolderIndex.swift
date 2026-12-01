import Foundation

/// The in-memory search index of a folder window (spec §19.1.2): every listed Markdown file,
/// read once and prepared for searching, then refreshed for files whose size or modification
/// date changed. Nothing is written to disk.
public actor FolderIndex {
    private struct Entry {
        let size: Int
        let modified: Date
        let document: SearchDocument
    }

    public let root: URL
    private var entries: [String: Entry] = [:]
    private var order: [String] = []
    /// Files above this size aren't indexed (the editor's limit, spec §18.5).
    public static let sizeLimit = 20 * 1024 * 1024

    public init(root: URL) {
        self.root = root
    }

    /// Brings the index in line with the folder's current file list. Returns the documents that
    /// were added or changed, and the paths that left the index (Spotlight follows both).
    @discardableResult
    public func update(paths: [String]) -> (changed: [SearchDocument], removed: [String]) {
        let root = self.root
        var stale: [(String, Int, Date)] = []
        var kept: [String: Entry] = [:]
        for path in paths {
            let url = root.appending(path: path)
            guard let values = try? url.resourceValues(forKeys: [.fileSizeKey, .contentModificationDateKey]),
                  let size = values.fileSize, size <= Self.sizeLimit else { continue }
            let modified = values.contentModificationDate ?? .distantPast
            if let entry = entries[path], entry.size == size, entry.modified == modified {
                kept[path] = entry
            } else {
                stale.append((path, size, modified))
            }
        }
        // Read and prepare changed files in parallel.
        let prepared = Prepared(count: stale.count)
        let stalePaths = stale.map(\.0)
        DispatchQueue.concurrentPerform(iterations: stalePaths.count) { index in
            let path = stalePaths[index]
            guard let data = try? Data(contentsOf: root.appending(path: path)), let text = TextDecoding.decode(data) else { return }
            prepared.set(index, SearchDocument(path: path, source: text))
        }
        var changed: [SearchDocument] = []
        for (index, (path, size, modified)) in stale.enumerated() {
            if let document = prepared.value(index) {
                kept[path] = Entry(size: size, modified: modified, document: document)
                changed.append(document)
            }
        }
        let removed = entries.keys.filter { kept[$0] == nil }.sorted()
        entries = kept
        order = paths.filter { kept[$0] != nil }
        return (changed, removed)
    }

    /// The indexed files in tree order.
    public func documents() -> [SearchDocument] {
        order.compactMap { entries[$0]?.document }
    }

    public var count: Int { entries.count }

    private final class Prepared: @unchecked Sendable {
        private var slots: [SearchDocument?]
        private let lock = NSLock()
        init(count: Int) { slots = Array(repeating: nil, count: count) }
        func set(_ index: Int, _ value: SearchDocument) { lock.withLock { slots[index] = value } }
        func value(_ index: Int) -> SearchDocument? { lock.withLock { slots[index] } }
    }
}
