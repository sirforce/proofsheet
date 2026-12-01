import AppKit
import MarkdownRenderKit

/// A viewer window (spec §7, §19.1): a sidebar beside one document at a time, with the
/// unified toolbar. `DocumentWindowController` shows a single file; `FolderWindowController`
/// switches between the files of a folder. Document commands from menus and the toolbar go
/// to the document the window shows (`supplementalTarget`).
class HostWindowController: NSWindowController, NSWindowDelegate {
    let splitViewController = NSSplitViewController()
    let sidebarHost = ContainerViewController()
    let documentArea = ContainerViewController()
    private(set) var sidebarItem: NSSplitViewItem!
    private(set) var toolbarController: ToolbarController?
    private(set) var activeDocument: DocumentViewController?

    static func makeWindow() -> NSWindow {
        let window = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: 900, height: 1000),
            styleMask: [.titled, .closable, .miniaturizable, .resizable, .fullSizeContentView],
            backing: .buffered, defer: true)
        window.tabbingMode = .automatic // follows System Settings ▸ "Prefer tabs" (Preview behavior)
        window.titlebarSeparatorStyle = .automatic
        window.toolbarStyle = .unified
        window.minSize = NSSize(width: 420, height: 320)
        window.isRestorable = !AppDelegate.isUITesting
        return window
    }

    /// Builds the sidebar | document layout and the toolbar.
    func setUpLayout(sidebarCollapsed: Bool, size: NSSize = NSSize(width: 900, height: 1000)) {
        sidebarItem = NSSplitViewItem(sidebarWithViewController: sidebarHost)
        sidebarItem.canCollapse = true
        sidebarItem.minimumThickness = 180
        sidebarItem.maximumThickness = 360
        sidebarItem.isCollapsed = sidebarCollapsed
        let documentItem = NSSplitViewItem(viewController: documentArea)
        documentItem.minimumThickness = 320
        splitViewController.addSplitViewItem(sidebarItem)
        splitViewController.addSplitViewItem(documentItem)
        window?.contentViewController = splitViewController
        window?.setContentSize(size)
        window?.delegate = self

        toolbarController = ToolbarController(host: self)
        window?.toolbar = toolbarController?.toolbar
        installNavigationGestures()

        // UI tests (screenshots): a fixed window size, as one argument "-ProofsheetWindowSize=WxH".
        // (A separate value argument would be opened by AppKit as a document: "1600x1000 could not be opened".)
        if AppDelegate.isUITesting,
           let argument = ProcessInfo.processInfo.arguments.first(where: { $0.hasPrefix("-ProofsheetWindowSize=") }) {
            let parts = argument.dropFirst("-ProofsheetWindowSize=".count).split(separator: "x").compactMap { Double($0) }
            if parts.count == 2 { window?.setContentSize(NSSize(width: parts[0], height: parts[1])); window?.center() }
        }
    }

    /// Shows a document (or nothing). The previous one keeps its state for when it comes back.
    func show(_ document: DocumentViewController?, placeholder: NSViewController? = nil) {
        guard document !== activeDocument || document == nil else { return }
        activeDocument?.willResignActive()
        activeDocument = document
        document?.host = self
        documentArea.show(document ?? placeholder)
        document?.didBecomeActive()
        toolbarController?.updateEditItem()
        activeDocumentDidChange()
        historyDidChange()
    }

    /// Subclasses update the sidebar and title.
    func activeDocumentDidChange() {}

    /// Where links of a file resolve (a folder window: its folder). Nil: the file's folder.
    func linkRoot(for url: URL) -> URL? { nil }

    // MARK: Window ▸ Link Report (spec §19.2)

    private var linkReport: LinkReportController?
    private var linkReportTask: Task<Void, Never>?

    @objc func showLinkReport(_ sender: Any?) {
        if linkReport == nil {
            let report = LinkReportController(title: String(localized: "Issues: \(issuesTitle)"))
            report.onRefresh = { [weak self] in self?.refreshLinkReport() }
            report.onReveal = { [weak self] problem in self?.revealLinkProblem(problem) }
            report.onFix = { [weak self] problem in self?.fixLinkProblem(problem) }
            report.onFixStyle = { [weak self] path, issue in self?.fixStyleIssue(path: path, issue: issue) }
            report.onRevealStyle = { [weak self] path, issue in self?.revealStyleIssue(path: path, issue: issue) }
            linkReport = report
        }
        linkReport?.showWindow(sender)
        refreshLinkReport()
    }

    /// The documents a report covers: the current file (with the editor's text).
    /// How links from other files name `url` (Copy Link to Heading from Another File, spec §21.5):
    /// the file's name here; folder windows use the path inside the folder.
    func linkPath(for url: URL) -> String { url.lastPathComponent }

    func documentsForLinkReport() async -> (root: URL, documents: [(path: String, source: String)])? {
        guard let document = activeDocument, let scope = document.linkScope() else { return nil }
        let source = document.markdownDocument?.currentText ?? ""
        return (scope.root, [(scope.path, source)])
    }

    /// Folder reports also list images nothing uses (spec §19.3).
    var linkReportListsUnusedImages: Bool { false }
    /// Style issues in the report (Settings ▸ Editor ▸ Check Markdown style).
    var linkReportLintsMarkdown: Bool { ProofsheetSettings.load().editorLint == "always" }

    func refreshLinkReport() {
        guard let report = linkReport else { return }
        let listsUnusedImages = linkReportListsUnusedImages
        let lints = linkReportLintsMarkdown
        report.showChecking()
        linkReportTask?.cancel()
        linkReportTask = Task { @MainActor [weak self] in
            guard let self, let (root, documents) = await documentsForLinkReport() else { report.show([]); return }
            let (results, style, ignored) = await Task.detached(priority: .userInitiated) { () -> ([LinkCheckResult], [(String, LintIssue)], [String]) in
                let checker = LinkChecker(root: root)
                let configuration = LintConfiguration.load(from: root)
                let slots = LinkResults(count: documents.count)
                let lintSlots = LintResults(count: documents.count)
                DispatchQueue.concurrentPerform(iterations: documents.count) { index in
                    slots.set(index, checker.check(path: documents[index].path, source: documents[index].source))
                    if lints { lintSlots.set(index, MarkdownLint.lint(documents[index].source, configuration: configuration).map { (documents[index].path, $0) }) }
                }
                var results = slots.values()
                if listsUnusedImages { results.append(LinkCheckResult(problems: checker.unusedImages(in: documents), webLinks: [])) }
                return (results, lintSlots.values(), lints ? configuration.ignored : [])
            }.value
            guard !Task.isCancelled else { return }
            report.show(results, style: lints ? style : nil, ignoredConfiguration: ignored)
        }
    }

    /// Shows the problem's link in its file.
    func revealLinkProblem(_ problem: LinkProblem) {
        recordCurrentPlace()
        activeDocument?.reveal(line: problem.line, range: problem.range)
    }

    func fixLinkProblem(_ problem: LinkProblem) {
        if activeDocument?.applyFix(problem) == true { refreshLinkReport() }
    }

    func revealStyleIssue(path: String, issue: LintIssue) {
        recordCurrentPlace()
        activeDocument?.reveal(line: issue.line, range: issue.range)
    }

    func fixStyleIssue(path: String, issue: LintIssue) {
        if activeDocument?.applyLintFix(rule: issue.rule, line: issue.line) == true { refreshLinkReport() }
    }

    /// A link to a Markdown file was clicked. Folder windows show files inside their folder
    /// themselves; returns false to open the file in its own window.
    func showMarkdownFile(_ url: URL, fragment: String?) -> Bool { false }

    // MARK: Open Quickly (spec §20.4)

    private var openQuickly: OpenQuicklyController?
    private var openQuicklyTask: Task<Void, Never>?

    @objc func showOpenQuickly(_ sender: Any?) {
        guard let window else { return }
        if let openQuickly, openQuickly.isVisible { openQuickly.close(); return }
        let palette = openQuickly ?? OpenQuicklyController(parent: window)
        openQuickly = palette
        palette.onOpen = { [weak self] item, mode in self?.openQuicklyItem(item, mode: mode) }
        palette.onShowAll = { [weak self] text in self?.showAllInSearch(text) }
        openQuicklyTask?.cancel()
        openQuicklyTask = Task { @MainActor [weak self] in
            guard let self else { return }
            // A sheet asking for access would take focus from the palette: ask first.
            await prepareOpenQuickly()
            guard !Task.isCancelled else { return }
            // Show at once with what's at hand; the folder's documents follow.
            palette.show(context: quickOpenPlaceholderContext())
            let context = await quickOpenContext()
            guard !Task.isCancelled, palette.isVisible else { return }
            palette.update(context: context)
        }
    }

    /// Before the folder is indexed: the file in front.
    func quickOpenPlaceholderContext() -> QuickOpenContext {
        guard let document = activeDocument?.markdownDocument, let url = document.fileURL else { return QuickOpenContext(documents: []) }
        let name = url.lastPathComponent
        return QuickOpenContext(root: url.deletingLastPathComponent(), documents: [SearchDocument(path: name, source: document.currentText ?? "")],
                                currentPath: name, openPaths: [name])
    }

    /// Runs before the palette shows (single-file windows ask for folder access here).
    func prepareOpenQuickly() async {}

    /// What the Issues window is about: the file, or the folder in folder windows.
    var issuesTitle: String { window?.title ?? "" }

    /// What the palette searches (overridden by folder and single-file windows).
    func quickOpenContext() async -> QuickOpenContext { quickOpenPlaceholderContext() }

    /// Opens a palette result.
    func openQuicklyItem(_ item: QuickOpenItem, mode: QuickOpenMode) {
        recordCurrentPlace()
        activeDocument?.go(to: item)
    }

    /// "Show all in Search" (folder windows).
    func showAllInSearch(_ text: String) {}

    // MARK: Routing document commands

    override func supplementalTarget(forAction action: Selector, sender: Any?) -> Any? {
        if let activeDocument, activeDocument.responds(to: action) { return activeDocument }
        return super.supplementalTarget(forAction: action, sender: sender)
    }

    @objc func toggleTableOfContents(_ sender: Any?) {
        splitViewController.toggleSidebar(sender)
        invalidateRestorableState()
    }

    @objc func validateMenuItem(_ item: NSMenuItem) -> Bool {
        if item.action == #selector(showLinkReport(_:)) { return activeDocument?.markdownDocument?.fileURL != nil || self is FolderWindowController }
        if item.action == #selector(navigateBack(_:)) { return history.canGoBack }
        if item.action == #selector(navigateForward(_:)) { return history.canGoForward }
        if item.action == #selector(showOpenQuickly(_:)) { return activeDocument?.markdownDocument?.fileURL != nil || self is FolderWindowController }
        if item.action == #selector(toggleTableOfContents(_:)) {
            item.title = sidebarItem.isCollapsed ? String(localized: "Show Sidebar") : String(localized: "Hide Sidebar")
        }
        return true
    }

    // MARK: State restoration (zoom, sidebar)

    override func encodeRestorableState(with coder: NSCoder) {
        super.encodeRestorableState(with: coder)
        if let activeDocument { coder.encode(activeDocument.content.zoom, forKey: "zoom") }
        coder.encode(sidebarItem.isCollapsed, forKey: "sidebarCollapsed")
    }

    override func restoreState(with coder: NSCoder) {
        super.restoreState(with: coder)
        if coder.containsValue(forKey: "zoom") { activeDocument?.content.zoom = coder.decodeDouble(forKey: "zoom") }
        if coder.containsValue(forKey: "sidebarCollapsed") { sidebarItem.isCollapsed = coder.decodeBool(forKey: "sidebarCollapsed") }
    }

    // MARK: Search field

    /// The search field gets a field editor that forwards ⌘G/⇧⌘G/⌘E to the document
    /// instead of swallowing them (Safari/Preview behavior).
    private lazy var searchFieldEditor: FindForwardingFieldEditor = {
        let editor = FindForwardingFieldEditor()
        editor.isFieldEditor = true
        editor.findHandler = { [weak self] sender in self?.activeDocument?.performTextFinderAction(sender) }
        return editor
    }()

    func windowWillReturnFieldEditor(_ sender: NSWindow, to client: Any?) -> Any? {
        // The toolbar search field and the find bar's field (spec §20.3).
        guard let field = client as? NSSearchField else { return nil }
        return field.identifier?.rawValue == "SearchField" || field.accessibilityIdentifier() == "FindBarField" ? searchFieldEditor : nil
    }

    func windowWillClose(_ notification: Notification) {
        linkReport?.close()
        linkReportTask?.cancel()
        if let navigationMonitor { NSEvent.removeMonitor(navigationMonitor) }
        navigationMonitor = nil
    }

    // MARK: Back and forward (spec §20.5)

    private(set) var history = NavigationHistory()
    private var navigationMonitor: Any?

    /// Puts where the window is now on the Back list, before a jump (or `place` instead).
    func recordCurrentPlace(_ place: NavigationPlace? = nil) {
        guard let place = place ?? activeDocument?.currentPlace() else { return }
        history.leave(place)
        historyDidChange()
    }

    // Not goBack:/goForward:, which WKWebView answers itself (its own, empty, history).
    @objc func navigateBack(_ sender: Any?) { navigate(back: true, steps: 1) }
    @objc func navigateForward(_ sender: Any?) { navigate(back: false, steps: 1) }

    /// Back or Forward `steps` places. Places in deleted files are skipped, with a beep.
    func navigate(back: Bool, steps: Int) {
        var here = activeDocument?.currentPlace()
        var steps = steps
        while let target = back ? history.goBack(from: here, steps: steps) : history.goForward(from: here, steps: steps) {
            if FileManager.default.fileExists(atPath: target.path) {
                go(to: target)
                historyDidChange()
                return
            }
            NSSound.beep()
            history.remove(path: target.path)
            here = nil
            steps = 1
        }
        NSSound.beep()
        historyDidChange()
    }

    /// Shows a place from the history (folder windows switch files).
    func go(to place: NavigationPlace) {
        if let document = activeDocument, document.markdownDocument?.fileURL?.standardizedFileURL.path(percentEncoded: false) == place.path {
            document.restore(place)
        }
    }

    /// Recent places as Open Quickly rows, with paths relative to `root`.
    func recentPlaceItems(relativeTo root: URL) -> [QuickOpenItem] {
        let base = root.standardizedFileURL.path(percentEncoded: false)
        let prefix = base.hasSuffix("/") ? base : base + "/"
        return history.recentPlaces.compactMap { place in
            guard place.path.hasPrefix(prefix) else { return nil }
            let line = place.cursorLine ?? max(1, Int(place.topLine.rounded(.down)))
            return QuickOpenItem(kind: .place, path: String(place.path.dropFirst(prefix.count)), title: place.title,
                                 highlights: [], line: line, anchor: nil, score: 0)
        }
    }

    func historyDidChange() {
        toolbarController?.updateNavigation(history)
        if AppDelegate.isUITesting { activeDocument?.content.lastHistory = "\(history.back.count)/\(history.forward.count)" }
    }

    /// Mouse back/forward buttons and swipe gestures.
    private func installNavigationGestures() {
        navigationMonitor = NSEvent.addLocalMonitorForEvents(matching: [.otherMouseUp, .swipe]) { [weak self] event in
            let type = event.type, button = event.buttonNumber, deltaX = event.deltaX, windowNumber = event.windowNumber
            let handled = MainActor.assumeIsolated { () -> Bool in
                guard let self, windowNumber == self.window?.windowNumber else { return false }
                switch type {
                case .otherMouseUp where button == 3: self.navigateBack(nil)
                case .otherMouseUp where button == 4: self.navigateForward(nil)
                case .swipe where deltaX > 0: self.navigateBack(nil)
                case .swipe where deltaX < 0: self.navigateForward(nil)
                default: return false
                }
                return true
            }
            return handled ? nil : event
        }
    }
}

/// Shows one child view controller filling its view (sidebar content, the current document).
final class ContainerViewController: NSViewController {
    private(set) var current: NSViewController?

    override func loadView() { view = NSView() }

    func show(_ child: NSViewController?) {
        guard child !== current else { return }
        if let current {
            current.view.removeFromSuperview()
            current.removeFromParent()
        }
        current = child
        guard let child else { return }
        addChild(child)
        child.view.frame = view.bounds
        child.view.autoresizingMask = [.width, .height]
        view.addSubview(child.view)
    }
}

/// Thread-safe slots for parallel link checks.
final class LinkResults: @unchecked Sendable {
    private var slots: [LinkCheckResult?]
    private let lock = NSLock()
    init(count: Int) { slots = Array(repeating: nil, count: count) }
    func set(_ index: Int, _ value: LinkCheckResult) { lock.withLock { slots[index] = value } }
    func values() -> [LinkCheckResult] { lock.withLock { slots.compactMap { $0 } } }
}

/// Thread-safe slots for parallel lint runs.
final class LintResults: @unchecked Sendable {
    private var slots: [[(String, LintIssue)]?]
    private let lock = NSLock()
    init(count: Int) { slots = Array(repeating: nil, count: count) }
    func set(_ index: Int, _ value: [(String, LintIssue)]) { lock.withLock { slots[index] = value } }
    func values() -> [(String, LintIssue)] { lock.withLock { slots.compactMap { $0 }.flatMap { $0 } } }
}
