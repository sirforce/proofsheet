import AppKit
import MarkdownRenderKit

/// Find in Folder (spec §19.1.2): the search field, options and results at the top of a
/// folder window's sidebar, plus Replace in Folder and its log.
final class FolderSearchViewController: NSViewController, NSOutlineViewDataSource, NSOutlineViewDelegate, NSSearchFieldDelegate {
    /// The query changed (empty text clears the results).
    var onQueryChange: ((FolderQuery) -> Void)?
    var onSelectMatch: ((String, FolderMatch) -> Void)?
    /// Replace… was clicked with this replacement text.
    var onReplace: ((FolderQuery, String) -> Void)?
    var onRevert: ((UUID) -> Void)?
    /// The search field was cleared and closed.
    var onClose: (() -> Void)?

    private(set) var query = FolderQuery(text: "")
    let searchField = NSSearchField()
    private let optionsButton = NSPopUpButton(frame: .zero, pullsDown: true)
    private let replaceToggle = NSButton(title: String(localized: "Replace"), target: nil, action: nil)
    private let replaceField = NSTextField()
    private let replaceButton = NSButton(title: String(localized: "Replace…"), target: nil, action: nil)
    private lazy var replaceRow = NSStackView(views: [replaceField, replaceButton])
    private let status = NSTextField(labelWithString: "")
    private let logStack = NSStackView()
    private let outline = NSOutlineView()
    private var queryTask: Task<Void, Never>?

    // MARK: Results model

    final class FileItem {
        let result: FolderFileMatches
        var showsAll = false
        init(_ result: FolderFileMatches) { self.result = result }
        var visible: [Any] {
            if showsAll || result.matches.count <= 3 { return result.matches.map { MatchItem(path: result.path, match: $0) } }
            return result.matches.prefix(3).map { MatchItem(path: result.path, match: $0) } + [MoreItem(file: self)]
        }
    }
    final class MatchItem {
        let path: String
        let match: FolderMatch
        init(path: String, match: FolderMatch) { self.path = path; self.match = match }
    }
    final class MoreItem {
        unowned let file: FileItem
        init(file: FileItem) { self.file = file }
    }

    private var files: [FileItem] = []
    private var childCache: [ObjectIdentifier: [Any]] = [:]

    override func loadView() {
        searchField.placeholderString = String(localized: "Find in Folder")
        searchField.sendsSearchStringImmediately = false
        searchField.delegate = self
        searchField.target = self
        searchField.action = #selector(searchChanged(_:))
        searchField.setAccessibilityIdentifier("FolderSearchField")

        optionsButton.isBordered = false
        optionsButton.setAccessibilityLabel(String(localized: "Search Options"))
        optionsButton.setAccessibilityIdentifier("FolderSearchOptions")
        rebuildOptionsMenu()

        replaceToggle.setButtonType(.pushOnPushOff)
        replaceToggle.bezelStyle = .accessoryBarAction
        replaceToggle.controlSize = .small
        replaceToggle.target = self
        replaceToggle.action = #selector(toggleReplace(_:))
        replaceToggle.setAccessibilityIdentifier("FolderReplaceToggle")
        replaceField.placeholderString = String(localized: "Replace With")
        replaceField.setAccessibilityIdentifier("FolderReplaceField")
        replaceButton.bezelStyle = .push
        replaceButton.controlSize = .small
        replaceButton.target = self
        replaceButton.action = #selector(replace(_:))
        replaceButton.setAccessibilityIdentifier("FolderReplaceButton")
        replaceRow.spacing = 6
        replaceRow.isHidden = true

        status.font = .systemFont(ofSize: NSFont.smallSystemFontSize)
        status.textColor = .secondaryLabelColor
        status.lineBreakMode = .byTruncatingTail
        status.setAccessibilityIdentifier("FolderSearchStatus")
        logStack.orientation = .vertical
        logStack.alignment = .leading
        logStack.spacing = 4

        let column = NSTableColumn(identifier: .init("result"))
        outline.addTableColumn(column)
        outline.outlineTableColumn = column
        outline.headerView = nil
        outline.style = .sourceList
        outline.rowSizeStyle = .default
        outline.usesAutomaticRowHeights = true
        outline.columnAutoresizingStyle = .firstColumnOnlyAutoresizingStyle
        column.resizingMask = .autoresizingMask
        outline.dataSource = self
        outline.delegate = self
        outline.target = self
        outline.action = #selector(clickedRow(_:))
        outline.setAccessibilityLabel(String(localized: "Search Results"))
        outline.setAccessibilityIdentifier("FolderSearchResults")
        let scroll = NSScrollView()
        scroll.documentView = outline
        scroll.hasVerticalScroller = true
        scroll.drawsBackground = false
        scroll.autohidesScrollers = true

        let fieldRow = NSStackView(views: [searchField, optionsButton])
        fieldRow.spacing = 4
        let controls = NSStackView(views: [fieldRow, replaceToggle, replaceRow, status, logStack])
        controls.orientation = .vertical
        controls.alignment = .leading
        controls.spacing = 6
        let root = NSView()
        for view in [controls, scroll] as [NSView] {
            view.translatesAutoresizingMaskIntoConstraints = false
            root.addSubview(view)
        }
        NSLayoutConstraint.activate([
            controls.topAnchor.constraint(equalTo: root.topAnchor),
            controls.leadingAnchor.constraint(equalTo: root.leadingAnchor, constant: 10),
            controls.trailingAnchor.constraint(equalTo: root.trailingAnchor, constant: -10),
            fieldRow.widthAnchor.constraint(equalTo: controls.widthAnchor),
            replaceRow.widthAnchor.constraint(equalTo: controls.widthAnchor),
            status.widthAnchor.constraint(equalTo: controls.widthAnchor),
            scroll.topAnchor.constraint(equalTo: controls.bottomAnchor, constant: 6),
            scroll.leadingAnchor.constraint(equalTo: root.leadingAnchor),
            scroll.trailingAnchor.constraint(equalTo: root.trailingAnchor),
            scroll.bottomAnchor.constraint(equalTo: root.bottomAnchor),
        ])
        optionsButton.setContentHuggingPriority(.required, for: .horizontal)
        view = root
    }

    func focus() {
        loadViewIfNeeded()
        view.window?.makeFirstResponder(searchField)
    }

    // MARK: Options

    private func rebuildOptionsMenu() {
        let menu = NSMenu()
        let title = NSMenuItem(title: "", action: nil, keyEquivalent: "")
        title.image = NSImage(systemSymbolName: "line.3.horizontal.decrease.circle", accessibilityDescription: String(localized: "Search Options"))
        menu.addItem(title) // a pull-down's first item is its button
        func option(_ name: String, _ on: Bool, _ tag: Int) {
            let item = NSMenuItem(title: name, action: #selector(chooseOption(_:)), keyEquivalent: "")
            item.target = self
            item.state = on ? .on : .off
            item.tag = tag
            menu.addItem(item)
        }
        option(String(localized: "Contains"), query.mode == .contains, 1)
        option(String(localized: "Starts With"), query.mode == .startsWith, 2)
        option(String(localized: "Whole Word"), query.mode == .wholeWord, 3)
        menu.addItem(.separator())
        option(String(localized: "Ignore Case"), query.ignoresCase, 4)
        option(String(localized: "Regular Expression"), query.isRegularExpression, 5)
        menu.addItem(.separator())
        option(String(localized: "Search Rendered Text"), query.scope == .rendered, 6)
        option(String(localized: "Search Source"), query.scope == .source, 7)
        optionsButton.menu = menu
    }

    @objc private func chooseOption(_ sender: NSMenuItem) {
        switch sender.tag {
        case 1: query.mode = .contains
        case 2: query.mode = .startsWith
        case 3: query.mode = .wholeWord
        case 4: query.ignoresCase.toggle()
        case 5: query.isRegularExpression.toggle()
        case 6: query.scope = .rendered
        case 7: query.scope = .source
        default: break
        }
        // Replacing works on the source text, so Rendered turns Replace off.
        if query.scope == .rendered, replaceToggle.state == .on { replaceToggle.state = .off; replaceRow.isHidden = true }
        rebuildOptionsMenu()
        publish()
    }

    @objc private func toggleReplace(_ sender: NSButton) {
        replaceRow.isHidden = sender.state == .off
        if sender.state == .on, query.scope != .source {
            query.scope = .source
            rebuildOptionsMenu()
            publish()
        }
    }

    // MARK: Query

    @objc private func searchChanged(_ sender: NSSearchField) {
        query.text = sender.stringValue
        publish()
    }

    func controlTextDidChange(_ notification: Notification) {
        guard (notification.object as? NSSearchField) === searchField else { return }
        query.text = searchField.stringValue
        // Typing settles for a moment before searching.
        queryTask?.cancel()
        queryTask = Task { @MainActor [weak self] in
            try? await Task.sleep(for: .milliseconds(150))
            guard !Task.isCancelled else { return }
            self?.publish()
        }
    }

    func control(_ control: NSControl, textView: NSTextView, doCommandBy selector: Selector) -> Bool {
        if control === searchField, selector == #selector(NSResponder.cancelOperation(_:)), searchField.stringValue.isEmpty {
            onClose?()
            return true
        }
        return false
    }

    private func publish() {
        queryTask?.cancel()
        onQueryChange?(query)
    }

    // MARK: Results

    func show(_ results: [FolderFileMatches], error: String? = nil) {
        loadViewIfNeeded()
        files = results.map(FileItem.init)
        childCache = [:]
        outline.reloadData()
        outline.expandItem(nil, expandChildren: true)
        let matchCount = results.reduce(0) { $0 + $1.matches.count }
        if let error {
            status.stringValue = error
        } else if query.text.isEmpty {
            status.stringValue = ""
        } else if matchCount == 0 {
            status.stringValue = String(localized: "No results")
        } else {
            status.stringValue = String(localized: "\(matchCount) results in \(results.count) files")
        }
        replaceButton.isEnabled = matchCount > 0 && error == nil
        updateTestingState()
    }

    func showSearching() {
        status.stringValue = String(localized: "Searching…")
    }

    // MARK: Replace and the log

    @objc private func replace(_ sender: Any?) {
        onReplace?(query, replaceField.stringValue)
    }

    /// Adds an entry to the Replace in Folder log, with Revert when files were written.
    func addLogEntry(id: UUID, text: String, canRevert: Bool) {
        let label = NSTextField(wrappingLabelWithString: text)
        label.font = .systemFont(ofSize: NSFont.smallSystemFontSize)
        label.setAccessibilityIdentifier("FolderReplaceLog")
        let revert = NSButton(title: String(localized: "Revert"), target: self, action: #selector(revertEntry(_:)))
        revert.controlSize = .small
        revert.bezelStyle = .push
        revert.identifier = NSUserInterfaceItemIdentifier(id.uuidString)
        revert.setAccessibilityIdentifier("FolderReplaceRevert")
        revert.isHidden = !canRevert
        let row = NSStackView(views: [label, revert])
        row.spacing = 6
        logStack.insertArrangedSubview(row, at: 0)
        while logStack.arrangedSubviews.count > 3 { logStack.arrangedSubviews.last?.removeFromSuperview() }
        lastLog = text
        updateTestingState()
    }

    /// Marks an entry as reverted.
    func markReverted(id: UUID, text: String) {
        for row in logStack.arrangedSubviews.compactMap({ $0 as? NSStackView }) {
            guard let button = row.arrangedSubviews.last as? NSButton, button.identifier?.rawValue == id.uuidString else { continue }
            button.isHidden = true
            (row.arrangedSubviews.first as? NSTextField)?.stringValue = text
        }
        lastLog = text
        updateTestingState()
    }

    @objc private func revertEntry(_ sender: NSButton) {
        guard let raw = sender.identifier?.rawValue, let id = UUID(uuidString: raw) else { return }
        onRevert?(id)
    }

    // MARK: Outline

    private func children(of item: Any?) -> [Any] {
        guard let file = item as? FileItem else { return item == nil ? files : [] }
        if let cached = childCache[ObjectIdentifier(file)] { return cached }
        let visible = file.visible
        childCache[ObjectIdentifier(file)] = visible
        return visible
    }

    func outlineView(_ outlineView: NSOutlineView, numberOfChildrenOfItem item: Any?) -> Int { children(of: item).count }
    func outlineView(_ outlineView: NSOutlineView, child index: Int, ofItem item: Any?) -> Any { children(of: item)[index] }
    func outlineView(_ outlineView: NSOutlineView, isItemExpandable item: Any) -> Bool { item is FileItem }

    func outlineView(_ outlineView: NSOutlineView, viewFor tableColumn: NSTableColumn?, item: Any) -> NSView? {
        let cell = NSTableCellView()
        let label = NSTextField(labelWithString: "")
        label.translatesAutoresizingMaskIntoConstraints = false
        cell.addSubview(label)
        cell.textField = label
        NSLayoutConstraint.activate([
            label.leadingAnchor.constraint(equalTo: cell.leadingAnchor, constant: 2),
            label.trailingAnchor.constraint(equalTo: cell.trailingAnchor, constant: -2),
            label.topAnchor.constraint(equalTo: cell.topAnchor, constant: 2),
            label.bottomAnchor.constraint(equalTo: cell.bottomAnchor, constant: -2),
        ])
        switch item {
        case let file as FileItem:
            label.lineBreakMode = .byTruncatingMiddle
            label.attributedStringValue = NSAttributedString(string: file.result.path, attributes: [.font: NSFont.systemFont(ofSize: NSFont.systemFontSize, weight: .semibold)])
            cell.setAccessibilityLabel(String(localized: "\(file.result.path), \(file.result.matches.count) results"))
        case let match as MatchItem:
            label.lineBreakMode = .byTruncatingTail
            label.maximumNumberOfLines = 2
            label.cell?.wraps = true
            let text = NSMutableAttributedString(string: "\(match.match.line)  ", attributes: [
                .font: NSFont.monospacedDigitSystemFont(ofSize: NSFont.smallSystemFontSize, weight: .regular), .foregroundColor: NSColor.secondaryLabelColor])
            let context = NSMutableAttributedString(string: match.match.context, attributes: [.font: NSFont.systemFont(ofSize: NSFont.smallSystemFontSize + 1), .foregroundColor: NSColor.labelColor])
            if NSMaxRange(match.match.highlight) <= (match.match.context as NSString).length {
                context.addAttributes([.backgroundColor: NSColor.findHighlightColor.withAlphaComponent(0.55),
                                       .font: NSFont.systemFont(ofSize: NSFont.smallSystemFontSize + 1, weight: .semibold)], range: match.match.highlight)
            }
            text.append(context)
            label.attributedStringValue = text
            cell.setAccessibilityLabel(String(localized: "\(match.path), line \(match.match.line): \(match.match.context)"))
        case let more as MoreItem:
            label.stringValue = String(localized: "\(more.file.result.matches.count - 3) more")
            label.textColor = .linkColor
            cell.setAccessibilityLabel(label.stringValue)
        default:
            return nil
        }
        return cell
    }

    @objc private func clickedRow(_ sender: Any?) {
        let item = outline.item(atRow: outline.clickedRow)
        if let more = item as? MoreItem {
            more.file.showsAll = true
            childCache[ObjectIdentifier(more.file)] = nil
            outline.reloadItem(more.file, reloadChildren: true)
        } else if let match = item as? MatchItem {
            onSelectMatch?(match.path, match.match)
        }
    }

    // MARK: Testing hook

    private var lastLog: String?
    var testingExtra: String = "" { didSet { updateTestingState() } }
    private lazy var testingState: NSView = {
        let view = NSView(frame: NSRect(x: 0, y: 0, width: 1, height: 1))
        view.setAccessibilityElement(true)
        view.setAccessibilityRole(.staticText)
        view.setAccessibilityIdentifier("FolderState")
        self.view.addSubview(view)
        return view
    }()

    private func updateTestingState() {
        guard AppDelegate.isUITesting else { return }
        let total = files.reduce(0) { $0 + $1.result.matches.count }
        let paths = files.map(\.result.path).joined(separator: ",")
        let log = (lastLog ?? "-").replacingOccurrences(of: " ", with: "_")
        testingState.setAccessibilityValue("results=\(total) files=\(paths.isEmpty ? "-" : paths) log=\(log) \(testingExtra)")
    }
}
