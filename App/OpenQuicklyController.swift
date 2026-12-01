import AppKit
import MarkdownRenderKit

/// What Open Quickly searches, supplied by the window (folder or single file).
struct QuickOpenContext: Sendable {
    /// The folder paths are relative to (nil: no folder, only the current file).
    var root: URL?
    var documents: [SearchDocument]
    var currentPath: String?
    var openPaths: Set<String> = []
    /// Most recent first.
    var recent: [String] = []
    /// Recent places from back/forward history (spec §20.5), most recent first.
    var places: [QuickOpenItem] = []
    /// The Search pane is available for "Show all in Search".
    var canShowAllInSearch = false
    /// Why the folder isn't searched (access declined), shown in the palette.
    var note: String?
}

enum QuickOpenMode { case here, newWindow, reveal }

/// Open Quickly (spec §20.4): a palette near the top of the window for files, headings and text.
@MainActor
final class OpenQuicklyController: NSObject, NSTextFieldDelegate, NSTableViewDataSource, NSTableViewDelegate, NSWindowDelegate {
    enum Scope: Equatable { case whole, folder(String), openFiles, thisFile }

    private enum Row {
        case header(String)
        case item(QuickOpenItem)
        case showAll
    }

    var onOpen: ((QuickOpenItem, QuickOpenMode) -> Void)?
    var onShowAll: ((String) -> Void)?
    var onClose: (() -> Void)?

    private let panel: PalettePanel
    private let field = NSTextField()
    private let chips = NSSegmentedControl(labels: [String(localized: "All"), String(localized: "Files"), String(localized: "Headings"), String(localized: "Text")],
                                           trackingMode: .selectOne, target: nil, action: nil)
    private let folderButton = NSPopUpButton(frame: .zero, pullsDown: false)
    private let table = NSTableView()
    private let scroll = NSScrollView()
    private let footer = NSTextField(labelWithString: "")
    private var tableHeight: NSLayoutConstraint!
    private var context = QuickOpenContext(documents: [])
    private var rows: [Row] = []
    private var scope: Scope = .whole
    private var searchTask: Task<Void, Never>?
    private var generation = 0
    private weak var parent: NSWindow?

    init(parent: NSWindow) {
        self.parent = parent
        panel = PalettePanel(contentRect: NSRect(x: 0, y: 0, width: 640, height: 120), styleMask: [.borderless, .fullSizeContentView], backing: .buffered, defer: true)
        super.init()
        panel.isReleasedWhenClosed = false
        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.hasShadow = true
        panel.delegate = self
        panel.setAccessibilityLabel(String(localized: "Open Quickly"))
        panel.setAccessibilityIdentifier("OpenQuickly")
        panel.onCommandReturn = { [weak self] in self?.openSelected(.reveal) }
        build()
    }

    // MARK: Layout

    private func build() {
        let background = NSVisualEffectView()
        background.material = .popover
        background.state = .active
        background.wantsLayer = true
        background.layer?.cornerRadius = 14
        background.layer?.masksToBounds = true
        background.layer?.borderWidth = 0.5
        background.layer?.borderColor = NSColor.separatorColor.cgColor

        let glass = NSImageView(image: NSImage(systemSymbolName: "magnifyingglass", accessibilityDescription: nil) ?? NSImage())
        glass.symbolConfiguration = .init(pointSize: 18, weight: .regular)
        glass.contentTintColor = .secondaryLabelColor
        field.placeholderString = String(localized: "Open Quickly — files, # headings, > text, :line")
        field.font = .systemFont(ofSize: 20)
        field.isBordered = false
        field.drawsBackground = false
        field.focusRingType = .none
        field.delegate = self
        field.cell?.isScrollable = true
        field.cell?.wraps = false
        field.setAccessibilityLabel(String(localized: "Open Quickly"))
        field.setAccessibilityIdentifier("OpenQuicklyField")
        let fieldRow = NSStackView(views: [glass, field])
        fieldRow.spacing = 10

        chips.segmentStyle = .capsule
        chips.controlSize = .small
        chips.selectedSegment = 0
        chips.target = self
        chips.action = #selector(chipChanged(_:))
        chips.setAccessibilityLabel(String(localized: "Search For"))
        chips.setAccessibilityIdentifier("OpenQuicklyScope")
        for (index, tip) in [String(localized: "Everything"), String(localized: "Files (type / first)"),
                             String(localized: "Headings (type # first)"), String(localized: "Text (type > first)")].enumerated() {
            chips.setToolTip(tip, forSegment: index)
        }
        folderButton.controlSize = .small
        folderButton.isBordered = false
        folderButton.target = self
        folderButton.action = #selector(folderChanged(_:))
        folderButton.setAccessibilityLabel(String(localized: "Search In"))
        folderButton.setAccessibilityIdentifier("OpenQuicklyFolder")
        let chipRow = NSStackView(views: [chips, NSView(), folderButton])
        chipRow.spacing = 8

        let separator = NSBox()
        separator.boxType = .separator

        let column = NSTableColumn(identifier: .init("item"))
        table.addTableColumn(column)
        table.headerView = nil
        table.style = .plain
        table.backgroundColor = .clear
        table.rowSizeStyle = .custom
        table.intercellSpacing = NSSize(width: 0, height: 2)
        table.usesAutomaticRowHeights = false
        table.columnAutoresizingStyle = .firstColumnOnlyAutoresizingStyle
        column.resizingMask = .autoresizingMask
        table.dataSource = self
        table.delegate = self
        table.target = self
        table.action = #selector(clicked(_:))
        table.refusesFirstResponder = true
        table.setAccessibilityLabel(String(localized: "Results"))
        table.setAccessibilityIdentifier("OpenQuicklyResults")
        scroll.documentView = table
        scroll.drawsBackground = false
        scroll.hasVerticalScroller = true
        scroll.autohidesScrollers = true

        footer.font = .systemFont(ofSize: NSFont.smallSystemFontSize)
        footer.textColor = .tertiaryLabelColor
        footer.lineBreakMode = .byTruncatingTail
        footer.stringValue = String(localized: "↩ Open   ⌥↩ New Window   ⌘↩ Show in Files   ⇥ Next Scope   esc Close")

        let stack = NSStackView(views: [fieldRow, chipRow, separator, scroll, footer])
        stack.orientation = .vertical
        stack.alignment = .leading
        stack.spacing = 8
        stack.edgeInsets = NSEdgeInsets(top: 14, left: 16, bottom: 10, right: 16)
        stack.setCustomSpacing(4, after: separator)
        stack.translatesAutoresizingMaskIntoConstraints = false
        background.addSubview(stack)
        tableHeight = scroll.heightAnchor.constraint(equalToConstant: 0)
        NSLayoutConstraint.activate([
            stack.topAnchor.constraint(equalTo: background.topAnchor),
            stack.bottomAnchor.constraint(equalTo: background.bottomAnchor),
            stack.leadingAnchor.constraint(equalTo: background.leadingAnchor),
            stack.trailingAnchor.constraint(equalTo: background.trailingAnchor),
            fieldRow.widthAnchor.constraint(equalTo: stack.widthAnchor, constant: -32),
            chipRow.widthAnchor.constraint(equalTo: stack.widthAnchor, constant: -32),
            separator.widthAnchor.constraint(equalTo: stack.widthAnchor, constant: -32),
            scroll.widthAnchor.constraint(equalTo: stack.widthAnchor, constant: -16),
            tableHeight,
            background.widthAnchor.constraint(equalToConstant: 640),
        ])
        panel.contentView = background
        background.addSubview(testingState)
    }

    // MARK: Showing

    var isVisible: Bool { panel.isVisible }

    func show(context: QuickOpenContext) {
        self.context = context
        if context.root == nil || context.note != nil { scope = .thisFile }
        chips.selectedSegment = 0 // each opening starts at All (the last query stays, selected)
        rebuildFolderMenu()
        guard let parent else { return }
        if panel.parent == nil { parent.addChildWindow(panel, ordered: .above) }
        position()
        panel.makeKeyAndOrderFront(nil)
        panel.makeFirstResponder(field)
        field.currentEditor()?.selectAll(nil)
        search()
    }

    /// Fresh documents while the palette is open (e.g. the index finished).
    func update(context: QuickOpenContext) {
        self.context = context
        rebuildFolderMenu()
        search()
    }

    func close() {
        searchTask?.cancel()
        guard panel.isVisible else { return }
        parent?.removeChildWindow(panel)
        panel.orderOut(nil)
        onClose?()
    }

    private func position() {
        guard let parent else { return }
        panel.contentView?.layoutSubtreeIfNeeded()
        let size = panel.contentView?.fittingSize ?? NSSize(width: 640, height: 120)
        let frame = parent.frame
        let top = frame.maxY - min(140, frame.height * 0.18)
        panel.setFrame(NSRect(x: frame.midX - size.width / 2, y: top - size.height, width: size.width, height: size.height), display: true)
    }

    func windowDidResignKey(_ notification: Notification) {
        // Clicking elsewhere closes it, like Spotlight.
        Task { @MainActor [weak self] in self?.close() }
    }

    // MARK: Scope

    private func rebuildFolderMenu() {
        let menu = NSMenu()
        func add(_ title: String, _ scope: Scope, indent: Int = 0) {
            let item = NSMenuItem(title: title, action: nil, keyEquivalent: "")
            item.representedObject = ScopeBox(scope)
            item.indentationLevel = indent
            menu.addItem(item)
        }
        if context.root != nil, context.note == nil {
            add(String(localized: "Whole Folder"), .whole)
            add(String(localized: "Open Files"), .openFiles)
        }
        add(String(localized: "This File"), .thisFile)
        let folders = Set(context.documents.compactMap { document -> String? in
            let parts = document.path.split(separator: "/")
            guard parts.count > 1 else { return nil }
            return parts.count > 2 ? "\(parts[0])/\(parts[1])/" : "\(parts[0])/"
        }).union(context.documents.compactMap { document in
            let parts = document.path.split(separator: "/")
            return parts.count > 1 ? "\(parts[0])/" : nil
        }).sorted { $0.localizedStandardCompare($1) == .orderedAscending }
        if !folders.isEmpty, context.note == nil {
            menu.addItem(.separator())
            for folder in folders { add(folder, .folder(folder), indent: folder.dropLast().contains("/") ? 1 : 0) }
        }
        folderButton.menu = menu
        if let index = menu.items.firstIndex(where: { ($0.representedObject as? ScopeBox)?.scope == scope }) {
            folderButton.selectItem(at: index)
        } else {
            scope = (menu.items.first?.representedObject as? ScopeBox)?.scope ?? .thisFile
            folderButton.selectItem(at: 0)
        }
    }

    @objc private func folderChanged(_ sender: NSPopUpButton) {
        scope = (sender.selectedItem?.representedObject as? ScopeBox)?.scope ?? .whole
        panel.makeFirstResponder(field)
        search()
    }

    @objc private func chipChanged(_ sender: NSSegmentedControl) {
        stripPrefix()
        panel.makeFirstResponder(field)
        field.currentEditor()?.moveToEndOfDocument(nil)
        search()
    }

    /// A typed prefix would override the chip just chosen.
    private func stripPrefix() {
        var text = field.stringValue
        if let first = text.first, "/#>".contains(first) { text.removeFirst(); field.stringValue = text }
    }

    private func cycleChip(by step: Int) {
        let count = chips.segmentCount
        let current = QuickOpenQuery.parse(field.stringValue, chip: QuickOpenQuery.Kind(rawValue: chips.selectedSegment) ?? .all).kind.rawValue
        chips.selectedSegment = (current + step + count) % count
        chipChanged(chips)
    }

    // MARK: Searching

    private var documentsInScope: [SearchDocument] {
        switch scope {
        case .whole: context.documents
        case .folder(let folder): context.documents.filter { $0.path.hasPrefix(folder) }
        case .openFiles: context.documents.filter { context.openPaths.contains($0.path) }
        case .thisFile: context.documents.filter { $0.path == context.currentPath }
        }
    }

    func controlTextDidChange(_ notification: Notification) { search() }

    private func search() {
        searchTask?.cancel()
        generation += 1
        let generation = generation
        let query = QuickOpenQuery.parse(field.stringValue, chip: QuickOpenQuery.Kind(rawValue: chips.selectedSegment) ?? .all)
        let documents = documentsInScope
        let recent = context.recent, current = context.currentPath
        if query.text.isEmpty, query.line == nil {
            showRecent()
            return
        }
        searchTask = Task { @MainActor [weak self] in
            let results = await Task.detached(priority: .userInitiated) {
                QuickOpen.search(documents, query: query, recent: recent, currentPath: current)
            }.value
            guard let self, !Task.isCancelled, generation == self.generation else { return }
            show(results, query: query)
        }
    }

    private func showRecent() {
        var rows: [Row] = []
        let available = Set(documentsInScope.map(\.path))
        let places = context.places.filter { available.contains($0.path) }.prefix(8)
        if !places.isEmpty {
            rows.append(.header(String(localized: "Recent Places")))
            rows += places.map(Row.item)
        }
        let recent = context.recent.filter { available.contains($0) && $0 != context.currentPath }.prefix(10)
        if !recent.isEmpty {
            rows.append(.header(String(localized: "Recent Files")))
            for path in recent {
                rows.append(.item(QuickOpenItem(kind: .file, path: path, title: (path as NSString).lastPathComponent, highlights: [], line: nil, anchor: nil, score: 0)))
            }
        }
        setRows(rows, announcement: nil)
    }

    private func show(_ results: QuickOpenResults, query: QuickOpenQuery) {
        var rows: [Row] = []
        if let line = results.line { rows.append(.item(line)) }
        for (title, items) in [(String(localized: "Files"), results.files), (String(localized: "Headings"), results.headings), (String(localized: "Text"), results.text)]
        where !items.isEmpty {
            rows.append(.header(title))
            rows += items.map(Row.item)
        }
        if context.canShowAllInSearch, results.moreFiles || results.moreHeadings || results.moreText {
            rows.append(.showAll)
        }
        let count = results.count
        let announcement = count == 0 ? String(localized: "No results")
            : (results.moreFiles || results.moreHeadings || results.moreText) ? String(AttributedString(localized: "More than ^[\(count) result](inflect: true)").characters) : String(AttributedString(localized: "^[\(count) result](inflect: true)").characters)
        setRows(rows, announcement: announcement)
        lastQuery = query
    }

    private var lastQuery = QuickOpenQuery()

    private func setRows(_ new: [Row], announcement: String?) {
        rows = new
        table.reloadData()
        let height = rows.reduce(CGFloat(0)) { $0 + rowHeight(for: $1) + 2 }
        tableHeight.constant = min(height, 400)
        if let first = rows.firstIndex(where: { if case .header = $0 { false } else { true } }) {
            table.selectRowIndexes([first], byExtendingSelection: false)
            table.scrollRowToVisible(first)
        }
        position()
        if let announcement {
            NSAccessibility.post(element: panel, notification: .announcementRequested,
                                 userInfo: [.announcement: announcement, .priority: NSAccessibilityPriorityLevel.medium.rawValue])
        }
        updateTestingState()
    }

    // MARK: Keyboard

    func control(_ control: NSControl, textView: NSTextView, doCommandBy selector: Selector) -> Bool {
        switch selector {
        case #selector(NSResponder.moveDown(_:)): moveSelection(1); return true
        case #selector(NSResponder.moveUp(_:)): moveSelection(-1); return true
        case #selector(NSResponder.insertTab(_:)): cycleChip(by: 1); return true
        case #selector(NSResponder.insertBacktab(_:)): cycleChip(by: -1); return true
        case #selector(NSResponder.cancelOperation(_:)): close(); return true
        case #selector(NSResponder.insertNewlineIgnoringFieldEditor(_:)):
            openSelected(.newWindow) // ⌥↩
            return true
        case #selector(NSResponder.insertNewline(_:)), #selector(NSResponder.insertLineBreak(_:)):
            let flags = NSApp.currentEvent?.modifierFlags ?? []
            openSelected(flags.contains(.option) ? .newWindow : flags.contains(.command) ? .reveal : .here)
            return true
        default: return false
        }
    }

    private func moveSelection(_ step: Int) {
        var row = table.selectedRow
        repeat {
            row += step
            guard row >= 0, row < rows.count else { return }
        } while isHeader(rows[row])
        table.selectRowIndexes([row], byExtendingSelection: false)
        table.scrollRowToVisible(row)
        updateTestingState()
    }

    private func isHeader(_ row: Row) -> Bool {
        if case .header = row { return true }
        return false
    }

    @objc private func clicked(_ sender: Any?) {
        guard table.clickedRow >= 0 else { return }
        table.selectRowIndexes([table.clickedRow], byExtendingSelection: false)
        let flags = NSApp.currentEvent?.modifierFlags ?? []
        openSelected(flags.contains(.option) ? .newWindow : flags.contains(.command) ? .reveal : .here)
    }

    private func openSelected(_ mode: QuickOpenMode) {
        guard table.selectedRow >= 0, table.selectedRow < rows.count else { NSSound.beep(); return }
        switch rows[table.selectedRow] {
        case .item(let item):
            close()
            onOpen?(item, mode)
        case .showAll:
            let text = lastQuery.text
            close()
            onShowAll?(text)
        case .header:
            NSSound.beep()
        }
    }

    // MARK: Table

    func numberOfRows(in tableView: NSTableView) -> Int { rows.count }

    func tableView(_ tableView: NSTableView, isGroupRow row: Int) -> Bool {
        if case .header = rows[row] { return true }
        return false
    }

    func tableView(_ tableView: NSTableView, shouldSelectRow row: Int) -> Bool {
        if case .header = rows[row] { return false }
        return true
    }

    private func rowHeight(for row: Row) -> CGFloat {
        switch row {
        case .header: 22
        case .item: 38
        case .showAll: 28
        }
    }

    func tableView(_ tableView: NSTableView, heightOfRow row: Int) -> CGFloat { rowHeight(for: rows[row]) }

    func tableView(_ tableView: NSTableView, viewFor tableColumn: NSTableColumn?, row: Int) -> NSView? {
        switch rows[row] {
        case .header(let title):
            let label = NSTextField(labelWithString: title.uppercased())
            label.font = .systemFont(ofSize: NSFont.smallSystemFontSize - 1, weight: .semibold)
            label.textColor = .secondaryLabelColor
            label.setAccessibilityRole(.staticText)
            return wrap(label, leading: 10)
        case .showAll:
            let label = NSTextField(labelWithString: String(localized: "Show all in Search…"))
            label.textColor = .linkColor
            label.setAccessibilityIdentifier("OpenQuicklyShowAll")
            return wrap(label, leading: 38)
        case .item(let item):
            return ResultCell(item: item)
        }
    }

    private func wrap(_ label: NSTextField, leading: CGFloat) -> NSView {
        let cell = NSTableCellView()
        label.translatesAutoresizingMaskIntoConstraints = false
        cell.addSubview(label)
        cell.textField = label
        NSLayoutConstraint.activate([
            label.leadingAnchor.constraint(equalTo: cell.leadingAnchor, constant: leading),
            label.trailingAnchor.constraint(lessThanOrEqualTo: cell.trailingAnchor, constant: -10),
            label.centerYAnchor.constraint(equalTo: cell.centerYAnchor),
        ])
        return cell
    }

    func tableViewSelectionDidChange(_ notification: Notification) { updateTestingState() }

    // MARK: Testing hook

    private lazy var testingState: NSView = {
        let view = NSView(frame: NSRect(x: 0, y: 0, width: 1, height: 1))
        view.setAccessibilityElement(true)
        view.setAccessibilityRole(.staticText)
        view.setAccessibilityIdentifier("OpenQuicklyState")
        return view
    }()

    private func updateTestingState() {
        guard AppDelegate.isUITesting else { return }
        let items = rows.compactMap { row -> QuickOpenItem? in if case .item(let item) = row { item } else { nil } }
        let kinds = items.map { "\($0.kind)" }
        let selected: String
        if table.selectedRow >= 0, table.selectedRow < rows.count, case .item(let item) = rows[table.selectedRow] {
            selected = "\(item.kind):\(item.path)\(item.line.map { ":\($0)" } ?? "")"
        } else {
            selected = "-"
        }
        let chip = QuickOpenQuery.Kind(rawValue: chips.selectedSegment).map { "\($0)" } ?? "-"
        testingState.setAccessibilityValue("results=\(items.count) files=\(kinds.filter { $0 == "file" }.count) headings=\(kinds.filter { $0 == "heading" }.count) text=\(kinds.filter { $0 == "text" }.count) chip=\(chip) selected=\(selected)")
    }
}

private final class ScopeBox: NSObject {
    let scope: OpenQuicklyController.Scope
    init(_ scope: OpenQuicklyController.Scope) { self.scope = scope }
}

/// A borderless panel that takes keyboard focus; ⌘↩ reaches the palette before any menu.
final class PalettePanel: NSPanel {
    var onCommandReturn: (() -> Void)?
    override var canBecomeKey: Bool { true }
    override var canBecomeMain: Bool { false }

    override func performKeyEquivalent(with event: NSEvent) -> Bool {
        if (event.keyCode == 36 || event.keyCode == 76), event.modifierFlags.intersection(.deviceIndependentFlagsMask) == .command {
            onCommandReturn?()
            return true
        }
        return super.performKeyEquivalent(with: event)
    }
}

/// Kind icon, title with matched letters bold, and where it is (folder, file, line).
private final class ResultCell: NSTableCellView {
    init(item: QuickOpenItem) {
        super.init(frame: .zero)
        let symbol: String
        let kindName: String
        var location: String
        let folder = (item.path as NSString).deletingLastPathComponent
        switch item.kind {
        case .file:
            symbol = "doc.text"
            kindName = String(localized: "File")
            location = folder.isEmpty ? String(localized: "Top level") : folder
        case .heading:
            symbol = "number"
            kindName = String(localized: "Heading")
            location = item.path
        case .text:
            symbol = "text.alignleft"
            kindName = String(localized: "Text")
            location = item.path
        case .line:
            symbol = "arrow.right.to.line"
            kindName = String(localized: "Line")
            location = item.path
        case .place:
            symbol = "clock.arrow.circlepath"
            kindName = String(localized: "Recent place")
            location = item.path
        }
        if let line = item.line, item.kind != .line { location += " · " + String(localized: "line \(line)") }
        let icon = NSImageView(image: NSImage(systemSymbolName: symbol, accessibilityDescription: nil) ?? NSImage())
        icon.symbolConfiguration = .init(pointSize: 14, weight: .regular)
        icon.contentTintColor = .secondaryLabelColor
        icon.widthAnchor.constraint(equalToConstant: 20).isActive = true

        let title = NSMutableAttributedString(string: item.title, attributes: [.font: NSFont.systemFont(ofSize: 13), .foregroundColor: NSColor.labelColor])
        let length = (item.title as NSString).length
        for range in item.highlights where NSMaxRange(range) <= length {
            title.addAttributes([.font: NSFont.systemFont(ofSize: 13, weight: .bold)], range: range)
            if item.kind == .text { title.addAttribute(.backgroundColor, value: NSColor.findHighlightColor.withAlphaComponent(0.45), range: range) }
        }
        let titleLabel = NSTextField(labelWithAttributedString: title)
        titleLabel.lineBreakMode = .byTruncatingTail
        titleLabel.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        let detail = NSTextField(labelWithString: location)
        detail.font = .systemFont(ofSize: NSFont.smallSystemFontSize)
        detail.textColor = .secondaryLabelColor
        detail.lineBreakMode = .byTruncatingHead
        detail.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        let text = NSStackView(views: [titleLabel, detail])
        text.orientation = .vertical
        text.alignment = .leading
        text.spacing = 1
        let row = NSStackView(views: [icon, text])
        row.spacing = 8
        row.translatesAutoresizingMaskIntoConstraints = false
        addSubview(row)
        NSLayoutConstraint.activate([
            row.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 8),
            row.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -10),
            row.centerYAnchor.constraint(equalTo: centerYAnchor),
        ])
        textField = titleLabel
        setAccessibilityElement(true)
        setAccessibilityRole(.cell)
        setAccessibilityLabel("\(kindName), \(item.title), \(location)")
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("init(coder:) is not supported") }
}
