import AppKit
import MarkdownRenderKit

/// A titled pane of a folder window (Files, Contents): a small header and its content.
class PaneViewController: NSViewController {
    let container = ContainerViewController()
    private let paneTitle: String
    private let identifier_: String
    /// Optional control at the trailing end of the header.
    var accessory: NSView? { didSet { installAccessory() } }
    private let header = NSStackView()
    private let titleLabel = NSTextField(labelWithString: "")

    /// Changes the header (the Files pane reads "Search" while searching).
    func setPaneTitle(_ title: String) {
        loadViewIfNeeded()
        titleLabel.stringValue = title
        view.setAccessibilityLabel(title)
    }

    init(title: String, identifier: String) {
        paneTitle = title
        identifier_ = identifier
        super.init(nibName: nil, bundle: nil)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("init(coder:) is not supported") }

    override func loadView() {
        let root = NSView()
        let label = titleLabel
        label.stringValue = paneTitle
        label.font = .systemFont(ofSize: NSFont.smallSystemFontSize, weight: .semibold)
        label.textColor = .secondaryLabelColor
        header.orientation = .horizontal
        header.addArrangedSubview(label)
        header.addArrangedSubview(NSView())
        header.edgeInsets = NSEdgeInsets(top: 0, left: 12, bottom: 0, right: 8)
        addChild(container)
        for view in [header, container.view] as [NSView] {
            view.translatesAutoresizingMaskIntoConstraints = false
            root.addSubview(view)
        }
        NSLayoutConstraint.activate([
            header.topAnchor.constraint(equalTo: root.safeAreaLayoutGuide.topAnchor, constant: 4),
            header.leadingAnchor.constraint(equalTo: root.leadingAnchor),
            header.trailingAnchor.constraint(equalTo: root.trailingAnchor),
            header.heightAnchor.constraint(equalToConstant: 22),
            container.view.topAnchor.constraint(equalTo: header.bottomAnchor, constant: 2),
            container.view.leadingAnchor.constraint(equalTo: root.leadingAnchor),
            container.view.trailingAnchor.constraint(equalTo: root.trailingAnchor),
            container.view.bottomAnchor.constraint(equalTo: root.bottomAnchor),
        ])
        root.setAccessibilityElement(true)
        root.setAccessibilityRole(.group)
        root.setAccessibilityLabel(paneTitle)
        root.setAccessibilityIdentifier(identifier_)
        view = root
        installAccessory()
    }

    private func installAccessory() {
        guard isViewLoaded, let accessory else { return }
        if header.arrangedSubviews.count > 2 { header.arrangedSubviews.last?.removeFromSuperview() }
        header.addArrangedSubview(accessory)
    }
}

/// The Files pane: the folder's files.
final class FilesPaneController: PaneViewController {
    let files = FilesViewController()

    init() {
        super.init(title: String(localized: "Files"), identifier: "FilesPane")
    }

    override func loadView() {
        super.loadView()
        container.show(files)
        let sort = NSPopUpButton(frame: .zero, pullsDown: true)
        sort.isBordered = false
        sort.setAccessibilityLabel(String(localized: "Sort Files"))
        sort.setAccessibilityIdentifier("SortFiles")
        sort.menu = FilesPaneController.sortMenu(withButtonImage: true)
        sort.setContentHuggingPriority(.required, for: .horizontal)
        accessory = sort
    }

    /// View ▸ Sort Files By, also behind the Files pane's sort button (targets the folder window).
    static func sortMenu(withButtonImage: Bool) -> NSMenu {
        let menu = NSMenu(title: String(localized: "Sort Files By"))
        if withButtonImage {
            let title = NSMenuItem(title: "", action: nil, keyEquivalent: "")
            title.image = NSImage(systemSymbolName: "arrow.up.arrow.down", accessibilityDescription: String(localized: "Sort Files"))
            menu.addItem(title) // a pull-down's first item is its button
        }
        for (index, name) in [String(localized: "Name"), String(localized: "Date Modified"), String(localized: "Size")].enumerated() {
            let item = NSMenuItem(title: name, action: #selector(FolderWindowController.sortFiles(_:)), keyEquivalent: "")
            item.tag = index
            menu.addItem(item)
        }
        menu.addItem(.separator())
        menu.addItem(withTitle: String(localized: "Folders on Top"), action: #selector(FolderWindowController.toggleFoldersOnTop(_:)), keyEquivalent: "")
        menu.addItem(.separator())
        menu.addItem(withTitle: String(localized: "Show Only Changed Files"), action: #selector(FolderWindowController.toggleOnlyChangedFiles(_:)), keyEquivalent: "")
        return menu
    }

}

/// The Search pane (Find and Replace in Folder): its own pane between Files and Contents, so
/// Files stays in view while searching (owner decision, Nov 30, 2026).
final class SearchPaneController: PaneViewController {
    let search = FolderSearchViewController()

    init() {
        super.init(title: String(localized: "Search"), identifier: "SearchPane")
    }

    override func loadView() {
        super.loadView()
        container.show(search)
    }

    /// A collapsed pane takes its controls out of the window, so VoiceOver (and Tab) can't land
    /// in them; the search keeps its state for when it opens again.
    func setActive(_ active: Bool) {
        loadViewIfNeeded()
        container.show(active ? search : nil)
    }
}

/// The Contents pane: the selected file's table of contents.
final class ContentsPaneController: PaneViewController {
    private let empty = MessageViewController()
    let stack = ContentsStackController()

    init() {
        super.init(title: String(localized: "Contents"), identifier: "ContentsPane")
    }

    override func loadView() {
        super.loadView()
        empty.message = String(localized: "No file selected")
        container.show(stack)
        stack.tableOfContents.show(empty)
    }

    func show(_ tableOfContents: SidebarViewController?) {
        loadViewIfNeeded()
        stack.tableOfContents.show(tableOfContents ?? empty)
    }

    /// "Linked From" (spec §21.3).
    func showBacklinks(_ links: [Backlinks.Backlink]) {
        loadViewIfNeeded()
        stack.showBacklinks(links)
    }
}
