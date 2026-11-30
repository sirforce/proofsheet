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
    }
}
