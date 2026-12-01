import AppKit
import MarkdownRenderKit

/// The Search pane of a folder window (spec §19.1.2, §20.3): query with Match Case · Whole Word ·
/// Regular Expression, Rendered / Source, files to include and exclude, Replace with inline
/// previews, grouped results with hover actions, and the Replace in Folder log.
final class FolderSearchViewController: NSViewController, NSOutlineViewDataSource, NSOutlineViewDelegate, NSSearchFieldDelegate {
    /// Everything that shapes a search.
    struct Request: Equatable {
        var query: FolderQuery
        var include = ""
        var exclude = ""
        var replacement = ""
        var showsReplace = false
        var filter: PathFilter { PathFilter(include: include, exclude: exclude) }
        /// Replacement text to preview inline (Source scope with Replace shown).
        var previewTemplate: String? { showsReplace && query.scope == .source ? replacement : nil }
    }

    var onQueryChange: ((Request) -> Void)?
    var onSelectMatch: ((String, FolderMatch) -> Void)?
    var onOpenInNewWindow: ((String, FolderMatch) -> Void)?
    var onReplace: ((FolderQuery, String) -> Void)?
    var onReplaceOne: ((String, FolderMatch, String) -> Void)?
    var onRevert: ((UUID) -> Void)?
    var onClose: (() -> Void)?

    private(set) var request = Request(query: FolderQuery(text: ""))
    var query: FolderQuery { request.query }

    let searchField = NSSearchField()
    private var caseButton: NSButton!
    private var wordButton: NSButton!
    private var regexButton: NSButton!
    private let scope = NSSegmentedControl(labels: [String(localized: "Rendered"), String(localized: "Source")], trackingMode: .selectOne, target: nil, action: nil)
    private let filtersButton = NSButton()
    private let includeField = NSTextField()
    private let excludeField = NSTextField()
    private let filtersRow = NSStackView()
    private let replaceToggle = NSButton()
    private let replaceField = NSTextField()
    private let replaceButton = NSButton(title: String(localized: "Replace All…"), target: nil, action: nil)
    private lazy var replaceRow = NSStackView(views: [replaceField, replaceButton])
    private let status = NSTextField(labelWithString: "")
    private let logStack = NSStackView()
    private let outline = SearchResultsOutlineView()
    private var queryTask: Task<Void, Never>?

    // MARK: Results model

    final class FileItem {
        let path: String
        var items: [MatchItem]
        init(_ result: FolderFileMatches) {
            path = result.path
            items = result.matches.map { MatchItem(path: result.path, match: $0) }
        }
    }
    final class MatchItem {
        let path: String
        let match: FolderMatch
        init(path: String, match: FolderMatch) { self.path = path; self.match = match }
    }

    private var files: [FileItem] = []
    /// With replacement text: what each match becomes (by path, then source location).
    private var previews: [String: [Int: String]] = [:]

    override func loadView() {
        searchField.placeholderString = String(localized: "Search")
        searchField.sendsSearchStringImmediately = false
        searchField.delegate = self
        searchField.target = self
        searchField.action = #selector(searchChanged(_:))
        searchField.setAccessibilityIdentifier("FolderSearchField")
        searchField.setContentHuggingPriority(.defaultLow, for: .horizontal)

        func toggle(_ title: String, _ label: String, _ id: String) -> NSButton {
            let button = NSButton(title: title, target: self, action: #selector(optionChanged(_:)))
            button.setButtonType(.pushOnPushOff)
            button.bezelStyle = .accessoryBarAction
            button.font = .monospacedSystemFont(ofSize: NSFont.smallSystemFontSize, weight: .semibold)
            button.toolTip = label
            button.setAccessibilityLabel(label)
            button.setAccessibilityIdentifier(id)
            button.setContentHuggingPriority(.required, for: .horizontal)
            return button
        }
        caseButton = toggle("Aa", String(localized: "Match Case"), "FolderSearchMatchCase")
        wordButton = toggle("W", String(localized: "Whole Word"), "FolderSearchWholeWord")
        regexButton = toggle(".*", String(localized: "Regular Expression"), "FolderSearchRegex")

        scope.selectedSegment = 0
        scope.controlSize = .small
        scope.target = self
        scope.action = #selector(scopeChanged(_:))
        scope.setAccessibilityLabel(String(localized: "Search In"))
        scope.setAccessibilityIdentifier("FolderSearchScope")
        scope.setToolTip(String(localized: "What the reader sees: no markup, link text only"), forSegment: 0)
        scope.setToolTip(String(localized: "The Markdown source, front matter included"), forSegment: 1)

        filtersButton.image = NSImage(systemSymbolName: "line.3.horizontal.decrease.circle", accessibilityDescription: String(localized: "Files to Include or Exclude"))
        filtersButton.setButtonType(.pushOnPushOff)
        filtersButton.bezelStyle = .accessoryBarAction
        filtersButton.toolTip = String(localized: "Files to include or exclude")
        filtersButton.target = self
        filtersButton.action = #selector(toggleFilters(_:))
        filtersButton.setAccessibilityIdentifier("FolderSearchFilters")

        let closeButton = NSButton(image: NSImage(systemSymbolName: "xmark.circle", accessibilityDescription: String(localized: "Close Search")) ?? NSImage(), target: self, action: #selector(closeSearch(_:)))
        closeButton.bezelStyle = .accessoryBarAction
        closeButton.toolTip = String(localized: "Close Search (Esc)")
        closeButton.setAccessibilityIdentifier("FolderSearchClose")

        for (field, placeholder, id) in [(includeField, String(localized: "Files to include (docs/**, *.md)"), "FolderSearchInclude"),
                                         (excludeField, String(localized: "Files to exclude (drafts/, *.draft.md)"), "FolderSearchExclude")] {
            field.placeholderString = placeholder
            field.controlSize = .small
            field.font = .systemFont(ofSize: NSFont.smallSystemFontSize)
            field.delegate = self
            field.setAccessibilityIdentifier(id)
        }
        filtersRow.orientation = .vertical
        filtersRow.alignment = .leading
        filtersRow.spacing = 4
        filtersRow.addArrangedSubview(includeField)
        filtersRow.addArrangedSubview(excludeField)
        filtersRow.isHidden = true

        replaceToggle.bezelStyle = .disclosure
        replaceToggle.setButtonType(.onOff)
        replaceToggle.title = ""
        replaceToggle.target = self
        replaceToggle.action = #selector(toggleReplace(_:))
        replaceToggle.toolTip = String(localized: "Show Replace")
        replaceToggle.setAccessibilityLabel(String(localized: "Show Replace"))
        replaceToggle.setAccessibilityIdentifier("FolderReplaceToggle")
        replaceField.placeholderString = String(localized: "Replace")
        replaceField.delegate = self
        replaceField.setAccessibilityIdentifier("FolderReplaceField")
        replaceField.setContentHuggingPriority(.defaultLow, for: .horizontal)
        replaceButton.bezelStyle = .accessoryBarAction
        replaceButton.target = self
        replaceButton.action = #selector(replace(_:))
        replaceButton.toolTip = String(localized: "Preview and replace every match")
        replaceButton.setAccessibilityIdentifier("FolderReplaceButton")
        replaceButton.setContentHuggingPriority(.required, for: .horizontal)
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
        outline.onOpen = { [weak self] newWindow in self?.openSelected(newWindow: newWindow) }
        outline.onDismiss = { [weak self] in self?.dismissSelected() }
        outline.setAccessibilityLabel(String(localized: "Search Results"))
        outline.setAccessibilityIdentifier("FolderSearchResults")
        let menu = NSMenu()
        menu.addItem(withTitle: String(localized: "Open"), action: #selector(openFromMenu(_:)), keyEquivalent: "")
        menu.addItem(withTitle: String(localized: "Open in New Window"), action: #selector(openNewWindowFromMenu(_:)), keyEquivalent: "")
        menu.addItem(.separator())
        menu.addItem(withTitle: String(localized: "Replace This Match"), action: #selector(replaceFromMenu(_:)), keyEquivalent: "")
        menu.addItem(withTitle: String(localized: "Dismiss"), action: #selector(dismissFromMenu(_:)), keyEquivalent: "")
        for item in menu.items { item.target = self }
        outline.menu = menu
        let scroll = NSScrollView()
        scroll.documentView = outline
        scroll.hasVerticalScroller = true
        scroll.drawsBackground = false
        scroll.autohidesScrollers = true

        let fieldRow = NSStackView(views: [replaceToggle, searchField, caseButton, wordButton, regexButton])
        fieldRow.spacing = 3
        let scopeRow = NSStackView(views: [scope, NSView(), filtersButton, closeButton])
        scopeRow.spacing = 4
        let indent = NSView()
        indent.widthAnchor.constraint(equalToConstant: 13).isActive = true
        replaceRow.insertArrangedSubview(indent, at: 0)
        let controls = NSStackView(views: [fieldRow, replaceRow, scopeRow, filtersRow, status, logStack])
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
            controls.leadingAnchor.constraint(equalTo: root.leadingAnchor, constant: 8),
            controls.trailingAnchor.constraint(equalTo: root.trailingAnchor, constant: -8),
            fieldRow.widthAnchor.constraint(equalTo: controls.widthAnchor),
            scopeRow.widthAnchor.constraint(equalTo: controls.widthAnchor),
            filtersRow.widthAnchor.constraint(equalTo: controls.widthAnchor),
            includeField.widthAnchor.constraint(equalTo: filtersRow.widthAnchor),
            excludeField.widthAnchor.constraint(equalTo: filtersRow.widthAnchor),
            replaceRow.widthAnchor.constraint(equalTo: controls.widthAnchor),
            status.widthAnchor.constraint(equalTo: controls.widthAnchor),
            scroll.topAnchor.constraint(equalTo: controls.bottomAnchor, constant: 6),
            scroll.leadingAnchor.constraint(equalTo: root.leadingAnchor),
            scroll.trailingAnchor.constraint(equalTo: root.trailingAnchor),
            scroll.bottomAnchor.constraint(equalTo: root.bottomAnchor),
        ])
        view = root
    }

    func focus() {
        loadViewIfNeeded()
        view.window?.makeFirstResponder(searchField)
    }

    /// Open Quickly's "Show all in Search": searches for this text.
    func search(for text: String) {
        loadViewIfNeeded()
        searchField.stringValue = text
        request.query.text = text
        publish()
    }

    // MARK: Changing the request

    private func publish(debounced: Bool = false) {
        queryTask?.cancel()
        guard debounced else { onQueryChange?(request); return }
        queryTask = Task { @MainActor [weak self] in
            try? await Task.sleep(for: .milliseconds(150))
            guard !Task.isCancelled, let self else { return }
            onQueryChange?(request)
        }
    }

    @objc private func searchChanged(_ sender: NSSearchField) {
        request.query.text = sender.stringValue
        publish()
    }

    func controlTextDidChange(_ notification: Notification) {
        switch notification.object as? NSTextField {
        case searchField: request.query.text = searchField.stringValue
        case includeField: request.include = includeField.stringValue
        case excludeField: request.exclude = excludeField.stringValue
        case replaceField: request.replacement = replaceField.stringValue
        default: return
        }
        publish(debounced: true)
    }

    func control(_ control: NSControl, textView: NSTextView, doCommandBy selector: Selector) -> Bool {
        switch selector {
        case #selector(NSResponder.cancelOperation(_:)) where control === searchField && searchField.stringValue.isEmpty:
            onClose?()
            return true
        case #selector(NSResponder.moveDown(_:)) where control === searchField:
            // ↓ from the field moves into the results.
            view.window?.makeFirstResponder(outline)
            if outline.selectedRow < 0, outline.numberOfRows > 1 { outline.selectRowIndexes([1], byExtendingSelection: false) }
            return true
        case #selector(NSResponder.insertNewline(_:)) where control === replaceField:
            replace(nil)
            return true
        default:
            return false
        }
    }

    @objc private func optionChanged(_ sender: NSButton) {
        request.query.ignoresCase = caseButton.state == .off
        request.query.mode = wordButton.state == .on ? .wholeWord : .contains
        request.query.isRegularExpression = regexButton.state == .on
        publish()
    }

    @objc private func scopeChanged(_ sender: NSSegmentedControl) {
        request.query.scope = sender.selectedSegment == 1 ? .source : .rendered
        // Replacing works on the source, so Rendered closes Replace.
        if request.query.scope == .rendered, request.showsReplace {
            request.showsReplace = false
            replaceToggle.state = .off
            replaceRow.isHidden = true
        }
        publish()
    }

    @objc private func toggleFilters(_ sender: NSButton) {
        filtersRow.isHidden = sender.state == .off
        if sender.state == .on { view.window?.makeFirstResponder(includeField) }
    }

    @objc private func toggleReplace(_ sender: NSButton) {
        request.showsReplace = sender.state == .on
        replaceRow.isHidden = !request.showsReplace
        if request.showsReplace, request.query.scope != .source {
            request.query.scope = .source
            scope.selectedSegment = 1
        }
        if request.showsReplace { view.window?.makeFirstResponder(replaceField) }
        publish()
    }

    @objc private func closeSearch(_ sender: Any?) { onClose?() }

    // MARK: Results

    func show(_ results: [FolderFileMatches], error: String? = nil, previews: [String: [Int: String]] = [:]) {
        loadViewIfNeeded()
        files = results.map(FileItem.init)
        self.previews = previews
        outline.reloadData()
        outline.expandItem(nil, expandChildren: true)
        updateStatus(error: error)
    }

    private func updateStatus(error: String? = nil) {
        let matchCount = files.reduce(0) { $0 + $1.items.count }
        if let error {
            status.stringValue = error
            status.textColor = .systemRed
        } else {
            status.textColor = .secondaryLabelColor
            status.stringValue = request.query.text.isEmpty ? ""
                : matchCount == 0 ? String(localized: "No results")
                : String(AttributedString(localized: "^[\(matchCount) result](inflect: true) in ^[\(files.count) file](inflect: true)").characters)
        }
        status.setAccessibilityValue(status.stringValue)
        replaceButton.isEnabled = matchCount > 0 && error == nil
        updateTestingState()
    }

    func showSearching() {
        status.textColor = .secondaryLabelColor
        status.stringValue = String(localized: "Searching…")
    }

    // MARK: Replace and the log

    @objc private func replace(_ sender: Any?) {
        guard request.query.scope == .source, !files.isEmpty else { NSSound.beep(); return }
        onReplace?(request.query, request.replacement)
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

    // MARK: Opening, replacing one, dismissing

    private var selectedMatch: MatchItem? { outline.item(atRow: outline.selectedRow) as? MatchItem }
    private var menuMatch: MatchItem? { outline.item(atRow: outline.clickedRow >= 0 ? outline.clickedRow : outline.selectedRow) as? MatchItem }

    @objc private func clickedRow(_ sender: Any?) {
        guard let match = outline.item(atRow: outline.clickedRow) as? MatchItem else { return }
        onSelectMatch?(match.path, match.match)
    }

    private func openSelected(newWindow: Bool) {
        if let file = outline.item(atRow: outline.selectedRow) as? FileItem {
            // ↩ on a file group opens or closes it.
            if outline.isItemExpanded(file) { outline.collapseItem(file) } else { outline.expandItem(file) }
            return
        }
        guard let match = selectedMatch else { return }
        if newWindow { onOpenInNewWindow?(match.path, match.match) } else { onSelectMatch?(match.path, match.match) }
    }

    @objc private func openFromMenu(_ sender: Any?) { if let match = menuMatch { onSelectMatch?(match.path, match.match) } }
    @objc private func openNewWindowFromMenu(_ sender: Any?) { if let match = menuMatch { onOpenInNewWindow?(match.path, match.match) } }
    @objc private func replaceFromMenu(_ sender: Any?) { if let match = menuMatch { replaceOne(match) } }
    @objc private func dismissFromMenu(_ sender: Any?) { if let match = menuMatch { dismiss(match) } }

    func validateMenuItem(_ item: NSMenuItem) -> Bool {
        if item.action == #selector(replaceFromMenu(_:)) { return request.previewTemplate != nil && menuMatch != nil }
        return menuMatch != nil
    }

    fileprivate func replaceOne(_ item: MatchItem) {
        guard let template = request.previewTemplate else { NSSound.beep(); return }
        onReplaceOne?(item.path, item.match, template)
    }

    private func dismissSelected() {
        guard let match = selectedMatch else { NSSound.beep(); return }
        let row = outline.selectedRow
        dismiss(match)
        let next = min(row, outline.numberOfRows - 1)
        if next >= 0 { outline.selectRowIndexes([next], byExtendingSelection: false) }
    }

    /// Removes a match from the list (nothing changes in the file).
    fileprivate func dismiss(_ item: MatchItem) {
        guard let file = files.first(where: { $0.items.contains { $0 === item } }) else { return }
        file.items.removeAll { $0 === item }
        if file.items.isEmpty { files.removeAll { $0 === file } }
        outline.reloadData()
        outline.expandItem(nil, expandChildren: true)
        updateStatus()
    }

    // MARK: Outline

    func outlineView(_ outlineView: NSOutlineView, numberOfChildrenOfItem item: Any?) -> Int {
        if let file = item as? FileItem { return file.items.count }
        return item == nil ? files.count : 0
    }

    func outlineView(_ outlineView: NSOutlineView, child index: Int, ofItem item: Any?) -> Any {
        if let file = item as? FileItem { return file.items[index] }
        return files[index]
    }

    func outlineView(_ outlineView: NSOutlineView, isItemExpandable item: Any) -> Bool { item is FileItem }

    func outlineView(_ outlineView: NSOutlineView, viewFor tableColumn: NSTableColumn?, item: Any) -> NSView? {
        if let file = item as? FileItem {
            let cell = NSTableCellView()
            let name = NSTextField(labelWithString: (file.path as NSString).lastPathComponent)
            name.font = .systemFont(ofSize: NSFont.systemFontSize, weight: .semibold)
            name.lineBreakMode = .byTruncatingMiddle
            let folder = NSTextField(labelWithString: (file.path as NSString).deletingLastPathComponent)
            folder.font = .systemFont(ofSize: NSFont.smallSystemFontSize)
            folder.textColor = .secondaryLabelColor
            folder.lineBreakMode = .byTruncatingHead
            folder.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
            let badge = NSTextField(labelWithString: "\(file.items.count)")
            badge.font = .monospacedDigitSystemFont(ofSize: NSFont.smallSystemFontSize, weight: .medium)
            badge.textColor = .secondaryLabelColor
            badge.setContentHuggingPriority(.required, for: .horizontal)
            badge.setContentCompressionResistancePriority(.required, for: .horizontal)
            let stack = NSStackView(views: [name, folder, NSView(), badge])
            stack.spacing = 6
            stack.translatesAutoresizingMaskIntoConstraints = false
            cell.addSubview(stack)
            NSLayoutConstraint.activate([
                stack.leadingAnchor.constraint(equalTo: cell.leadingAnchor, constant: 2),
                stack.trailingAnchor.constraint(equalTo: cell.trailingAnchor, constant: -6),
                stack.topAnchor.constraint(equalTo: cell.topAnchor, constant: 2),
                stack.bottomAnchor.constraint(equalTo: cell.bottomAnchor, constant: -2),
            ])
            cell.textField = name
            cell.setAccessibilityLabel(String(localized: "\(file.path), \(file.items.count) results"))
            return cell
        }
        guard let item = item as? MatchItem else { return nil }
        let after = item.match.sourceRange.flatMap { previews[item.path]?[$0.location] }
        let cell = MatchCell(item: item, replacement: after, owner: self)
        var label = String(localized: "\(item.path), line \(item.match.line): \(item.match.context)")
        if let after { label += " " + String(localized: "becomes \(after)") }
        cell.setAccessibilityLabel(label)
        return cell
    }

    // MARK: Testing hook

    private var lastLog: String?
    /// UI testing: extra state by key (each writer owns its key, so one never hides another).
    var testingExtras: [String: String] = [:] { didSet { updateTestingState() } }
    private var testingExtra: String { testingExtras.sorted { $0.key < $1.key }.map(\.value).joined(separator: " ") }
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
        let total = files.reduce(0) { $0 + $1.items.count }
        let paths = files.map(\.path).joined(separator: ",")
        let log = (lastLog ?? "-").replacingOccurrences(of: " ", with: "_")
        let previewCount = previews.values.reduce(0) { $0 + $1.count }
        testingState.setAccessibilityValue("results=\(total) files=\(paths.isEmpty ? "-" : paths) previews=\(previewCount) log=\(log) \(testingExtra)")
    }
}

/// A match: line number and the line with the match highlighted (or, with a replacement, the old
/// text struck through and the new text beside it), plus hover buttons for Replace and Dismiss.
private final class MatchCell: NSTableCellView {
    private let actions = NSStackView()
    private weak var owner: FolderSearchViewController?
    private let item: FolderSearchViewController.MatchItem

    init(item: FolderSearchViewController.MatchItem, replacement: String?, owner: FolderSearchViewController) {
        self.item = item
        self.owner = owner
        super.init(frame: .zero)
        let label = NSTextField(labelWithString: "")
        label.lineBreakMode = .byTruncatingTail
        label.maximumNumberOfLines = 2
        label.cell?.wraps = true
        label.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        let body = NSFont.systemFont(ofSize: NSFont.smallSystemFontSize + 1)
        let strong = NSFont.systemFont(ofSize: NSFont.smallSystemFontSize + 1, weight: .semibold)
        let text = NSMutableAttributedString(string: "\(item.match.line)  ", attributes: [
            .font: NSFont.monospacedDigitSystemFont(ofSize: NSFont.smallSystemFontSize, weight: .regular), .foregroundColor: NSColor.secondaryLabelColor])
        let context = item.match.context as NSString
        let highlight = item.match.highlight
        if NSMaxRange(highlight) <= context.length {
            let plain: [NSAttributedString.Key: Any] = [.font: body, .foregroundColor: NSColor.labelColor]
            text.append(NSAttributedString(string: context.substring(to: highlight.location), attributes: plain))
            if let replacement {
                text.append(NSAttributedString(string: context.substring(with: highlight), attributes: [
                    .font: body, .foregroundColor: NSColor.secondaryLabelColor,
                    .strikethroughStyle: NSUnderlineStyle.single.rawValue,
                    .backgroundColor: NSColor.systemRed.withAlphaComponent(0.15)]))
                text.append(NSAttributedString(string: replacement, attributes: [
                    .font: strong, .foregroundColor: NSColor.labelColor,
                    .backgroundColor: NSColor.systemGreen.withAlphaComponent(0.2)]))
            } else {
                text.append(NSAttributedString(string: context.substring(with: highlight), attributes: [
                    .font: strong, .foregroundColor: NSColor.labelColor,
                    .backgroundColor: NSColor.findHighlightColor.withAlphaComponent(0.55)]))
            }
            text.append(NSAttributedString(string: context.substring(from: NSMaxRange(highlight)), attributes: plain))
        } else {
            text.append(NSAttributedString(string: item.match.context, attributes: [.font: body]))
        }
        label.attributedStringValue = text

        func action(_ symbol: String, _ name: String, _ selector: Selector, _ id: String) -> NSButton {
            let button = NSButton(image: NSImage(systemSymbolName: symbol, accessibilityDescription: name) ?? NSImage(), target: self, action: selector)
            button.isBordered = false
            button.toolTip = name
            button.setAccessibilityIdentifier(id)
            button.setContentHuggingPriority(.required, for: .horizontal)
            return button
        }
        if replacement != nil {
            actions.addArrangedSubview(action("arrow.2.squarepath", String(localized: "Replace This Match"), #selector(replaceThis(_:)), "SearchReplaceOne"))
        }
        actions.addArrangedSubview(action("xmark", String(localized: "Dismiss (⌘⌫)"), #selector(dismissThis(_:)), "SearchDismiss"))
        actions.spacing = 4
        actions.isHidden = !AppDelegate.isUITesting // shown on hover (always present for UI tests)
        let stack = NSStackView(views: [label, actions])
        stack.spacing = 6
        stack.alignment = .centerY
        stack.translatesAutoresizingMaskIntoConstraints = false
        addSubview(stack)
        NSLayoutConstraint.activate([
            stack.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 2),
            stack.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -6),
            stack.topAnchor.constraint(equalTo: topAnchor, constant: 2),
            stack.bottomAnchor.constraint(equalTo: bottomAnchor, constant: -2),
        ])
        textField = label
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("init(coder:) is not supported") }

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        for area in trackingAreas { removeTrackingArea(area) }
        addTrackingArea(NSTrackingArea(rect: .zero, options: [.mouseEnteredAndExited, .activeInKeyWindow, .inVisibleRect], owner: self))
    }

    override func mouseEntered(with event: NSEvent) { actions.isHidden = false }
    override func mouseExited(with event: NSEvent) { if !AppDelegate.isUITesting { actions.isHidden = true } }

    @objc private func replaceThis(_ sender: Any?) { owner?.replaceOne(item) }
    @objc private func dismissThis(_ sender: Any?) { owner?.dismiss(item) }
}

/// Results keys: ↩ opens, ⌥↩ opens in a new window, ⌘⌫ dismisses.
final class SearchResultsOutlineView: NSOutlineView {
    var onOpen: ((Bool) -> Void)?
    var onDismiss: (() -> Void)?

    override func keyDown(with event: NSEvent) {
        let flags = event.modifierFlags.intersection(.deviceIndependentFlagsMask)
        switch event.keyCode {
        case 36, 76: onOpen?(flags.contains(.option))
        case 51 where flags.contains(.command): onDismiss?()
        default: super.keyDown(with: event)
        }
    }
}
