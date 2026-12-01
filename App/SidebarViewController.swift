import AppKit
import MarkdownRenderKit

/// "Table of Contents" source list (spec §7): H1–H4, indented, current section
/// highlighted while scrolling, click to jump.
final class SidebarViewController: NSViewController, NSOutlineViewDataSource, NSOutlineViewDelegate, NSMenuDelegate {
    final class Node {
        let heading: RenderedDocument.Heading
        var children: [Node] = []
        weak var parent: Node?
        init(_ heading: RenderedDocument.Heading) { self.heading = heading }
    }

    var onSelectHeading: ((String) -> Void)?
    var onPrintSection: ((String) -> Void)?
    /// Copy Link to Heading (anchor, from another file), spec §21.5.
    var onCopyLink: ((String, Bool) -> Void)?
    /// Edit mode: dragging a heading moves its section before another heading (nil: to the end
    /// of its siblings), spec §19.5.
    var onMoveHeading: ((String, String?) -> Void)?
    var canReorder = false
    private static let headingType = NSPasteboard.PasteboardType((Bundle.main.bundleIdentifier ?? "proofsheet") + ".heading-anchor")
    var headings: [RenderedDocument.Heading] = [] { didSet { rebuild() } }

    private let outline = NSOutlineView()
    private var roots: [Node] = []
    private var nodesByAnchor: [String: Node] = [:]
    private var suppressSelectionCallback = false
    private let emptyLabel = NSTextField(labelWithString: String(localized: "No Headings"))

    override func loadView() {
        let column = NSTableColumn(identifier: .init("heading"))
        column.title = String(localized: "Table of Contents")
        outline.addTableColumn(column)
        outline.outlineTableColumn = column
        outline.headerView = nil
        outline.style = .sourceList
        outline.rowSizeStyle = .default
        outline.floatsGroupRows = false
        outline.indentationPerLevel = 12
        outline.autoresizesOutlineColumn = true
        outline.columnAutoresizingStyle = .firstColumnOnlyAutoresizingStyle
        column.resizingMask = .autoresizingMask
        outline.dataSource = self
        outline.delegate = self
        outline.setAccessibilityLabel(String(localized: "Table of Contents"))
        outline.setAccessibilityIdentifier("TableOfContents")
        outline.registerForDraggedTypes([Self.headingType])
        outline.setDraggingSourceOperationMask(.move, forLocal: true)
        let menu = NSMenu()
        menu.delegate = self
        outline.menu = menu

        let scroll = NSScrollView()
        scroll.documentView = outline
        scroll.hasVerticalScroller = true
        scroll.drawsBackground = false
        scroll.autohidesScrollers = true

        emptyLabel.textColor = .tertiaryLabelColor
        emptyLabel.alignment = .center
        emptyLabel.translatesAutoresizingMaskIntoConstraints = false

        let root = NSView()
        scroll.translatesAutoresizingMaskIntoConstraints = false
        root.addSubview(scroll)
        root.addSubview(emptyLabel)
        NSLayoutConstraint.activate([
            scroll.topAnchor.constraint(equalTo: root.topAnchor),
            scroll.bottomAnchor.constraint(equalTo: root.bottomAnchor),
            scroll.leadingAnchor.constraint(equalTo: root.leadingAnchor),
            scroll.trailingAnchor.constraint(equalTo: root.trailingAnchor),
            emptyLabel.centerXAnchor.constraint(equalTo: root.centerXAnchor),
            emptyLabel.centerYAnchor.constraint(equalTo: root.centerYAnchor),
        ])
        view = root
    }

    private func rebuild() {
        roots = []
        nodesByAnchor = [:]
        var stack: [Node] = []
        for heading in headings {
            let node = Node(heading)
            nodesByAnchor[heading.anchor] = node
            while let last = stack.last, last.heading.level >= heading.level { stack.removeLast() }
            if let parent = stack.last {
                node.parent = parent
                parent.children.append(node)
            } else {
                roots.append(node)
            }
            stack.append(node)
        }
        guard isViewLoaded else { return }
        outline.reloadData()
        outline.expandItem(nil, expandChildren: true)
        emptyLabel.isHidden = !headings.isEmpty
    }

    /// Highlights the current section without scrolling the document.
    func highlight(_ anchor: String?) {
        guard isViewLoaded else { return }
        suppressSelectionCallback = true
        defer { suppressSelectionCallback = false }
        guard let anchor, let node = nodesByAnchor[anchor] else {
            outline.deselectAll(nil)
            return
        }
        var ancestor = node.parent
        while let current = ancestor { outline.expandItem(current); ancestor = current.parent }
        let row = outline.row(forItem: node)
        guard row >= 0 else { return }
        outline.selectRowIndexes([row], byExtendingSelection: false)
        outline.scrollRowToVisible(row)
    }

    // MARK: Data source / delegate

    func outlineView(_ outlineView: NSOutlineView, numberOfChildrenOfItem item: Any?) -> Int {
        (item as? Node)?.children.count ?? roots.count
    }

    func outlineView(_ outlineView: NSOutlineView, child index: Int, ofItem item: Any?) -> Any {
        (item as? Node)?.children[index] ?? roots[index]
    }

    func outlineView(_ outlineView: NSOutlineView, isItemExpandable item: Any) -> Bool {
        !((item as? Node)?.children.isEmpty ?? true)
    }

    func outlineView(_ outlineView: NSOutlineView, viewFor tableColumn: NSTableColumn?, item: Any) -> NSView? {
        guard let node = item as? Node else { return nil }
        let id = NSUserInterfaceItemIdentifier("HeadingCell")
        let cell = outlineView.makeView(withIdentifier: id, owner: self) as? NSTableCellView ?? {
            let cell = NSTableCellView()
            cell.identifier = id
            let label = NSTextField(labelWithString: "")
            label.lineBreakMode = .byTruncatingTail
            label.translatesAutoresizingMaskIntoConstraints = false
            cell.addSubview(label)
            cell.textField = label
            NSLayoutConstraint.activate([
                label.leadingAnchor.constraint(equalTo: cell.leadingAnchor, constant: 2),
                label.trailingAnchor.constraint(equalTo: cell.trailingAnchor, constant: -2),
                label.centerYAnchor.constraint(equalTo: cell.centerYAnchor),
            ])
            return cell
        }()
        cell.textField?.stringValue = node.heading.text
        cell.textField?.font = node.heading.level == 1 ? .systemFont(ofSize: NSFont.systemFontSize, weight: .semibold) : .systemFont(ofSize: NSFont.systemFontSize)
        cell.toolTip = node.heading.text
        cell.setAccessibilityLabel(node.heading.text)
        return cell
    }

    // MARK: Dragging headings (Edit mode)

    func outlineView(_ outlineView: NSOutlineView, pasteboardWriterForItem item: Any) -> (any NSPasteboardWriting)? {
        guard canReorder, let node = item as? Node else { return nil }
        let writer = NSPasteboardItem()
        writer.setString(node.heading.anchor, forType: Self.headingType)
        return writer
    }

    private func draggedNode(_ info: any NSDraggingInfo) -> Node? {
        info.draggingPasteboard.string(forType: Self.headingType).flatMap { nodesByAnchor[$0] }
    }

    /// Only between siblings (same parent), never onto a heading.
    func outlineView(_ outlineView: NSOutlineView, validateDrop info: any NSDraggingInfo, proposedItem item: Any?, proposedChildIndex index: Int) -> NSDragOperation {
        guard canReorder, index != NSOutlineViewDropOnItemIndex, let node = draggedNode(info) else { return [] }
        return (item as? Node) === node.parent ? .move : []
    }

    func outlineView(_ outlineView: NSOutlineView, acceptDrop info: any NSDraggingInfo, item: Any?, childIndex index: Int) -> Bool {
        guard let node = draggedNode(info) else { return false }
        let siblings = (item as? Node)?.children ?? roots
        let before = index < siblings.count ? siblings[index].heading.anchor : nil
        guard before != node.heading.anchor else { return false }
        onMoveHeading?(node.heading.anchor, before)
        return true
    }

    @objc private func printClickedSection(_ sender: NSMenuItem) {
        guard let anchor = sender.representedObject as? String else { return }
        onPrintSection?(anchor)
    }

    func outlineViewSelectionDidChange(_ notification: Notification) {
        guard !suppressSelectionCallback, let node = outline.item(atRow: outline.selectedRow) as? Node else { return }
        onSelectHeading?(node.heading.anchor)
    }

    // Right-click a heading ▸ Print Section… (spec §8)
    func menuNeedsUpdate(_ menu: NSMenu) {
        menu.removeAllItems()
        guard outline.clickedRow >= 0, let node = outline.item(atRow: outline.clickedRow) as? Node else { return }
        let item = NSMenuItem(title: String(localized: "Print Section…"), action: #selector(printClickedSection(_:)), keyEquivalent: "")
        item.target = self
        item.representedObject = node.heading.anchor
        menu.addItem(item)
        menu.addItem(.separator())
        for (title, other) in [(String(localized: "Copy Link to Heading"), false), (String(localized: "Copy Link to Heading from Another File"), true)] {
            let copy = NSMenuItem(title: title, action: #selector(copyClickedLink(_:)), keyEquivalent: "")
            copy.target = self
            copy.representedObject = node.heading.anchor
            copy.tag = other ? 1 : 0
            menu.addItem(copy)
        }
    }

    @objc private func copyClickedLink(_ sender: NSMenuItem) {
        guard let anchor = sender.representedObject as? String else { return }
        onCopyLink?(anchor, sender.tag == 1)
    }
}
