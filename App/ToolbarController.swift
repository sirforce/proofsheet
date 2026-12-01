import AppKit
import MarkdownRenderKit

/// Unified, customizable toolbar (spec §7): Sidebar · Zoom Out/In · Actual Size ·
/// Share · Print · Search, plus Open in Editor in the customization palette.
@MainActor
final class ToolbarController: NSObject, NSToolbarDelegate, NSSearchFieldDelegate {
    let toolbar: NSToolbar
    private weak var host: HostWindowController?
    private var document: DocumentViewController? { host?.activeDocument }
    private var searchItem: NSSearchToolbarItem?
    private var appearanceItem: NSMenuToolbarItem?
    private var editItem: NSToolbarItem?

    /// Shows the Edit button as on while the window is in Edit mode.
    func updateEditItem() {
        guard let editItem else { return }
        let editing = document?.isEditing ?? false
        editItem.image = NSImage(systemSymbolName: editing ? "pencil.circle.fill" : "pencil.circle",
                                 accessibilityDescription: editing ? String(localized: "Stop Editing") : String(localized: "Edit"))
        editItem.toolTip = editing ? String(localized: "Stop editing (⇧⌘E)") : String(localized: "Edit the Markdown source (⇧⌘E)")
    }

    func updateAppearanceItem() {
        if let appearanceItem { refresh(appearanceItem) }
    }

    private func refresh(_ item: NSMenuToolbarItem) {
        let current = ProofsheetSettings.load().appearance
        item.image = NSImage(systemSymbolName: current.symbolName, accessibilityDescription: String(localized: "Appearance: \(current.title)"))
        // Targets the first responder: whichever document the window shows.
        item.menu = ProofsheetSettings.appearanceMenu(target: nil, action: #selector(DocumentViewController.chooseAppearance(_:)))
    }

    private enum ID {
        static let zoom = NSToolbarItem.Identifier("zoom")
        static let actualSize = NSToolbarItem.Identifier("actualSize")
        static let share = NSToolbarItem.Identifier("share")
        static let print = NSToolbarItem.Identifier("print")
        static let search = NSToolbarItem.Identifier("search")
        static let editor = NSToolbarItem.Identifier("openInEditor")
        static let toggleSidebar = NSToolbarItem.Identifier("toggleTableOfContents")
        static let appearance = NSToolbarItem.Identifier("appearance")
        static let edit = NSToolbarItem.Identifier("edit")
        static let navigation = NSToolbarItem.Identifier("navigation")
    }

    private var navigationControl: NavigationControl?

    /// Back / Forward buttons follow the window's history (spec §20.5).
    func updateNavigation(_ history: NavigationHistory) {
        guard let control = navigationControl else { return }
        control.setEnabled(history.canGoBack, forSegment: 0)
        control.setEnabled(history.canGoForward, forSegment: 1)
        control.setMenu(menu(for: Array(history.back.reversed().prefix(20)), back: true), forSegment: 0)
        control.setMenu(menu(for: Array(history.forward.prefix(20)), back: false), forSegment: 1)
        control.setToolTip(history.back.last.map { String(localized: "Back to \($0.title) (⌘[)") } ?? String(localized: "Back (⌘[)"), forSegment: 0)
        control.setToolTip(history.forward.first.map { String(localized: "Forward to \($0.title) (⌘])") } ?? String(localized: "Forward (⌘])"), forSegment: 1)
    }

    private func menu(for places: [NavigationPlace], back: Bool) -> NSMenu? {
        guard !places.isEmpty else { return nil }
        let menu = NSMenu()
        for (index, place) in places.enumerated() {
            let item = NSMenuItem(title: place.title, action: #selector(navigateFromMenu(_:)), keyEquivalent: "")
            item.target = self
            item.tag = (back ? 1 : -1) * (index + 1)
            item.image = NSImage(systemSymbolName: place.isEditing ? "pencil" : "doc.text", accessibilityDescription: nil)
            menu.addItem(item)
        }
        return menu
    }

    @objc private func navigateFromMenu(_ sender: NSMenuItem) {
        host?.navigate(back: sender.tag > 0, steps: abs(sender.tag))
    }

    @objc private func navigationSegment(_ sender: NSSegmentedControl) {
        if sender.selectedSegment == 0 { host?.navigateBack(sender) } else { host?.navigateForward(sender) }
    }

    init(host: HostWindowController) {
        self.host = host
        // A new identifier so saved layouts pick up Back / Forward (spec §20.5).
        toolbar = NSToolbar(identifier: "ProofsheetDocumentToolbar.2")
        super.init()
        toolbar.delegate = self
        toolbar.allowsUserCustomization = true
        toolbar.autosavesConfiguration = true
        toolbar.displayMode = .iconOnly
    }

    var searchString: String {
        get { searchItem?.searchField.stringValue ?? "" }
        set { searchItem?.searchField.stringValue = newValue }
    }

    func focusSearch() {
        searchItem?.beginSearchInteraction()
    }

    // MARK: Delegate

    func toolbarDefaultItemIdentifiers(_ toolbar: NSToolbar) -> [NSToolbarItem.Identifier] {
        // Find is the find bar (⌘F, spec §20.3); the search field stays in Customize Toolbar.
        [ID.toggleSidebar, .sidebarTrackingSeparator, ID.navigation, ID.zoom, ID.actualSize, .flexibleSpace, ID.edit, ID.appearance, ID.share, ID.print]
    }

    func toolbarAllowedItemIdentifiers(_ toolbar: NSToolbar) -> [NSToolbarItem.Identifier] {
        [ID.toggleSidebar, .sidebarTrackingSeparator, ID.navigation, ID.zoom, ID.actualSize, ID.edit, ID.appearance, ID.share, ID.print, ID.search, ID.editor, .flexibleSpace, .space]
    }

    func toolbar(_ toolbar: NSToolbar, itemForItemIdentifier id: NSToolbarItem.Identifier, willBeInsertedIntoToolbar flag: Bool) -> NSToolbarItem? {
        switch id {
        case ID.toggleSidebar:
            return button(id, label: String(localized: "Sidebar"), symbol: "sidebar.left", action: #selector(HostWindowController.toggleTableOfContents(_:)),
                          tip: String(localized: "Show or hide the table of contents"))
        case ID.zoom:
            let group = NSToolbarItemGroup(itemIdentifier: id, images: [
                NSImage(systemSymbolName: "minus.magnifyingglass", accessibilityDescription: String(localized: "Zoom Out"))!,
                NSImage(systemSymbolName: "plus.magnifyingglass", accessibilityDescription: String(localized: "Zoom In"))!,
            ], selectionMode: .momentary, labels: [String(localized: "Zoom Out"), String(localized: "Zoom In")],
               target: self, action: #selector(zoomSegment(_:)))
            group.label = String(localized: "Zoom")
            group.paletteLabel = String(localized: "Zoom")
            group.toolTip = String(localized: "Zoom out or in")
            return group
        case ID.navigation:
            let control = NavigationControl(images: [
                NSImage(systemSymbolName: "chevron.left", accessibilityDescription: String(localized: "Back"))!,
                NSImage(systemSymbolName: "chevron.right", accessibilityDescription: String(localized: "Forward"))!,
            ], trackingMode: .momentary, target: self, action: #selector(navigationSegment(_:)))
            control.segmentStyle = .separated
            control.setAccessibilityLabel(String(localized: "Back and Forward"))
            control.setAccessibilityIdentifier("BackForward")
            control.setEnabled(false, forSegment: 0)
            control.setEnabled(false, forSegment: 1)
            let item = NSToolbarItem(itemIdentifier: id)
            item.view = control
            item.label = String(localized: "Back/Forward")
            item.paletteLabel = String(localized: "Back/Forward")
            if flag {
                navigationControl = control
                if let host { updateNavigation(host.history) }
            }
            return item
        case ID.actualSize:
            return button(id, label: String(localized: "Actual Size"), symbol: "1.magnifyingglass", action: #selector(DocumentViewController.actualSize(_:)),
                          tip: String(localized: "Show the document at its actual size"))
        case ID.appearance:
            let item = NSMenuToolbarItem(itemIdentifier: id)
            item.label = String(localized: "Appearance")
            item.paletteLabel = String(localized: "Appearance")
            item.toolTip = String(localized: "Choose Auto, Light or Dark")
            item.showsIndicator = true
            if flag { appearanceItem = item }
            refresh(item)
            return item
        case ID.share:
            let item = NSSharingServicePickerToolbarItem(itemIdentifier: id)
            item.label = String(localized: "Share")
            item.delegate = self
            return item
        case ID.edit:
            let item = button(id, label: String(localized: "Edit"), symbol: "pencil.circle", action: #selector(DocumentViewController.toggleEditMode(_:)),
                              tip: String(localized: "Edit the Markdown source (⇧⌘E)"))
            editItem = item
            updateEditItem()
            return item
        case ID.print:
            return button(id, label: String(localized: "Print"), symbol: "printer", action: #selector(NSDocument.printDocument(_:)),
                          tip: String(localized: "Print the document"))
        case ID.editor:
            return button(id, label: String(localized: "Open in Editor"), symbol: "square.and.pencil", action: #selector(DocumentViewController.openInEditor(_:)),
                          tip: String(localized: "Open the file in your Markdown editor"))
        case ID.search:
            let item = NSSearchToolbarItem(itemIdentifier: id)
            item.label = String(localized: "Search")
            item.searchField.placeholderString = String(localized: "Search")
            item.searchField.sendsSearchStringImmediately = false
            item.searchField.sendsWholeSearchString = false
            item.searchField.delegate = self
            item.searchField.target = self
            item.searchField.action = #selector(searchChanged(_:))
            item.searchField.setAccessibilityIdentifier("SearchField")
            item.searchField.identifier = NSUserInterfaceItemIdentifier("SearchField")
            item.preferredWidthForSearchField = 200
            // The toolbar also builds items for its customization palette; keep only the live one.
            if flag { searchItem = item }
            return item
        default:
            return nil
        }
    }

    private func button(_ id: NSToolbarItem.Identifier, label: String, symbol: String, action: Selector, tip: String) -> NSToolbarItem {
        let item = NSToolbarItem(itemIdentifier: id)
        item.label = label
        item.paletteLabel = label
        item.toolTip = tip
        item.image = NSImage(systemSymbolName: symbol, accessibilityDescription: label)
        item.action = action
        item.isBordered = true
        return item
    }

    @objc private func zoomSegment(_ sender: NSToolbarItemGroup) {
        if sender.selectedIndex == 0 { document?.zoomOut(sender) } else { document?.zoomIn(sender) }
    }

    @objc private func searchChanged(_ sender: NSSearchField) {
        document?.find(direction: .next, newQuery: sender.stringValue)
    }

    // Return = next match, Shift-Return = previous, Escape = clear.
    func control(_ control: NSControl, textView: NSTextView, doCommandBy selector: Selector) -> Bool {
        switch selector {
        case #selector(NSResponder.insertNewline(_:)):
            let previous = NSApp.currentEvent?.modifierFlags.contains(.shift) == true
            document?.find(direction: previous ? .previous : .next, newQuery: (control as? NSSearchField)?.stringValue)
            return true
        case #selector(NSResponder.cancelOperation(_:)):
            searchString = ""
            document?.find(direction: .next, newQuery: "")
            host?.window?.makeFirstResponder(document?.content.renderer?.webView)
            return true
        default:
            return false
        }
    }
}

extension ToolbarController: NSSharingServicePickerToolbarItemDelegate {
    func items(for pickerToolbarItem: NSSharingServicePickerToolbarItem) -> [Any] {
        guard let url = document?.markdownDocument?.fileURL else { return [] }
        return [url]
    }
}

/// Back / Forward: press and hold (AppKit) or right-click a segment for its list of places.
final class NavigationControl: NSSegmentedControl {
    convenience init(images: [NSImage], trackingMode: NSSegmentedControl.SwitchTracking, target: AnyObject?, action: Selector?) {
        self.init(frame: .zero)
        segmentCount = images.count
        for (index, image) in images.enumerated() { setImage(image, forSegment: index) }
        self.trackingMode = trackingMode
        self.target = target
        self.action = action
    }

    override func rightMouseDown(with event: NSEvent) {
        let point = convert(event.locationInWindow, from: nil)
        let segment = point.x < bounds.midX ? 0 : 1
        guard isEnabled(forSegment: segment), let menu = menu(forSegment: segment) else { super.rightMouseDown(with: event); return }
        menu.popUp(positioning: nil, at: NSPoint(x: segment == 0 ? 0 : bounds.midX, y: isFlipped ? bounds.maxY + 4 : -4), in: self)
    }
}
