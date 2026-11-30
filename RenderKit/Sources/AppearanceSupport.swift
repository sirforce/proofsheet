import AppKit

extension ProofsheetSettings.Appearance {
    /// Names as in System Settings ▸ Appearance.
    public var title: String {
        switch self {
        case .system: String(localized: "Auto")
        case .light: String(localized: "Light")
        case .dark: String(localized: "Dark")
        }
    }

    public var symbolName: String {
        switch self {
        case .system: "circle.lefthalf.filled"
        case .light: "sun.max"
        case .dark: "moon"
        }
    }

    /// nil follows the system.
    public var nsAppearance: NSAppearance? {
        switch self {
        case .system: nil
        case .light: NSAppearance(named: .aqua)
        case .dark: NSAppearance(named: .darkAqua)
        }
    }
}

extension ProofsheetSettings {
    /// Saves a new appearance for the viewer and Quick Look and notifies this process
    /// (other processes observe the App Group defaults).
    @MainActor
    public static func setAppearance(_ appearance: Appearance) {
        var settings = ProofsheetSettings.load()
        guard settings.appearance != appearance else { return }
        settings.appearance = appearance
        settings.save()
        NotificationCenter.default.post(name: didChangeNotification, object: nil)
    }

    /// "Document Appearance" submenu with Auto / Light / Dark, checkmark on the current choice.
    /// A nil target sends the choice up the responder chain.
    @MainActor
    public static func appearanceMenu(target: AnyObject?, action: Selector) -> NSMenu {
        let menu = NSMenu(title: String(localized: "Appearance"))
        let current = ProofsheetSettings.load().appearance
        for option in Appearance.allCases {
            let item = NSMenuItem(title: option.title, action: action, keyEquivalent: "")
            item.target = target
            item.representedObject = option.rawValue
            item.state = option == current ? .on : .off
            item.image = NSImage(systemSymbolName: option.symbolName, accessibilityDescription: nil)
            menu.addItem(item)
        }
        return menu
    }
}
