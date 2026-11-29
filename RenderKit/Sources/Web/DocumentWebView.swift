import AppKit
import WebKit

/// WKWebView with the context menu trimmed to what a document viewer offers
/// (spec §9): Copy, Look Up, Translate, Search With…, Share, Services, plus
/// host-provided items. No Reload, Back/Forward, Inspect Element or "Open Link".
public final class DocumentWebView: WKWebView {
    /// Extra items (e.g. "Open in Editor") appended by the host.
    public var additionalMenuItems: () -> [NSMenuItem] = { [] }
    /// Trackpad pinch, reported instead of bitmap magnification so the host can apply page zoom.
    public var onPinch: ((CGFloat) -> Void)?

    public override func magnify(with event: NSEvent) {
        if let onPinch { onPinch(event.magnification) } else { super.magnify(with: event) }
    }

    private static let allowedIdentifiers: Set<String> = [
        "WKMenuItemIdentifierCopy", "WKMenuItemIdentifierLookUp", "WKMenuItemIdentifierTranslate",
        "WKMenuItemIdentifierSearchWeb", "WKMenuItemIdentifierShareMenu", "WKMenuItemIdentifierSpeechMenu",
        "WKMenuItemIdentifierCopyLink", "WKMenuItemIdentifierCopyImage",
    ]

    public override func willOpenMenu(_ menu: NSMenu, with event: NSEvent) {
        menu.items = menu.items.filter { item in
            if item.isSeparatorItem { return true }
            if let id = item.identifier?.rawValue { return Self.allowedIdentifiers.contains(id) }
            // Services and other system submenus have no WebKit identifier.
            return item.submenu != nil && item.title.localizedCaseInsensitiveContains("Service")
        }
        let extras = additionalMenuItems()
        if !extras.isEmpty {
            menu.addItem(.separator())
            extras.forEach(menu.addItem)
        }
        // Tidy separators.
        while menu.items.first?.isSeparatorItem == true { menu.removeItem(at: 0) }
        while menu.items.last?.isSeparatorItem == true { menu.removeItem(at: menu.items.count - 1) }
        var previousWasSeparator = false
        for item in menu.items {
            if item.isSeparatorItem && previousWasSeparator { menu.removeItem(item) }
            previousWasSeparator = item.isSeparatorItem
        }
        super.willOpenMenu(menu, with: event)
    }
}
