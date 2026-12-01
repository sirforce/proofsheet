import AppKit
import MarkdownRenderKit

/// Compare (spec §18.5, §19.15): two versions side by side, one row per line with changes
/// highlighted, or rendered with changed blocks tinted and linked scrolling. Used to resolve an
/// external change (Keep My Version / Use Other Version) and for File ▸ Compare With… (the last
/// commit, saved Versions, any other file).
@MainActor
final class CompareWindowController: NSWindowController, NSTableViewDataSource, NSTableViewDelegate {
    /// Something to compare the current text with.
    struct Choice {
        var title: String
        /// Why it isn't available (shown greyed out with this tooltip), or nil.
        var unavailableReason: String?
        /// The column title and text (Other File… returns the chosen file's name).
        var load: @MainActor () throws -> (title: String, text: String)
    }

    private var mine: [String]
    private var theirs: [String]
    private var mineText: String
    private var theirsText: String
    private var rows: [LineDiff.Row]
    private let table = NSTableView()
    private let summary = NSTextField(labelWithString: "")
    private let mode = NSSegmentedControl(labels: [String(localized: "Source"), String(localized: "Rendered")], trackingMode: .selectOne, target: nil, action: nil)
    private let choicesButton = NSPopUpButton(frame: .zero, pullsDown: false)
    private let content = NSView()
    private let scroll = NSScrollView()
    private var renderedView: NSSplitView?
    private var leftRenderer: WebRenderer?
    private var rightRenderer: WebRenderer?
    private var leftTitle: String
    private var rightTitle: String
    private let documentURL: URL?
    private let choices: [Choice]
    private let resolves: Bool
    private var choiceIndex = 0
    var onKeepMine: (() -> Void)?
    var onUseOther: (() -> Void)?

    /// Resolving an external change: your unsaved text and the version on disk.
    convenience init(fileName: String, mine: String, theirs: String) {
        self.init(fileName: fileName, left: (String(localized: "Your Version (unsaved)"), mine),
                  right: (String(localized: "Version on Disk"), theirs), documentURL: nil, choices: [], resolves: true)
    }

    init(fileName: String, left: (title: String, text: String), right: (title: String, text: String), documentURL: URL?,
         choices: [Choice], resolves: Bool) {
        mineText = left.text
        theirsText = right.text
        mine = LineDiff.lines(left.text)
        theirs = LineDiff.lines(right.text)
        rows = LineDiff.rows(mine, theirs)
        leftTitle = left.title
        rightTitle = right.title
        self.documentURL = documentURL
        self.choices = choices
        self.resolves = resolves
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

    isolated deinit {
        leftRenderer?.tearDown()
        rightRenderer?.tearDown()
    }

    private enum Column {
        static let leftNumber = NSUserInterfaceItemIdentifier("leftNumber")
        static let left = NSUserInterfaceItemIdentifier("left")
        static let rightNumber = NSUserInterfaceItemIdentifier("rightNumber")
        static let right = NSUserInterfaceItemIdentifier("right")
    }

    private func buildContent() {
        for (id, width) in [(Column.leftNumber, 44.0), (Column.left, 480), (Column.rightNumber, 44), (Column.right, 480)] {
            let column = NSTableColumn(identifier: id)
            column.width = width
            if id == Column.leftNumber || id == Column.rightNumber { column.minWidth = 36; column.maxWidth = 70 }
            table.addTableColumn(column)
        }
        updateColumnTitles()
        table.dataSource = self
        table.delegate = self
        table.rowHeight = 18
        table.intercellSpacing = NSSize(width: 0, height: 0)
        table.usesAlternatingRowBackgroundColors = false
        table.gridStyleMask = []
        table.style = .plain
        table.allowsColumnReordering = false
        table.setAccessibilityIdentifier("CompareTable")
        scroll.documentView = table
        scroll.hasVerticalScroller = true
        scroll.hasHorizontalScroller = true

        // Top: what to compare with (Compare With…) and Source | Rendered.
        mode.selectedSegment = 0
        mode.target = self
        mode.action = #selector(modeChanged(_:))
        mode.setAccessibilityLabel(String(localized: "Show"))
        mode.setAccessibilityIdentifier("CompareMode")
        var top: [NSView] = []
        if !choices.isEmpty {
            let label = NSTextField(labelWithString: String(localized: "Compare with:"))
            choicesButton.removeAllItems()
            for (index, choice) in choices.enumerated() {
                let item = NSMenuItem(title: choice.title, action: nil, keyEquivalent: "")
                item.tag = index
                item.isEnabled = choice.unavailableReason == nil
                item.toolTip = choice.unavailableReason
                choicesButton.menu?.addItem(item)
            }
            choicesButton.menu?.autoenablesItems = false
            if let first = choices.firstIndex(where: { $0.title == rightTitle }) { choicesButton.selectItem(at: first); choiceIndex = first }
            choicesButton.target = self
            choicesButton.action = #selector(choiceChanged(_:))
            choicesButton.setAccessibilityIdentifier("CompareWith")
            top = [label, choicesButton]
        }
        let topBar = NSStackView(views: top + [NSView(), mode])
        topBar.orientation = .horizontal
        topBar.edgeInsets = NSEdgeInsets(top: 8, left: 16, bottom: 8, right: 16)

        summary.textColor = .secondaryLabelColor
        summary.setAccessibilityIdentifier("CompareSummary")
        var bottom: [NSView] = [summary, NSView()]
        if resolves {
            let other = NSButton(title: String(localized: "Use Other Version"), target: self, action: #selector(useOther(_:)))
            let keep = NSButton(title: String(localized: "Keep My Version"), target: self, action: #selector(keepMine(_:)))
            keep.keyEquivalent = "\r"
            bottom += [other, keep]
        }
        let bar = NSStackView(views: bottom)
        bar.orientation = .horizontal
        bar.edgeInsets = NSEdgeInsets(top: 10, left: 16, bottom: 12, right: 16)

        let root = NSView()
        for view in [topBar, content, bar] as [NSView] { view.translatesAutoresizingMaskIntoConstraints = false; root.addSubview(view) }
        NSLayoutConstraint.activate([
            topBar.topAnchor.constraint(equalTo: root.topAnchor),
            topBar.leadingAnchor.constraint(equalTo: root.leadingAnchor),
            topBar.trailingAnchor.constraint(equalTo: root.trailingAnchor),
            content.topAnchor.constraint(equalTo: topBar.bottomAnchor),
            content.leadingAnchor.constraint(equalTo: root.leadingAnchor),
            content.trailingAnchor.constraint(equalTo: root.trailingAnchor),
            content.bottomAnchor.constraint(equalTo: bar.topAnchor),
            bar.leadingAnchor.constraint(equalTo: root.leadingAnchor),
            bar.trailingAnchor.constraint(equalTo: root.trailingAnchor),
            bar.bottomAnchor.constraint(equalTo: root.bottomAnchor),
        ])
        if AppDelegate.isUITesting { root.addSubview(testingState) }
        window?.contentView = root
        show(scroll)
        updateSummary()
        // Start at the first difference.
        if let first = rows.firstIndex(where: { $0.kind != .same }) { table.scrollRowToVisible(max(0, first - 3)) }
    }

    private func show(_ view: NSView) {
        content.subviews.forEach { $0.removeFromSuperview() }
        view.translatesAutoresizingMaskIntoConstraints = false
        content.addSubview(view)
        NSLayoutConstraint.activate([
            view.topAnchor.constraint(equalTo: content.topAnchor),
            view.leadingAnchor.constraint(equalTo: content.leadingAnchor),
            view.trailingAnchor.constraint(equalTo: content.trailingAnchor),
            view.bottomAnchor.constraint(equalTo: content.bottomAnchor),
        ])
    }

    private func updateColumnTitles() {
        table.tableColumn(withIdentifier: Column.left)?.title = leftTitle
        table.tableColumn(withIdentifier: Column.right)?.title = rightTitle
    }

    private func updateSummary() {
        let changes = rows.filter { $0.kind != .same }
        summary.stringValue = changes.isEmpty
            ? String(localized: "The versions are identical.")
            : String(localized: "\(changes.filter { $0.kind == .changed }.count) changed, \(changes.filter { $0.kind == .added }.count) only in \(rightTitle), \(changes.filter { $0.kind == .removed }.count) only in \(leftTitle)")
        summary.setAccessibilityValue(summary.stringValue)
    }

    // MARK: Compare With…

    @objc private func choiceChanged(_ sender: NSPopUpButton) {
        let choice = choices[sender.selectedTag()]
        do {
            let loaded = try choice.load()
            setRight(title: loaded.title, text: loaded.text)
            choiceIndex = sender.indexOfSelectedItem
        } catch {
            if !(error is CancellationError) { NSSound.beep() }
            sender.selectItem(at: choiceIndex)
        }
    }

    func setRight(title: String, text: String) {
        rightTitle = title
        theirsText = text
        theirs = LineDiff.lines(text)
        rows = LineDiff.rows(mine, theirs)
        updateColumnTitles()
        table.reloadData()
        updateSummary()
        if mode.selectedSegment == 1 { Task { await loadRendered() } }
    }

    // MARK: Rendered comparison (spec §19.15)

    @objc private func modeChanged(_ sender: NSSegmentedControl) {
        if sender.selectedSegment == 0 {
            show(scroll)
        } else {
            showRendered()
        }
    }

    private func showRendered() {
        if renderedView == nil {
            let split = NSSplitView()
            split.isVertical = true
            split.dividerStyle = .thin
            let roots = documentURL.map { [$0.deletingLastPathComponent()] } ?? []
            let settings = ProofsheetSettings.load()
            let left = WebRenderer(configuration: .init(allowRemoteImages: settings.loadRemoteImagesInViewer, readableRoots: roots))
            let right = WebRenderer(configuration: .init(allowRemoteImages: settings.loadRemoteImagesInViewer, readableRoots: roots))
            left.webView.setAccessibilityIdentifier("CompareRenderedLeft")
            right.webView.setAccessibilityIdentifier("CompareRenderedRight")
            split.addArrangedSubview(left.webView)
            split.addArrangedSubview(right.webView)
            // Linked scrolling: a user scroll on one side brings the matching line to the top of the other.
            left.onSourceLine = { [weak self] line in self?.follow(line, from: .left) }
            right.onSourceLine = { [weak self] line in self?.follow(line, from: .right) }
            leftRenderer = left
            rightRenderer = right
            renderedView = split
        }
        if let renderedView {
            show(renderedView)
            // Halves once it has a width (set before layout, the divider went to 0 and hid one side).
            renderedView.superview?.layoutSubtreeIfNeeded()
            renderedView.setPosition(renderedView.bounds.width / 2, ofDividerAt: 0)
            DispatchQueue.main.async { [weak renderedView] in
                guard let renderedView, let first = renderedView.arrangedSubviews.first, first.frame.width < 40 else { return }
                renderedView.setPosition(renderedView.bounds.width / 2, ofDividerAt: 0)
            }
        }
        Task { await loadRendered() }
    }

    private func follow(_ line: Double, from side: BlockDiff.Side) {
        let target = BlockDiff.matchingLine(line, rows: rows, from: side)
        let other = side == .left ? rightRenderer : leftRenderer
        Task { await other?.scrollToSourceLine(target) }
    }

    private lazy var testingState: NSView = {
        let view = NSView(frame: NSRect(x: 0, y: 0, width: 1, height: 1))
        view.setAccessibilityElement(true)
        view.setAccessibilityRole(.staticText)
        view.setAccessibilityIdentifier("CompareState")
        return view
    }()

    /// UI testing: blocks tinted on each side ("left/right").
    private(set) var lastTints = ""

    private func loadRendered() async {
        guard let leftRenderer, let rightRenderer else { return }
        let renderer = MarkdownRenderer(options: .init(profile: .fileView))
        let leftDocument = renderer.render(mineText), rightDocument = renderer.render(theirsText)
        leftRenderer.load(page: PageTemplate.page(for: leftDocument, title: leftTitle), documentURL: documentURL)
        rightRenderer.load(page: PageTemplate.page(for: rightDocument, title: rightTitle), documentURL: documentURL)
        async let leftDone = leftRenderer.waitForRenderComplete(timeout: .seconds(20))
        async let rightDone = rightRenderer.waitForRenderComplete(timeout: .seconds(20))
        _ = await (leftDone, rightDone)
        _ = await leftRenderer.setSourceMap(leftDocument.blockLines, lineCount: mine.count)
        _ = await rightRenderer.setSourceMap(rightDocument.blockLines, lineCount: theirs.count)
        let leftTints = BlockDiff.tints(rows: rows, blockLines: leftDocument.blockLines, lines: mine, side: .left).mapValues(\.rawValue)
        let rightTints = BlockDiff.tints(rows: rows, blockLines: rightDocument.blockLines, lines: theirs, side: .right).mapValues(\.rawValue)
        let leftCount = await leftRenderer.tintBlocks(leftTints)
        let rightCount = await rightRenderer.tintBlocks(rightTints)
        lastTints = "\(leftCount)/\(rightCount)"
        testingState.setAccessibilityValue("tints=\(lastTints)")
    }

    // MARK: Table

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
