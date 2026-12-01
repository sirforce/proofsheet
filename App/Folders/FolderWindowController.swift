import AppKit
import UniformTypeIdentifiers
import MarkdownRenderKit
import os

/// A folder window (spec §19.1): the folder's Markdown files in the sidebar, the selected
/// file beside them. Each file is still its own `NSDocument`; the window shows one at a time
/// and keeps the others (scroll, zoom, Edit mode, unsaved changes) until it closes. Nothing is
/// written into the folder.
final class FolderWindowController: HostWindowController {
    private static let logger = MarkdownRenderKit.logger(category: "folders")
    /// Folder windows aren't owned by a document, so the class keeps them alive.
    private(set) static var openWindows: [FolderWindowController] = []

    let rootURL: URL
    private let filesPane = FilesPaneController()
    private let contentsPane = ContentsPaneController()
    private let searchPane = SearchPaneController()
    private var stackSearchItem: NSSplitViewItem?
    /// Stacked layout: Files above Contents in the sidebar, with a divider between them.
    private let stack = NSSplitViewController()
    private var stackFilesItem: NSSplitViewItem?
    private var stackContentsItem: NSSplitViewItem?
    /// Side-by-side layout: Contents in its own column between Files and the document.
    private var contentsColumn: NSSplitViewItem?
    /// Files shown recently, most recent last (older unedited ones are closed to save memory).
    private var recentViewers: [ObjectIdentifier] = []
    /// Arrowing through files quickly: only the latest selection is shown when it opens.
    private var selectionGeneration = 0
    private let placeholder = MessageViewController()
    private var viewers: [DocumentViewController] = []
    private var watcher: FolderWatcher?
    private var scanTask: Task<Void, Never>?
    private var tree: FolderTree?
    /// Find in Folder's index (spec §19.1.2), refreshed after every scan.
    private lazy var index = FolderIndex(root: rootURL)
    private var indexTask: Task<Void, Never>?
    private var searchTask: Task<Void, Never>?
    private var searchCancel: CancelFlag?
    private var replaceLog: [UUID: [(url: URL, original: Data, written: Data)]] = [:]
    private var replacePreview: ReplacePreviewController?
    private var accessingSecurityScope = false
    private var editedObservation: NSObjectProtocol?
    private var settingsObservation: NSObjectProtocol?
    private var showsIgnoredFiles = ProofsheetSettings.load().showIgnoredFiles
    /// Network volumes don't report other computers' changes; their folders are rescanned.
    private var pollTimer: Timer?

    // MARK: Opening

    /// Opens a folder in a window, or brings its existing window forward.
    @discardableResult
    static func open(_ url: URL, selecting file: URL? = nil) -> FolderWindowController {
        let root = url.standardizedFileURL
        let controller = openWindows.first(where: { $0.rootURL == root }) ?? {
            let controller = FolderWindowController(rootURL: root)
            openWindows.append(controller)
            return controller
        }()
        controller.showWindow(nil)
        if let file { controller.showFile(file) }
        return controller
    }

    private init(rootURL: URL) {
        self.rootURL = rootURL
        super.init(window: Self.makeWindow())
        accessingSecurityScope = FolderBookmarks.startAccessing(rootURL)
        shouldCascadeWindows = true
        setUpLayout(sidebarCollapsed: !ProofsheetSettings.load().showFilesSidebarForFolders, size: NSSize(width: 1100, height: 1000))
        // Folder trees need room for nested names: wider by default, and remembered once resized.
        sidebarItem.maximumThickness = 480
        let splitView = splitViewController.splitView
        splitView.autosaveName = "ProofsheetFolderSidebar"
        if UserDefaults.standard.object(forKey: "NSSplitView Subview Frames ProofsheetFolderSidebar") == nil || AppDelegate.isUITesting {
            splitView.layoutSubtreeIfNeeded()
            splitView.setPosition(270, ofDividerAt: 0)
        }
        window?.identifier = NSUserInterfaceItemIdentifier("FolderWindow")
        window?.isRestorable = false // reopened from File ▸ Open Recent (docs/DECISIONS.md)
        window?.representedURL = rootURL
        windowFrameAutosaveName = "Proofsheet Folder \(rootURL.path(percentEncoded: false))"
        if !(window?.setFrameUsingName(windowFrameAutosaveName) ?? false) { window?.center() }

        applyPaneLayout()
        filesPane.files.rootURL = rootURL
        // Selecting in the list shows the file but keeps focus in the list, so the arrow keys
        // keep browsing; Return moves to the document.
        filesPane.files.onSelectFile = { [weak self] path in
            guard let self else { return }
            showFile(rootURL.appending(path: path), focusDocument: false)
        }
        filesPane.files.onReturn = { [weak self] in
            guard let self, let viewer = activeDocument else { return }
            window?.makeFirstResponder(viewer.isEditing ? viewer.editor.textView : viewer.content.renderer?.webView)
        }
        contentsPane.stack.backlinks.onSelect = { [weak self] link in
            guard let self else { return }
            showFile(rootURL.appending(path: link.path)) { viewer in viewer.reveal(line: link.line, range: link.range) }
        }
        filesPane.files.undoManagerForFiles = fileUndoManager
        filesPane.files.onNewFile = { [weak self] folder in self?.newFile(in: folder) }
        filesPane.files.onNewFolder = { [weak self] folder in self?.newFolder(in: folder) }
        filesPane.files.onRename = { [weak self] path, name in self?.rename(path, to: name) }
        filesPane.files.onTrash = { [weak self] paths in self?.trash(paths) }
        filesPane.files.onMove = { [weak self] paths, folder in self?.move(paths, into: folder) }
        filesPane.files.onRedirectLinks = { [weak self] path in self?.redirectLinks(to: path) }
        filesPane.files.isEdited = { [weak self] path in
            guard let self else { return false }
            let url = rootURL.appending(path: path).standardizedFileURL
            return viewers.contains { $0.markdownDocument?.fileURL?.standardizedFileURL == url && $0.markdownDocument?.isDocumentEdited == true }
        }
        searchPane.search.onQueryChange = { [weak self] request in self?.runSearch(request) }
        searchPane.search.onSelectMatch = { [weak self] path, match in self?.showMatch(path: path, match: match) }
        searchPane.search.onOpenInNewWindow = { [weak self] path, match in self?.showMatchInNewWindow(path: path, match: match) }
        searchPane.search.onReplace = { [weak self] query, template in self?.prepareReplace(query, template: template) }
        searchPane.search.onReplaceOne = { [weak self] path, match, template in self?.replaceOne(path: path, match: match, template: template) }
        searchPane.search.onRevert = { [weak self] id in self?.revertReplace(id) }
        searchPane.search.onClose = { [weak self] in
            self?.hideSearchPane()
            self?.searchCancel?.cancel()
        }
        placeholder.message = String(localized: "Select a Markdown file.")
        show(nil, placeholder: placeholder)
        updateTitle()

        editedObservation = NotificationCenter.default.addObserver(forName: MarkdownDocument.editedStateDidChange, object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.filesPane.files.refreshEditedMarks() }
        }
        // Settings ▸ General ▸ Show ignored files applies to open folder windows too.
        settingsObservation = NotificationCenter.default.addObserver(forName: ProofsheetSettings.didChangeNotification, object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated {
                guard let self else { return }
                let shows = ProofsheetSettings.load().showIgnoredFiles
                if shows != self.showsIgnoredFiles { self.showsIgnoredFiles = shows; self.rescan() }
            }
        }
        watcher = FolderWatcher(url: rootURL, onChange: { [weak self] in self?.rescan() },
                                onGitChange: { [weak self] in self?.refreshGitStatus() })
        if (try? rootURL.resourceValues(forKeys: [.volumeIsLocalKey]))?.volumeIsLocal == false {
            pollTimer = Timer.scheduledTimer(withTimeInterval: 5, repeats: true) { [weak self] _ in
                MainActor.assumeIsolated { self?.rescan() }
            }
        }
        rescan()
        Self.logger.info("Opened a folder window")
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("init(coder:) is not supported") }

    // MARK: Scanning (off the main thread)

    /// Rescans every folder window (the app became active: events may have been missed).
    static func rescanAll() {
        for controller in openWindows { controller.rescan() }
    }

    /// Set until the first scan finishes: then the README opens (a later rescan, e.g. when the
    /// app becomes active, may replace the first one).
    private var opensReadmeAfterScan = true

    private func rescan() {
        scanTask?.cancel()
        let root = rootURL
        let options = FolderScanner.Options(showIgnored: ProofsheetSettings.load().showIgnoredFiles)
        scanTask = Task { @MainActor [weak self] in
            let tree = await Task.detached(priority: .userInitiated) { FolderScanner.scan(root, options: options) }.value
            guard let self, !Task.isCancelled else { return }
            self.tree = tree
            showTree()
            updateIndex(paths: tree.filePaths)
            refreshGitStatus()
            if let current = activeDocument?.markdownDocument?.fileURL, let path = relativePath(of: current) {
                filesPane.files.select(path)
            } else if opensReadmeAfterScan, activeDocument == nil, let readme = Self.readme(in: tree) {
                showFile(rootURL.appending(path: readme))
            }
            opensReadmeAfterScan = false
        }
    }

    /// README.md (any case) at the top of the folder, else index.md.
    private static func readme(in tree: FolderTree) -> String? {
        let names = tree.root.children.filter { !$0.isDirectory }.map(\.relativePath)
        return names.first(where: { $0.lowercased().hasPrefix("readme.") })
            ?? names.first(where: { $0.lowercased().hasPrefix("index.") })
    }

    func relativePath(of url: URL) -> String? {
        let root = rootURL.standardizedFileURL.path(percentEncoded: false)
        let path = url.standardizedFileURL.path(percentEncoded: false)
        let prefix = root.hasSuffix("/") ? root : root + "/"
        guard path.hasPrefix(prefix) else { return nil }
        return String(path.dropFirst(prefix.count))
    }

    // MARK: Showing files

    /// Shows a file of this folder, opening its document if needed.
    func showFile(_ url: URL, fragment: String? = nil, focusDocument: Bool = true, recordsHistory: Bool = true,
                  then: ((DocumentViewController) -> Void)? = nil) {
        let url = url.standardizedFileURL
        // Switching files, or a jump within one, adds a place (spec §20.5).
        if recordsHistory, then != nil || fragment != nil || activeDocument?.markdownDocument?.fileURL?.standardizedFileURL != url {
            recordCurrentPlace()
        }
        selectionGeneration += 1
        let generation = selectionGeneration
        if let viewer = viewers.first(where: { $0.markdownDocument?.fileURL?.standardizedFileURL == url }) {
            activate(viewer, fragment: fragment, focusDocument: focusDocument)
            then?(viewer)
            return
        }
        NSDocumentController.shared.openDocument(withContentsOf: url, display: false) { [weak self] document, _, error in
            guard let self else { return }
            // A newer selection was made while this file opened: keep it ready, don't jump back.
            if generation != selectionGeneration {
                if let document = document as? MarkdownDocument, document.viewController == nil {
                    let viewer = DocumentViewController(document: document)
                    document.folderHost = self
                    viewers.append(viewer)
                    closeLeastRecentViewers()
                }
                return
            }
            if let error {
                placeholder.message = error.localizedDescription
                show(nil, placeholder: placeholder)
                return
            }
            guard let document = document as? MarkdownDocument else { return }
            if let existing = document.viewController, existing.host !== self {
                // Already open in its own window: one place to edit it at a time.
                placeholder.message = String(localized: "“\(url.lastPathComponent)” is open in another window.")
                placeholder.action = (String(localized: "Show Window"), { existing.view.window?.makeKeyAndOrderFront(nil) })
                show(nil, placeholder: placeholder)
                if let path = relativePath(of: url) { filesPane.files.select(path) }
                return
            }
            let viewer = document.viewController ?? DocumentViewController(document: document)
            document.folderHost = self
            if !viewers.contains(where: { $0 === viewer }) { viewers.append(viewer) }
            activate(viewer, fragment: fragment, focusDocument: focusDocument)
            then?(viewer)
        }
    }

    private func activate(_ viewer: DocumentViewController, fragment: String?, focusDocument: Bool = true) {
        guard let document = viewer.markdownDocument else { return }
        if let current = self.document as? NSDocument, current !== document {
            current.removeWindowController(self)
        }
        if self.document as? NSDocument !== document { document.addWindowController(self) }
        placeholder.action = nil
        show(viewer)
        if let url = document.fileURL, let path = relativePath(of: url) { filesPane.files.select(path) }
        if focusDocument { window?.makeFirstResponder(viewer.isEditing ? viewer.editor.textView : viewer.content.renderer?.webView) }
        recentViewers.removeAll { $0 == ObjectIdentifier(viewer) }
        recentViewers.append(ObjectIdentifier(viewer))
        closeLeastRecentViewers()
        if let fragment { Task { await viewer.content.scrollToHeading(fragment) } }
    }

    override func activeDocumentDidChange() {
        contentsPane.show(activeDocument?.tableOfContents)
        updateTitle()
        refreshBacklinks()
    }

    /// "Linked From" for the file shown (spec §21.3), from the folder index (editors included).
    private func refreshBacklinks() {
        backlinksTask?.cancel()
        guard let url = activeDocument?.markdownDocument?.fileURL, let target = relativePath(of: url) else {
            contentsPane.showBacklinks([])
            return
        }
        backlinksTask = Task { @MainActor [weak self] in
            guard let self else { return }
            let documents = await currentDocuments()
            guard !Task.isCancelled else { return }
            let headings = documents.first { $0.path == target }?.headings.map { (anchor: $0.anchor, text: $0.text) } ?? []
            let links = Backlinks.find(to: target, in: documents.map { ($0.path, $0.source) }, headings: headings)
            contentsPane.showBacklinks(links)
        }
    }

    private var backlinksTask: Task<Void, Never>?

    /// Keeps memory flat while browsing: files beyond the most recent few are closed unless
    /// they're being edited, have unsaved changes or are waiting for a choice.
    private func closeLeastRecentViewers(keeping limit: Int = 6) {
        let closable = viewers.filter { viewer in
            guard viewer !== activeDocument, let document = viewer.markdownDocument else { return false }
            return !viewer.isEditing && !document.isDocumentEdited && !document.hasUnresolvedExternalChange
        }
        let excess = viewers.count - limit
        guard excess > 0 else { return }
        let rank = { (viewer: DocumentViewController) in self.recentViewers.firstIndex(of: ObjectIdentifier(viewer)) ?? -1 }
        for viewer in closable.sorted(by: { rank($0) < rank($1) }).prefix(excess) {
            viewer.tearDown()
            if let document = viewer.markdownDocument {
                document.folderHost = nil
                document.close()
            }
            viewers.removeAll { $0 === viewer }
            recentViewers.removeAll { $0 == ObjectIdentifier(viewer) }
        }
    }

    // MARK: Panes: Files and Contents (stacked or side by side), sorting

    private var settingsLayout: String { ProofsheetSettings.load().folderPaneLayout }

    /// The left column is a stack: Files, Search (when open), and Contents unless Contents has
    /// its own column (side by side).
    private func applyPaneLayout() {
        let searchWasOpen = searchPaneVisible
        if let contentsColumn { splitViewController.removeSplitViewItem(contentsColumn) }
        contentsColumn = nil
        for item in stack.splitViewItems { stack.removeSplitViewItem(item) }
        stackFilesItem = nil
        stackContentsItem = nil
        stack.splitView.isVertical = false
        let files = NSSplitViewItem(viewController: filesPane)
        files.canCollapse = true
        files.minimumThickness = 120
        let search = NSSplitViewItem(viewController: searchPane)
        search.canCollapse = true
        search.minimumThickness = 220
        search.isCollapsed = !searchWasOpen
        searchPane.setActive(searchWasOpen)
        stack.addSplitViewItem(files)
        stack.addSplitViewItem(search)
        stackFilesItem = files
        stackSearchItem = search
        if settingsLayout == "columns" {
            let item = NSSplitViewItem(contentListWithViewController: contentsPane)
            item.canCollapse = true
            item.minimumThickness = 160
            item.maximumThickness = 420
            splitViewController.insertSplitViewItem(item, at: 1)
            contentsColumn = item
            stack.splitView.autosaveName = "ProofsheetFolderPanes.columns"
        } else {
            let contents = NSSplitViewItem(viewController: contentsPane)
            contents.canCollapse = true
            contents.minimumThickness = 80
            stack.addSplitViewItem(contents)
            stackContentsItem = contents
            stack.splitView.autosaveName = "ProofsheetFolderPanes.3"
        }
        sidebarHost.show(stack)
    }

    private var searchPaneVisible: Bool { !sidebarItem.isCollapsed && stackSearchItem?.isCollapsed == false }

    /// Panes in the left column that are showing.
    private var visibleStackPanes: Int { stack.splitViewItems.filter { !$0.isCollapsed }.count }

    /// Opening Search at a sliver isn't useful: if it opens under 300 pt, Files gets about a
    /// third of the column, Search about half, Contents the rest (or Search the rest beside Files).
    private func giveSearchRoom() {
        let splitView = stack.splitView
        splitView.layoutSubtreeIfNeeded()
        guard searchPane.view.frame.height < 300 else { return }
        let height = splitView.bounds.height
        if stackContentsItem != nil {
            splitView.setPosition(height * 0.32, ofDividerAt: 0)
            splitView.setPosition(height * 0.82, ofDividerAt: 1)
        } else {
            splitView.setPosition(height * 0.38, ofDividerAt: 0)
        }
    }

    private func hideSearchPane() {
        guard let stackSearchItem, !stackSearchItem.isCollapsed else { return }
        stackSearchItem.animator().isCollapsed = true
        searchPane.setActive(false)
        searchCancel?.cancel()
        if let viewer = activeDocument { window?.makeFirstResponder(viewer.isEditing ? viewer.editor.textView : viewer.content.renderer?.webView) }
    }

    @objc func toggleSideBySide(_ sender: Any?) {
        var settings = ProofsheetSettings.load()
        settings.folderPaneLayout = settings.folderPaneLayout == "columns" ? "stacked" : "columns"
        settings.save()
        if sidebarItem.isCollapsed { sidebarItem.isCollapsed = false }
        applyPaneLayout()
    }

    @objc func toggleFilesPane(_ sender: Any?) {
        guard let stackFilesItem else { return }
        if sidebarItem.isCollapsed { sidebarItem.animator().isCollapsed = false; stackFilesItem.isCollapsed = false; return }
        // Hiding the last visible pane hides the sidebar instead.
        if !stackFilesItem.isCollapsed, visibleStackPanes == 1 { sidebarItem.animator().isCollapsed = true; return }
        stackFilesItem.animator().isCollapsed.toggle()
    }

    @objc func toggleContentsPane(_ sender: Any?) {
        if let stackContentsItem {
            if sidebarItem.isCollapsed { sidebarItem.animator().isCollapsed = false; stackContentsItem.isCollapsed = false; return }
            if !stackContentsItem.isCollapsed, visibleStackPanes == 1 { sidebarItem.animator().isCollapsed = true; return }
            stackContentsItem.animator().isCollapsed.toggle()
        } else {
            contentsColumn?.animator().isCollapsed.toggle()
        }
    }

    private var filesPaneVisible: Bool { !sidebarItem.isCollapsed && !(stackFilesItem?.isCollapsed ?? false) }
    private var contentsPaneVisible: Bool {
        if let stackContentsItem { return !sidebarItem.isCollapsed && !stackContentsItem.isCollapsed }
        return !(contentsColumn?.isCollapsed ?? true)
    }

    /// The tree in the chosen order (re-sorting doesn't rescan).
    private func showTree() {
        guard let tree else { return }
        let settings = ProofsheetSettings.load()
        let order = FolderTree.SortOrder(rawValue: settings.filesSortOrder) ?? .name
        let existing = emptyFolders.filter { FileManager.default.fileExists(atPath: rootURL.appending(path: $0).path(percentEncoded: false)) }
        emptyFolders = existing
        filesPane.files.update(tree.inserting(folders: Array(existing)).sorted(by: order, foldersFirst: settings.filesFoldersFirst))
        let pending = afterScan
        afterScan = []
        pending.forEach { $0() }
    }

    // MARK: Export Folder As (spec §21.8)

    @objc func exportFolderAsPDF(_ sender: Any?) { exportFolder(asEPUB: false) }
    @objc func exportFolderAsEPUB(_ sender: Any?) { exportFolder(asEPUB: true) }

    /// The listed files in the Files pane's order, ignored files left out.
    private var exportPaths: [String] {
        guard let tree else { return [] }
        let settings = ProofsheetSettings.load()
        let sorted = tree.sorted(by: FolderTree.SortOrder(rawValue: settings.filesSortOrder) ?? .name, foldersFirst: settings.filesFoldersFirst)
        var paths: [String] = []
        func collect(_ node: FolderTree.Node) {
            if node.isIgnored { return }
            if !node.isDirectory { paths.append(node.relativePath) }
            node.children.forEach(collect)
        }
        sorted.root.children.forEach(collect)
        return paths
    }

    private func exportFolder(asEPUB: Bool) {
        guard let window, !exportPaths.isEmpty else { NSSound.beep(); return }
        let name = rootURL.lastPathComponent
        let type = asEPUB ? (UTType("org.idpf.epub-container") ?? UTType(filenameExtension: "epub") ?? .data) : .pdf
        let fileExtension = asEPUB ? "epub" : "pdf"
        if AppDelegate.isUITesting {
            // The sandboxed save panel can't be driven by UI tests: the app's temporary folder.
            let destination = FileManager.default.temporaryDirectory.appending(path: "ui-folder-export-\(UUID().uuidString).\(fileExtension)")
            Task { await exportFolder(asEPUB: asEPUB, to: destination) }
            return
        }
        let panel = NSSavePanel()
        panel.allowedContentTypes = [type]
        panel.nameFieldStringValue = name + "." + fileExtension
        panel.directoryURL = rootURL.deletingLastPathComponent()
        panel.isExtensionHidden = false
        panel.beginSheetModal(for: window) { [weak self] response in
            guard response == .OK, let destination = panel.url, let self else { return }
            Task { @MainActor in await self.exportFolder(asEPUB: asEPUB, to: destination) }
        }
    }

    private func exportFolder(asEPUB: Bool, to destination: URL) async {
        let paths = exportPaths
        let sources = Dictionary(await currentDocuments().map { ($0.path, $0.source) }, uniquingKeysWith: { first, _ in first })
        let documents = paths.compactMap { path in sources[path].map { (path: path, source: $0) } }
        let name = rootURL.lastPathComponent
        let settings = ProofsheetSettings.load()
        do {
            if asEPUB {
                let epub = try await FolderExport.exportEPUB(root: rootURL, documents: documents, metadata: ExportMetadata(title: name))
                try epub.write(to: destination, options: .atomic)
                if AppDelegate.isUITesting { searchPane.search.testingExtras["folderExport"] = "folderExport=epub:\(documents.count)files" }
            } else {
                let (info, options) = PrintSettingsStore.settings(for: nil, base: .shared)
                let result = try await FolderExport.exportPDF(root: rootURL, documents: documents, title: name, printInfo: info, options: options,
                                                              allowRemoteImages: settings.loadRemoteImagesInViewer, to: destination)
                Self.logger.info("Exported folder PDF: \(result.pageCount, privacy: .public) pages, \(result.outlineEntries, privacy: .public) bookmarks")
                if AppDelegate.isUITesting { searchPane.search.testingExtras["folderExport"] = "folderExport=pdf:pages:\(result.pageCount),outline:\(result.outlineEntries)" }
            }
        } catch {
            presentError(error)
        }
    }

    // MARK: Git status in Files (spec §21.4)

    private var gitTask: Task<Void, Never>?
    private var isGitRepository = false
    private var lastGitRead = Date.distantPast

    /// Reads git status off the main thread, at most once a second.
    private func refreshGitStatus() {
        guard let tree else { return }
        var paths: [String] = []
        func collect(_ node: FolderTree.Node) {
            if node.isIgnored { return } // git doesn't report ignored files
            if !node.isDirectory { paths.append(node.relativePath) }
            node.children.forEach(collect)
        }
        tree.root.children.forEach(collect)
        let listed = paths
        gitTask?.cancel()
        let root = rootURL
        let wait = max(0, 1 - Date().timeIntervalSince(lastGitRead))
        gitTask = Task { @MainActor [weak self] in
            if wait > 0 { try? await Task.sleep(for: .seconds(wait)) }
            guard !Task.isCancelled else { return }
            let result = await Task.detached(priority: .utility) { Result { try GitStatus.read(folder: root, paths: listed) } }.value
            guard let self, !Task.isCancelled else { return }
            lastGitRead = Date()
            let files = filesPane.files
            switch result {
            case .success(let status):
                isGitRepository = true
                files.gitStatus = status
                files.gitUnavailableReason = nil
            case .failure(let error):
                isGitRepository = false
                files.showsOnlyChanged = false
                files.gitStatus = GitStatus()
                let unsupported = error as? GitRepository.Unsupported
                files.gitUnavailableReason = unsupported == .notInRepository ? nil
                    : String(localized: "No git status: \(unsupported?.reason ?? error.localizedDescription)")
            }
            if AppDelegate.isUITesting {
                let marks = files.gitStatus.states.sorted { $0.key < $1.key }.map { "\($0.key):\($0.value.rawValue)" } + files.gitStatus.deleted.map { "\($0):deleted" }
                files.testingGit = marks.isEmpty ? "-" : marks.joined(separator: ",")
            }
        }
    }

    // MARK: File management (spec §21.1, §21.2)

    /// Undo for file operations, separate from the documents' own: registered on the window's
    /// undo manager they marked the file being shown as edited. ⌘Z in Files reaches it (as in Finder).
    let fileUndoManager = UndoManager()

    /// Folders made in this window (shown even while empty).
    private var emptyFolders: Set<String> = []
    /// Work waiting for the next scan (select or rename what was just made).
    private var afterScan: [() -> Void] = []

    private func url(_ path: String) -> URL { path.isEmpty ? rootURL : rootURL.appending(path: path) }

    private func uniqueName(_ base: String, ext: String?, in folder: String) -> String {
        let fileManager = FileManager.default
        func candidate(_ n: Int) -> String { (n == 1 ? base : "\(base) \(n)") + (ext.map { ".\($0)" } ?? "") }
        var n = 1
        while fileManager.fileExists(atPath: url(folder).appending(path: candidate(n)).path(percentEncoded: false)) { n += 1 }
        return candidate(n)
    }

    private func joined(_ folder: String, _ name: String) -> String { folder.isEmpty ? name : folder + "/" + name }

    /// ⌘N in a folder window makes a Markdown file in the selected folder (spec §21.1).
    @objc func newDocument(_ sender: Any?) { newFile(in: filesPane.files.selectedFolder) }

    func newFile(in folder: String) {
        let name = uniqueName(String(localized: "Untitled"), ext: "md", in: folder)
        let path = joined(folder, name)
        do {
            try coordinatedCreate(at: url(path)) { try Data().write(to: $0, options: .withoutOverwriting) }
        } catch { presentError(error); return }
        fileUndoManager.registerUndo(withTarget: self) { $0.trash([path], registerUndo: false) }
        fileUndoManager.setActionName(String(localized: "New File"))
        afterScan.append { [weak self] in
            self?.showFile(self?.url(path) ?? URL(fileURLWithPath: "/"), focusDocument: false)
            self?.filesPane.files.beginRename(path: path)
        }
        rescan()
    }

    func newFolder(in folder: String) {
        let name = uniqueName(String(localized: "untitled folder"), ext: nil, in: folder)
        let path = joined(folder, name)
        do {
            try FileManager.default.createDirectory(at: url(path), withIntermediateDirectories: false)
        } catch { presentError(error); return }
        emptyFolders.insert(path)
        fileUndoManager.registerUndo(withTarget: self) { $0.trash([path], registerUndo: false) }
        fileUndoManager.setActionName(String(localized: "New Folder"))
        afterScan.append { [weak self] in self?.filesPane.files.beginRename(path: path) }
        rescan()
    }

    /// A new name in the same folder; refused when it would hide the file, leave the folder or clash.
    func rename(_ path: String, to name: String) {
        guard !name.contains("/"), !name.contains(":"), !name.hasPrefix(".") else {
            let alert = NSAlert()
            alert.messageText = String(localized: "“\(name)” can't be used as a name.")
            alert.informativeText = String(localized: "Names can't contain “/” or “:”, or start with a dot (that would hide the file).")
            if let window { alert.beginSheetModal(for: window) } else { alert.runModal() }
            showTree()
            return
        }
        let destination = joined((path as NSString).deletingLastPathComponent, name)
        performMoves([.init(from: path, to: destination)], actionName: String(localized: "Rename"))
    }

    func move(_ paths: [String], into folder: String) {
        let moves = paths.map { LinkUpdater.Move(from: $0, to: joined(folder, ($0 as NSString).lastPathComponent)) }
        performMoves(moves, actionName: String(localized: "Move"))
    }

    /// Moves files or folders (rename is a move), then offers to update the links to them, and
    /// in them, across the folder (spec §21.2). One Undo moves them back (and offers the links again).
    private func performMoves(_ moves: [LinkUpdater.Move], actionName: String, registerUndo: Bool = true) {
        let fileManager = FileManager.default
        for move in moves where fileManager.fileExists(atPath: url(move.to).path(percentEncoded: false)) && move.from.lowercased() != move.to.lowercased() {
            let alert = NSAlert()
            alert.messageText = String(localized: "“\((move.to as NSString).lastPathComponent)” already exists.")
            alert.informativeText = String(localized: "Choose another name; nothing was moved.")
            if let window { alert.beginSheetModal(for: window) } else { alert.runModal() }
            showTree()
            return
        }
        Task { @MainActor in
            // Plan with every file's current text (editors included) before anything moves.
            let documents = await currentDocuments().map { (path: $0.path, source: $0.source) }
            let updates = LinkUpdater.plan(documents: documents, moves: moves)
            do {
                for move in moves { try coordinatedMove(from: url(move.from), to: url(move.to)) }
            } catch {
                presentError(error)
                rescan()
                return
            }
            for move in moves {
                if emptyFolders.remove(move.from) != nil { emptyFolders.insert(move.to) }
            }
            if registerUndo {
                let reverse = moves.reversed().map { LinkUpdater.Move(from: $0.to, to: $0.from) }
                fileUndoManager.registerUndo(withTarget: self) { $0.performMoves(reverse, actionName: actionName) }
                fileUndoManager.setActionName(actionName)
            }
            if let first = moves.first, !fileManager.isDirectory(url(first.to)) {
                afterScan.append { self.filesPane.files.select(first.to) }  // cleared by the next scan
            }
            rescan()
            offerLinkUpdates(updates, sources: Dictionary(documents.map { (LinkUpdater.mapped($0.path, moves), $0.source) }, uniquingKeysWith: { a, _ in a }))
        }
    }

    /// Redirect Links to a file (spec §21.10): every link to `path` points at another file instead.
    func redirectLinks(to path: String) {
        guard let window, let tree else { return }
        let alert = NSAlert()
        alert.messageText = String(localized: "Redirect links to “\((path as NSString).lastPathComponent)”")
        alert.informativeText = String(localized: "Links to this file, in every file of the folder, will point at the file you choose. You'll see every change before anything is written.")
        let field = NSComboBox(frame: NSRect(x: 0, y: 0, width: 320, height: 26))
        field.completes = true
        field.usesDataSource = false
        field.addItems(withObjectValues: tree.filePaths.filter { $0 != path })
        field.placeholderString = String(localized: "Path in the folder")
        field.setAccessibilityIdentifier("RedirectTarget")
        alert.accessoryView = field
        alert.addButton(withTitle: String(localized: "Continue"))
        alert.addButton(withTitle: String(localized: "Cancel"))
        alert.window.initialFirstResponder = field
        alert.beginSheetModal(for: window) { [weak self] response in
            guard let self, response == .alertFirstButtonReturn else { return }
            let target = field.stringValue.trimmingCharacters(in: .whitespaces).trimmingCharacters(in: CharacterSet(charactersIn: "/"))
            guard !target.isEmpty, target != path, FileManager.default.fileExists(atPath: url(target).path(percentEncoded: false)) else {
                NSSound.beep()
                return
            }
            Task { @MainActor in
                let documents = await self.currentDocuments().map { (path: $0.path, source: $0.source) }
                let updates = LinkUpdater.plan(documents: documents, moves: [.init(from: path, to: target)], filesMove: false)
                if updates.isEmpty {
                    if AppDelegate.isUITesting { self.searchPane.search.testingExtras["linkUpdates"] = "linkUpdates=0" }
                    let none = NSAlert()
                    none.messageText = String(localized: "No links point to “\((path as NSString).lastPathComponent)”.")
                    none.beginSheetModal(for: window, completionHandler: nil)
                    return
                }
                self.offerLinkUpdates(updates, sources: Dictionary(documents.map { ($0.path, $0.source) }, uniquingKeysWith: { a, _ in a }),
                                      message: String(AttributedString(localized: "^[\(updates.count) link](inflect: true) to “\((path as NSString).lastPathComponent)” will point to “\((target as NSString).lastPathComponent)”.").characters))
            }
        }
    }

    private func offerLinkUpdates(_ updates: [LinkUpdater.Update], sources: [String: String], message: String? = nil) {
        guard !updates.isEmpty, let window else { return }
        // Each row shows the link's destination, old → new (the line around it is in the editor).
        let replacements = updates.map { update in
            FolderReplacement(path: update.newPath, line: update.line, range: update.range, replacement: update.new,
                              before: update.old, after: update.new)
        }
        let plan = Dictionary(grouping: replacements, by: \.path)
        let text = message ?? String(AttributedString(localized: "Found ^[\(updates.count) link](inflect: true) to the old place. Update to follow the move?").characters)
        let preview = ReplacePreviewController(plan: plan, order: plan.keys.sorted(), title: String(localized: "Update Links"), message: text,
                                               confirm: String(localized: "Update Links"), cancel: String(localized: "Don't Update"))
        replacePreview = preview
        if AppDelegate.isUITesting { searchPane.search.testingExtras["linkUpdates"] = "linkUpdates=\(updates.count)" }
        preview.begin(for: window) { [weak self] chosen in
            self?.replacePreview = nil
            guard !chosen.isEmpty else { return }
            self?.applyReplacements(chosen, sources: sources)
        }
    }

    func trash(_ paths: [String], registerUndo: Bool = true) {
        var restored: [(trashed: URL, original: String)] = []
        for path in paths {
            do {
                var result: NSURL?
                try FileManager.default.trashItem(at: url(path), resultingItemURL: &result)
                if let result { restored.append((result as URL, path)) }
                emptyFolders.remove(path)
            } catch {
                presentError(error)
            }
        }
        if registerUndo, !restored.isEmpty {
            fileUndoManager.registerUndo(withTarget: self) { controller in
                for item in restored { try? FileManager.default.moveItem(at: item.trashed, to: controller.url(item.original)) }
                controller.rescan()
            }
            fileUndoManager.setActionName(String(localized: "Move to Trash"))
        }
        // A file shown here that went to the Trash: show the placeholder.
        if let active = activeDocument?.markdownDocument?.fileURL, paths.contains(where: { active.standardizedFileURL.path(percentEncoded: false).hasPrefix(url($0).standardizedFileURL.path(percentEncoded: false)) }) {
            placeholder.message = String(localized: "Select a Markdown file.")
            show(nil, placeholder: placeholder)
        }
        rescan()
    }

    /// Moves through file coordination, so an open document (NSDocument) follows its file.
    private func coordinatedMove(from source: URL, to destination: URL) throws {
        var coordinationError: NSError?
        var moveError: (any Error)?
        let coordinator = NSFileCoordinator(filePresenter: nil)
        coordinator.coordinate(writingItemAt: source, options: .forMoving, writingItemAt: destination, options: .forReplacing,
                               error: &coordinationError) { from, to in
            coordinator.item(at: from, willMoveTo: to)
            do {
                try FileManager.default.moveItem(at: from, to: to)
                coordinator.item(at: from, didMoveTo: to)
            } catch {
                moveError = error
            }
        }
        if let error = coordinationError ?? moveError { throw error }
    }

    private func coordinatedCreate(at destination: URL, _ write: (URL) throws -> Void) throws {
        var coordinationError: NSError?
        var writeError: (any Error)?
        NSFileCoordinator(filePresenter: nil).coordinate(writingItemAt: destination, options: [], error: &coordinationError) { url in
            do { try write(url) } catch { writeError = error }
        }
        if let error = coordinationError ?? writeError { throw error }
    }

    @objc func sortFiles(_ sender: NSMenuItem) {
        var settings = ProofsheetSettings.load()
        settings.filesSortOrder = FolderTree.SortOrder.allCases[max(0, min(2, sender.tag))].rawValue
        settings.save()
        for controller in Self.openWindows { controller.showTree() }
    }

    /// Show Only Changed Files (spec §21.10): per window, in git repositories.
    @objc func toggleOnlyChangedFiles(_ sender: Any?) {
        guard isGitRepository else { NSSound.beep(); return }
        filesPane.files.showsOnlyChanged.toggle()
    }

    @objc func toggleFoldersOnTop(_ sender: Any?) {
        var settings = ProofsheetSettings.load()
        settings.filesFoldersFirst.toggle()
        settings.save()
        for controller in Self.openWindows { controller.showTree() }
    }

    /// Links to Markdown files inside the folder open here.
    override func showMarkdownFile(_ url: URL, fragment: String?) -> Bool {
        guard relativePath(of: url) != nil else { return false }
        showFile(url, fragment: fragment)
        return true
    }

    override func windowTitle(forDocumentDisplayName displayName: String) -> String { displayName }

    private func updateTitle() {
        if activeDocument == nil {
            window?.title = rootURL.lastPathComponent
            window?.subtitle = ""
        } else {
            synchronizeWindowTitleWithDocumentName()
            window?.subtitle = rootURL.lastPathComponent
        }
    }

    // MARK: Find in Folder (spec §19.1.2)

    @objc func showFindInFolder(_ sender: Any?) {
        if sidebarItem.isCollapsed { sidebarItem.animator().isCollapsed = false }
        let wasCollapsed = stackSearchItem?.isCollapsed ?? false
        stackSearchItem?.isCollapsed = false
        searchPane.setActive(true)
        if wasCollapsed { giveSearchRoom() }
        searchPane.search.focus()
    }

    private func updateIndex(paths: [String]) {
        let index = self.index
        let previous = indexTask
        indexTask = Task { @MainActor [weak self] in
            await previous?.value
            let update = await index.update(paths: paths)
            if let self { SpotlightIndexer.shared.folderChanged(root: rootURL, changed: update.changed, removed: update.removed) }
            if AppDelegate.isUITesting, let self { observeSpotlightForTesting() }
            self?.refreshBacklinks()
            guard let self, searchPaneVisible, !searchPane.search.query.text.isEmpty else { return }
            runSearch(searchPane.search.request) // results follow changes on disk
        }
    }

    /// The indexed files, with the editor's text for files open in Edit mode (unsaved edits
    /// are searched as they are).
    private func currentDocuments() async -> [SearchDocument] {
        await indexTask?.value
        var documents = await index.documents()
        var editing: [String: String] = [:]
        for viewer in openEditors() {
            if let url = viewer.markdownDocument?.fileURL, let path = relativePath(of: url), viewer.markdownDocument?.isDocumentEdited == true {
                editing[path] = viewer.editor.text
            }
        }
        if !editing.isEmpty {
            documents = documents.map { document in editing[document.path].map { SearchDocument(path: document.path, source: $0) } ?? document }
        }
        return documents
    }

    /// Viewers of this folder's files in Edit mode, in this window or any other.
    private func openEditors() -> [DocumentViewController] {
        NSDocumentController.shared.documents.compactMap { ($0 as? MarkdownDocument)?.viewController }
            .filter { $0.isEditing && $0.markdownDocument?.isEditing == true && $0.markdownDocument?.fileURL.flatMap { relativePath(of: $0) } != nil }
    }

    private func runSearch(_ request: FolderSearchViewController.Request) {
        searchCancel?.cancel()
        searchTask?.cancel()
        let query = request.query
        guard !query.text.isEmpty else { searchPane.search.show([]); return }
        let cancel = CancelFlag()
        searchCancel = cancel
        searchPane.search.showSearching()
        searchTask = Task { @MainActor [weak self] in
            guard let self else { return }
            let documents = await searchedDocuments(request.filter)
            let template = request.previewTemplate
            let outcome = await Task.detached(priority: .userInitiated) { () -> Result<([FolderFileMatches], [String: [Int: String]]), Error> in
                Result {
                    let results = try FolderSearch.search(documents, query: query, isCancelled: { cancel.isCancelled })
                    guard let template, !results.isEmpty else { return (results, [:]) }
                    // Inline previews: what each match becomes.
                    let matched = Set(results.map(\.path))
                    let plan = try FolderReplace.plan(documents.filter { matched.contains($0.path) }, query: query, template: template)
                    return (results, plan.mapValues { Dictionary($0.map { ($0.range.location, $0.replacement) }, uniquingKeysWith: { first, _ in first }) })
                }
            }.value
            guard !cancel.isCancelled else { return }
            switch outcome {
            case .success(let (results, previews)): searchPane.search.show(results, previews: previews)
            case .failure(let error): searchPane.search.show([], error: (error as? FolderQuery.InvalidPattern)?.message ?? error.localizedDescription)
            }
        }
    }

    /// The documents the Search pane's include and exclude fields leave in.
    private func searchedDocuments(_ filter: PathFilter) async -> [SearchDocument] {
        let documents = await currentDocuments()
        return filter.isEmpty ? documents : documents.filter { filter.matches($0.path) }
    }

    /// ⌥↩ on a result: the file in its own window (here, if this window already has it open).
    private func showMatchInNewWindow(path: String, match: FolderMatch) {
        openInNewWindow(path: path) { viewer in viewer.reveal(line: match.line, range: match.sourceRange) }
    }

    private func openInNewWindow(path: String, then: @escaping @MainActor (DocumentViewController) -> Void) {
        let url = rootURL.appending(path: path).standardizedFileURL
        if viewers.contains(where: { $0.markdownDocument?.fileURL?.standardizedFileURL == url }) {
            // One place to edit a file at a time: it's already here.
            showFile(url) { then($0) }
            return
        }
        NSDocumentController.shared.openDocument(withContentsOf: url, display: true) { document, _, error in
            if let error { NSApp.presentError(error); return }
            guard let viewer = (document as? MarkdownDocument)?.viewController else { return }
            Task { @MainActor in
                try? await Task.sleep(for: .milliseconds(300))
                then(viewer)
            }
        }
    }

    override var issuesTitle: String { rootURL.lastPathComponent }

    // MARK: Spotlight (spec §19.13), UI testing

    private var spotlightObservation: NSObjectProtocol?

    /// Reports whether the folder's README is searchable by its title in Spotlight.
    private func observeSpotlightForTesting() {
        guard spotlightObservation == nil else { return }
        spotlightObservation = NotificationCenter.default.addObserver(forName: SpotlightIndexer.didIndex, object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated {
                guard let self else { return }
                Task { @MainActor in
                    try? await Task.sleep(for: .seconds(1))
                    let found = await SpotlightIndexer.shared.countItems(titled: "Sample Project")
                    self.searchPane.search.testingExtras["spotlight"] = "spotlight=\(found)"
                }
            }
        }
    }

    // MARK: Open Quickly (spec §20.4)

    override func quickOpenContext() async -> QuickOpenContext {
        let documents = await currentDocuments()
        let current = activeDocument?.markdownDocument?.fileURL.flatMap { relativePath(of: $0) }
        let byID = Dictionary(viewers.map { (ObjectIdentifier($0), $0) }, uniquingKeysWith: { first, _ in first })
        var recent = recentViewers.reversed().compactMap { byID[$0]?.markdownDocument?.fileURL.flatMap { relativePath(of: $0) } }
        for url in NSDocumentController.shared.recentDocumentURLs {
            if let path = relativePath(of: url), !recent.contains(path) { recent.append(path) }
        }
        let open = Set(viewers.compactMap { $0.markdownDocument?.fileURL.flatMap { relativePath(of: $0) } })
        return QuickOpenContext(root: rootURL, documents: documents, currentPath: current, openPaths: open, recent: recent,
                                places: recentPlaceItems(relativeTo: rootURL), canShowAllInSearch: true)
    }

    override func quickOpenPlaceholderContext() -> QuickOpenContext {
        var context = super.quickOpenPlaceholderContext()
        context.root = rootURL
        return context
    }

    override func openQuicklyItem(_ item: QuickOpenItem, mode: QuickOpenMode) {
        let url = rootURL.appending(path: item.path)
        switch mode {
        case .here:
            showFile(url) { viewer in viewer.go(to: item) }
        case .newWindow:
            openInNewWindow(path: item.path) { viewer in viewer.go(to: item) }
        case .reveal:
            if sidebarItem.isCollapsed { sidebarItem.animator().isCollapsed = false }
            stackFilesItem?.isCollapsed = false
            filesPane.files.select(item.path)
            filesPane.files.focus()
        }
    }

    /// Back / Forward: reopens the file if it was closed to save memory.
    override func go(to place: NavigationPlace) {
        showFile(URL(fileURLWithPath: place.path), recordsHistory: false) { viewer in viewer.restore(place) }
    }

    override func showAllInSearch(_ text: String) {
        showFindInFolder(nil)
        searchPane.search.search(for: text)
    }

    private func showMatch(path: String, match: FolderMatch) {
        showFile(rootURL.appending(path: path)) { viewer in
            viewer.reveal(line: match.line, range: match.sourceRange)
        }
    }

    // MARK: Replace in Folder

    private func prepareReplace(_ query: FolderQuery, template: String) {
        guard query.scope == .source, let window else { return }
        Task { @MainActor [weak self] in
            guard let self else { return }
            let documents = await searchedDocuments(searchPane.search.request.filter)
            let plan: [String: [FolderReplacement]]
            do { plan = try FolderReplace.plan(documents, query: query, template: template) } catch { NSSound.beep(); return }
            guard !plan.isEmpty else { NSSound.beep(); return }
            let sources = Dictionary(documents.map { ($0.path, $0.source) }, uniquingKeysWith: { first, _ in first })
            let preview = ReplacePreviewController(plan: plan, order: documents.map(\.path))
            replacePreview = preview
            preview.begin(for: window) { [weak self] chosen in
                self?.replacePreview = nil
                guard !chosen.isEmpty else { return }
                self?.applyReplacements(chosen, sources: sources)
            }
        }
    }

    /// Replace This Match: one change, written like Replace All (and in the log).
    private func replaceOne(path: String, match: FolderMatch, template: String) {
        guard let location = match.sourceRange?.location else { NSSound.beep(); return }
        let query = searchPane.search.query
        Task { @MainActor [weak self] in
            guard let self else { return }
            let documents = await currentDocuments().filter { $0.path == path }
            guard let change = (try? FolderReplace.plan(documents, query: query, template: template))?[path]?.first(where: { $0.range.location == location }) else {
                NSSound.beep()
                return
            }
            applyReplacements([change], sources: Dictionary(documents.map { ($0.path, $0.source) }, uniquingKeysWith: { first, _ in first }))
        }
    }

    /// Writes the chosen changes. Files open in Edit mode change in their editor (one Undo
    /// each); other files are saved safely (backup, verify) and can be reverted from the log.
    private func applyReplacements(_ chosen: [FolderReplacement], sources: [String: String]) {
        let id = UUID()
        var written: [(url: URL, original: Data, written: Data)] = []
        var inEditors = 0
        var skipped: [String] = []
        var count = 0
        let editors = openEditors()
        for (path, changes) in Dictionary(grouping: chosen, by: \.path).sorted(by: { $0.key < $1.key }) {
            guard let source = sources[path] else { continue }
            let url = rootURL.appending(path: path)
            if let editor = editors.first(where: { $0.markdownDocument?.fileURL?.standardizedFileURL == url.standardizedFileURL }) {
                guard Array(editor.editor.text.utf16) == Array(source.utf16) else { skipped.append(path); continue }
                editor.editor.replaceTextUndoably(FolderReplace.apply(changes, to: source), actionName: String(localized: "Replace in Folder"))
                inEditors += 1
                count += changes.count
                continue
            }
            do {
                let bytes = try Data(contentsOf: url)
                guard case .success(let editable) = EditableText.open(bytes), Array(editable.text.utf16) == Array(source.utf16) else {
                    skipped.append(path)
                    continue
                }
                let newBytes = EditableText(text: FolderReplace.apply(changes, to: source), encoding: editable.encoding).encoded()
                try SafeSave.write(newBytes, to: url, expectedOriginal: bytes, backup: MarkdownDocument.backups)
                written.append((url, bytes, newBytes))
                count += changes.count
            } catch {
                Self.logger.error("Replace in Folder skipped a file: \(error.localizedDescription, privacy: .public)")
                skipped.append(path)
            }
        }
        if !written.isEmpty { replaceLog[id] = written }
        var text = String(AttributedString(localized: "Replaced \(count) in ^[\(written.count + inEditors) file](inflect: true).").characters)
        if inEditors > 0 { text += " " + String(localized: "Open files: use Undo.") }
        if !skipped.isEmpty { text += " " + String(localized: "Skipped (changed or not editable): \(skipped.joined(separator: ", ")).") }
        searchPane.search.addLogEntry(id: id, text: text, canRevert: !written.isEmpty)
        reportWrittenBytes(written.map { ($0.url, $0.written) })
        rescan()
    }

    /// Puts back the files a Replace in Folder wrote, unless they changed since.
    private func revertReplace(_ id: UUID) {
        guard let entries = replaceLog.removeValue(forKey: id) else { return }
        var reverted = 0
        var changed: [String] = []
        for entry in entries {
            guard let current = try? Data(contentsOf: entry.url), current == entry.written else {
                changed.append(entry.url.lastPathComponent)
                continue
            }
            do {
                try SafeSave.write(entry.original, to: entry.url, expectedOriginal: entry.written)
                reverted += 1
            } catch {
                changed.append(entry.url.lastPathComponent)
            }
        }
        var text = String(AttributedString(localized: "Reverted ^[\(reverted) file](inflect: true).").characters)
        if !changed.isEmpty { text += " " + String(localized: "Not reverted (changed since): \(changed.joined(separator: ", ")).") }
        searchPane.search.markReverted(id: id, text: text)
        reportWrittenBytes(entries.map { ($0.url, (try? Data(contentsOf: $0.url)) ?? Data()) })
        rescan()
    }

    /// UI testing: the bytes now on disk for files Replace in Folder touched.
    private func reportWrittenBytes(_ files: [(URL, Data)]) {
        guard AppDelegate.isUITesting else { return }
        searchPane.search.testingExtras["bytes"] = files.map { "bytes:\($0.0.lastPathComponent)=\($0.1.base64EncodedString())" }.joined(separator: " ")
    }

    // MARK: Link Report for the whole folder (spec §19.2)

    override func linkRoot(for url: URL) -> URL? {
        relativePath(of: url) != nil ? rootURL : nil
    }

    override func linkPath(for url: URL) -> String { relativePath(of: url) ?? url.lastPathComponent }

    override func documentsForLinkReport() async -> (root: URL, documents: [(path: String, source: String)])? {
        let documents = await currentDocuments()
        return (rootURL, documents.map { ($0.path, $0.source) })
    }

    override var linkReportListsUnusedImages: Bool { true }
    override var linkReportLintsMarkdown: Bool { ProofsheetSettings.load().editorLint != "off" }

    override func revealStyleIssue(path: String, issue: LintIssue) {
        showFile(rootURL.appending(path: path)) { viewer in viewer.reveal(line: issue.line, range: issue.range) }
    }

    override func fixStyleIssue(path: String, issue: LintIssue) {
        showFile(rootURL.appending(path: path)) { [weak self] viewer in
            if viewer.applyLintFix(rule: issue.rule, line: issue.line) { self?.refreshLinkReport() }
        }
    }

    override func revealLinkProblem(_ problem: LinkProblem) {
        if problem.kind == .unusedImage {
            NSWorkspace.shared.activateFileViewerSelecting([rootURL.appending(path: problem.path)])
            return
        }
        showFile(rootURL.appending(path: problem.path)) { viewer in viewer.reveal(line: problem.line, range: problem.range) }
    }

    override func fixLinkProblem(_ problem: LinkProblem) {
        showFile(rootURL.appending(path: problem.path)) { [weak self] viewer in
            if viewer.applyFix(problem) { self?.refreshLinkReport() }
        }
    }

    // MARK: View ▸ Show Ignored Files

    @objc func toggleIgnoredFiles(_ sender: Any?) {
        var settings = ProofsheetSettings.load()
        settings.showIgnoredFiles.toggle()
        settings.save()
        NotificationCenter.default.post(name: ProofsheetSettings.didChangeNotification, object: nil)
    }

    override func validateMenuItem(_ item: NSMenuItem) -> Bool {
        if item.action == #selector(showFindInFolder(_:)) { return true }
        let settings = ProofsheetSettings.load()
        switch item.action {
        case #selector(sortFiles(_:)):
            item.state = FolderTree.SortOrder.allCases.firstIndex(where: { $0.rawValue == settings.filesSortOrder }) == item.tag ? .on : .off
            return true
        case #selector(toggleFoldersOnTop(_:)):
            item.state = settings.filesFoldersFirst ? .on : .off
            return true
        case #selector(toggleOnlyChangedFiles(_:)):
            item.state = filesPane.files.showsOnlyChanged ? .on : .off
            return isGitRepository
        case #selector(toggleSideBySide(_:)):
            item.state = settings.folderPaneLayout == "columns" ? .on : .off
            return true
        case #selector(toggleFilesPane(_:)):
            item.title = filesPaneVisible ? String(localized: "Hide Files") : String(localized: "Show Files")
            return true
        case #selector(toggleContentsPane(_:)):
            item.title = contentsPaneVisible ? String(localized: "Hide Contents") : String(localized: "Show Contents")
            return true
        default: break
        }
        if item.action == #selector(toggleIgnoredFiles(_:)) {
            item.state = ProofsheetSettings.load().showIgnoredFiles ? .on : .off
            return true
        }
        return super.validateMenuItem(item)
    }

    // MARK: Closing

    func windowShouldClose(_ sender: NSWindow) -> Bool {
        // Autosave off: files with unsaved changes that this window shows in the background are
        // asked about one by one (Save / Don't Save / Cancel); the shown file is AppKit's.
        if !ProofsheetSettings.load().editorAutosave {
            let unsaved = viewers.filter { $0 !== activeDocument && $0.markdownDocument?.isDocumentEdited == true }
            if !unsaved.isEmpty {
                Task { @MainActor [weak self] in
                    guard let self else { return }
                    for viewer in unsaved {
                        activate(viewer, fragment: nil)
                        guard await viewer.confirmSaveChanges() else { return }
                    }
                    window?.performClose(nil)
                }
                return false
            }
        }
        // A file waiting for "Keep My Version / Use Other Version" can't be closed silently.
        if let waiting = viewers.first(where: { $0.markdownDocument?.hasUnresolvedExternalChange == true && $0 !== activeDocument }) {
            activate(waiting, fragment: nil)
            NSSound.beep()
            return false
        }
        return true
    }

    override func windowWillClose(_ notification: Notification) {
        super.windowWillClose(notification)
        let current = document as? NSDocument
        for viewer in viewers {
            viewer.tearDown()
            guard let document = viewer.markdownDocument, document !== current else { continue }
            document.folderHost = nil
            // Autosave in place first (spec §18.5), then close; the current document is closed by AppKit.
            if document.hasUnautosavedChanges {
                document.autosave(withImplicitCancellability: false) { error in
                    if error == nil { document.close() }
                }
            } else {
                document.close()
            }
        }
        viewers = []
        watcher?.stop()
        pollTimer?.invalidate()
        searchCancel?.cancel()
        searchTask?.cancel()
        indexTask?.cancel()
        scanTask?.cancel()
        if let editedObservation { NotificationCenter.default.removeObserver(editedObservation) }
        if let settingsObservation { NotificationCenter.default.removeObserver(settingsObservation) }
        if accessingSecurityScope { rootURL.stopAccessingSecurityScopedResource() }
        Self.openWindows.removeAll { $0 === self }
    }
}

/// A cancellation flag shared with search worker threads.
final class CancelFlag: @unchecked Sendable {
    private let lock = NSLock()
    private var cancelled = false
    var isCancelled: Bool { lock.withLock { cancelled } }
    func cancel() { lock.withLock { cancelled = true } }
}

/// A centered message with an optional button (no file selected, file open elsewhere).
final class MessageViewController: NSViewController {
    private let label = NSTextField(wrappingLabelWithString: "")
    private let button = NSButton(title: "", target: nil, action: nil)
    var message = "" { didSet { label.stringValue = message } }
    var action: (title: String, run: () -> Void)? {
        didSet {
            button.isHidden = action == nil
            button.title = action?.title ?? ""
        }
    }

    override func loadView() {
        let root = NSView()
        label.alignment = .center
        label.textColor = .secondaryLabelColor
        label.font = .systemFont(ofSize: NSFont.systemFontSize + 2)
        button.bezelStyle = .push
        button.target = self
        button.action = #selector(run(_:))
        button.isHidden = true
        let stack = NSStackView(views: [label, button])
        stack.orientation = .vertical
        stack.spacing = 12
        stack.translatesAutoresizingMaskIntoConstraints = false
        root.addSubview(stack)
        NSLayoutConstraint.activate([
            stack.centerXAnchor.constraint(equalTo: root.centerXAnchor),
            stack.centerYAnchor.constraint(equalTo: root.centerYAnchor),
            stack.widthAnchor.constraint(lessThanOrEqualTo: root.widthAnchor, constant: -40),
        ])
        view = root
    }

    @objc private func run(_ sender: Any?) { action?.run() }
}

/// Security-scoped bookmarks for folders the user opened, so File ▸ Open Recent can reopen
/// them (spec §19.1, app-scope bookmarks).
enum FolderBookmarks {
    private static let key = "FolderBookmarks"

    static func remember(_ url: URL) {
        guard let data = try? url.bookmarkData(options: .withSecurityScope, includingResourceValuesForKeys: nil, relativeTo: nil) else { return }
        var all = UserDefaults.standard.dictionary(forKey: key) as? [String: Data] ?? [:]
        all[url.standardizedFileURL.path(percentEncoded: false)] = data
        UserDefaults.standard.set(all, forKey: key)
    }

    /// Folders opened for writing from a bookmark this session (kept open while the app runs).
    @MainActor private static var writing: [URL] = []

    /// Starts access to a remembered folder that contains `directory`, for writing images next
    /// to a document (spec §19.3). Returns true if one was found.
    @MainActor
    static func startAccessingForWriting(_ directory: URL) -> Bool {
        let path = directory.standardizedFileURL.path(percentEncoded: false)
        let all = UserDefaults.standard.dictionary(forKey: key) as? [String: Data] ?? [:]
        for (folder, data) in all.sorted(by: { $0.key.count > $1.key.count })
        where path == folder || path.hasPrefix(folder.hasSuffix("/") ? folder : folder + "/") {
            var stale = false
            guard let resolved = try? URL(resolvingBookmarkData: data, options: .withSecurityScope, relativeTo: nil, bookmarkDataIsStale: &stale),
                  resolved.startAccessingSecurityScopedResource() else { continue }
            writing.append(resolved)
            if stale { remember(resolved) }
            return true
        }
        return false
    }

    /// Makes the folder readable if access came from a bookmark. Returns true when the caller
    /// must stop accessing it later.
    static func startAccessing(_ url: URL) -> Bool {
        if FileManager.default.isReadableFile(atPath: url.path(percentEncoded: false)) {
            remember(url)
            return false
        }
        guard let data = (UserDefaults.standard.dictionary(forKey: key) as? [String: Data])?[url.standardizedFileURL.path(percentEncoded: false)] else { return false }
        var stale = false
        guard let resolved = try? URL(resolvingBookmarkData: data, options: .withSecurityScope, relativeTo: nil, bookmarkDataIsStale: &stale) else { return false }
        let started = resolved.startAccessingSecurityScopedResource()
        if stale { remember(resolved) }
        return started
    }
}

/// File ▸ Open accepts folders; opening a folder (Open panel, Open Recent, the Dock icon)
/// makes a folder window instead of a document.
final class ProofsheetDocumentController: NSDocumentController {
    /// File ▸ Open…: Markdown files or folders. (The standard panel filters by the document
    /// types, which greys out folders even with directories allowed.)
    override func openDocument(_ sender: Any?) {
        let panel = NSOpenPanel()
        panel.canChooseFiles = true
        panel.canChooseDirectories = true
        panel.allowsMultipleSelection = true
        panel.treatsFilePackagesAsDirectories = false
        var types: [UTType] = [.folder]
        for name in ["net.daringfireball.markdown", (Bundle.main.bundleIdentifier ?? "") + ".markdown-variant"] {
            if let type = UTType(name) { types.append(type) }
        }
        for ext in MarkdownFiles.extensions { if let type = UTType(filenameExtension: ext) { types.append(type) } }
        panel.allowedContentTypes = types
        panel.prompt = String(localized: "Open")
        panel.message = String(localized: "Choose Markdown files or a folder.")
        panel.begin { [weak self] response in
            guard response == .OK, let self else { return }
            for url in panel.urls {
                self.openDocument(withContentsOf: url, display: true) { _, _, error in
                    if let error { NSApp.presentError(error) }
                }
            }
        }
    }

    override func openDocument(withContentsOf url: URL, display displayDocument: Bool,
                               completionHandler: @escaping (NSDocument?, Bool, (any Error)?) -> Void) {
        // UI tests that work on a copy pass the original path too; AppKit would open it as a
        // document (it reads "-Key value" pairs as settings and opens the leftover path), giving a
        // second window on the repository's own fixtures. Only the copy is opened.
        if AppDelegate.isUITesting, Self.isCopiedLaunchArgument(url) {
            completionHandler(nil, false, nil)
            return
        }
        let isDirectory = (try? url.resourceValues(forKeys: [.isDirectoryKey, .isPackageKey])).map { $0.isDirectory == true && $0.isPackage != true } ?? false
        guard isDirectory else {
            super.openDocument(withContentsOf: url, display: displayDocument, completionHandler: completionHandler)
            return
        }
        FolderWindowController.open(url)
        noteNewRecentDocumentURL(url)
        completionHandler(nil, false, nil)
    }

    private static func isCopiedLaunchArgument(_ url: URL) -> Bool {
        let arguments = ProcessInfo.processInfo.arguments
        guard arguments.contains("-ProofsheetEditFolderCopy") || arguments.contains("-ProofsheetEditCopy") else { return false }
        let path = url.standardizedFileURL.path(percentEncoded: false)
        return arguments.contains { URL(fileURLWithPath: $0).standardizedFileURL.path(percentEncoded: false) == path }
    }
}

private extension FileManager {
    func isDirectory(_ url: URL) -> Bool {
        var directory: ObjCBool = false
        return fileExists(atPath: url.path(percentEncoded: false), isDirectory: &directory) && directory.boolValue
    }
}
