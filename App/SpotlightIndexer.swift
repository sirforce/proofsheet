import AppKit
import CoreSpotlight
import MarkdownRenderKit

/// Spotlight from the app (spec §19.13, owner decision after the import-extension spike): the
/// Markdown files of folders the user opens, and files opened on their own, go into Proofsheet's
/// Core Spotlight index with title, headings, keywords, authors and text. Only new or changed
/// files are sent (modification dates are remembered); deleted files are removed.
@MainActor
final class SpotlightIndexer {
    static let shared = SpotlightIndexer()
    private nonisolated static let logger = MarkdownRenderKit.logger(category: "spotlight")

    /// UI tests use their own index, so fixtures never appear in the user's Spotlight.
    private let index = AppDelegate.isUITesting ? CSSearchableIndex(name: "ProofsheetUITesting") : CSSearchableIndex.default()
    private var sent: [String: Double]
    private var saveTask: Task<Void, Never>?

    private static var storeURL: URL {
        let folder = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0].appending(path: "Spotlight", directoryHint: .isDirectory)
        return folder.appending(path: AppDelegate.isUITesting ? "sent-uitesting.json" : "sent.json")
    }

    /// For UI tests: how many items the last batch indexed.
    private(set) var lastIndexed = 0

    private init() {
        sent = (try? JSONDecoder().decode([String: Double].self, from: Data(contentsOf: Self.storeURL))) ?? [:]
        if AppDelegate.isUITesting {
            sent = [:]
            index.deleteAllSearchableItems { _ in }
        }
    }

    private var enabled: Bool { ProofsheetSettings.load().spotlightIndexing }

    /// A folder window's index changed.
    func folderChanged(root: URL, changed: [SearchDocument], removed: [String]) {
        guard enabled else { return }
        let domain = SpotlightItems.domain(for: root)
        let gone = removed.map { SpotlightItems.identifier(for: root.appending(path: $0)) }
        let candidates = changed.map { (root.appending(path: $0.path), $0) }
        let sent = self.sent
        Task.detached(priority: .utility) {
            var items: [CSSearchableItem] = []
            var dates: [String: Double] = [:]
            for (url, document) in candidates {
                let id = SpotlightItems.identifier(for: url)
                let modified = (try? url.resourceValues(forKeys: [.contentModificationDateKey]))?.contentModificationDate?.timeIntervalSince1970 ?? 0
                if sent[id] == modified { continue }
                items.append(SpotlightItems.item(for: url, metadata: MarkdownMetadata.extract(from: document), domain: domain))
                dates[id] = modified
            }
            await self.send(items, dates: dates, removing: gone)
        }
    }

    /// A file opened in its own window (with access the sandbox granted for it).
    func fileOpened(_ url: URL, source: String) {
        guard enabled else { return }
        let modified = (try? url.resourceValues(forKeys: [.contentModificationDateKey]))?.contentModificationDate?.timeIntervalSince1970 ?? 0
        let id = SpotlightItems.identifier(for: url)
        guard sent[id] != modified else { return }
        rememberBookmark(for: url)
        let item = SpotlightItems.item(for: url, metadata: MarkdownMetadata.extract(from: source), domain: "files")
        Task { await send([item], dates: [id: modified], removing: []) }
    }

    func removeAll() {
        index.deleteAllSearchableItems { error in
            if let error { Self.logger.error("Couldn't remove Spotlight items: \(error.localizedDescription, privacy: .public)") }
        }
        sent = [:]
        UserDefaults.standard.removeObject(forKey: Self.bookmarksKey)
        scheduleSave()
    }

    private func send(_ items: [CSSearchableItem], dates: [String: Double], removing gone: [String]) async {
        do {
            if !gone.isEmpty { try await index.deleteSearchableItems(withIdentifiers: gone) }
            if !items.isEmpty { try await index.indexSearchableItems(items) }
            for id in gone { sent[id] = nil }
            sent.merge(dates) { $1 }
            lastIndexed = items.count
            scheduleSave()
            if !items.isEmpty || !gone.isEmpty {
                Self.logger.info("Spotlight: \(items.count, privacy: .public) indexed, \(gone.count, privacy: .public) removed")
            }
            NotificationCenter.default.post(name: Self.didIndex, object: self)
        } catch {
            Self.logger.error("Spotlight indexing failed: \(error.localizedDescription, privacy: .public)")
        }
    }

    static let didIndex = Notification.Name("SpotlightIndexerDidIndex")

    /// UI testing: how many items in Proofsheet's Spotlight index have this exact title (a real
    /// Core Spotlight query, so the items are searchable, not just sent).
    func countItems(titled title: String) async -> Int {
        let escaped = title.replacingOccurrences(of: "\\", with: "\\\\").replacingOccurrences(of: "\"", with: "\\\"")
        let context = CSSearchQueryContext()
        context.fetchAttributes = ["title"]
        let query = CSSearchQuery(queryString: "title == \"\(escaped)\"", queryContext: context)
        return await withCheckedContinuation { continuation in
            let found = FoundCounter()
            query.foundItemsHandler = { items in found.add(items.count) }
            query.completionHandler = { _ in continuation.resume(returning: found.value) }
            query.start()
        }
    }

    private func scheduleSave() {
        saveTask?.cancel()
        let sent = self.sent
        saveTask = Task { @MainActor in
            try? await Task.sleep(for: .seconds(2))
            guard !Task.isCancelled else { return }
            try? FileManager.default.createDirectory(at: Self.storeURL.deletingLastPathComponent(), withIntermediateDirectories: true)
            try? JSONEncoder().encode(sent).write(to: Self.storeURL, options: .atomic)
        }
    }

    // MARK: Opening a result

    private static let bookmarksKey = "SpotlightFileBookmarks"

    private func rememberBookmark(for url: URL) {
        guard let data = try? url.bookmarkData(options: .withSecurityScope, includingResourceValuesForKeys: nil, relativeTo: nil) else { return }
        var all = UserDefaults.standard.dictionary(forKey: Self.bookmarksKey) as? [String: Data] ?? [:]
        all[SpotlightItems.identifier(for: url)] = data
        UserDefaults.standard.set(all, forKey: Self.bookmarksKey)
    }

    /// Opens a Spotlight result: in the folder window that has it, else as its own document.
    func open(identifier: String) {
        let url = URL(fileURLWithPath: identifier)
        if let window = FolderWindowController.openWindows.first(where: { url.standardizedFileURL.path(percentEncoded: false).hasPrefix($0.rootURL.standardizedFileURL.path(percentEncoded: false) + "/") }) {
            window.showWindow(nil)
            window.showFile(url)
            return
        }
        var resolved = url
        if !FolderBookmarks.startAccessingForWriting(url.deletingLastPathComponent()),
           let data = (UserDefaults.standard.dictionary(forKey: Self.bookmarksKey) as? [String: Data])?[identifier] {
            var stale = false
            if let bookmarked = try? URL(resolvingBookmarkData: data, options: .withSecurityScope, relativeTo: nil, bookmarkDataIsStale: &stale),
               bookmarked.startAccessingSecurityScopedResource() {
                resolved = bookmarked
            }
        }
        NSDocumentController.shared.openDocument(withContentsOf: resolved, display: true) { _, _, error in
            if let error { NSApp.presentError(error) }
        }
    }
}

/// Counts query results across Core Spotlight's callbacks (serialized by the query).
private final class FoundCounter: @unchecked Sendable {
    private let lock = NSLock()
    private var count = 0
    func add(_ value: Int) { lock.withLock { count += value } }
    var value: Int { lock.withLock { count } }
}
