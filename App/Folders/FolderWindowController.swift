import AppKit
import MarkdownRenderKit
import os

/// A folder window (spec §19.1): the folder's Markdown files in the sidebar, the selected
/// file beside them. Each file is still its own `NSDocument`; the window shows one at a time
/// and keeps the others (scroll, zoom, Edit mode, unsaved changes) until it closes. Nothing is
/// written into the folder.
final class FolderWindowController: HostWindowController {
    private static let logger = MarkdownRenderKit.logger(category: "folders")
    /// Folder windows aren't owned by a document, so the class keeps them alive.
    private static var openWindows: [FolderWindowController] = []

    let rootURL: URL
    private let sidebar = FolderSidebarViewController()
    private let placeholder = MessageViewController()
    private var viewers: [DocumentViewController] = []
    private var watcher: FolderWatcher?
    private var scanTask: Task<Void, Never>?
    private var tree: FolderTree?
    private var accessingSecurityScope = false
    private var editedObservation: NSObjectProtocol?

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
        window?.identifier = NSUserInterfaceItemIdentifier("FolderWindow")
        window?.isRestorable = false // reopened from File ▸ Open Recent (docs/DECISIONS.md)
        window?.representedURL = rootURL
        windowFrameAutosaveName = "Proofsheet Folder \(rootURL.path(percentEncoded: false))"
        if !(window?.setFrameUsingName(windowFrameAutosaveName) ?? false) { window?.center() }

        sidebarHost.show(sidebar)
        sidebar.files.rootURL = rootURL
        sidebar.files.onSelectFile = { [weak self] path in
            guard let self else { return }
            showFile(rootURL.appending(path: path))
        }
        sidebar.files.isEdited = { [weak self] path in
            guard let self else { return false }
            let url = rootURL.appending(path: path).standardizedFileURL
            return viewers.contains { $0.markdownDocument?.fileURL?.standardizedFileURL == url && $0.markdownDocument?.isDocumentEdited == true }
        }
        placeholder.message = String(localized: "Select a Markdown file.")
        show(nil, placeholder: placeholder)
        updateTitle()

        editedObservation = NotificationCenter.default.addObserver(forName: MarkdownDocument.editedStateDidChange, object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.sidebar.files.refreshEditedMarks() }
        }
        watcher = FolderWatcher(url: rootURL) { [weak self] in self?.rescan() }
        rescan(selectReadme: true)
        Self.logger.info("Opened a folder window")
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("init(coder:) is not supported") }

    // MARK: Scanning (off the main thread)

    private func rescan(selectReadme: Bool = false) {
        scanTask?.cancel()
        let root = rootURL
        let options = FolderScanner.Options(showIgnored: ProofsheetSettings.load().showIgnoredFiles)
        scanTask = Task { @MainActor [weak self] in
            let tree = await Task.detached(priority: .userInitiated) { FolderScanner.scan(root, options: options) }.value
            guard let self, !Task.isCancelled else { return }
            self.tree = tree
            sidebar.files.update(tree)
            if let current = activeDocument?.markdownDocument?.fileURL, let path = relativePath(of: current) {
                sidebar.files.select(path)
            } else if selectReadme, activeDocument == nil, let readme = Self.readme(in: tree) {
                showFile(rootURL.appending(path: readme))
            }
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
    func showFile(_ url: URL, fragment: String? = nil) {
        let url = url.standardizedFileURL
        if let viewer = viewers.first(where: { $0.markdownDocument?.fileURL?.standardizedFileURL == url }) {
            activate(viewer, fragment: fragment)
            return
        }
        NSDocumentController.shared.openDocument(withContentsOf: url, display: false) { [weak self] document, _, error in
            guard let self else { return }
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
                if let path = relativePath(of: url) { sidebar.files.select(path) }
                return
            }
            let viewer = document.viewController ?? DocumentViewController(document: document)
            document.folderHost = self
            viewers.append(viewer)
            activate(viewer, fragment: fragment)
        }
    }

    private func activate(_ viewer: DocumentViewController, fragment: String?) {
        guard let document = viewer.markdownDocument else { return }
        if let current = self.document as? NSDocument, current !== document {
            current.removeWindowController(self)
        }
        if self.document as? NSDocument !== document { document.addWindowController(self) }
        placeholder.action = nil
        show(viewer)
        if let url = document.fileURL, let path = relativePath(of: url) { sidebar.files.select(path) }
        window?.makeFirstResponder(viewer.isEditing ? viewer.editor.textView : viewer.content.renderer?.webView)
        if let fragment { Task { await viewer.content.scrollToHeading(fragment) } }
    }

    override func activeDocumentDidChange() {
        sidebar.tableOfContents = activeDocument?.tableOfContents
        updateTitle()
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

    // MARK: View ▸ Show Ignored Files

    @objc func toggleIgnoredFiles(_ sender: Any?) {
        var settings = ProofsheetSettings.load()
        settings.showIgnoredFiles.toggle()
        settings.save()
        for controller in Self.openWindows { controller.rescan() }
    }

    override func validateMenuItem(_ item: NSMenuItem) -> Bool {
        if item.action == #selector(toggleIgnoredFiles(_:)) {
            item.state = ProofsheetSettings.load().showIgnoredFiles ? .on : .off
            return true
        }
        return super.validateMenuItem(item)
    }

    // MARK: Closing

    func windowShouldClose(_ sender: NSWindow) -> Bool {
        // A file waiting for "Keep My Version / Use Other Version" can't be closed silently.
        if let waiting = viewers.first(where: { $0.markdownDocument?.hasUnresolvedExternalChange == true && $0 !== activeDocument }) {
            activate(waiting, fragment: nil)
            NSSound.beep()
            return false
        }
        return true
    }

    override func windowWillClose(_ notification: Notification) {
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
        scanTask?.cancel()
        if let editedObservation { NotificationCenter.default.removeObserver(editedObservation) }
        if accessingSecurityScope { rootURL.stopAccessingSecurityScopedResource() }
        Self.openWindows.removeAll { $0 === self }
    }
}

/// Files | Contents above the folder window's sidebar.
final class FolderSidebarViewController: NSViewController {
    let files = FilesViewController()
    private let container = ContainerViewController()
    private let modes = NSSegmentedControl(labels: [String(localized: "Files"), String(localized: "Contents")],
                                           trackingMode: .selectOne, target: nil, action: nil)
    var tableOfContents: SidebarViewController? {
        didSet { if modes.selectedSegment == 1 { container.show(tableOfContents) } }
    }

    override func loadView() {
        let root = NSView()
        modes.selectedSegment = 0
        modes.target = self
        modes.action = #selector(modeChanged(_:))
        modes.segmentDistribution = .fillEqually
        modes.setAccessibilityIdentifier("SidebarMode")
        addChild(container)
        for view in [modes, container.view] as [NSView] {
            view.translatesAutoresizingMaskIntoConstraints = false
            root.addSubview(view)
        }
        NSLayoutConstraint.activate([
            modes.topAnchor.constraint(equalTo: root.safeAreaLayoutGuide.topAnchor, constant: 6),
            modes.leadingAnchor.constraint(equalTo: root.leadingAnchor, constant: 10),
            modes.trailingAnchor.constraint(equalTo: root.trailingAnchor, constant: -10),
            container.view.topAnchor.constraint(equalTo: modes.bottomAnchor, constant: 6),
            container.view.leadingAnchor.constraint(equalTo: root.leadingAnchor),
            container.view.trailingAnchor.constraint(equalTo: root.trailingAnchor),
            container.view.bottomAnchor.constraint(equalTo: root.bottomAnchor),
        ])
        view = root
        container.show(files)
    }

    @objc private func modeChanged(_ sender: NSSegmentedControl) {
        container.show(sender.selectedSegment == 0 ? files : tableOfContents)
    }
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
    override func beginOpenPanel(_ openPanel: NSOpenPanel, forTypes inTypes: [String]?, completionHandler: @escaping (Int) -> Void) {
        openPanel.canChooseDirectories = true
        super.beginOpenPanel(openPanel, forTypes: inTypes, completionHandler: completionHandler)
    }

    override func openDocument(withContentsOf url: URL, display displayDocument: Bool,
                               completionHandler: @escaping (NSDocument?, Bool, (any Error)?) -> Void) {
        let isDirectory = (try? url.resourceValues(forKeys: [.isDirectoryKey, .isPackageKey])).map { $0.isDirectory == true && $0.isPackage != true } ?? false
        guard isDirectory else {
            super.openDocument(withContentsOf: url, display: displayDocument, completionHandler: completionHandler)
            return
        }
        FolderWindowController.open(url)
        noteNewRecentDocumentURL(url)
        completionHandler(nil, false, nil)
    }
}
