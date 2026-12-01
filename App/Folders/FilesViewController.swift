import AppKit
import MarkdownRenderKit

/// The Files sidebar of a folder window (spec §19.1): the folder's Markdown files and the
/// folders that contain them, in a source list.
final class FilesViewController: NSViewController, NSOutlineViewDataSource, NSOutlineViewDelegate, NSMenuDelegate, NSTextFieldDelegate {
    final class Item {
        let node: FolderTree.Node
        let children: [Item]
        /// The "Deleted" group of git status (spec §21.4), and the deleted files in it: shown,
        /// never opened, renamed or moved.
        let isDeletedGroup: Bool
        let isDeleted: Bool
        init(_ node: FolderTree.Node) {
            self.node = node
            children = node.children.map(Item.init)
            isDeletedGroup = false
            isDeleted = false
        }
        init(deleted paths: [String]) {
            node = FolderTree.Node(name: String(localized: "Deleted"), relativePath: "", isDirectory: true)
            children = paths.map { Item(deletedFile: $0) }
            isDeletedGroup = true
            isDeleted = false
        }
        private init(deletedFile path: String) {
            node = FolderTree.Node(name: path, relativePath: path, isDirectory: false)
            children = []
            isDeletedGroup = false
            isDeleted = true
        }
        var isSynthetic: Bool { isDeletedGroup || isDeleted }
    }

    /// Git status marks (spec §21.4).
    var gitStatus = GitStatus() {
        didSet {
            guard gitStatus != oldValue else { return }
            changedFolders = Set(gitStatus.states.keys.flatMap { path in
                var folders: [String] = []
                var folder = (path as NSString).deletingLastPathComponent
                while !folder.isEmpty { folders.append(folder); folder = (folder as NSString).deletingLastPathComponent }
                return folders
            })
            if let tree = lastTree { update(tree) }
        }
    }
    /// UI testing: the git marks, "path:state,…" ("-" for none).
    var testingGit = "" { didSet { outline.setAccessibilityValue(testingGit) } }
    /// Why there are no git marks (an unsupported repository), for the pane's tooltip.
    var gitUnavailableReason: String? { didSet { outline.toolTip = gitUnavailableReason } }
    private var changedFolders: Set<String> = []
    /// Show Only Changed Files (spec §21.10): files git marks, their folders, the Deleted group.
    var showsOnlyChanged = false {
        didSet {
            guard showsOnlyChanged != oldValue, let lastTree else { return }
            update(lastTree)
        }
    }
    private var lastTree: FolderTree?
    private var deletedGroup: Item?

    /// A file was chosen (path relative to the folder).
    var onSelectFile: ((String) -> Void)?
    /// Whether a file has unsaved changes (shown as a dot).
    var isEdited: (String) -> Bool = { _ in false }
    var rootURL: URL?
    /// Return in the list: move to the document.
    var onReturn: (() -> Void)?
    /// File management (spec §21.1): the folder is "" for the top level.
    var onNewFile: ((String) -> Void)?
    var onNewFolder: ((String) -> Void)?
    var onRename: ((String, String) -> Void)?
    var onTrash: (([String]) -> Void)?
    var onMove: (([String], String) -> Void)?
    /// Undo for file operations (the folder window's own), used while the list has focus.
    var undoManagerForFiles: UndoManager? {
        get { outline.filesUndoManager }
        set { outline.filesUndoManager = newValue }
    }
    /// Redirect Links to a file (spec §21.10).
    var onRedirectLinks: ((String) -> Void)?

    private let outline = FilesOutlineView()
    private var roots: [Item] = []
    private var itemsByPath: [String: Item] = [:]
    private var suppressSelection = false
    private let notice = NSTextField(wrappingLabelWithString: "")
    private let emptyLabel = NSTextField(labelWithString: String(localized: "No Markdown Files"))

    override func loadView() {
        let column = NSTableColumn(identifier: .init("file"))
        column.title = String(localized: "Files")
        outline.addTableColumn(column)
        outline.outlineTableColumn = column
        outline.headerView = nil
        outline.style = .sourceList
        outline.rowSizeStyle = .default
        outline.indentationPerLevel = 14
        outline.autoresizesOutlineColumn = true
        // The column fills the pane, so names use the whole width (they were cut short).
        outline.columnAutoresizingStyle = .firstColumnOnlyAutoresizingStyle
        column.resizingMask = .autoresizingMask
        outline.onReturn = { [weak self] in self?.onReturn?() }
        outline.onDelete = { [weak self] in self?.trashSelection() }
        outline.onClickSelectedName = { [weak self] row in self?.beginRename(row: row) }
        outline.registerForDraggedTypes([.fileURL])
        outline.setDraggingSourceOperationMask(.move, forLocal: true)
        outline.dataSource = self
        outline.delegate = self
        outline.target = self
        outline.doubleAction = #selector(toggleFolder(_:))
        outline.setAccessibilityLabel(String(localized: "Files"))
        outline.setAccessibilityIdentifier("FilesSidebar")
        let menu = NSMenu()
        menu.delegate = self
        outline.menu = menu

        let scroll = NSScrollView()
        scroll.documentView = outline
        scroll.hasVerticalScroller = true
        scroll.drawsBackground = false
        scroll.autohidesScrollers = true

        notice.font = .systemFont(ofSize: NSFont.smallSystemFontSize)
        notice.textColor = .secondaryLabelColor
        notice.isHidden = true
        emptyLabel.textColor = .tertiaryLabelColor
        emptyLabel.isHidden = true

        let root = NSView()
        for view in [scroll, notice, emptyLabel] as [NSView] {
            view.translatesAutoresizingMaskIntoConstraints = false
            root.addSubview(view)
        }
        NSLayoutConstraint.activate([
            scroll.topAnchor.constraint(equalTo: root.topAnchor),
            scroll.leadingAnchor.constraint(equalTo: root.leadingAnchor),
            scroll.trailingAnchor.constraint(equalTo: root.trailingAnchor),
            scroll.bottomAnchor.constraint(equalTo: notice.topAnchor, constant: -4),
            notice.leadingAnchor.constraint(equalTo: root.leadingAnchor, constant: 12),
            notice.trailingAnchor.constraint(equalTo: root.trailingAnchor, constant: -12),
            notice.bottomAnchor.constraint(equalTo: root.bottomAnchor, constant: -8),
            emptyLabel.centerXAnchor.constraint(equalTo: root.centerXAnchor),
            emptyLabel.centerYAnchor.constraint(equalTo: root.centerYAnchor),
        ])
        view = root
    }

    /// Shows a new scan, keeping expanded folders and the selection.
    func update(_ tree: FolderTree) {
        loadViewIfNeeded()
        let expanded = Set(itemsByPath.values.filter { outline.isItemExpanded($0) }.map(\.node.relativePath))
        lastTree = tree
        var tree = tree
        if showsOnlyChanged {
            let states = gitStatus.states
            func keep(_ node: FolderTree.Node) -> FolderTree.Node? {
                if !node.isDirectory { return states[node.relativePath] != nil ? node : nil }
                var copy = node
                copy.children = node.children.compactMap(keep)
                return copy.children.isEmpty ? nil : copy
            }
            tree.root.children = tree.root.children.compactMap(keep)
        }
        let selected = (outline.item(atRow: outline.selectedRow) as? Item).flatMap { $0.isSynthetic ? nil : $0.node.relativePath }
        let deletedExpanded = deletedGroup.map { outline.isItemExpanded($0) } ?? false
        roots = tree.root.children.map(Item.init)
        itemsByPath = [:]
        func index(_ item: Item) { itemsByPath[item.node.relativePath] = item; item.children.forEach(index) }
        roots.forEach(index)
        deletedGroup = gitStatus.deleted.isEmpty ? nil : Item(deleted: gitStatus.deleted)
        if let deletedGroup { roots.append(deletedGroup) }
        suppressSelection = true
        outline.reloadData()
        for path in expanded.sorted() { if let item = itemsByPath[path] { outline.expandItem(item) } }
        if deletedExpanded, let deletedGroup { outline.expandItem(deletedGroup) }
        if let selected { select(selected) }
        suppressSelection = false
        emptyLabel.stringValue = showsOnlyChanged ? String(localized: "No Changed Files") : String(localized: "No Markdown Files")
        emptyLabel.isHidden = showsOnlyChanged ? !roots.isEmpty : tree.fileCount > 0
        notice.isHidden = !tree.isTruncated
        notice.stringValue = String(localized: "Showing the first \(tree.fileCount.formatted()) of \(tree.totalFileCount.formatted()) Markdown files.")
    }

    /// Selects a file without opening it again, expanding its folders.
    /// Puts keyboard focus in the file list.
    func focus() { view.window?.makeFirstResponder(outline) }

    func select(_ path: String) {
        guard let item = itemsByPath[path] else { outline.deselectAll(nil); return }
        var folder = ""
        for component in path.split(separator: "/").dropLast() {
            folder += (folder.isEmpty ? "" : "/") + component
            if let parent = itemsByPath[folder] { outline.expandItem(parent) }
        }
        let row = outline.row(forItem: item)
        guard row >= 0 else { return }
        let wasSuppressed = suppressSelection
        suppressSelection = true
        outline.selectRowIndexes([row], byExtendingSelection: false)
        outline.scrollRowToVisible(row)
        suppressSelection = wasSuppressed
    }

    /// Redraws the unsaved-changes dots.
    func refreshEditedMarks() {
        guard isViewLoaded else { return }
        outline.reloadData(forRowIndexes: IndexSet(integersIn: 0..<outline.numberOfRows), columnIndexes: [0])
    }

    @objc private func toggleFolder(_ sender: Any?) {
        guard let item = outline.item(atRow: outline.clickedRow) as? Item, item.node.isDirectory else { return }
        if outline.isItemExpanded(item) { outline.collapseItem(item) } else { outline.expandItem(item) }
    }

    // MARK: Data source and delegate

    func outlineView(_ outlineView: NSOutlineView, numberOfChildrenOfItem item: Any?) -> Int {
        (item as? Item)?.children.count ?? roots.count
    }

    func outlineView(_ outlineView: NSOutlineView, child index: Int, ofItem item: Any?) -> Any {
        (item as? Item)?.children[index] ?? roots[index]
    }

    func outlineView(_ outlineView: NSOutlineView, isItemExpandable item: Any) -> Bool {
        (item as? Item)?.node.isDirectory ?? false
    }

    func outlineView(_ outlineView: NSOutlineView, viewFor tableColumn: NSTableColumn?, item: Any) -> NSView? {
        guard let item = item as? Item else { return nil }
        let id = NSUserInterfaceItemIdentifier("FileCell")
        let cell = outlineView.makeView(withIdentifier: id, owner: self) as? FileCell ?? FileCell(identifier: id)
        let node = item.node
        if item.isSynthetic {
            cell.configure(name: node.name, isFolder: item.isDeletedGroup, isIgnored: false, isEdited: false,
                           git: item.isDeleted ? .deleted : nil, deletedGroup: item.isDeletedGroup)
            return cell
        }
        let edited = !node.isDirectory && isEdited(node.relativePath)
        let git: FileCell.GitMark? = node.isDirectory
            ? (changedFolders.contains(node.relativePath) ? .changedInside : nil)
            : gitStatus.states[node.relativePath].map { $0 == .modified ? .modified : ($0 == .added ? .added : .untracked) }
        cell.configure(name: node.name, isFolder: node.isDirectory, isIgnored: node.isIgnored, isEdited: edited, git: git)
        return cell
    }

    func outlineViewSelectionDidChange(_ notification: Notification) {
        guard !suppressSelection, let item = outline.item(atRow: outline.selectedRow) as? Item, !item.node.isDirectory, !item.isSynthetic else { return }
        onSelectFile?(item.node.relativePath)
    }

    // MARK: Context menu

    func menuNeedsUpdate(_ menu: NSMenu) {
        menu.removeAllItems()
        let item = (outline.clickedRow >= 0 ? outline.item(atRow: outline.clickedRow) as? Item : nil).flatMap { $0.isSynthetic ? nil : $0 }
        let folder = item.map { $0.node.isDirectory ? $0.node.relativePath : ($0.node.relativePath as NSString).deletingLastPathComponent } ?? ""
        func add(_ title: String, _ action: Selector, _ value: Any?) {
            let entry = NSMenuItem(title: title, action: action, keyEquivalent: "")
            entry.target = self
            entry.representedObject = value
            menu.addItem(entry)
        }
        add(String(localized: "New File"), #selector(newFileFromMenu(_:)), folder)
        add(String(localized: "New Folder"), #selector(newFolderFromMenu(_:)), folder)
        guard let item else { return }
        menu.addItem(.separator())
        add(String(localized: "Rename"), #selector(renameFromMenu(_:)), outline.clickedRow)
        add(String(localized: "Move to Trash"), #selector(trashFromMenu(_:)), item.node.relativePath)
        if !item.node.isDirectory {
            add(String(localized: "Redirect Links to “\(item.node.name)”…"), #selector(redirectFromMenu(_:)), item.node.relativePath)
        }
        menu.addItem(.separator())
        add(String(localized: "Show in Finder"), #selector(showInFinder(_:)), item.node.relativePath)
    }

    @objc private func newFileFromMenu(_ sender: NSMenuItem) { onNewFile?(sender.representedObject as? String ?? "") }
    @objc private func newFolderFromMenu(_ sender: NSMenuItem) { onNewFolder?(sender.representedObject as? String ?? "") }
    @objc private func renameFromMenu(_ sender: NSMenuItem) { if let row = sender.representedObject as? Int { beginRename(row: row) } }
    @objc private func trashFromMenu(_ sender: NSMenuItem) { if let path = sender.representedObject as? String { onTrash?([path]) } }

    /// The folder for New File / New Folder from the menu bar: the selection's folder.
    var selectedFolder: String {
        guard let item = realItem(outline.selectedRow) else { return "" }
        return item.node.isDirectory ? item.node.relativePath : (item.node.relativePath as NSString).deletingLastPathComponent
    }

    var selectedPath: String? { realItem(outline.selectedRow)?.node.relativePath }

    /// A row's file or folder (nil for the git "Deleted" group and its entries).
    private func realItem(_ row: Int) -> Item? {
        guard row >= 0, let item = outline.item(atRow: row) as? Item, !item.isSynthetic else { return nil }
        return item
    }

    func trashSelection() {
        let paths = outline.selectedRowIndexes.compactMap { realItem($0)?.node.relativePath }
        if paths.isEmpty { NSSound.beep() } else { onTrash?(paths) }
    }

    // MARK: Renaming in place (spec §21.1)

    private var renaming: (path: String, field: NSTextField)?

    /// Starts editing the name of `path` (after New File, or from the menu).
    func beginRename(path: String) {
        select(path)
        guard let item = itemsByPath[path] else { return }
        beginRename(row: outline.row(forItem: item))
    }

    func beginRename(row: Int) {
        guard let item = realItem(row),
              let cell = outline.view(atColumn: 0, row: row, makeIfNecessary: true) as? NSTableCellView, let field = cell.textField else { return }
        renaming = (item.node.relativePath, field)
        field.isEditable = true
        field.isSelectable = true
        field.delegate = self
        field.setAccessibilityIdentifier("RenameField")
        view.window?.makeFirstResponder(field)
        // Select the name without the extension, as Finder does.
        let name = field.stringValue as NSString
        let stem = item.node.isDirectory ? name.length : (name.deletingPathExtension as NSString).length
        field.currentEditor()?.selectedRange = NSRange(location: 0, length: stem)
    }

    func controlTextDidEndEditing(_ notification: Notification) {
        guard let (path, field) = renaming, (notification.object as? NSTextField) === field else { return }
        renaming = nil
        field.isEditable = false
        field.isSelectable = false
        let movement = (notification.userInfo?["NSTextMovement"] as? Int) ?? 0
        let oldName = (path as NSString).lastPathComponent
        let newName = field.stringValue.trimmingCharacters(in: .whitespacesAndNewlines)
        if movement == NSTextMovement.cancel.rawValue || newName.isEmpty || newName == oldName {
            field.stringValue = oldName
            focus()
            return
        }
        onRename?(path, newName)
        focus()
    }

    func control(_ control: NSControl, textView: NSTextView, doCommandBy selector: Selector) -> Bool {
        if selector == #selector(NSResponder.cancelOperation(_:)), let (path, field) = renaming {
            field.stringValue = (path as NSString).lastPathComponent
            view.window?.makeFirstResponder(outline)
            return true
        }
        return false
    }

    // MARK: Drag and drop onto folders (spec §21.1)

    func outlineView(_ outlineView: NSOutlineView, pasteboardWriterForItem item: Any) -> (any NSPasteboardWriting)? {
        guard let item = item as? Item, !item.isSynthetic, let rootURL else { return nil }
        return rootURL.appending(path: item.node.relativePath) as NSURL
    }

    func outlineView(_ outlineView: NSOutlineView, validateDrop info: any NSDraggingInfo, proposedItem item: Any?, proposedChildIndex index: Int) -> NSDragOperation {
        guard (info.draggingSource as? NSOutlineView) === outline else { return [] }
        let target = item as? Item
        if let target, !target.node.isDirectory || target.isSynthetic { return [] }
        // Drop on a folder (or the top level), never into itself or where it already is.
        outlineView.setDropItem(target, dropChildIndex: NSOutlineViewDropOnItemIndex)
        let folder = target?.node.relativePath ?? ""
        let paths = draggedPaths(info)
        guard !paths.isEmpty, paths.allSatisfy({ folder != $0 && !folder.hasPrefix($0 + "/") && ($0 as NSString).deletingLastPathComponent != folder }) else { return [] }
        return .move
    }

    func outlineView(_ outlineView: NSOutlineView, acceptDrop info: any NSDraggingInfo, item: Any?, childIndex index: Int) -> Bool {
        let paths = draggedPaths(info)
        guard !paths.isEmpty else { return false }
        onMove?(paths, (item as? Item)?.node.relativePath ?? "")
        return true
    }

    private func draggedPaths(_ info: any NSDraggingInfo) -> [String] {
        guard let rootURL else { return [] }
        let base = rootURL.standardizedFileURL.path(percentEncoded: false)
        let prefix = base.hasSuffix("/") ? base : base + "/"
        let urls = info.draggingPasteboard.readObjects(forClasses: [NSURL.self], options: [.urlReadingFileURLsOnly: true]) as? [URL] ?? []
        return urls.compactMap { url in
            let path = url.standardizedFileURL.path(percentEncoded: false)
            return path.hasPrefix(prefix) ? String(path.dropFirst(prefix.count)).trimmingCharacters(in: CharacterSet(charactersIn: "/")) : nil
        }
    }

    @objc private func redirectFromMenu(_ sender: NSMenuItem) { if let path = sender.representedObject as? String { onRedirectLinks?(path) } }

    @objc private func showInFinder(_ sender: NSMenuItem) {
        guard let path = sender.representedObject as? String, let rootURL else { return }
        NSWorkspace.shared.activateFileViewerSelecting([rootURL.appending(path: path)])
    }
}

/// A row: icon, name, and a dot for unsaved changes. Ignored files are dimmed.
private final class FileCell: NSTableCellView {
    private let editedDot = NSImageView()
    /// Without unsaved changes the dot takes no room, so names get the full width.
    private lazy var collapsedDot = editedDot.widthAnchor.constraint(equalToConstant: 0)
    private let gitLabel = NSTextField(labelWithString: "")
    private lazy var collapsedGit = gitLabel.widthAnchor.constraint(equalToConstant: 0)

    init(identifier: NSUserInterfaceItemIdentifier) {
        super.init(frame: .zero)
        self.identifier = identifier
        let icon = NSImageView()
        let label = NSTextField(labelWithString: "")
        label.lineBreakMode = .byTruncatingMiddle
        editedDot.image = NSImage(systemSymbolName: "circle.fill", accessibilityDescription: String(localized: "Edited"))
        editedDot.symbolConfiguration = .init(pointSize: 6, weight: .regular)
        editedDot.contentTintColor = .secondaryLabelColor
        gitLabel.font = .monospacedSystemFont(ofSize: NSFont.smallSystemFontSize, weight: .semibold)
        gitLabel.alignment = .right
        gitLabel.setContentCompressionResistancePriority(.required, for: .horizontal)
        for view in [icon, label, editedDot, gitLabel] as [NSView] {
            view.translatesAutoresizingMaskIntoConstraints = false
            addSubview(view)
        }
        imageView = icon
        textField = label
        NSLayoutConstraint.activate([
            icon.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 2),
            icon.centerYAnchor.constraint(equalTo: centerYAnchor),
            icon.widthAnchor.constraint(equalToConstant: 16),
            label.leadingAnchor.constraint(equalTo: icon.trailingAnchor, constant: 5),
            label.centerYAnchor.constraint(equalTo: centerYAnchor),
            editedDot.leadingAnchor.constraint(greaterThanOrEqualTo: label.trailingAnchor, constant: 4),
            gitLabel.leadingAnchor.constraint(equalTo: editedDot.trailingAnchor, constant: 3),
            gitLabel.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -4),
            gitLabel.centerYAnchor.constraint(equalTo: centerYAnchor),
            editedDot.centerYAnchor.constraint(equalTo: centerYAnchor),
        ])
        label.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("init(coder:) is not supported") }

    /// Git status (spec §21.4).
    enum GitMark {
        case modified, added, untracked, deleted, changedInside

        var letter: String? {
            switch self {
            case .modified: "M"
            case .added, .untracked: "U"
            case .deleted: "D"
            case .changedInside: nil
            }
        }

        var words: String {
            switch self {
            case .modified: String(localized: "modified")
            case .added: String(localized: "added")
            case .untracked: String(localized: "untracked")
            case .deleted: String(localized: "deleted")
            case .changedInside: String(localized: "changes inside")
            }
        }

        var color: NSColor {
            switch self {
            case .modified: .systemOrange
            case .added, .untracked: .systemGreen
            case .deleted: .systemRed
            case .changedInside: .secondaryLabelColor
            }
        }
    }

    func configure(name: String, isFolder: Bool, isIgnored: Bool, isEdited: Bool, git: GitMark? = nil, deletedGroup: Bool = false) {
        textField?.stringValue = name
        textField?.textColor = isIgnored || git == .deleted ? .tertiaryLabelColor : .labelColor
        let symbol = deletedGroup ? "trash" : (isFolder ? "folder" : "doc.text")
        imageView?.image = NSImage(systemSymbolName: symbol, accessibilityDescription: nil)
        imageView?.alphaValue = isIgnored || git == .deleted ? 0.5 : 1
        editedDot.isHidden = !isEdited
        collapsedDot.isActive = !isEdited
        gitLabel.stringValue = git.flatMap(\.letter) ?? (git == .changedInside ? "•" : "")
        gitLabel.textColor = git?.color ?? .secondaryLabelColor
        gitLabel.isHidden = git == nil
        collapsedGit.isActive = git == nil
        toolTip = git.map { "\(name) (\($0.words))" } ?? name
        var label = name
        if isIgnored { label += ", " + String(localized: "ignored") }
        if isEdited { label += ", " + String(localized: "edited") }
        if let git { label += ", " + git.words }
        setAccessibilityLabel(label)
    }
}

/// The Files list: Return moves to the document (arrow keys keep browsing), ⌘⌫ moves to the
/// Trash, and a second click on a selected name renames it (as in Finder).
final class FilesOutlineView: NSOutlineView, NSMenuItemValidation {
    weak var filesUndoManager: UndoManager?
    override var undoManager: UndoManager? { filesUndoManager ?? super.undoManager }

    // Edit ▸ Undo/Redo while the list has focus: file operations (the window's undo manager is
    // the shown document's).
    @objc func undo(_ sender: Any?) { if let filesUndoManager, filesUndoManager.canUndo { filesUndoManager.undo() } else { NSSound.beep() } }
    @objc func redo(_ sender: Any?) { if let filesUndoManager, filesUndoManager.canRedo { filesUndoManager.redo() } else { NSSound.beep() } }

    func validateMenuItem(_ item: NSMenuItem) -> Bool {
        guard let filesUndoManager else { return true }
        switch item.action {
        case NSSelectorFromString("undo:"):
            item.title = filesUndoManager.undoMenuItemTitle
            return filesUndoManager.canUndo
        case NSSelectorFromString("redo:"):
            item.title = filesUndoManager.redoMenuItemTitle
            return filesUndoManager.canRedo
        default:
            return true
        }
    }
    var onReturn: (() -> Void)?
    var onDelete: (() -> Void)?
    var onClickSelectedName: ((Int) -> Void)?
    private var renameTimer: Timer?

    override func mouseDown(with event: NSEvent) {
        let row = self.row(at: convert(event.locationInWindow, from: nil))
        let wasSelected = row >= 0 && selectedRowIndexes == [row]
        renameTimer?.invalidate()
        super.mouseDown(with: event)
        guard wasSelected, event.clickCount == 1, !event.modifierFlags.contains(.command), !event.modifierFlags.contains(.shift) else { return }
        // A slow second click (not a double click) on the selected row renames it.
        renameTimer = Timer.scheduledTimer(withTimeInterval: NSEvent.doubleClickInterval, repeats: false) { [weak self] _ in
            MainActor.assumeIsolated { self?.onClickSelectedName?(row) }
        }
    }

    override func keyDown(with event: NSEvent) {
        renameTimer?.invalidate()
        if event.keyCode == 51, event.modifierFlags.intersection(.deviceIndependentFlagsMask) == .command { onDelete?(); return } // ⌘⌫
        if event.keyCode == 36 || event.keyCode == 76 { onReturn?(); return } // Return, Enter
        super.keyDown(with: event)
    }
}
