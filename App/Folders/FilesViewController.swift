import AppKit
import MarkdownRenderKit

/// The Files sidebar of a folder window (spec §19.1): the folder's Markdown files and the
/// folders that contain them, in a source list.
final class FilesViewController: NSViewController, NSOutlineViewDataSource, NSOutlineViewDelegate, NSMenuDelegate {
    final class Item {
        let node: FolderTree.Node
        let children: [Item]
        init(_ node: FolderTree.Node) {
            self.node = node
            children = node.children.map(Item.init)
        }
    }

    /// A file was chosen (path relative to the folder).
    var onSelectFile: ((String) -> Void)?
    /// Whether a file has unsaved changes (shown as a dot).
    var isEdited: (String) -> Bool = { _ in false }
    var rootURL: URL?
    /// Return in the list: move to the document.
    var onReturn: (() -> Void)?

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
        let selected = (outline.item(atRow: outline.selectedRow) as? Item)?.node.relativePath
        roots = tree.root.children.map(Item.init)
        itemsByPath = [:]
        func index(_ item: Item) { itemsByPath[item.node.relativePath] = item; item.children.forEach(index) }
        roots.forEach(index)
        suppressSelection = true
        outline.reloadData()
        for path in expanded.sorted() { if let item = itemsByPath[path] { outline.expandItem(item) } }
        if let selected { select(selected) }
        suppressSelection = false
        emptyLabel.isHidden = tree.fileCount > 0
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
        let edited = !node.isDirectory && isEdited(node.relativePath)
        cell.configure(name: node.name, isFolder: node.isDirectory, isIgnored: node.isIgnored, isEdited: edited)
        return cell
    }

    func outlineViewSelectionDidChange(_ notification: Notification) {
        guard !suppressSelection, let item = outline.item(atRow: outline.selectedRow) as? Item, !item.node.isDirectory else { return }
        onSelectFile?(item.node.relativePath)
    }

    // MARK: Context menu

    func menuNeedsUpdate(_ menu: NSMenu) {
        menu.removeAllItems()
        guard outline.clickedRow >= 0, let item = outline.item(atRow: outline.clickedRow) as? Item else { return }
        let show = NSMenuItem(title: String(localized: "Show in Finder"), action: #selector(showInFinder(_:)), keyEquivalent: "")
        show.target = self
        show.representedObject = item.node.relativePath
        menu.addItem(show)
    }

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

    init(identifier: NSUserInterfaceItemIdentifier) {
        super.init(frame: .zero)
        self.identifier = identifier
        let icon = NSImageView()
        let label = NSTextField(labelWithString: "")
        label.lineBreakMode = .byTruncatingMiddle
        editedDot.image = NSImage(systemSymbolName: "circle.fill", accessibilityDescription: String(localized: "Edited"))
        editedDot.symbolConfiguration = .init(pointSize: 6, weight: .regular)
        editedDot.contentTintColor = .secondaryLabelColor
        for view in [icon, label, editedDot] as [NSView] {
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
            editedDot.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -4),
            editedDot.centerYAnchor.constraint(equalTo: centerYAnchor),
        ])
        label.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("init(coder:) is not supported") }

    func configure(name: String, isFolder: Bool, isIgnored: Bool, isEdited: Bool) {
        textField?.stringValue = name
        textField?.textColor = isIgnored ? .tertiaryLabelColor : .labelColor
        imageView?.image = NSImage(systemSymbolName: isFolder ? "folder" : "doc.text", accessibilityDescription: nil)
        imageView?.alphaValue = isIgnored ? 0.5 : 1
        editedDot.isHidden = !isEdited
        collapsedDot.isActive = !isEdited
        toolTip = name
        var label = name
        if isIgnored { label += ", " + String(localized: "ignored") }
        if isEdited { label += ", " + String(localized: "edited") }
        setAccessibilityLabel(label)
    }
}

/// The Files list: Return moves to the document (arrow keys keep browsing).
final class FilesOutlineView: NSOutlineView {
    var onReturn: (() -> Void)?

    override func keyDown(with event: NSEvent) {
        if event.keyCode == 36 || event.keyCode == 76 { onReturn?(); return } // Return, Enter
        super.keyDown(with: event)
    }
}
