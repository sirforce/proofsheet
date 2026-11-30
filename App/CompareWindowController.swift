import AppKit
import MarkdownRenderKit

/// Compare… (spec §18.5): the unsaved text and the version on disk side by side, one row per
/// line, changes highlighted. Display only; choosing a version happens with the buttons below.
@MainActor
final class CompareWindowController: NSWindowController, NSTableViewDataSource, NSTableViewDelegate {
    private let mine: [String]
    private let theirs: [String]
    private let rows: [LineDiff.Row]
    private let table = NSTableView()
    var onKeepMine: (() -> Void)?
    var onUseOther: (() -> Void)?

    init(fileName: String, mine: String, theirs: String) {
        self.mine = LineDiff.lines(mine)
        self.theirs = LineDiff.lines(theirs)
        rows = LineDiff.rows(self.mine, self.theirs)
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 1100, height: 700),
                              styleMask: [.titled, .closable, .resizable, .miniaturizable], backing: .buffered, defer: true)
        window.title = String(localized: "Compare: \(fileName)")
        window.isReleasedWhenClosed = false
        window.minSize = NSSize(width: 600, height: 300)
        super.init(window: window)
        buildContent()
        window.center()
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) is not used") }

    private enum Column {
        static let leftNumber = NSUserInterfaceItemIdentifier("leftNumber")
        static let left = NSUserInterfaceItemIdentifier("left")
        static let rightNumber = NSUserInterfaceItemIdentifier("rightNumber")
        static let right = NSUserInterfaceItemIdentifier("right")
    }

    private func buildContent() {
        for (id, title, width) in [(Column.leftNumber, "", 44.0), (Column.left, String(localized: "Your Version (unsaved)"), 480),
                                   (Column.rightNumber, "", 44), (Column.right, String(localized: "Version on Disk"), 480)] {
            let column = NSTableColumn(identifier: id)
            column.title = title
            column.width = width
            if id == Column.leftNumber || id == Column.rightNumber { column.minWidth = 36; column.maxWidth = 70 }
            table.addTableColumn(column)
        }
        table.dataSource = self
        table.delegate = self
        table.rowHeight = 18
        table.intercellSpacing = NSSize(width: 0, height: 0)
        table.usesAlternatingRowBackgroundColors = false
        table.gridStyleMask = []
        table.style = .plain
        table.allowsColumnReordering = false
        table.setAccessibilityIdentifier("CompareTable")
        let scroll = NSScrollView()
        scroll.documentView = table
        scroll.hasVerticalScroller = true
        scroll.hasHorizontalScroller = true

        let changes = rows.filter { $0.kind != .same }
        let summary = NSTextField(labelWithString: changes.isEmpty
            ? String(localized: "The versions are identical.")
            : String(localized: "\(changes.filter { $0.kind == .changed }.count) changed, \(changes.filter { $0.kind == .added }.count) only on disk, \(changes.filter { $0.kind == .removed }.count) only in your version"))
        summary.textColor = .secondaryLabelColor
        let other = NSButton(title: String(localized: "Use Other Version"), target: self, action: #selector(useOther(_:)))
        let keep = NSButton(title: String(localized: "Keep My Version"), target: self, action: #selector(keepMine(_:)))
        keep.keyEquivalent = "\r"
        let bar = NSStackView(views: [summary, NSView(), other, keep])
        bar.orientation = .horizontal
        bar.edgeInsets = NSEdgeInsets(top: 10, left: 16, bottom: 12, right: 16)

        let root = NSView()
        for view in [scroll, bar] as [NSView] { view.translatesAutoresizingMaskIntoConstraints = false; root.addSubview(view) }
        NSLayoutConstraint.activate([
            scroll.topAnchor.constraint(equalTo: root.topAnchor),
            scroll.leadingAnchor.constraint(equalTo: root.leadingAnchor),
            scroll.trailingAnchor.constraint(equalTo: root.trailingAnchor),
            scroll.bottomAnchor.constraint(equalTo: bar.topAnchor),
            bar.leadingAnchor.constraint(equalTo: root.leadingAnchor),
            bar.trailingAnchor.constraint(equalTo: root.trailingAnchor),
            bar.bottomAnchor.constraint(equalTo: root.bottomAnchor),
        ])
        window?.contentView = root
        // Start at the first difference.
        if let first = rows.firstIndex(where: { $0.kind != .same }) { table.scrollRowToVisible(max(0, first - 3)) }
    }

    func numberOfRows(in tableView: NSTableView) -> Int { rows.count }

    func tableView(_ tableView: NSTableView, viewFor tableColumn: NSTableColumn?, row index: Int) -> NSView? {
        guard let id = tableColumn?.identifier else { return nil }
        let row = rows[index]
        let cell = tableView.makeView(withIdentifier: id, owner: self) as? NSTextField ?? {
            let field = NSTextField(labelWithString: "")
            field.identifier = id
            field.font = .monospacedSystemFont(ofSize: NSFont.smallSystemFontSize, weight: .regular)
            field.lineBreakMode = .byClipping
            field.drawsBackground = true
            return field
        }()
        let isLeft = id == Column.left || id == Column.leftNumber
        let lineIndex = isLeft ? row.left : row.right
        if id == Column.leftNumber || id == Column.rightNumber {
            cell.stringValue = lineIndex.map { "\($0 + 1)" } ?? ""
            cell.alignment = .right
            cell.textColor = .tertiaryLabelColor
        } else {
            let line = lineIndex.map { (isLeft ? mine : theirs)[$0] } ?? ""
            cell.stringValue = line.trimmingCharacters(in: .newlines).replacingOccurrences(of: "\t", with: "    ")
            cell.toolTip = cell.stringValue
            cell.alignment = .left
            cell.textColor = .labelColor
        }
        cell.backgroundColor = color(for: row.kind, present: lineIndex != nil, left: isLeft)
        return cell
    }

    private func color(for kind: LineDiff.Row.Kind, present: Bool, left: Bool) -> NSColor {
        guard present else { return kind == .same ? .clear : NSColor.separatorColor.withAlphaComponent(0.25) }
        switch kind {
        case .same: return .clear
        case .changed: return NSColor.systemYellow.withAlphaComponent(0.25)
        case .removed: return NSColor.systemRed.withAlphaComponent(0.18)
        case .added: return NSColor.systemGreen.withAlphaComponent(0.18)
        }
    }

    @objc private func keepMine(_ sender: Any?) { onKeepMine?(); close() }
    @objc private func useOther(_ sender: Any?) { onUseOther?(); close() }
}
