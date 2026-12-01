import AppKit
import MarkdownRenderKit

/// A window showing one Markdown file (spec §7): the table of contents in the sidebar and
/// the document beside it.
final class DocumentWindowController: HostWindowController {
    let documentViewController: DocumentViewController

    init(document: MarkdownDocument) {
        documentViewController = DocumentViewController(document: document)
        super.init(window: Self.makeWindow())
        shouldCascadeWindows = true
        setUpLayout(sidebarCollapsed: !ProofsheetSettings.load().showSidebarInNewWindows)
        sidebarHost.show(documentViewController.tableOfContents)
        if let url = document.fileURL {
            // Per-document frame (reopening a file restores its window).
            windowFrameAutosaveName = "Proofsheet \(url.path(percentEncoded: false))"
            if !(window?.setFrameUsingName(windowFrameAutosaveName) ?? false) { window?.center() }
        } else {
            window?.center()
        }
        show(documentViewController)
        if let url = document.fileURL, DocumentTypes.isMarkdown(url) {
            SpotlightIndexer.shared.fileOpened(url, source: document.currentText ?? "")
        }
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("init(coder:) is not supported") }

    override func windowTitle(forDocumentDisplayName displayName: String) -> String { displayName }

    override func windowWillClose(_ notification: Notification) {
        super.windowWillClose(notification)
        documentViewController.tearDown()
    }

    // MARK: Open Quickly in a single-file window (spec §20.4): the file's folder

    private var quickIndex: FolderIndex?
    private var askedForFolder = false

    override func prepareOpenQuickly() async {
        if let folder = documentViewController.markdownDocument?.fileURL?.deletingLastPathComponent() { _ = await ensureAccess(to: folder) }
    }

    override func quickOpenContext() async -> QuickOpenContext {
        var context = quickOpenPlaceholderContext()
        guard let fileURL = documentViewController.markdownDocument?.fileURL else { return context }
        let folder = fileURL.deletingLastPathComponent()
        guard await ensureAccess(to: folder) else {
            context.note = String(localized: "Searching this file only")
            return context
        }
        let index = quickIndex ?? FolderIndex(root: folder)
        quickIndex = index
        let options = FolderScanner.Options(showIgnored: ProofsheetSettings.load().showIgnoredFiles)
        let tree = await Task.detached(priority: .userInitiated) { FolderScanner.scan(folder, options: options) }.value
        await index.update(paths: tree.filePaths)
        let name = fileURL.lastPathComponent
        var documents = await index.documents()
        // The open file as it is now (unsaved edits included).
        if let current = context.documents.first {
            documents.removeAll { $0.path == name }
            documents.insert(current, at: 0)
        }
        let recent = NSDocumentController.shared.recentDocumentURLs.compactMap { url -> String? in
            let path = url.standardizedFileURL.path(percentEncoded: false), base = folder.standardizedFileURL.path(percentEncoded: false)
            return path.hasPrefix(base) ? String(path.dropFirst(base.count)).trimmingCharacters(in: CharacterSet(charactersIn: "/")) : nil
        }
        let open = NSDocumentController.shared.documents.compactMap { document -> String? in
            guard let url = document.fileURL, url.deletingLastPathComponent().standardizedFileURL == folder.standardizedFileURL else { return nil }
            return url.lastPathComponent
        }
        context.documents = documents
        context.recent = recent
        context.places = recentPlaceItems(relativeTo: folder)
        context.openPaths = Set(open)
        return context
    }

    /// The sandbox granted only the file: the first time, ask for its folder and keep a bookmark.
    private func ensureAccess(to folder: URL) async -> Bool {
        func canList() -> Bool { (try? FileManager.default.contentsOfDirectory(atPath: folder.path(percentEncoded: false))) != nil }
        if canList() { return true }
        _ = FolderBookmarks.startAccessingForWriting(folder)
        if canList() { return true }
        guard !askedForFolder, let window else { return false }
        askedForFolder = true
        let panel = NSOpenPanel()
        panel.directoryURL = folder
        panel.canChooseFiles = false
        panel.canChooseDirectories = true
        panel.allowsMultipleSelection = false
        panel.prompt = String(localized: "Allow")
        panel.message = String(localized: "Open Quickly searches the folder of “\(window.title)”. Allow Proofsheet to read “\(folder.lastPathComponent)”?")
        guard await panel.beginSheetModal(for: window) == .OK, let chosen = panel.url else { return false }
        FolderBookmarks.remember(chosen)
        return canList()
    }

    override func openQuicklyItem(_ item: QuickOpenItem, mode: QuickOpenMode) {
        guard let fileURL = documentViewController.markdownDocument?.fileURL else { return }
        let url = fileURL.deletingLastPathComponent().appending(path: item.path).standardizedFileURL
        if mode == .reveal {
            NSWorkspace.shared.activateFileViewerSelecting([url])
            return
        }
        if url == fileURL.standardizedFileURL {
            documentViewController.go(to: item)
            return
        }
        // Another file: its own window (a single-file window shows one file).
        NSDocumentController.shared.openDocument(withContentsOf: url, display: true) { document, _, error in
            if let error { NSApp.presentError(error); return }
            guard let viewer = (document as? MarkdownDocument)?.viewController else { return }
            Task { @MainActor in
                try? await Task.sleep(for: .milliseconds(300))
                viewer.go(to: item)
            }
        }
    }
}
