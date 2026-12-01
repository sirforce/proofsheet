import AppKit
import MarkdownRenderKit

/// "Linked from" at the end of the Contents pane (spec §21.3): the files linking to the current
/// file, each with the link's line (and the heading it points to); clicking one opens it there.
final class BacklinksViewController: NSViewController, NSTableViewDataSource, NSTableViewDelegate {
    var onSelect: ((Backlinks.Backlink) -> Void)?
    private(set) var links: [Backlinks.Backlink] = []
    private let table = NSTableView()
    private let titleLabel = NSTextField(labelWithString: String(localized: "Linked From"))
    private static let rowHeight: CGFloat = 34

    override func loadView() {
        titleLabel.font = .systemFont(ofSize: NSFont.smallSystemFontSize, weight: .semibold)
        titleLabel.textColor = .secondaryLabelColor
        let column = NSTableColumn(identifier: .init("link"))
        table.addTableColumn(column)
        table.headerView = nil
        table.style = .sourceList
        table.rowHeight = Self.rowHeight
        table.dataSource = self
        table.delegate = self
        table.target = self
        table.action = #selector(clicked(_:))
        table.setAccessibilityLabel(String(localized: "Linked From"))
        table.setAccessibilityIdentifier("Backlinks")
        let scroll = NSScrollView()
        scroll.documentView = table
        scroll.hasVerticalScroller = true
        scroll.autohidesScrollers = true
        scroll.drawsBackground = false
        let separator = NSBox()
        separator.boxType = .separator
        let root = NSView()
        for view in [separator, titleLabel, scroll] as [NSView] {
            view.translatesAutoresizingMaskIntoConstraints = false
            root.addSubview(view)
        }
        NSLayoutConstraint.activate([
            separator.topAnchor.constraint(equalTo: root.topAnchor),
            separator.leadingAnchor.constraint(equalTo: root.leadingAnchor, constant: 8),
            separator.trailingAnchor.constraint(equalTo: root.trailingAnchor, constant: -8),
            titleLabel.topAnchor.constraint(equalTo: separator.bottomAnchor, constant: 6),
            titleLabel.leadingAnchor.constraint(equalTo: root.leadingAnchor, constant: 12),
            scroll.topAnchor.constraint(equalTo: titleLabel.bottomAnchor, constant: 2),
            scroll.leadingAnchor.constraint(equalTo: root.leadingAnchor),
            scroll.trailingAnchor.constraint(equalTo: root.trailingAnchor),
            scroll.bottomAnchor.constraint(equalTo: root.bottomAnchor),
        ])
        view = root
    }

    /// The height the list wants (header and rows), for the Contents pane's layout.
    var preferredHeight: CGFloat { links.isEmpty ? 0 : 30 + CGFloat(links.count) * (Self.rowHeight + 2) }

    func show(_ links: [Backlinks.Backlink]) {
        loadViewIfNeeded()
        guard links != self.links else { return }
        self.links = links
        titleLabel.stringValue = String(AttributedString(localized: "Linked From (^[\(links.count) link](inflect: true))").characters)
        table.reloadData()
    }

    func numberOfRows(in tableView: NSTableView) -> Int { links.count }

    func tableView(_ tableView: NSTableView, viewFor tableColumn: NSTableColumn?, row: Int) -> NSView? {
        let link = links[row]
        let cell = tableView.makeView(withIdentifier: .init("BacklinkCell"), owner: self) as? BacklinkCell ?? BacklinkCell()
        cell.identifier = .init("BacklinkCell")
        cell.configure(link)
        return cell
    }

    @objc private func clicked(_ sender: Any?) {
        let row = table.clickedRow
        guard links.indices.contains(row) else { return }
        onSelect?(links[row])
    }
}

private final class BacklinkCell: NSTableCellView {
    private let name = NSTextField(labelWithString: "")
    private let detail = NSTextField(labelWithString: "")

    init() {
        super.init(frame: .zero)
        name.font = .systemFont(ofSize: NSFont.systemFontSize(for: .small), weight: .medium)
        name.lineBreakMode = .byTruncatingMiddle
        detail.font = .systemFont(ofSize: NSFont.smallSystemFontSize)
        detail.textColor = .secondaryLabelColor
        detail.lineBreakMode = .byTruncatingTail
        let stack = NSStackView(views: [name, detail])
        stack.orientation = .vertical
        stack.alignment = .leading
        stack.spacing = 1
        stack.translatesAutoresizingMaskIntoConstraints = false
        addSubview(stack)
        NSLayoutConstraint.activate([
            stack.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 4),
            stack.trailingAnchor.constraint(lessThanOrEqualTo: trailingAnchor, constant: -4),
            stack.centerYAnchor.constraint(equalTo: centerYAnchor),
            name.trailingAnchor.constraint(lessThanOrEqualTo: trailingAnchor, constant: -4),
            detail.trailingAnchor.constraint(lessThanOrEqualTo: trailingAnchor, constant: -4),
        ])
        name.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        detail.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("init(coder:) is not supported") }

    func configure(_ link: Backlinks.Backlink) {
        name.stringValue = link.heading.map { "\(link.path) → \($0)" } ?? link.path
        detail.stringValue = link.lineText
        toolTip = String(localized: "\(link.path), line \(link.line)")
        setAccessibilityLabel(String(localized: "\(link.path), line \(link.line): \(link.lineText)"))
    }
}

/// The Contents pane's content: the table of contents above, "Linked From" below (hidden when
/// nothing links here), the list taking at most about two fifths of the pane.
final class ContentsStackController: NSViewController {
    let tableOfContents = ContainerViewController()
    let backlinks = BacklinksViewController()
    private var backlinksHeight: NSLayoutConstraint?

    override func loadView() {
        let root = NSView()
        addChild(tableOfContents)
        addChild(backlinks)
        for view in [tableOfContents.view, backlinks.view] as [NSView] {
            view.translatesAutoresizingMaskIntoConstraints = false
            root.addSubview(view)
        }
        let height = backlinks.view.heightAnchor.constraint(equalToConstant: 0)
        height.priority = .init(500)
        backlinksHeight = height
        NSLayoutConstraint.activate([
            tableOfContents.view.topAnchor.constraint(equalTo: root.topAnchor),
            tableOfContents.view.leadingAnchor.constraint(equalTo: root.leadingAnchor),
            tableOfContents.view.trailingAnchor.constraint(equalTo: root.trailingAnchor),
            tableOfContents.view.bottomAnchor.constraint(equalTo: backlinks.view.topAnchor),
            backlinks.view.leadingAnchor.constraint(equalTo: root.leadingAnchor),
            backlinks.view.trailingAnchor.constraint(equalTo: root.trailingAnchor),
            backlinks.view.bottomAnchor.constraint(equalTo: root.bottomAnchor),
            backlinks.view.heightAnchor.constraint(lessThanOrEqualTo: root.heightAnchor, multiplier: 0.4),
            height,
        ])
        view = root
    }

    func showBacklinks(_ links: [Backlinks.Backlink]) {
        loadViewIfNeeded()
        backlinks.show(links)
        backlinks.view.isHidden = links.isEmpty
        backlinksHeight?.constant = backlinks.preferredHeight
    }
}
