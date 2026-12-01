import AppKit
import MarkdownRenderKit

/// Replace in Folder preview (spec §19.1.2): every change, before and after, with a checkbox.
/// Nothing is written until Replace is clicked.
final class ReplacePreviewController: NSWindowController, NSOutlineViewDataSource, NSOutlineViewDelegate {
    final class FileItem {
        let path: String
        let changes: [FolderReplacement]
        /// Stable row objects (an outline needs the same object for the same row).
        let items: [Change]
        init(path: String, changes: [FolderReplacement]) {
            self.path = path
            self.changes = changes
            items = changes.map(Change.init)
        }
    }

    private let files: [FileItem]
    private var chosen: Set<String>
    private let outline = NSOutlineView()
    private let summary = NSTextField(labelWithString: "")
    /// A sheet shows no window title: the title and what the changes are for, above the list.
    private let heading = NSTextField(labelWithString: "")
    private let explanation = NSTextField(wrappingLabelWithString: "")
    private let replaceButton = NSButton(title: String(localized: "Replace"), target: nil, action: nil)
    private var cancelTitle = String(localized: "Cancel")
    private var completion: (([FolderReplacement]) -> Void)?

    init(plan: [String: [FolderReplacement]], order: [String], title: String = String(localized: "Replace in Folder"),
         message: String? = nil, confirm: String = String(localized: "Replace"), cancel: String = String(localized: "Cancel")) {
        heading.stringValue = title
        explanation.stringValue = message ?? ""
        explanation.isHidden = message == nil
        replaceButton.title = confirm
        cancelTitle = cancel
        files = order.compactMap { path in plan[path].map { FileItem(path: path, changes: $0) } }
        chosen = Set(files.flatMap { $0.changes.map(\.id) })
        let panel = NSPanel(contentRect: NSRect(x: 0, y: 0, width: 620, height: 460), styleMask: [.titled, .resizable], backing: .buffered, defer: true)
        panel.title = title
        panel.isReleasedWhenClosed = false
        super.init(window: panel)
        build()
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("init(coder:) is not supported") }

    /// Shows the sheet; `completion` gets the chosen changes (empty when cancelled).
    func begin(for window: NSWindow, completion: @escaping ([FolderReplacement]) -> Void) {
        self.completion = completion
        window.beginSheet(self.window!)
    }

    private func build() {
        guard let content = window?.contentView else { return }
        let column = NSTableColumn(identifier: .init("change"))
        outline.addTableColumn(column)
        outline.outlineTableColumn = column
        outline.headerView = nil
        outline.usesAutomaticRowHeights = true
        outline.dataSource = self
        outline.delegate = self
        outline.setAccessibilityIdentifier("ReplacePreview")
        let scroll = NSScrollView()
        scroll.documentView = outline
        scroll.hasVerticalScroller = true
        scroll.borderType = .lineBorder

        let cancel = NSButton(title: cancelTitle, target: self, action: #selector(cancel(_:)))
        cancel.keyEquivalent = "\u{1b}"
        replaceButton.target = self
        replaceButton.action = #selector(confirm(_:))
        replaceButton.keyEquivalent = "\r"
        replaceButton.setAccessibilityIdentifier("ConfirmReplace")
        summary.textColor = .secondaryLabelColor
        let buttons = NSStackView(views: [summary, NSView(), cancel, replaceButton])
        heading.font = .boldSystemFont(ofSize: NSFont.systemFontSize)
        explanation.textColor = .secondaryLabelColor
        let header = NSStackView(views: [heading, explanation])
        header.orientation = .vertical
        header.alignment = .leading
        header.spacing = 4
        for view in [header, scroll, buttons] as [NSView] {
            view.translatesAutoresizingMaskIntoConstraints = false
            content.addSubview(view)
        }
        NSLayoutConstraint.activate([
            header.topAnchor.constraint(equalTo: content.topAnchor, constant: 16),
            header.leadingAnchor.constraint(equalTo: content.leadingAnchor, constant: 16),
            header.trailingAnchor.constraint(equalTo: content.trailingAnchor, constant: -16),
            explanation.widthAnchor.constraint(equalTo: header.widthAnchor),
            scroll.topAnchor.constraint(equalTo: header.bottomAnchor, constant: 12),
            scroll.leadingAnchor.constraint(equalTo: content.leadingAnchor, constant: 16),
            scroll.trailingAnchor.constraint(equalTo: content.trailingAnchor, constant: -16),
            buttons.topAnchor.constraint(equalTo: scroll.bottomAnchor, constant: 12),
            buttons.leadingAnchor.constraint(equalTo: content.leadingAnchor, constant: 16),
            buttons.trailingAnchor.constraint(equalTo: content.trailingAnchor, constant: -16),
            buttons.bottomAnchor.constraint(equalTo: content.bottomAnchor, constant: -16),
        ])
        outline.reloadData()
        outline.expandItem(nil, expandChildren: true)
        updateSummary()
    }

    private func updateSummary() {
        let total = files.reduce(0) { $0 + $1.changes.count }
        let fileCount = files.filter { $0.changes.contains { chosen.contains($0.id) } }.count
        summary.stringValue = String(AttributedString(localized: "\(chosen.count) of ^[\(total) change](inflect: true) in ^[\(fileCount) file](inflect: true)").characters)
        replaceButton.isEnabled = !chosen.isEmpty
    }

    @objc private func cancel(_ sender: Any?) { finish([]) }

    @objc private func confirm(_ sender: Any?) {
        finish(files.flatMap { $0.changes.filter { chosen.contains($0.id) } })
    }

    private func finish(_ changes: [FolderReplacement]) {
        if let sheet = window, let parent = sheet.sheetParent { parent.endSheet(sheet) }
        completion?(changes)
        completion = nil
    }

    // MARK: Outline

    func outlineView(_ outlineView: NSOutlineView, numberOfChildrenOfItem item: Any?) -> Int {
        (item as? FileItem)?.changes.count ?? (item == nil ? files.count : 0)
    }

    func outlineView(_ outlineView: NSOutlineView, child index: Int, ofItem item: Any?) -> Any {
        if let file = item as? FileItem { return file.items[index] }
        return files[index]
    }

    func outlineView(_ outlineView: NSOutlineView, isItemExpandable item: Any) -> Bool { item is FileItem }

    /// Wraps a value type for the outline (which needs objects).
    final class Change {
        let replacement: FolderReplacement
        init(_ replacement: FolderReplacement) { self.replacement = replacement }
    }

    func outlineView(_ outlineView: NSOutlineView, viewFor tableColumn: NSTableColumn?, item: Any) -> NSView? {
        let checkbox = NSButton(checkboxWithTitle: "", target: self, action: #selector(toggled(_:)))
        let label = NSTextField(labelWithString: "")
        label.lineBreakMode = .byTruncatingTail
        let row = NSStackView(views: [checkbox, label])
        row.spacing = 6
        row.edgeInsets = NSEdgeInsets(top: 3, left: 0, bottom: 3, right: 0)
        if let file = item as? FileItem {
            let selected = file.changes.filter { chosen.contains($0.id) }.count
            checkbox.allowsMixedState = true
            checkbox.state = selected == 0 ? .off : selected == file.changes.count ? .on : .mixed
            checkbox.identifier = NSUserInterfaceItemIdentifier("file:" + file.path)
            label.attributedStringValue = NSAttributedString(string: "\(file.path)  (\(file.changes.count))",
                                                            attributes: [.font: NSFont.systemFont(ofSize: NSFont.systemFontSize, weight: .semibold)])
            checkbox.setAccessibilityLabel(file.path)
        } else if let change = (item as? Change)?.replacement {
            checkbox.state = chosen.contains(change.id) ? .on : .off
            checkbox.identifier = NSUserInterfaceItemIdentifier("change:" + change.id)
            let text = NSMutableAttributedString(string: "\(change.line)  ", attributes: [.foregroundColor: NSColor.secondaryLabelColor,
                                                                                         .font: NSFont.monospacedDigitSystemFont(ofSize: NSFont.smallSystemFontSize, weight: .regular)])
            text.append(NSAttributedString(string: change.before, attributes: [.strikethroughStyle: NSUnderlineStyle.single.rawValue, .foregroundColor: NSColor.secondaryLabelColor]))
            text.append(NSAttributedString(string: "  →  "))
            text.append(NSAttributedString(string: change.after))
            label.attributedStringValue = text
            checkbox.setAccessibilityLabel(String(localized: "Line \(change.line): \(change.before) becomes \(change.after)"))
        }
        return row
    }

    @objc private func toggled(_ sender: NSButton) {
        guard let id = sender.identifier?.rawValue else { return }
        if id.hasPrefix("file:"), let file = files.first(where: { "file:" + $0.path == id }) {
            let ids = file.changes.map(\.id)
            if sender.state == .off || sender.state == .mixed && ids.allSatisfy(chosen.contains) {
                ids.forEach { chosen.remove($0) }
                sender.state = .off
            } else {
                ids.forEach { chosen.insert($0) }
                sender.state = .on
            }
            outline.reloadItem(file, reloadChildren: true)
        } else if id.hasPrefix("change:") {
            let changeID = String(id.dropFirst("change:".count))
            if sender.state == .on { chosen.insert(changeID) } else { chosen.remove(changeID) }
            if let file = files.first(where: { $0.changes.contains { $0.id == changeID } }) { outline.reloadItem(file, reloadChildren: false) }
        }
        updateSummary()
    }
}
