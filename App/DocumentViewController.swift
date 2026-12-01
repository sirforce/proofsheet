import AppKit
import MarkdownRenderKit
import os
import UniformTypeIdentifiers

/// One document's viewer (spec §7, §18): rendered document, and in Edit mode the source
/// beside it, plus everything that belongs to the document — zoom, find, appearance, live
/// reload, links, print and PDF, external changes. A window (`HostWindowController`) shows
/// one at a time: a single-file window has exactly one; a folder window switches between them.
final class DocumentViewController: NSSplitViewController {
    let logger = MarkdownRenderKit.logger(category: "viewer")
    /// The document's table of contents, shown in the window's sidebar.
    let tableOfContents = SidebarViewController()
    let content = ContentViewController()
    let editor = EditorViewController()
    private var editorItem: NSSplitViewItem?
    private var contentItem: NSSplitViewItem!
    /// Linked scrolling: the latest line to show in the preview (coalesced while scrolling).
    private var pendingPreviewLine: Double?
    private var previewScrollTask: Task<Void, Never>?
    private var previewTask: Task<Void, Never>?
    private var infoPanel: DocumentInfoPanelController?
    /// The find bar (spec §20.3) and the editor's current matches.
    private var findBar: FindBar?
    private var editorMatches: [NSRange] = []
    private var editorMatchIndex = -1
    private var changeBar: ExternalChangeBar?
    /// "Updated with changes made by another app" (Edit mode), with the text it replaced.
    private var reloadBar: ExternalChangeBar?
    private var textBeforeReload: String?
    /// Set while this window itself loads the disk version (Use Other Version).
    private var adoptingDiskVersion = false
    private var pendingDiskData: Data?
    private var compareWindow: CompareWindowController?
    private var infoTask: Task<Void, Never>?
    private var sharedDefaultsObservation: NSKeyValueObservation?

    private(set) weak var markdownDocument: MarkdownDocument?
    /// The window currently showing this document.
    weak var host: HostWindowController?
    var toolbarController: ToolbarController? { host?.toolbarController }
    private var window: NSWindow? { view.window }

    static let zoomLevels: [Double] = [0.5, 0.67, 0.75, 0.8, 0.9, 1.0, 1.1, 1.25, 1.5, 1.75, 2.0, 2.5, 3.0, 4.0]

    init(document: MarkdownDocument) {
        markdownDocument = document
        super.init(nibName: nil, bundle: nil)
        document.viewController = self
        configure(document: document)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("init(coder:) is not supported") }

    private func configure(document: MarkdownDocument) {
        let settings = ProofsheetSettings.load()
        contentItem = NSSplitViewItem(viewController: content)
        contentItem.minimumThickness = 320
        addSplitViewItem(contentItem)

        tableOfContents.onSelectHeading = { [weak self] anchor in
            self?.host?.recordCurrentPlace() // Back returns here (spec §20.5)
            self?.scrollToHeading(anchor)
        }
        content.onAnchorJump = { [weak self] line in
            guard let self, var place = currentPlace() else { return }
            if !place.isEditing, let line { place.topLine = line }
            host?.recordCurrentPlace(place)
        }
        tableOfContents.onPrintSection = { [weak self] anchor in self?.printSection(anchor) }
        content.onSectionChange = { [weak self] anchor in
            // While editing, Contents follows the cursor instead (spec §19.5).
            guard let self, !isEditing else { return }
            tableOfContents.highlight(anchor)
        }
        editor.onSelectionChange = { [weak self] in
            self?.scheduleOutlineFollow()
            self?.scheduleWordCount()
        }
        editor.properties.onSetScalar = { [weak self] property, value in
            self?.editFrontMatter { matter in
                matter.properties.first { $0.key == property.key && $0.line == property.line }.flatMap { matter.setScalar($0, to: value) }
            }
        }
        editor.properties.onSetList = { [weak self] property, values in
            self?.editFrontMatter { matter in
                matter.properties.first { $0.key == property.key && $0.line == property.line }.flatMap { matter.setList($0, to: values) }
            }
        }
        editor.properties.onAdd = { [weak self] key, value in self?.editFrontMatter { $0.add(key: key, value: value) } }
        editor.properties.onReveal = { [weak self] line in self?.reveal(line: line) }
        editor.textView.linkCompletions = { [weak self] context in self?.linkCompletions(for: context) ?? [] }
        editor.textView.findHandler = { [weak self] sender in self?.performTextFinderAction(sender) }
        editor.onFoldsChange = { [weak self] in
            guard let self, AppDelegate.isUITesting else { return }
            content.lastFolds = editor.folder.folds.count
        }
        tableOfContents.onMoveHeading = { [weak self] anchor, before in self?.moveSection(anchor: anchor, before: before) }
        content.onLinkActivated = { [weak self] url, modifiers in self?.open(link: url, modifiers: modifiers) }
        content.editorMenuItems = { [weak self] in
            guard let self else { return [] }
            let appearance = NSMenuItem(title: String(localized: "Appearance"), action: nil, keyEquivalent: "")
            appearance.submenu = ProofsheetSettings.appearanceMenu(target: self, action: #selector(chooseAppearance(_:)))
            var items = [openInEditorMenuItem(), appearance]
            if let anchor = content.contextHeading { items = headingLinkItems(anchor) + [.separator()] + items }
            return items
        }
        content.onHeadingLink = { [weak self] anchor, point in
            guard let self, let webView = content.renderer?.webView else { return }
            let menu = NSMenu()
            headingLinkItems(anchor).forEach(menu.addItem)
            menu.popUp(positioning: nil, at: point, in: webView)
        }
        content.onToggleTask = { [weak self] line, checked in self?.toggleTask(line: line, wasChecked: checked) }
        tableOfContents.onCopyLink = { [weak self] anchor, other in self?.copyLink(toHeading: anchor, fromAnotherFile: other) }

        content.zoom = settings.defaultZoom
        document.onReload = { [weak self] in self?.documentReloaded() }
        document.watchForUnreportedChanges()
        document.onExternalChangeWithUnsavedEdits = { [weak self] data in self?.externalChangeWithUnsavedEdits(data) }
        editor.onScroll = { [weak self] line in self?.followEditor(to: line) }
        content.onSourceLine = { [weak self] line in
            guard let self, self.isEditing, self.editorItem?.isCollapsed == false else { return }
            self.editor.scrollToLine(line)
        }
        editor.textView.onKeystrokeMeasured = { [weak self] in
            guard let self else { return }
            let times = self.editor.textView.keystrokeTimes.sorted()
            guard !times.isEmpty else { return }
            let p95 = times[min(times.count - 1, Int(Double(times.count) * 0.95))]
            self.content.keystrokeStats = String(format: "%.1f/%.1f/%d", p95, times.last ?? 0, times.count)
        }
        content.onSourceClick = { [weak self] click in
            guard let self, self.isEditing, self.editorItem?.isCollapsed == false, self.markdownDocument?.isEditing == true else { return }
            self.editor.placeCursor(for: click)
        }
        editor.textView.onInsert = { [weak self] insertion, range in self?.insert(insertion, at: range) ?? false }
        editor.header.onClose = { [weak self] in self?.toggleEditMode(nil) }
        editor.header.onAutosaveChange = { on in
            var settings = ProofsheetSettings.load()
            settings.editorAutosave = on
            settings.save()
            NotificationCenter.default.post(name: ProofsheetSettings.didChangeNotification, object: nil)
        }
        NotificationCenter.default.addObserver(forName: MarkdownDocument.editedStateDidChange, object: document, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.updateHeader() }
        }
        editor.onTextChange = { [weak self] in
            self?.scheduleSaveOrRecovery()
            self?.scheduleFindRefresh()
            self?.typingDismissesReloadNotice()
            self?.schedulePropertiesUpdate()
            self?.scheduleLinkCheck()
            self?.schedulePreview()
            self?.scheduleInfoUpdate()
        }
        document.onSaved = { [weak self] in
            self?.updateInfoPanel()
            if let url = self?.markdownDocument?.fileURL { RecoveryStore.clear(for: url) }
            self?.editor.header.didSave()
            self?.updateHeader()
            guard AppDelegate.isUITesting, let url = self?.markdownDocument?.fileURL, let bytes = try? Data(contentsOf: url) else { return }
            self?.content.lastSave = bytes.base64EncodedString()
        }
        loadViewIfNeeded()
        applyAppearance()
        render(preservingScroll: false)
        DispatchQueue.main.async { [weak self] in self?.offerRecoveredChanges() }

        NotificationCenter.default.addObserver(self, selector: #selector(settingsChanged), name: ProofsheetSettings.didChangeNotification, object: nil)
        // Changes made in Quick Look (another process) arrive through the shared defaults.
        sharedDefaultsObservation = SharedSettings.defaults().observe(\.appearance, options: [.new]) { [weak self] _, _ in
            Task { @MainActor in self?.applyAppearance() }
        }
    }

    // MARK: Rendering

    func render(preservingScroll: Bool) {
        guard let document = markdownDocument else { return }
        let settings = ProofsheetSettings.load()
        let data = document.currentData
        let source = document.currentText ?? ""
        let url = document.fileURL
        // Edit mode: link the preview to the editor's position.
        let editing = isEditing
        let syncLine = editing && preservingScroll ? editor.topVisibleLine() : nil
        // The source map is loaded in viewing too, so Find in Folder can show a match's block.
        let lineCount = editing ? editor.lineCount : EditableText.lineEndingCounts(in: source).total + 1
        let title = url?.deletingPathExtension().lastPathComponent ?? "Untitled"
        let renderOptions = RenderOptions(profile: .fileView, showFrontMatter: settings.showFrontMatter)
        let pageOptions = PageTemplate.Options(allowRemoteImages: settings.loadRemoteImagesInViewer,
                                               renderMermaid: settings.renderMermaid, renderMath: settings.renderMath)
        let renderStart = ContinuousClock.now
        Task { @MainActor in
            let prepared = await Task.detached(priority: .userInitiated) {
                DocumentLoader.prepare(data: data, title: title, renderOptions: renderOptions, pageOptions: pageOptions, limits: .unlimited)
            }.value
            logger.debug("Prepared document for display")
            switch prepared {
            case .page(let html, let rendered, _):
                lastPage = (html, rendered.features, rendered.title)
                tableOfContents.headings = rendered.headings.filter { $0.level <= 4 }
                content.headings = rendered.headings
                await content.show(page: html, documentURL: url, allowRemoteImages: settings.loadRemoteImagesInViewer,
                                   source: source, preservingScroll: preservingScroll,
                                   sourceMap: rendered.blockLines, sourceDetails: rendered.blockDetails, sourceLineCount: lineCount, syncLine: syncLine)
                hasRendered = true
                scheduleWordCount()
                if editing { markCursorInPreview() } // a new page: put the marker back
                if let line = pendingRevealLine {
                    pendingRevealLine = nil
                    await content.scrollPreview(toSourceLine: Double(line))
                }
                if let line = pendingTopLine {
                    pendingTopLine = nil
                    await content.scrollPreview(toSourceLine: line)
                }
                if AppDelegate.isUITesting {
                    let elapsed = ContinuousClock.now - renderStart
                    content.lastPreviewMilliseconds = Int(elapsed.components.seconds * 1000) + Int(elapsed.components.attoseconds / 1_000_000_000_000_000)
                }
            case .plainText(let text):
                tableOfContents.headings = []
                content.showSource(text)
            case .unreadable(let reason):
                tableOfContents.headings = []
                content.showMessage(reason)
            }
        }
    }

    // MARK: Link completion (spec §19.8)

    /// Files and images under the link root, refreshed in the background (completion never waits).
    private var completionFiles: (root: URL, files: [String], images: [String], date: Date)?
    private var completionScan: Task<Void, Never>?

    private func refreshCompletionFiles(root: URL) {
        guard completionScan == nil else { return }
        completionScan = Task { @MainActor [weak self] in
            let (files, images) = await Task.detached(priority: .utility) {
                (FolderScanner.scan(root, options: .init(limit: 5_000)).filePaths, FolderScanner.imagePaths(in: root))
            }.value
            self?.completionFiles = (root, files, images, Date())
            self?.completionScan = nil
        }
    }

    private func linkCompletions(for context: LinkCompletion.Context) -> [String] {
        guard let scope = linkScope() else { return [] }
        if completionFiles?.root != scope.root || Date().timeIntervalSince(completionFiles?.date ?? .distantPast) > 10 {
            refreshCompletionFiles(root: scope.root)
        }
        let cached = completionFiles?.root == scope.root ? completionFiles : nil
        let root = scope.root
        return LinkCompletion.candidates(for: context, documentPath: scope.path, anchors: content.headings.map(\.anchor),
                                         files: cached?.files ?? [], images: cached?.images ?? [],
                                         anchorsOfFile: { LinkCompletion.anchors(ofFileAt: root.appending(path: $0)) })
    }

    // MARK: Cursor marker in the preview (spec §20.2)

    /// Marks the block holding the editor's cursor (or removes the marker outside Edit mode).
    func markCursorInPreview() {
        let line = isEditing && ProofsheetSettings.load().showCursorInPreview
            ? editor.line(at: editor.textView.selectedRange().location) : nil
        Task { await content.markSourceLine(line) }
    }

    @objc func toggleCursorInPreview(_ sender: Any?) {
        var settings = ProofsheetSettings.load()
        settings.showCursorInPreview.toggle()
        settings.save()
        NotificationCenter.default.post(name: ProofsheetSettings.didChangeNotification, object: nil)
    }

    // MARK: Word count (spec §19.7)

    private var wordCountTask: Task<Void, Never>?

    @objc func toggleWordCount(_ sender: Any?) {
        var settings = ProofsheetSettings.load()
        settings.showWordCount.toggle()
        settings.save()
        NotificationCenter.default.post(name: ProofsheetSettings.didChangeNotification, object: nil)
    }

    /// Counts after the preview refresh (or a selection change), off the main thread.
    private func scheduleWordCount() {
        let settings = ProofsheetSettings.load()
        guard settings.showWordCount else { content.showWordCount(nil); return }
        var text = markdownDocument?.currentText ?? ""
        var isSelection = false
        if isEditing {
            let selection = editor.textView.selectedRange()
            if selection.length > 0 {
                text = (editor.text as NSString).substring(with: selection)
                isSelection = true
            }
        }
        wordCountTask?.cancel()
        let source = text, selected = isSelection
        wordCountTask = Task { @MainActor [weak self] in
            try? await Task.sleep(for: .milliseconds(150))
            guard !Task.isCancelled else { return }
            let count = await Task.detached(priority: .utility) { WordCount.count(markdown: source) }.value
            guard let self, !Task.isCancelled else { return }
            content.showWordCount(WordCountText.badge(count, wordsPerMinute: settings.readingWordsPerMinute, selection: selected))
        }
    }

    // MARK: Saving model and recovery (spec §20.1)

    private var saveTask: Task<Void, Never>?
    private var recoveredBar: ExternalChangeBar?

    func updateHeader() {
        guard let document = markdownDocument else { return }
        editor.header.update(name: document.displayName ?? "", edited: document.isDocumentEdited,
                             autosave: ProofsheetSettings.load().editorAutosave)
    }

    /// Autosave on: save after a 1-second pause. Off: keep a recovery copy after 5 seconds.
    private func scheduleSaveOrRecovery() {
        saveTask?.cancel()
        guard isEditing, markdownDocument?.isEditing == true else { return }
        let autosave = MarkdownDocument.autosavesInPlace
        saveTask = Task { @MainActor [weak self] in
            try? await Task.sleep(for: .seconds(autosave ? 1 : 5))
            guard let self, !Task.isCancelled, let document = markdownDocument, document.isDocumentEdited, let url = document.fileURL else { return }
            if autosave {
                document.save(withDelegate: nil, didSave: nil, contextInfo: nil)
            } else {
                RecoveryStore.save(document.currentData, basedOn: document.data, for: url)
            }
        }
    }

    /// Reopening a file with a recovery copy: Restore / Compare… / Discard.
    private func offerRecoveredChanges() {
        guard recoveredBar == nil, let document = markdownDocument, let url = document.fileURL,
              let recovered = RecoveryStore.load(for: url), recovered.bytes != document.data else { return }
        let bar = ExternalChangeBar(style: .recovered(recovered.entry.savedAt))
        bar.onRestore = { [weak self] in self?.restoreRecovered(recovered.bytes, changedOnDisk: recovered.entry.baseHash != RecoveryStore.hash(document.data)) }
        bar.onCompare = { [weak self] in self?.compareRecovered(recovered.bytes) }
        bar.onDiscard = { [weak self] in
            RecoveryStore.clear(for: url)
            self?.hideRecoveredBar()
        }
        recoveredBar = bar
        window?.addTitlebarAccessoryViewController(bar)
    }

    private func hideRecoveredBar() {
        if let recoveredBar, let index = window?.titlebarAccessoryViewControllers.firstIndex(of: recoveredBar) {
            window?.removeTitlebarAccessoryViewController(at: index)
        }
        recoveredBar = nil
    }

    private func restoreRecovered(_ bytes: Data, changedOnDisk: Bool) {
        // The file changed since: look before restoring (nothing is merged automatically).
        if changedOnDisk { compareRecovered(bytes); return }
        if !isEditing { enterEditMode() }
        guard isEditing, editor.textView.isEditable, case .success(let recovered) = EditableText.open(bytes) else { NSSound.beep(); return }
        editor.replaceTextUndoably(recovered.text, actionName: String(localized: "Restore Unsaved Changes"))
        hideRecoveredBar()
    }

    private func compareRecovered(_ bytes: Data) {
        guard let document = markdownDocument, let url = document.fileURL else { return }
        let mine = (try? EditableText.open(bytes).get().text) ?? TextDecoding.decode(bytes) ?? ""
        let disk = document.sourceText ?? ""
        let compare = CompareWindowController(fileName: document.displayName ?? "", mine: mine, theirs: disk)
        compare.onKeepMine = { [weak self] in self?.restoreRecovered(bytes, changedOnDisk: false) }
        compare.onUseOther = { [weak self] in
            RecoveryStore.clear(for: url)
            self?.hideRecoveredBar()
        }
        compareWindow = compare
        compare.showWindow(nil)
    }

    // MARK: Properties (spec §19.6)

    private var propertiesTask: Task<Void, Never>?

    @objc func toggleProperties(_ sender: Any?) {
        guard isEditing else { NSSound.beep(); return }
        editor.showsProperties.toggle()
        if editor.showsProperties { editor.properties.update(FrontMatterProperties.read(editor.text)) }
    }

    private func schedulePropertiesUpdate() {
        guard isEditing, editor.showsProperties else { return }
        propertiesTask?.cancel()
        propertiesTask = Task { @MainActor [weak self] in
            try? await Task.sleep(for: .milliseconds(200))
            guard let self, !Task.isCancelled else { return }
            editor.properties.update(FrontMatterProperties.read(editor.text))
        }
    }

    /// Applies one front matter edit to the editor's text as one Undo, keeping the cursor.
    private func editFrontMatter(_ make: (FrontMatterProperties) -> TextSearch.Edit?) {
        guard isEditing, editor.textView.isEditable, let matter = FrontMatterProperties.read(editor.text), let edit = make(matter) else {
            NSSound.beep()
            return
        }
        let selection = editor.textView.selectedRange()
        let delta = (edit.replacement as NSString).length - edit.range.length
        let caret = selection.location >= NSMaxRange(edit.range) ? NSRange(location: selection.location + delta, length: selection.length) : selection
        editor.textView.replace(edit.range, with: edit.replacement, select: caret, actionName: String(localized: "Edit Property"))
        editor.properties.update(FrontMatterProperties.read(editor.text))
    }

    // MARK: Outline in the editor (spec §19.5)

    private var outlineTask: Task<Void, Never>?

    /// Highlights the heading the cursor is under, after a short pause (typing never waits).
    private func scheduleOutlineFollow() {
        guard isEditing else { return }
        outlineTask?.cancel()
        outlineTask = Task { @MainActor [weak self] in
            try? await Task.sleep(for: .milliseconds(80))
            guard let self, !Task.isCancelled else { return }
            let line = editor.line(at: editor.textView.selectedRange().location)
            let heading = content.headings.last { ($0.sourceLine ?? .max) <= line && $0.level <= 4 }
            tableOfContents.highlight(heading?.anchor)
            markCursorInPreview()
            if AppDelegate.isUITesting { content.lastCursorLine = line }
        }
    }

    /// Dragging a heading in Contents: moves its section before another sibling (or to the end).
    private func moveSection(anchor: String, before: String?) {
        guard isEditing, markdownDocument?.isEditing == true,
              let line = content.headings.first(where: { $0.anchor == anchor })?.sourceLine else { NSSound.beep(); return }
        let beforeLine = before.flatMap { target in content.headings.first { $0.anchor == target }?.sourceLine }
        guard let steps = MarkdownSections.steps(moving: line, before: beforeLine, in: editor.text) else { NSSound.beep(); return }
        editor.textView.moveSection(by: steps, line: line)
    }

    // MARK: Link checking while editing (spec §19.2)

    private var linkTask: Task<Void, Never>?

    /// Where links resolve: the folder of a folder window, else the file's own folder.
    func linkScope() -> (root: URL, path: String)? {
        guard let url = markdownDocument?.fileURL?.standardizedFileURL else { return nil }
        let root = host?.linkRoot(for: url) ?? url.deletingLastPathComponent()
        let rootPath = root.standardizedFileURL.path(percentEncoded: false)
        let prefix = rootPath.hasSuffix("/") ? rootPath : rootPath + "/"
        let path = url.path(percentEncoded: false)
        return (root, path.hasPrefix(prefix) ? String(path.dropFirst(prefix.count)) : url.lastPathComponent)
    }

    /// Checks links after the same short pause as the preview, off the main thread.
    /// Lint runs in folder windows (Settings: In folder windows) or everywhere (Always).
    var lintsMarkdown: Bool {
        switch ProofsheetSettings.load().editorLint {
        case "always": true
        case "folders": host is FolderWindowController
        default: false
        }
    }

    func scheduleLinkCheck() {
        linkTask?.cancel()
        let checkLinks = ProofsheetSettings.load().editorCheckLinks
        let lint = lintsMarkdown
        guard isEditing, markdownDocument?.isEditing == true, checkLinks || lint, let scope = linkScope() else {
            editor.clearLinkProblems()
            return
        }
        let text = editor.text
        linkTask = Task { @MainActor [weak self] in
            try? await Task.sleep(for: .milliseconds(150))
            guard !Task.isCancelled else { return }
            let (links, issues) = await Task.detached(priority: .utility) { () -> ([LinkProblem], [LintIssue]) in
                let links = checkLinks ? LinkChecker(root: scope.root).check(path: scope.path, source: text).problems : []
                let issues = lint ? MarkdownLint.lint(text, configuration: LintConfiguration.load(from: scope.root)) : []
                return (links, issues)
            }.value
            guard let self, !Task.isCancelled, Array(editor.text.utf16) == Array(text.utf16) else { return }
            editor.showProblems(links: links, lint: issues)
        }
    }

    /// Fix… for a style issue: lints the current text again and applies that rule's fix on that
    /// line (only its characters), as one Undo. Enters Edit mode first.
    @discardableResult
    func applyLintFix(rule: String, line: Int) -> Bool {
        if !isEditing { enterEditMode() }
        guard isEditing, markdownDocument?.isEditing == true, editor.textView.isEditable, let scope = linkScope() else { NSSound.beep(); return false }
        let issues = MarkdownLint.lint(editor.text, configuration: LintConfiguration.load(from: scope.root))
        guard let fix = issues.first(where: { $0.rule == rule && $0.line == line })?.fix else { NSSound.beep(); return false }
        editor.textView.replace(fix.range, with: fix.replacement, select: NSRange(location: fix.range.location + (fix.replacement as NSString).length, length: 0),
                                actionName: String(localized: "Fix Style"))
        window?.makeFirstResponder(editor.textView)
        return true
    }

    /// Fix…: replaces exactly the link's destination with the suggested one, as one Undo.
    /// Enters Edit mode first (an explicit user command, spec §18.6).
    @discardableResult
    func applyFix(_ problem: LinkProblem) -> Bool {
        guard let fix = problem.fix, let range = problem.range else { return false }
        if !isEditing { enterEditMode() }
        guard isEditing, markdownDocument?.isEditing == true, editor.textView.isEditable else { NSSound.beep(); return false }
        let text = editor.text as NSString
        guard NSMaxRange(range) <= text.length else { NSSound.beep(); return false }
        let current = text.substring(with: range)
        // Only if the text there is still the destination that was checked.
        guard current == problem.destination || current == problem.destination.removingPercentEncoding
                || problem.destination.removingPercentEncoding == current.removingPercentEncoding else { NSSound.beep(); return false }
        editor.textView.replace(range, with: fix, select: NSRange(location: range.location, length: (fix as NSString).length),
                                actionName: String(localized: "Fix Link"))
        window?.makeFirstResponder(editor.textView)
        return true
    }

    /// A task box clicked in the preview (spec §21.6): one character in the source, one Undo.
    /// If the source changed under it, nothing changes and the preview refreshes.
    func toggleTask(line: Int, wasChecked: Bool) {
        guard isEditing, markdownDocument?.isEditing == true, editor.textView.isEditable else { return }
        guard let edit = TaskToggle.edit(in: editor.text, line: line, wasChecked: wasChecked) else {
            schedulePreview()
            return
        }
        editor.textView.replace(edit.range, with: edit.replacement, select: editor.textView.selectedRange(),
                                actionName: String(localized: "Toggle Task"))
    }

    // MARK: Paste and drop images and files (spec §19.3)

    private enum PlannedInsert {
        /// A new file in the image folder (or an identical one already there).
        case write(name: String, data: Data, isImage: Bool)
        /// A file already inside the folder: linked where it is.
        case link(URL, isImage: Bool)
    }

    /// Images and files pasted or dropped into the editor: images go in the document's image
    /// folder (never over an existing file) and a Markdown link is inserted at the drop point,
    /// as one Undo. Undo removes the text; the file stays.
    private func insert(_ insertion: EditorTextView.Insertion, at range: NSRange) -> Bool {
        guard isEditing, markdownDocument?.isEditing == true, editor.textView.isEditable,
              let documentURL = markdownDocument?.fileURL?.standardizedFileURL else { return false }
        let settings = ProofsheetSettings.load()
        let documentDirectory = documentURL.deletingLastPathComponent()
        let rootPath = (linkScope()?.root ?? documentDirectory).standardizedFileURL.path(percentEncoded: false)
        let rootPrefix = rootPath.hasSuffix("/") ? rootPath : rootPath + "/"
        let folder = documentDirectory.appending(path: ImageInsertion.imageFolder(for: editor.text, fallback: settings.editorImageFolder),
                                                 directoryHint: .isDirectory)
        var planned: [PlannedInsert] = []
        switch insertion {
        case .files(let urls, let copy):
            for url in urls.map(\.standardizedFileURL) {
                let isImage = ImageInsertion.isImage(url)
                // Inside the folder: link it where it is (⌥ copies). Outside: copy it in, so the
                // link works on github.com too.
                if url.path(percentEncoded: false).hasPrefix(rootPrefix), !copy {
                    planned.append(.link(url, isImage: isImage))
                } else if let data = try? Data(contentsOf: url) {
                    planned.append(.write(name: ImageInsertion.sanitize(url.lastPathComponent), data: data, isImage: isImage))
                }
            }
        case .bitmap(let data, let type):
            guard let (encoded, ext) = PastedImage.encode(data, type: type, format: settings.editorPastedImageFormat) else { return false }
            planned.append(.write(name: ImageInsertion.pastedName(at: Date(), extension: ext), data: encoded, isImage: true))
        }
        guard !planned.isEmpty else { return false }

        Task { @MainActor [weak self] in
            guard let self else { return }
            let writes = planned.contains { if case .write = $0 { true } else { false } }
            if writes, !(await WriteAccess.ensure(folder: folder, documentDirectory: documentDirectory, window: window)) { return }
            var snippets: [String] = []
            var written: [String] = []
            var allImages = true
            for item in planned {
                switch item {
                case .link(let url, let isImage):
                    allImages = allImages && isImage
                    snippets.append(ImageInsertion.markdown(for: ImageInsertion.relativeLink(from: documentDirectory, to: url),
                                                            fileName: url.lastPathComponent, isImage: isImage))
                case .write(let name, let data, let isImage):
                    allImages = allImages && isImage
                    do {
                        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
                        let target: URL
                        switch ImageInsertion.placement(name: name, data: data, in: folder) {
                        case .reuse(let url): target = url
                        case .write(let url):
                            try data.write(to: url, options: .withoutOverwriting)
                            target = url
                        }
                        let link = ImageInsertion.relativeLink(from: documentDirectory, to: target)
                        snippets.append(ImageInsertion.markdown(for: link, fileName: target.lastPathComponent, isImage: isImage))
                        written.append("\(link):\(data.count)")
                    } catch {
                        presentError(error)
                        return
                    }
                }
            }
            let text = editor.text as NSString
            let location = min(range.location, text.length)
            let target = NSRange(location: location, length: min(range.length, text.length - location))
            let joined = snippets.joined(separator: snippets.count > 1 ? editor.textView.lineEnding.rawValue : "")
            editor.textView.replace(target, with: joined, select: NSRange(location: location + (joined as NSString).length, length: 0),
                                    actionName: allImages ? String(localized: "Insert Image") : String(localized: "Insert Link"))
            window?.makeFirstResponder(editor.textView)
            if AppDelegate.isUITesting { content.lastInsert = written.isEmpty ? "linked" : written.joined(separator: ",") }
        }
        return true
    }

    // MARK: Showing a match (Find in Folder, spec §19.1.2)

    private var hasRendered = false
    private var pendingRevealLine: Int?
    private var pendingTopLine: Double?

    // MARK: Back and forward (spec §20.5)

    /// Where this document is now: the line at the top, and in Edit mode the cursor.
    func currentPlace() -> NavigationPlace? {
        guard let url = markdownDocument?.fileURL else { return nil }
        let path = url.standardizedFileURL.path(percentEncoded: false)
        let editing = isEditing && editorItem?.isCollapsed == false
        var place = NavigationPlace(path: path, topLine: 1, isEditing: editing)
        if editing {
            let cursor = editor.textView.selectedRange().location
            place.cursor = cursor
            place.cursorLine = editor.line(at: cursor)
            place.topLine = editor.topVisibleLine() ?? Double(place.cursorLine ?? 1)
        } else {
            place.topLine = content.topSourceLine ?? 1
        }
        let line = place.cursorLine ?? Int(place.topLine.rounded(.down))
        let section = content.headings.last { ($0.sourceLine ?? .max) <= line }?.text
        place.title = section.map { "\(url.lastPathComponent) — \($0)" } ?? url.lastPathComponent
        return place
    }

    /// Goes back to a place in this document.
    func restore(_ place: NavigationPlace) {
        if place.isEditing, isEditing, editorItem?.isCollapsed == false, let cursor = place.cursor {
            let length = (editor.text as NSString).length
            editor.textView.setSelectedRange(NSRange(location: min(cursor, length), length: 0))
            editor.scrollToLine(place.topLine)
            window?.makeFirstResponder(editor.textView)
            return
        }
        if hasRendered {
            Task { await content.scrollPreview(toSourceLine: place.topLine) }
        } else {
            pendingTopLine = place.topLine
        }
    }

    /// Go ▸ Go to Line… (⌘L).
    @objc func goToLine(_ sender: Any?) {
        guard let window else { return }
        let alert = NSAlert()
        alert.messageText = String(localized: "Go to Line")
        let source = isEditing ? editor.text : (markdownDocument?.currentText ?? "")
        let total = max(1, source.utf16.reduce(into: 1) { if $1 == 0x0A { $0 += 1 } })
        alert.informativeText = String(localized: "Enter a line number (1–\(total)).")
        let field = NSTextField(frame: NSRect(x: 0, y: 0, width: 200, height: 24))
        field.placeholderString = String(localized: "Line")
        field.setAccessibilityIdentifier("GoToLineField")
        alert.accessoryView = field
        alert.addButton(withTitle: String(localized: "Go"))
        alert.addButton(withTitle: String(localized: "Cancel"))
        alert.window.initialFirstResponder = field
        alert.beginSheetModal(for: window) { [weak self] response in
            guard response == .alertFirstButtonReturn, let self else { return }
            guard let line = Int(field.stringValue.trimmingCharacters(in: .whitespaces)), line >= 1 else { NSSound.beep(); return }
            host?.recordCurrentPlace()
            reveal(line: min(line, total))
        }
    }

    /// Shows a source line: selected in the editor in Edit mode, its block in the rendered page
    /// otherwise. `range` selects the exact match when it still fits the editor's text.
    func reveal(line: Int, range: NSRange? = nil) {
        if isEditing, editorItem?.isCollapsed == false {
            let text = editor.text as NSString
            var selection: NSRange
            if let range, NSMaxRange(range) <= text.length {
                selection = range
            } else {
                selection = NSRange(location: 0, length: 0)
                var current = 1
                text.enumerateSubstrings(in: NSRange(location: 0, length: text.length), options: [.byLines, .substringNotRequired]) { _, lineRange, _, stop in
                    if current == line { selection = NSRange(location: lineRange.location, length: 0); stop.pointee = true }
                    current += 1
                }
            }
            editor.textView.setSelectedRange(selection)
            editor.textView.scrollRangeToVisible(selection)
            window?.makeFirstResponder(editor.textView)
            return
        }
        if hasRendered {
            Task { await content.scrollPreview(toSourceLine: Double(line)) }
        } else {
            pendingRevealLine = line
        }
    }

    @objc private func settingsChanged() {
        applyAppearance()
        if isEditing {
            editor.apply(ProofsheetSettings.load())
            scheduleLinkCheck()
            updateHeader()
            // Turning Autosave on saves what's pending.
            if ProofsheetSettings.load().editorAutosave, markdownDocument?.isDocumentEdited == true { scheduleSaveOrRecovery() }
        }
        scheduleWordCount()
        render(preservingScroll: true)
    }

    // MARK: Appearance (View ▸ Appearance; per window)

    /// One Appearance setting (Auto/Light/Dark) shared by every window and Quick Look. Like
    /// Books' page themes and Mail's message backgrounds, it applies to the document area;
    /// window chrome (toolbar, sidebar) follows the system.
    private func applyAppearance() {
        let appearance = ProofsheetSettings.load().appearance.nsAppearance
        content.view.appearance = appearance
        // The source is part of the document too, so it follows the same choice.
        editor.view.appearance = appearance
        toolbarController?.updateAppearanceItem()
        content.appearanceDidChange()
    }

    @objc func setAppearanceSystem(_ sender: Any?) { ProofsheetSettings.setAppearance(.system) }
    @objc func setAppearanceLight(_ sender: Any?) { ProofsheetSettings.setAppearance(.light) }
    @objc func setAppearanceDark(_ sender: Any?) { ProofsheetSettings.setAppearance(.dark) }

    /// Menu items carrying the choice as representedObject (toolbar menu, context menu).
    @objc func chooseAppearance(_ sender: NSMenuItem) {
        guard let raw = sender.representedObject as? String, let value = ProofsheetSettings.Appearance(rawValue: raw) else { return }
        ProofsheetSettings.setAppearance(value)
    }

    // MARK: Zoom (page zoom, 50–400%)

    @objc func zoomIn(_ sender: Any?) {
        content.zoom = Self.zoomLevels.first(where: { $0 > content.zoom + 0.001 }) ?? 4.0
        host?.invalidateRestorableState()
    }

    @objc func zoomOut(_ sender: Any?) {
        content.zoom = Self.zoomLevels.last(where: { $0 < content.zoom - 0.001 }) ?? 0.5
        host?.invalidateRestorableState()
    }

    @objc func actualSize(_ sender: Any?) {
        content.zoom = 1.0
        host?.invalidateRestorableState()
    }

    @objc func zoomToFitWidth(_ sender: Any?) {
        content.zoomToFitWidth()
        host?.invalidateRestorableState()
    }

    // MARK: Sidebar and source

    @objc func toggleSource(_ sender: Any?) {
        content.toggleSource()
    }

    private func scrollToHeading(_ anchor: String) {
        Task { await content.scrollToHeading(anchor) }
    }

    /// Open Quickly (spec §20.4): a heading, text or line result in this file.
    func go(to item: QuickOpenItem) {
        switch item.kind {
        case .file:
            return
        case .heading where !isEditing && hasRendered:
            if let anchor = item.anchor { scrollToHeading(anchor) }
        default:
            if let line = item.line { reveal(line: line) }
        }
    }

    // MARK: Find (toolbar search field; ⌘F, ⌘G, ⇧⌘G, ⌘E)

    @objc override func performTextFinderAction(_ sender: Any?) {
        let tag = (sender as? NSValidatedUserInterfaceItem)?.tag ?? NSTextFinder.Action.showFindInterface.rawValue
        switch NSTextFinder.Action(rawValue: tag) {
        case .showFindInterface?: showFindBar(replace: false)
        case .showReplaceInterface?: showFindBar(replace: true)
        case .nextMatch?: findStep(.next)
        case .previousMatch?: findStep(.previous)
        case .setSearchString?:
            Task { @MainActor in
                let selection = isEditing && editor.textView.selectedRange().length > 0
                    ? (editor.text as NSString).substring(with: editor.textView.selectedRange())
                    : await content.renderer?.selectedText() ?? ""
                guard !selection.isEmpty else { return }
                showFindBar(replace: false, query: selection)
            }
        default: showFindBar(replace: false)
        }
    }

    /// The toolbar's search field (if added back in Customize Toolbar) searches the page.
    func find(direction: WebRenderer.FindDirection, newQuery: String? = nil) {
        let query = newQuery ?? toolbarController?.searchString ?? ""
        Task { _ = await content.find(query, direction: direction) }
    }

    // MARK: Find bar (spec §20.3)

    var isFindBarShown: Bool { findBar != nil }

    func showFindBar(replace: Bool, query: String? = nil, regex: Bool? = nil) {
        if findBar == nil {
            let bar = FindBar()
            bar.onSearch = { [weak self] query, options in self?.runFind(query, options: options, direction: nil) }
            bar.onNext = { [weak self] in self?.findStep(.next) }
            bar.onPrevious = { [weak self] in self?.findStep(.previous) }
            bar.onReplace = { [weak self] replacement in self?.replaceCurrentMatch(with: replacement) }
            bar.onReplaceAll = { [weak self] replacement in self?.replaceAllMatches(with: replacement) }
            bar.onClose = { [weak self] in self?.closeFindBar() }
            findBar = bar
            window?.addTitlebarAccessoryViewController(bar)
        }
        guard let bar = findBar else { return }
        bar.allowsReplace = isEditing && editor.textView.isEditable
        if let regex { var options = bar.options; options.regex = regex; bar.setOptions(options) }
        if replace { bar.setReplaceShown(true) }
        var initial = query
        if initial == nil, isEditing, (1..<200).contains(editor.textView.selectedRange().length) {
            initial = (editor.text as NSString).substring(with: editor.textView.selectedRange())
        }
        if let initial { bar.field.stringValue = initial }
        bar.focus()
        if !bar.field.stringValue.isEmpty { runFind(bar.field.stringValue, options: bar.options, direction: nil) }
    }

    func closeFindBar() {
        guard let bar = findBar, let index = window?.titlebarAccessoryViewControllers.firstIndex(of: bar) else { findBar = nil; return }
        window?.removeTitlebarAccessoryViewController(at: index)
        findBar = nil
        editor.clearFindMatches()
        editorMatches = []
        Task { await content.renderer?.clearFind() }
        window?.makeFirstResponder(isEditing ? editor.textView : content.renderer?.webView)
    }

    private func textSearch(_ query: String, _ options: FindBar.Options, replacement: String = "") -> TextSearch {
        TextSearch(pattern: query, replacement: replacement, isRegularExpression: options.regex,
                   matchesCase: options.caseSensitive, wholeWords: options.wholeWord)
    }

    /// Searches the editor in Edit mode, the page otherwise. `direction` nil: a new search, from the cursor.
    private func runFind(_ query: String, options: FindBar.Options, direction: WebRenderer.FindDirection?) {
        guard let bar = findBar else { return }
        if isEditing {
            guard !query.isEmpty else {
                editorMatches = []
                editor.clearFindMatches()
                bar.showResult(index: 0, count: 0, error: nil)
                return
            }
            do {
                editorMatches = try textSearch(query, options).matches(in: editor.text)
            } catch {
                editorMatches = []
                editor.clearFindMatches()
                bar.showResult(index: 0, count: 0, error: (error as? TextSearch.InvalidPattern)?.message ?? error.localizedDescription)
                return
            }
            guard !editorMatches.isEmpty else {
                editor.clearFindMatches()
                bar.showResult(index: 0, count: 0, error: nil)
                return
            }
            let caret = editor.textView.selectedRange()
            switch direction {
            case nil:
                editorMatchIndex = editorMatches.firstIndex { $0.location >= caret.location } ?? 0
            case .next?:
                editorMatchIndex = editorMatches.firstIndex { $0.location > caret.location || ($0.location == caret.location && caret.length == 0) } ?? 0
            case .previous?:
                editorMatchIndex = editorMatches.lastIndex { $0.location < caret.location } ?? editorMatches.count - 1
            }
            let range = editorMatches[editorMatchIndex]
            editor.showFindMatches(editorMatches, current: editorMatchIndex)
            editor.textView.setSelectedRange(range)
            editor.textView.scrollRangeToVisible(range)
            if direction != nil { editor.textView.showFindIndicator(for: range) }
            bar.showResult(index: editorMatchIndex + 1, count: editorMatches.count, error: nil)
        } else {
            Task { @MainActor in
                let result = await content.find(query, direction: direction ?? .next,
                                                options: .init(caseSensitive: options.caseSensitive, wholeWord: options.wholeWord, regex: options.regex))
                bar.showResult(index: result.index, count: result.count, error: result.error)
            }
        }
    }

    func findStep(_ direction: WebRenderer.FindDirection) {
        guard let bar = findBar else { showFindBar(replace: false); return }
        guard !bar.field.stringValue.isEmpty else { NSSound.beep(); return }
        runFind(bar.field.stringValue, options: bar.options, direction: direction)
    }

    /// Replace: the current match (if it's what's selected), then on to the next. One Undo.
    private func replaceCurrentMatch(with replacement: String) {
        guard let bar = findBar, isEditing, editor.textView.isEditable else { NSSound.beep(); return }
        let selection = editor.textView.selectedRange()
        guard editorMatches.contains(selection) else { findStep(.next); return }
        let search = textSearch(bar.field.stringValue, bar.options, replacement: replacement)
        guard let text = try? search.replacement(for: selection, in: editor.text) else { NSSound.beep(); return }
        editor.textView.replace(selection, with: text, select: NSRange(location: selection.location + (text as NSString).length, length: 0),
                                actionName: String(localized: "Replace"))
        runFind(bar.field.stringValue, options: bar.options, direction: nil)
    }

    /// Replace All: every match, as one Undo.
    private func replaceAllMatches(with replacement: String) {
        guard let bar = findBar, isEditing, editor.textView.isEditable else { NSSound.beep(); return }
        guard let edits = try? textSearch(bar.field.stringValue, bar.options, replacement: replacement).replaceAll(in: editor.text), !edits.isEmpty else {
            NSSound.beep()
            return
        }
        editor.textView.applyAll(edits, actionName: String(localized: "Replace All"))
        editorMatches = []
        editor.clearFindMatches()
        bar.showResult(index: 0, count: 0, error: nil)
        runFind(bar.field.stringValue, options: bar.options, direction: nil) // matches left, if the replacement matches too
    }

    /// Edit mode on or off with the bar open: search the other pane, offer Replace or not.
    private func retargetFindBar() {
        guard let bar = findBar else { return }
        bar.allowsReplace = isEditing && editor.textView.isEditable
        editor.clearFindMatches()
        Task { await content.renderer?.clearFind() }
        if !bar.field.stringValue.isEmpty { runFind(bar.field.stringValue, options: bar.options, direction: nil) }
    }

    private var findRefreshTask: Task<Void, Never>?
    private func scheduleFindRefresh() {
        guard findBar != nil else { return }
        findRefreshTask?.cancel()
        findRefreshTask = Task { @MainActor [weak self] in
            try? await Task.sleep(for: .milliseconds(150))
            guard !Task.isCancelled else { return }
            self?.refreshFindAfterEdit()
        }
    }

    /// The editor's matches follow edits while the bar is open.
    private func refreshFindAfterEdit() {
        guard let bar = findBar, isEditing, !bar.field.stringValue.isEmpty else { return }
        guard let matches = try? textSearch(bar.field.stringValue, bar.options).matches(in: editor.text) else { return }
        editorMatches = matches
        editorMatchIndex = min(max(0, editorMatchIndex), max(0, matches.count - 1))
        editor.showFindMatches(matches, current: matches.isEmpty ? -1 : editorMatchIndex)
        bar.showResult(index: matches.isEmpty ? 0 : editorMatchIndex + 1, count: matches.count, error: nil)
    }

    // MARK: Links (spec §7)

    func open(link url: URL, modifiers: NSEvent.ModifierFlags) {
        if url.scheme == PageTemplate.scheme, url.host == PageTemplate.documentHost {
            let fileURL = URL(fileURLWithPath: url.path(percentEncoded: false))
            let fragment = url.fragment
            if DocumentTypes.isMarkdown(fileURL) {
                // A folder window shows files inside its folder itself.
                if host?.showMarkdownFile(fileURL, fragment: fragment) == true { return }
                NSDocumentController.shared.openDocument(withContentsOf: fileURL, display: true) { document, _, error in
                    if let error { NSApp.presentError(error); return }
                    if let fragment, let controller = (document as? MarkdownDocument)?.viewController {
                        Task { @MainActor in
                            try? await Task.sleep(for: .milliseconds(300))
                            await controller.content.scrollToHeading(fragment)
                        }
                    }
                }
            } else {
                NSWorkspace.shared.open(fileURL)
            }
            return
        }
        guard let scheme = url.scheme?.lowercased(), ["http", "https", "mailto"].contains(scheme) else {
            logger.info("Ignored link with unsupported scheme")
            return
        }
        NSWorkspace.shared.open(url)
    }

    // MARK: Open in Editor (spec §7)

    func openInEditorMenuItem() -> NSMenuItem {
        let item = NSMenuItem(title: EditorLauncher.menuTitle(for: markdownDocument?.fileURL), action: #selector(openInEditor(_:)), keyEquivalent: "")
        item.target = self
        return item
    }

    @objc func openInEditor(_ sender: Any?) {
        guard let url = markdownDocument?.fileURL else { return }
        Task {
            let anchor = await content.renderer?.currentSection()
            let line = anchor.flatMap { id in content.headings.first(where: { $0.anchor == id })?.sourceLine }
            EditorLauncher.open(url, line: line, presentingWindow: window)
        }
    }

    // MARK: Print and PDF (spec §8)

    private var lastPage: (html: String, features: RenderedDocument.Features, title: String?)?
    private var activePrintJob: PrintJob?

    private var printTitle: String { markdownDocument?.fileURL?.lastPathComponent ?? (window?.title ?? "Untitled") }

    @objc func printWholeDocument(_ sender: Any?) {
        Task { await runPrint(section: nil) }
    }

    @objc func printSection(_ anchor: String) {
        Task { await runPrint(section: anchor) }
    }

    private func runPrint(section anchor: String?) async {
        guard activePrintJob == nil, let window, let lastPage else { NSSound.beep(); return }
        let url = markdownDocument?.fileURL
        let (info, options) = PrintSettingsStore.settings(for: url, base: markdownDocument?.printInfo ?? .shared)
        let allowRemote = ProofsheetSettings.load().loadRemoteImagesInViewer

        var printContent = PrintContent.page(lastPage.html)
        var selection: String?
        if let anchor {
            guard let html = try? await content.renderer?.webView.callAsyncJavaScript(
                "return window.Proofsheet?.sectionHTML(id)", arguments: ["id": anchor], contentWorld: .page) as? String else { return }
            printContent = .fragment(html, features: lastPage.features)
        } else {
            selection = try? await content.renderer?.webView.callAsyncJavaScript(
                "return window.Proofsheet?.selectionHTML()", arguments: [:], contentWorld: .page) as? String
        }

        if AppDelegate.isUITesting {
            // Safety: UI tests must never reach a real printer, even if Print gets pressed.
            info.jobDisposition = .save
            info.dictionary()[NSPrintInfo.AttributeKey.jobSavingURL] =
                FileManager.default.temporaryDirectory.appending(path: "ui-print-\(UUID().uuidString).pdf")
        }
        let job = PrintJob(content: printContent, title: printTitle, documentURL: url, printInfo: info, options: options, allowRemoteImages: allowRemote)
        job.respectsPrintableArea = true
        activePrintJob = job
        defer { activePrintJob = nil }
        guard await job.prepare() else { NSSound.beep(); return }
        content.lastPrint = "\(anchor == nil ? "document" : "section"):\(job.measuredPageCount ?? 0)"

        let operation = job.makeOperation()
        operation.showsPrintPanel = true
        operation.showsProgressPanel = true
        let panel = operation.printPanel
        panel.options = [.showsCopies, .showsPageRange, .showsPaperSize, .showsOrientation,
                         .showsScaling, .showsPreview, .showsPageSetupAccessory]
        var latestOptions = options
        let hasSelection = selection?.isEmpty == false
        let accessory = PrintAccessoryController(job: job, offersSelection: hasSelection) { latestOptions = $0 }
        // "Print: Selected Text" swaps the printed content (spec §8 selection printing).
        let fullContent = printContent
        let selectionHTML = selection ?? ""
        accessory.onContentChange = { [weak accessory] selected in
            Task { @MainActor in
                await job.replaceContent(selected ? .fragment(selectionHTML, features: lastPage.features) : fullContent)
                accessory?.layoutVersion += 1
            }
        }
        panel.addAccessoryController(accessory)

        if await PrintJob.run(operation, for: window) {
            PrintSettingsStore.save(job.printInfo, options: latestOptions, for: url)
        }
    }

    @objc func exportAsPDF(_ sender: Any?) {
        guard let window, let lastPage else { return }
        let url = markdownDocument?.fileURL
        if AppDelegate.isUITesting {
            // The sandboxed save panel runs in a system service UI tests can't drive; export to
            // the app's temporary folder and report the result through the testing hook.
            let destination = FileManager.default.temporaryDirectory.appending(path: "ui-export-\(UUID().uuidString).pdf")
            Task { await exportPDF(lastPage: lastPage, to: destination) }
            return
        }
        let panel = NSSavePanel()
        panel.allowedContentTypes = [.pdf]
        panel.nameFieldStringValue = (url?.deletingPathExtension().lastPathComponent ?? "Untitled") + ".pdf"
        if let directory = url?.deletingLastPathComponent() { panel.directoryURL = directory }
        panel.isExtensionHidden = false
        panel.beginSheetModal(for: window) { [weak self] response in
            guard response == .OK, let destination = panel.url, let self else { return }
            Task { @MainActor in await self.exportPDF(lastPage: lastPage, to: destination) }
        }
    }

    private func exportPDF(lastPage: (html: String, features: RenderedDocument.Features, title: String?), to destination: URL) async {
        let url = markdownDocument?.fileURL
        let (info, options) = PrintSettingsStore.settings(for: url, base: markdownDocument?.printInfo ?? .shared)
        let job = PrintJob(content: .page(lastPage.html), title: printTitle, documentURL: url, printInfo: info,
                           options: options, allowRemoteImages: ProofsheetSettings.load().loadRemoteImagesInViewer)
        guard await job.prepare() else { NSSound.beep(); return }
        do {
            let title = lastPage.title ?? url?.deletingPathExtension().lastPathComponent ?? "Untitled"
            let result = try await PDFExporter.export(job, to: destination, documentTitle: title)
            logger.info("Exported PDF: \(result.pageCount, privacy: .public) pages, \(result.outlineEntries, privacy: .public) bookmarks")
            content.lastExport = "pages:\(result.pageCount),outline:\(result.outlineEntries)"
        } catch {
            presentError(error)
        }
    }

    // MARK: Compare With… (spec §19.15)

    @objc func compareWith(_ sender: Any?) {
        guard let document = markdownDocument, let url = document.fileURL else { return }
        let current = isEditing ? editor.text : (document.currentText ?? "")
        let decode: (Data) -> String = { data in (try? EditableText.open(data).get().text) ?? TextDecoding.decode(data) ?? "" }
        var choices: [CompareWindowController.Choice] = []

        // The last commit, read by the in-house git reader (never runs git).
        let inFolderWindow = host is FolderWindowController
        do {
            let repository = try GitRepository.find(containing: url)
            let data = try repository.headContents(of: url)
            choices.append(.init(title: String(localized: "Last Commit (HEAD)"), unavailableReason: nil) { (String(localized: "Last Commit (HEAD)"), decode(data)) })
        } catch let unsupported as GitRepository.Unsupported where unsupported == .notInRepository && !inFolderWindow {
            // A single file: the sandbox granted only the file; ask once for the repository folder.
            choices.append(.init(title: String(localized: "Last Commit (HEAD)…"), unavailableReason: nil) { [weak self] in
                guard let self, let window else { throw CancellationError() }
                let panel = NSOpenPanel()
                panel.canChooseFiles = false
                panel.canChooseDirectories = true
                panel.directoryURL = url.deletingLastPathComponent()
                panel.prompt = String(localized: "Allow")
                panel.message = String(localized: "To compare with the last commit, allow Proofsheet to read the repository that contains “\(url.lastPathComponent)” (choose its top folder).")
                _ = window
                guard panel.runModal() == .OK, let root = panel.url else { throw CancellationError() }
                FolderBookmarks.remember(root)
                let data = try GitRepository.find(containing: url).headContents(of: url)
                return (String(localized: "Last Commit (HEAD)"), decode(data))
            })
        } catch {
            let reason = (error as? GitRepository.Unsupported)?.reason ?? error.localizedDescription
            choices.append(.init(title: String(localized: "Last Commit (HEAD)"), unavailableReason: reason) { throw CancellationError() })
        }

        // Saved versions (Versions, newest first).
        let formatter = DateFormatter()
        formatter.dateStyle = .medium
        formatter.timeStyle = .short
        let versions = (NSFileVersion.otherVersionsOfItem(at: url) ?? []).sorted { ($0.modificationDate ?? .distantPast) > ($1.modificationDate ?? .distantPast) }.prefix(20)
        for version in versions {
            let title = String(localized: "Version from \(formatter.string(from: version.modificationDate ?? .distantPast))")
            choices.append(.init(title: title, unavailableReason: nil) { (title, decode(try Data(contentsOf: version.url))) })
        }

        // Any other file.
        choices.append(.init(title: String(localized: "Other File…"), unavailableReason: nil) {
            let panel = NSOpenPanel()
            panel.directoryURL = url.deletingLastPathComponent()
            panel.allowsMultipleSelection = false
            panel.prompt = String(localized: "Compare")
            guard panel.runModal() == .OK, let other = panel.url else { throw CancellationError() }
            return (other.lastPathComponent, decode(try Data(contentsOf: other)))
        })

        // Start with the first available choice (the last commit when there is one).
        var initial: (title: String, text: String)?
        for choice in choices where choice.unavailableReason == nil && !choice.title.hasSuffix("…") {
            if let loaded = try? choice.load() { initial = loaded; break }
        }
        if initial == nil, let other = choices.last, let loaded = try? other.load() { initial = loaded }
        guard let right = initial else { return }
        let compare = CompareWindowController(fileName: document.displayName ?? url.lastPathComponent,
                                              left: (isEditing && document.isDocumentEdited ? String(localized: "Current (unsaved)") : String(localized: "Current"), current),
                                              right: right, documentURL: url, choices: choices, resolves: false)
        compareWindow = compare
        compare.showWindow(nil)
    }

    /// UI testing: every Shortcuts action on this document (spec §19.14, §19.18).
    @objc func runIntentsSelfTest(_ sender: Any?) {
        guard AppDelegate.isUITesting, let url = markdownDocument?.fileURL else { return }
        Task { @MainActor in content.lastExport = await IntentsSelfTest.run(on: url) }
    }

    // MARK: Copy as Rich Text (spec §19.11)

    @objc func copyAsRichText(_ sender: Any?) {
        let url = markdownDocument?.fileURL
        let allowRemote = ProofsheetSettings.load().loadRemoteImagesInViewer
        let editorSelection = isEditing && window?.firstResponder === editor.textView ? editor.textView.selectedRange() : nil
        Task { @MainActor in
            let fragment: (html: String, mathStyle: String)
            let markdown: String?
            if let range = editorSelection {
                // The editor: the rendered form of the selected source.
                guard range.length > 0 else { NSSound.beep(); return }
                let source = (editor.text as NSString).substring(with: range)
                guard let rendered = try? await HTMLExporter.renderFragment(markdown: source, documentURL: url, allowRemoteImages: allowRemote) else { NSSound.beep(); return }
                fragment = rendered
                markdown = source
            } else {
                // The preview: the selection as rendered, plus the source of the blocks it touches.
                guard let webView = content.renderer?.webView,
                      let selection = try? await webView.callAsyncJavaScript("return window.Proofsheet?.copySelection() ?? null", arguments: [:], contentWorld: .page) as? [String: Any],
                      let html = selection["html"] as? String else { NSSound.beep(); return }
                fragment = (html, selection["mathStyle"] as? String ?? "")
                let start = (selection["start"] as? NSNumber)?.intValue ?? 0, end = (selection["end"] as? NSNumber)?.intValue ?? 0
                markdown = start > 0 && end >= start ? Self.lines(start...end, of: isEditing ? editor.text : (markdownDocument?.currentText ?? "")) : nil
            }
            guard let clipboard = await RichTextCopier.make(fragment: fragment.html, mathStyle: fragment.mathStyle, documentURL: url, markdown: markdown) else {
                NSSound.beep()
                return
            }
            let pasteboard = NSPasteboard.general
            pasteboard.clearContents()
            let markdownType = NSPasteboard.PasteboardType("net.daringfireball.markdown")
            var types: [NSPasteboard.PasteboardType] = [.html, .string]
            if clipboard.rtf != nil { types.insert(.rtf, at: 1) }
            if clipboard.markdown != nil { types.append(markdownType) }
            pasteboard.declareTypes(types, owner: nil)
            pasteboard.setString(clipboard.html, forType: .html)
            if let rtf = clipboard.rtf { pasteboard.setData(rtf, forType: .rtf) }
            pasteboard.setString(clipboard.text, forType: .string)
            if let markdown = clipboard.markdown { pasteboard.setString(markdown, forType: markdownType) }
            if AppDelegate.isUITesting {
                let images = clipboard.html.components(separatedBy: "<img src=\"data:image/png").count - 1
                let names = types.map { $0.rawValue.split(separator: ".").last.map(String.init) ?? $0.rawValue }
                content.lastExport = "copy:\(names.joined(separator: "+")):images=\(images)"
            }
        }
    }

    /// Lines `range` (1-based, inclusive) of `text`, with their line endings.
    static func lines(_ range: ClosedRange<Int>, of text: String) -> String {
        var result = ""
        var line = 1
        text.enumerateSubstrings(in: text.startIndex..., options: [.byLines, .substringNotRequired]) { _, _, enclosing, stop in
            if range.contains(line) { result += text[enclosing] }
            if line >= range.upperBound { stop = true }
            line += 1
        }
        return result
    }

    // MARK: Export as HTML (spec §19.10)

    @objc func exportAsHTML(_ sender: Any?) {
        guard let window, let lastPage else { return }
        let url = markdownDocument?.fileURL
        let settings = ProofsheetSettings.load()
        var options = StandaloneHTML.Options(lightOnly: !settings.exportHTMLLightAndDark, embedImages: settings.exportHTMLEmbedImages)
        if AppDelegate.isUITesting {
            let destination = FileManager.default.temporaryDirectory.appending(path: "ui-export-\(UUID().uuidString).html")
            Task { await exportHTML(page: lastPage, options: options, to: destination) }
            return
        }
        let panel = NSSavePanel()
        panel.allowedContentTypes = [.html]
        panel.nameFieldStringValue = (url?.deletingPathExtension().lastPathComponent ?? "Untitled") + ".html"
        if let directory = url?.deletingLastPathComponent() { panel.directoryURL = directory }
        panel.isExtensionHidden = false
        let embed = NSButton(checkboxWithTitle: String(localized: "Embed images"), target: nil, action: nil)
        embed.state = options.embedImages ? .on : .off
        embed.toolTip = String(localized: "Images go inside the file. Off: they stay linked by their relative paths.")
        let both = NSButton(checkboxWithTitle: String(localized: "Light and dark appearance"), target: nil, action: nil)
        both.state = options.lightOnly ? .off : .on
        both.toolTip = String(localized: "Follows the reader's appearance. Off: light only.")
        let accessory = NSStackView(views: [embed, both])
        accessory.orientation = .vertical
        accessory.alignment = .leading
        accessory.edgeInsets = NSEdgeInsets(top: 10, left: 20, bottom: 10, right: 20)
        panel.accessoryView = accessory
        panel.beginSheetModal(for: window) { [weak self] response in
            guard response == .OK, let destination = panel.url, let self else { return }
            options.embedImages = embed.state == .on
            options.lightOnly = both.state == .off
            Task { @MainActor in await self.exportHTML(page: lastPage, options: options, to: destination) }
        }
    }

    private func exportHTML(page: (html: String, features: RenderedDocument.Features, title: String?), options: StandaloneHTML.Options, to destination: URL) async {
        let url = markdownDocument?.fileURL
        let source = isEditing ? editor.text : (markdownDocument?.currentText ?? "")
        let metadata = ExportMetadata.make(source: source, firstHeading: page.title, fileURL: url)
        do {
            let html = try await HTMLExporter.export(page: page.html, documentURL: url, metadata: metadata, options: options,
                                                     allowRemoteImages: ProofsheetSettings.load().loadRemoteImagesInViewer)
            try Data(html.utf8).write(to: destination, options: .atomic)
            logger.info("Exported HTML: \(html.utf8.count, privacy: .public) bytes")
            content.lastExport = "html:\(html.utf8.count):\(StandaloneHTML.isStatic(html) ? "static" : "SCRIPT")"
        } catch {
            presentError(error)
        }
    }

    // MARK: Export as EPUB (spec §19.12)

    @objc func exportAsEPUB(_ sender: Any?) {
        guard let window, let lastPage else { return }
        let url = markdownDocument?.fileURL
        let epubType = UTType("org.idpf.epub-container") ?? UTType(filenameExtension: "epub") ?? .data
        if AppDelegate.isUITesting {
            let destination = FileManager.default.temporaryDirectory.appending(path: "ui-export-\(UUID().uuidString).epub")
            Task { await exportEPUB(page: lastPage, to: destination) }
            return
        }
        let panel = NSSavePanel()
        panel.allowedContentTypes = [epubType]
        panel.nameFieldStringValue = (url?.deletingPathExtension().lastPathComponent ?? "Untitled") + ".epub"
        if let directory = url?.deletingLastPathComponent() { panel.directoryURL = directory }
        panel.isExtensionHidden = false
        panel.beginSheetModal(for: window) { [weak self] response in
            guard response == .OK, let destination = panel.url, let self else { return }
            Task { @MainActor in await self.exportEPUB(page: lastPage, to: destination) }
        }
    }

    private func exportEPUB(page: (html: String, features: RenderedDocument.Features, title: String?), to destination: URL) async {
        let url = markdownDocument?.fileURL
        let source = isEditing ? editor.text : (markdownDocument?.currentText ?? "")
        let metadata = ExportMetadata.make(source: source, firstHeading: page.title, fileURL: url)
        do {
            let epub = try await HTMLExporter.exportEPUB(page: page.html, documentURL: url, metadata: metadata,
                                                         allowRemoteImages: ProofsheetSettings.load().loadRemoteImagesInViewer)
            try epub.write(to: destination, options: .atomic)
            logger.info("Exported EPUB: \(epub.count, privacy: .public) bytes")
            content.lastExport = "epub:\(epub.count)"
        } catch {
            presentError(error)
        }
    }

    // MARK: Export as Word (spec §19.12)

    @objc func exportAsWord(_ sender: Any?) {
        guard let window, let lastPage else { return }
        let url = markdownDocument?.fileURL
        let wordType = UTType("org.openxmlformats.wordprocessingml.document") ?? UTType(filenameExtension: "docx") ?? .data
        if AppDelegate.isUITesting {
            let destination = FileManager.default.temporaryDirectory.appending(path: "ui-export-\(UUID().uuidString).docx")
            Task { await exportWord(page: lastPage, to: destination) }
            return
        }
        let panel = NSSavePanel()
        panel.allowedContentTypes = [wordType]
        panel.nameFieldStringValue = (url?.deletingPathExtension().lastPathComponent ?? "Untitled") + ".docx"
        if let directory = url?.deletingLastPathComponent() { panel.directoryURL = directory }
        panel.isExtensionHidden = false
        panel.beginSheetModal(for: window) { [weak self] response in
            guard response == .OK, let destination = panel.url, let self else { return }
            Task { @MainActor in await self.exportWord(page: lastPage, to: destination) }
        }
    }

    private func exportWord(page: (html: String, features: RenderedDocument.Features, title: String?), to destination: URL) async {
        let url = markdownDocument?.fileURL
        let source = isEditing ? editor.text : (markdownDocument?.currentText ?? "")
        let metadata = ExportMetadata.make(source: source, firstHeading: page.title, fileURL: url)
        do {
            let docx = try await DOCXExporter.export(page: page.html, documentURL: url, metadata: metadata,
                                                     allowRemoteImages: ProofsheetSettings.load().loadRemoteImagesInViewer)
            try docx.write(to: destination, options: .atomic)
            logger.info("Exported Word document: \(docx.count, privacy: .public) bytes")
            content.lastExport = "docx:\(docx.count)"
        } catch {
            presentError(error)
        }
    }

    // MARK: Validation

    // MARK: Edit mode (spec §18.4)

    var isEditing: Bool { editorItem != nil }

    /// View ▸ Edit (⇧⌘E): source on the left, live preview on the right. Writing to the file is
    /// enabled only here, and only when the file can be saved byte for byte.
    @objc func toggleEditMode(_ sender: Any?) {
        if isEditing { leaveEditMode() } else { enterEditMode() }
    }

    func enterEditMode() {
        guard let document = markdownDocument, editorItem == nil else { return }
        switch document.beginEditing() {
        case .success(let editable):
            editor.load(text: editable.text, readOnlyReason: nil)
            document.editorText = { [weak self] in self?.editor.text ?? "" }
        case .failure(let reason):
            editor.load(text: document.sourceText ?? "", readOnlyReason: reason.explanation)
        }
        if content.isShowingSource { content.toggleSource() }
        editor.apply(ProofsheetSettings.load())
        let item = NSSplitViewItem(viewController: editor)
        item.minimumThickness = 280
        // Above the preview's (250): the editor keeps the width it's given; the preview absorbs
        // resizes. At equal priority, layout inside the editor pulled it to its minimum.
        item.holdingPriority = .init(260)
        insertSplitViewItem(item, at: 0)
        editorItem = item
        if let window, window.frame.width < 1200 {
            var frame = window.frame
            frame.size.width = min(1200, window.screen?.visibleFrame.width ?? 1200)
            window.setFrame(frame, display: true, animate: true)
        }
        // Source and preview start at equal widths.
        splitView.layoutSubtreeIfNeeded()
        splitView.setPosition(splitView.bounds.width / 2, ofDividerAt: 0)
        window?.makeFirstResponder(editor.textView)
        toolbarController?.updateEditItem()
        updateInfoPanel()
        scheduleLinkCheck()
        tableOfContents.canReorder = true
        updateHeader()
        retargetFindBar()
        if let scope = linkScope() { refreshCompletionFiles(root: scope.root) }
        render(preservingScroll: true) // gives the preview the source-line map for linked scrolling
    }

    private func leaveEditMode() {
        guard let document = markdownDocument, editorItem != nil else { return }
        // Autosave off and unsaved changes: Save / Don't Save / Cancel (spec §20.1).
        guard document.isDocumentEdited, !ProofsheetSettings.load().editorAutosave else { closeEditor(); return }
        Task { @MainActor [weak self] in
            if await self?.confirmSaveChanges() == true { self?.closeEditor() }
        }
    }

    /// Asks Save / Don't Save / Cancel for unsaved changes. True when it's fine to go on (saved,
    /// or the changes were discarded); false for Cancel or a failed save.
    func confirmSaveChanges() async -> Bool {
        guard let document = markdownDocument, document.isDocumentEdited else { return true }
        let alert = NSAlert()
        alert.messageText = String(localized: "Do you want to save the changes you made to “\(document.displayName ?? "")”?")
        alert.informativeText = String(localized: "Your changes will be lost if you don't save them.")
        alert.addButton(withTitle: String(localized: "Save"))
        alert.addButton(withTitle: String(localized: "Cancel"))
        let dontSave = alert.addButton(withTitle: String(localized: "Don't Save"))
        dontSave.hasDestructiveAction = true
        dontSave.keyEquivalent = "d"
        dontSave.keyEquivalentModifierMask = .command
        let response: NSApplication.ModalResponse
        if let window { response = await alert.beginSheetModal(for: window) } else { response = alert.runModal() }
        switch response {
        case .alertFirstButtonReturn:
            document.save(withDelegate: nil, didSave: nil, contextInfo: nil)
            try? await Task.sleep(for: .milliseconds(50))
            return !document.isDocumentEdited
        case .alertThirdButtonReturn:
            // Back to the file as last saved: the editor closes on the saved text.
            document.undoManager?.removeAllActions()
            document.updateChangeCount(.changeCleared)
            if let url = document.fileURL { RecoveryStore.clear(for: url) }
            if isEditing, case .success(let saved) = EditableText.open(document.data) { editor.replaceTextKeepingPosition(saved.text) }
            document.updateChangeCount(.changeCleared)
            return true
        default:
            return false
        }
    }

    private func closeEditor() {
        guard let document = markdownDocument, let item = editorItem else { return }
        let finish = { [weak self] in
            guard let self else { return }
            removeSplitViewItem(item)
            hideReloadNotice()
            editorItem = nil
            contentItem.isCollapsed = false
            document.editorText = nil
            document.endEditing()
            tableOfContents.canReorder = false
            retargetFindBar()
            toolbarController?.updateEditItem()
            render(preservingScroll: true)
            updateInfoPanel()
        }
        // Unsaved edits are saved first (autosave in place, as everywhere in macOS).
        guard document.isDocumentEdited else { finish(); return }
        document.save(withDelegate: nil, didSave: nil, contextInfo: nil)
        DispatchQueue.main.async { if !document.isDocumentEdited { finish() } }
    }

    /// The editor scrolled: move the preview to the same source line (coalesced per frame).
    private func followEditor(to line: Double) {
        guard contentItem.isCollapsed == false else { return }
        pendingPreviewLine = line
        guard previewScrollTask == nil else { return }
        previewScrollTask = Task { @MainActor [weak self] in
            while let self, let line = self.pendingPreviewLine {
                self.pendingPreviewLine = nil
                await self.content.scrollPreview(toSourceLine: line)
            }
            self?.previewScrollTask = nil
        }
    }

    // MARK: Hiding panes (spec §18.4: each pane can be hidden)

    @objc func toggleEditorPane(_ sender: Any?) {
        guard let editorItem else { return }
        if !editorItem.isCollapsed, contentItem.isCollapsed { contentItem.animator().isCollapsed = false }
        editorItem.animator().isCollapsed.toggle()
        if !editorItem.isCollapsed { window?.makeFirstResponder(editor.textView) }
    }

    @objc func togglePreviewPane(_ sender: Any?) {
        guard let editorItem else { return }
        if !contentItem.isCollapsed, editorItem.isCollapsed { editorItem.animator().isCollapsed = false }
        contentItem.animator().isCollapsed.toggle()
        if !contentItem.isCollapsed { render(preservingScroll: true) }
    }

    /// Live preview: re-render after a ~150 ms pause in typing.
    private func schedulePreview() {
        previewTask?.cancel()
        previewTask = Task { @MainActor [weak self] in
            try? await Task.sleep(for: .milliseconds(150))
            guard !Task.isCancelled else { return }
            self?.render(preservingScroll: true)
        }
    }

    // MARK: Find and Replace with regular expressions (spec §18.4)

    /// Edit ▸ Find ▸ Find and Replace with Regular Expressions: the find bar with Replace and .* on.
    @objc func showRegexFindReplace(_ sender: Any?) {
        showFindBar(replace: true, regex: true)
    }

    // MARK: Show Invisibles and Document Info (spec §18.4)

    @objc func toggleInvisibles(_ sender: Any?) {
        var settings = ProofsheetSettings.load()
        settings.editorShowInvisibles.toggle()
        settings.save()
        NotificationCenter.default.post(name: ProofsheetSettings.didChangeNotification, object: nil)
    }

    @objc func showDocumentInfo(_ sender: Any?) {
        let isNew = infoPanel == nil
        if isNew {
            infoPanel = DocumentInfoPanelController(title: String(localized: "Info: \(markdownDocument?.displayName ?? "")"))
        }
        updateInfoPanel()
        if isNew, let panel = infoPanel?.window, let content = panel.contentViewController?.view, let window,
           let screen = window.screen ?? NSScreen.main {
            // Size to the filled-in content first, then place: placing at the initial size let
            // the panel grow off the screen's edge afterwards.
            content.layoutSubtreeIfNeeded()
            let fitting = content.fittingSize
            if fitting.width > 0, fitting.height > 0 { panel.setContentSize(fitting) }
            panel.setFrameTopLeftPoint(DocumentInfoPanelController.topLeft(for: panel.frame.size, beside: window.frame,
                                                                           visible: screen.visibleFrame))
        }
        infoPanel?.showWindow(sender)
    }

    private func scheduleInfoUpdate() {
        guard infoPanel?.window?.isVisible == true else { return }
        infoTask?.cancel()
        infoTask = Task { @MainActor [weak self] in
            try? await Task.sleep(for: .milliseconds(300))
            guard !Task.isCancelled else { return }
            self?.updateInfoPanel()
        }
    }

    func updateInfoPanel() {
        guard let infoPanel, let document = markdownDocument else { return }
        infoPanel.window?.title = String(localized: "Info: \(document.displayName ?? "")")
        infoPanel.model.info = DocumentInfoSnapshot.make(for: document)
    }

    /// The file changed on disk and there were no unsaved edits. Reading: reload silently.
    /// Editing: take the new version as an undoable edit and say so, so text typed since the
    /// last save that the other app didn't have is one ⌘Z away (not silently gone).
    private func documentReloaded() {
        if isEditing, let document = markdownDocument, document.isEditing, let text = document.sourceText {
            let previous = editor.text
            if adoptingDiskVersion {
                editor.replaceTextKeepingPosition(text)
            } else if Array(previous.utf16) != Array(text.utf16) {
                reloadingUndoably = true
                editor.replaceTextUndoably(text, actionName: String(localized: "Changes from Another App"))
                reloadingUndoably = false
                document.updateChangeCount(.changeCleared) // matches the file on disk
                showReloadNotice(previous: previous)
            }
        }
        render(preservingScroll: true)
        updateInfoPanel()
    }

    /// The file changed on disk while there are unsaved edits: never merge; a non-modal bar
    /// lets the user keep their version, use the other one, or compare them (spec §18.5).
    private func externalChangeWithUnsavedEdits(_ diskData: Data) {
        guard let document = markdownDocument else { return }
        pendingDiskData = diskData
        document.hasUnresolvedExternalChange = true
        if changeBar == nil {
            let bar = ExternalChangeBar(style: .conflict)
            bar.onKeepMine = { [weak self] in self?.keepMyVersion() }
            bar.onUseOther = { [weak self] in self?.useOtherVersion() }
            bar.onCompare = { [weak self] in self?.compareVersions() }
            // A document in the background of a folder window shows its bar when selected.
            window?.addTitlebarAccessoryViewController(bar)
            changeBar = bar
        }
        compareWindow?.close()
    }

    private var reloadingUndoably = false

    private func showReloadNotice(previous: String) {
        textBeforeReload = previous
        if reloadBar == nil {
            let bar = ExternalChangeBar(style: .reloaded)
            bar.onUndo = { [weak self] in self?.undoReload() }
            bar.onDismiss = { [weak self] in self?.hideReloadNotice() }
            bar.onCompare = { [weak self] in self?.compareWithTextBeforeReload() }
            window?.addTitlebarAccessoryViewController(bar)
            reloadBar = bar
        }
    }

    private func hideReloadNotice() {
        if let reloadBar, let index = window?.titlebarAccessoryViewControllers.firstIndex(of: reloadBar) {
            window?.removeTitlebarAccessoryViewController(at: index)
        }
        reloadBar = nil
        textBeforeReload = nil
    }

    /// Typing means the user has moved on; the notice goes away.
    private func typingDismissesReloadNotice() {
        if reloadBar != nil, !reloadingUndoably { hideReloadNotice() }
    }

    /// Brings back the text the editor had before the reload (an undoable edit itself).
    private func undoReload() {
        guard let previous = textBeforeReload else { hideReloadNotice(); return }
        hideReloadNotice()
        guard Array(editor.text.utf16) != Array(previous.utf16) else { return }
        let textView = editor.textView
        textView.replace(NSRange(location: 0, length: (textView.string as NSString).length), with: previous,
                         select: NSRange(location: min(textView.selectedRange().location, (previous as NSString).length), length: 0),
                         actionName: String(localized: "Undo Changes from Another App"))
    }

    private func compareWithTextBeforeReload() {
        guard let document = markdownDocument, let previous = textBeforeReload else { return }
        let compare = CompareWindowController(fileName: document.displayName ?? "", mine: previous, theirs: editor.text)
        compare.onKeepMine = { [weak self] in self?.undoReload() }
        compare.onUseOther = { [weak self] in self?.hideReloadNotice() }
        compareWindow = compare
        compare.showWindow(nil)
    }

    private func resolveExternalChange() {
        if let changeBar, let index = window?.titlebarAccessoryViewControllers.firstIndex(of: changeBar) {
            window?.removeTitlebarAccessoryViewController(at: index)
        }
        changeBar = nil
        pendingDiskData = nil
        markdownDocument?.hasUnresolvedExternalChange = false
    }

    /// Keep My Version: the next save replaces the file on disk with the window's text.
    private func keepMyVersion() {
        guard let document = markdownDocument, let disk = pendingDiskData else { return }
        document.keepMyVersion(over: disk)
        resolveExternalChange()
        updateInfoPanel()
    }

    /// Use Other Version: the window takes the version on disk; unsaved edits are discarded.
    private func useOtherVersion() {
        guard let document = markdownDocument, let disk = pendingDiskData else { return }
        resolveExternalChange()
        adoptingDiskVersion = true
        document.adoptDiskVersion(disk)
        adoptingDiskVersion = false
        if let text = document.sourceText { editor.replaceTextKeepingPosition(text) }
        document.updateChangeCount(.changeCleared)
        render(preservingScroll: true)
        updateInfoPanel()
    }

    private func compareVersions() {
        guard let document = markdownDocument, let disk = pendingDiskData else { return }
        let theirs = (try? EditableText.open(disk).get().text) ?? TextDecoding.decode(disk) ?? ""
        let compare = CompareWindowController(fileName: document.displayName ?? "", mine: editor.text, theirs: theirs)
        compare.onKeepMine = { [weak self] in self?.keepMyVersion() }
        compare.onUseOther = { [weak self] in self?.useOtherVersion() }
        compareWindow = compare
        compare.showWindow(nil)
    }

    /// UI-testing only: another writer replaces the file through its own file coordinator,
    /// exactly how other apps' coordinated saves reach the document. (The sandboxed UI test
    /// runner can't write files the app has open.)
    @objc func simulateExternalChange(_ sender: Any?) {
        guard AppDelegate.isUITesting, let url = markdownDocument?.fileURL else { return }
        let content = Data("# Notes\n\nChanged elsewhere\n".utf8)
        DispatchQueue.global().async {
            var error: NSError?
            NSFileCoordinator(filePresenter: nil).coordinate(writingItemAt: url, options: .forReplacing, error: &error) { url in
                try? content.write(to: url)
            }
        }
    }

    /// UI-testing only: replaces the file the way `git checkout` and many editors do — write a
    /// temporary file, then rename it over the document — with no file coordination, so the
    /// change reaches the document only through file-system events.
    @objc func simulateUncoordinatedReplace(_ sender: Any?) {
        guard AppDelegate.isUITesting, let url = markdownDocument?.fileURL else { return }
        let content = Data("# Notes\n\nChanged by git\n".utf8)
        DispatchQueue.global().async {
            let temporary = url.deletingLastPathComponent().appending(path: ".git-tmp-\(UUID().uuidString)")
            try? content.write(to: temporary)
            _ = rename(temporary.path, url.path)
        }
    }

    /// UI-testing only: appends to the file in place, the way `echo … >> file` does in Terminal:
    /// no file coordination and no rename.
    @objc func simulateTerminalAppend(_ sender: Any?) {
        guard AppDelegate.isUITesting, let url = markdownDocument?.fileURL else { return }
        DispatchQueue.global().async {
            guard let handle = try? FileHandle(forWritingTo: url) else { return }
            _ = try? handle.seekToEnd()
            try? handle.write(contentsOf: Data("Appended in Terminal\n".utf8))
            try? handle.close()
        }
    }

    // MARK: Revert to Original Version (spec §18.5)

    /// The backup taken before the first save of an editing session (kept 7 days).
    private var originalBackup: URL? {
        guard let url = markdownDocument?.fileURL else { return nil }
        return MarkdownDocument.backups.backup(for: url)
    }

    @objc func revertToOriginalVersion(_ sender: Any?) {
        guard let window, let backup = originalBackup, let bytes = try? Data(contentsOf: backup) else { NSSound.beep(); return }
        guard case .success(let original) = EditableText.open(bytes) else { NSSound.beep(); return }
        let date = (try? backup.resourceValues(forKeys: [.contentModificationDateKey]))?.contentModificationDate ?? Date()
        let alert = NSAlert()
        alert.messageText = String(localized: "Revert to the version from before you started editing?")
        alert.informativeText = String(localized: "The text is replaced with the file as it was on \(date.formatted(date: .abbreviated, time: .shortened)). You can undo this.")
        alert.addButton(withTitle: String(localized: "Revert"))
        alert.addButton(withTitle: String(localized: "Cancel"))
        alert.beginSheetModal(for: window) { [weak self] response in
            guard response == .alertFirstButtonReturn, let self else { return }
            let textView = self.editor.textView
            textView.replace(NSRange(location: 0, length: (textView.string as NSString).length), with: original.text,
                             select: NSRange(location: 0, length: 0), actionName: String(localized: "Revert to Original Version"))
        }
    }

    @objc func validateMenuItem(_ item: NSMenuItem) -> Bool {
        switch item.action {
        case #selector(toggleEditMode(_:)):
            item.state = editorItem == nil ? .off : .on
            return markdownDocument?.fileURL != nil
        case #selector(toggleEditorPane(_:)):
            item.title = editorItem?.isCollapsed == true ? String(localized: "Show Editor") : String(localized: "Hide Editor")
            return isEditing
        case #selector(togglePreviewPane(_:)):
            item.title = contentItem.isCollapsed ? String(localized: "Show Preview") : String(localized: "Hide Preview")
            return isEditing
        case #selector(toggleInvisibles(_:)):
            item.state = ProofsheetSettings.load().editorShowInvisibles ? .on : .off
            return isEditing
        case #selector(showDocumentInfo(_:)):
            return markdownDocument != nil
        case #selector(showRegexFindReplace(_:)):
            return isEditing
        case #selector(toggleCursorInPreview(_:)):
            item.state = ProofsheetSettings.load().showCursorInPreview ? .on : .off
            return isEditing
        case #selector(toggleWordCount(_:)):
            item.state = ProofsheetSettings.load().showWordCount ? .on : .off
            return true
        case #selector(toggleProperties(_:)):
            item.title = editor.showsProperties ? String(localized: "Hide Properties") : String(localized: "Show Properties")
            return isEditing
        case #selector(revertToOriginalVersion(_:)):
            return isEditing && markdownDocument?.isEditing == true && originalBackup != nil
        case #selector(zoomIn(_:)): return content.zoom < 3.999
        case #selector(zoomOut(_:)): return content.zoom > 0.501
        case #selector(actualSize(_:)): return abs(content.zoom - 1) > 0.001
        case #selector(toggleSource(_:)):
            item.title = content.isShowingSource ? String(localized: "Show Rendered Document") : String(localized: "Show Source")
            return true
        case #selector(setAppearanceSystem(_:)): item.state = ProofsheetSettings.load().appearance == .system ? .on : .off; return true
        case #selector(setAppearanceLight(_:)): item.state = ProofsheetSettings.load().appearance == .light ? .on : .off; return true
        case #selector(setAppearanceDark(_:)): item.state = ProofsheetSettings.load().appearance == .dark ? .on : .off; return true
        case #selector(exportAsPDF(_:)), #selector(printWholeDocument(_:)): return lastPage != nil && activePrintJob == nil
        case #selector(exportAsHTML(_:)), #selector(exportAsEPUB(_:)), #selector(exportAsWord(_:)), #selector(copyAsRichText(_:)): return lastPage != nil
        case #selector(openInEditor(_:)):
            item.title = EditorLauncher.menuTitle(for: markdownDocument?.fileURL)
            return markdownDocument?.fileURL != nil
        default: return true
        }
    }

    // MARK: Showing in a window

    /// Titlebar bars (external changes) belong to the document; they follow it in and out of
    /// a folder window.
    private var titlebarBars: [NSTitlebarAccessoryViewController] { [changeBar, reloadBar, recoveredBar, findBar].compactMap { $0 } }

    func didBecomeActive() {
        guard let window else { return }
        for bar in titlebarBars where !window.titlebarAccessoryViewControllers.contains(bar) {
            window.addTitlebarAccessoryViewController(bar)
        }
        toolbarController?.updateEditItem()
    }

    func willResignActive() {
        guard let window else { return }
        for bar in titlebarBars {
            if let index = window.titlebarAccessoryViewControllers.firstIndex(of: bar) { window.removeTitlebarAccessoryViewController(at: index) }
        }
    }

    /// The window is closing (or the folder window no longer shows this document).
    func tearDown() {
        willResignActive()

        compareWindow?.close()
        infoPanel?.close()
        content.tearDown()
        NotificationCenter.default.removeObserver(self)
        if markdownDocument?.viewController === self { markdownDocument?.viewController = nil }
    }
}

enum DocumentTypes {
    static func isMarkdown(_ url: URL) -> Bool { MarkdownFiles.isMarkdown(url) }
}


/// Field editor for the toolbar search field: find commands go to the document.
final class FindForwardingFieldEditor: NSTextView {
    var findHandler: ((Any?) -> Void)?

    override func performTextFinderAction(_ sender: Any?) {
        let tag = (sender as? NSValidatedUserInterfaceItem)?.tag
        if tag == NSTextFinder.Action.showFindInterface.rawValue {
            selectAll(nil)
            return
        }
        findHandler?(sender)
    }

    override func validateUserInterfaceItem(_ item: any NSValidatedUserInterfaceItem) -> Bool {
        item.action == #selector(performTextFinderAction(_:)) ? true : super.validateUserInterfaceItem(item)
    }
}

// MARK: Copy Link to Heading (spec §21.5)

extension DocumentViewController {
    func headingLinkItems(_ anchor: String) -> [NSMenuItem] {
        [(String(localized: "Copy Link to Heading"), false), (String(localized: "Copy Link to Heading from Another File"), true)].map { title, other in
            let item = NSMenuItem(title: title, action: #selector(copyHeadingLink(_:)), keyEquivalent: "")
            item.target = self
            item.representedObject = anchor
            item.tag = other ? 1 : 0
            return item
        }
    }

    @objc func copyHeadingLink(_ sender: NSMenuItem) {
        guard let anchor = sender.representedObject as? String else { return }
        copyLink(toHeading: anchor, fromAnotherFile: sender.tag == 1)
    }

    /// `#anchor`, or `path/to/file.md#anchor` (the path as a link from another file would write it).
    func copyLink(toHeading anchor: String, fromAnotherFile: Bool) {
        var link = "#" + anchor
        if fromAnotherFile, let url = markdownDocument?.fileURL {
            let path = host?.linkPath(for: url) ?? url.lastPathComponent
            var allowed = CharacterSet.urlPathAllowed
            allowed.remove(charactersIn: "()")
            link = (path.addingPercentEncoding(withAllowedCharacters: allowed) ?? path) + link
        }
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(link, forType: .string)
        if AppDelegate.isUITesting { content.lastCopiedLink = link }
    }
}
