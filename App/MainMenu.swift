import AppKit
import MarkdownRenderKit

/// Standard menu bar (spec §9): App, File, Edit, View, Window, Help with
/// standard ordering and shortcuts. Actions travel the responder chain.
@MainActor
enum MainMenu {
    static func make() -> NSMenu {
        let appName = MarkdownRenderKit.displayName
        let main = NSMenu()

        // App
        let app = submenu(appName, in: main)
        app.addItem(withTitle: String(localized: "About \(appName)"), action: #selector(AppDelegate.showAbout(_:)), keyEquivalent: "")
        app.addItem(withTitle: String(localized: "Acknowledgements"), action: #selector(AppDelegate.showAcknowledgements(_:)), keyEquivalent: "")
        app.addItem(.separator())
        app.addItem(withTitle: String(localized: "Settings…"), action: #selector(AppDelegate.showSettings(_:)), keyEquivalent: ",")
        app.addItem(.separator())
        let services = NSMenu(title: String(localized: "Services"))
        app.addItem(withTitle: String(localized: "Services"), action: nil, keyEquivalent: "").submenu = services
        NSApp.servicesMenu = services
        app.addItem(.separator())
        app.addItem(withTitle: String(localized: "Hide \(appName)"), action: #selector(NSApplication.hide(_:)), keyEquivalent: "h")
        app.addItem(item(String(localized: "Hide Others"), #selector(NSApplication.hideOtherApplications(_:)), "h", [.command, .option]))
        app.addItem(withTitle: String(localized: "Show All"), action: #selector(NSApplication.unhideAllApplications(_:)), keyEquivalent: "")
        app.addItem(.separator())
        app.addItem(withTitle: String(localized: "Quit \(appName)"), action: #selector(NSApplication.terminate(_:)), keyEquivalent: "q")

        // File
        let file = submenu(String(localized: "File"), in: main)
        file.addItem(withTitle: String(localized: "Open…"), action: #selector(NSDocumentController.openDocument(_:)), keyEquivalent: "o")
        let recent = NSMenu(title: String(localized: "Open Recent"))
        recent.addItem(withTitle: String(localized: "Clear Menu"), action: #selector(NSDocumentController.clearRecentDocuments(_:)), keyEquivalent: "")
        file.addItem(withTitle: String(localized: "Open Recent"), action: nil, keyEquivalent: "").submenu = recent
        file.addItem(.separator())
        file.addItem(withTitle: String(localized: "Close"), action: #selector(NSWindow.performClose(_:)), keyEquivalent: "w")
        file.addItem(withTitle: String(localized: "Save"), action: #selector(NSDocument.save(_:)), keyEquivalent: "s")
        file.addItem(item(String(localized: "Duplicate"), #selector(NSDocument.duplicate(_:)), "s", [.command, .shift]))
        file.addItem(withTitle: String(localized: "Rename…"), action: #selector(NSDocument.rename(_:)), keyEquivalent: "")
        file.addItem(withTitle: String(localized: "Move To…"), action: #selector(NSDocument.move(_:)), keyEquivalent: "")
        let revert = NSMenu(title: String(localized: "Revert To"))
        revert.addItem(withTitle: String(localized: "Last Saved Version"), action: #selector(NSDocument.revertToSaved(_:)), keyEquivalent: "")
        revert.addItem(withTitle: String(localized: "Original Version (Before Editing)…"), action: #selector(DocumentViewController.revertToOriginalVersion(_:)), keyEquivalent: "")
        revert.addItem(withTitle: String(localized: "Browse All Versions…"), action: #selector(NSDocument.browseVersions(_:)), keyEquivalent: "")
        file.addItem(withTitle: String(localized: "Revert To"), action: nil, keyEquivalent: "").submenu = revert
        file.addItem(.separator())
        file.addItem(item(String(localized: "Open in Editor"), #selector(DocumentViewController.openInEditor(_:)), "e", [.command, .option]))
        file.addItem(item(String(localized: "Show Document Info"), #selector(DocumentViewController.showDocumentInfo(_:)), "i", [.command, .shift]))
        file.addItem(.separator())
        // File ▸ Export As (spec §8, §19.10, §19.12)
        let export = NSMenu(title: String(localized: "Export As"))
        export.addItem(withTitle: String(localized: "PDF…"), action: #selector(DocumentViewController.exportAsPDF(_:)), keyEquivalent: "")
        export.addItem(withTitle: String(localized: "HTML…"), action: #selector(DocumentViewController.exportAsHTML(_:)), keyEquivalent: "")
        export.addItem(withTitle: String(localized: "EPUB…"), action: #selector(DocumentViewController.exportAsEPUB(_:)), keyEquivalent: "")
        export.addItem(withTitle: String(localized: "Word Document…"), action: #selector(DocumentViewController.exportAsWord(_:)), keyEquivalent: "")
        file.addItem(withTitle: String(localized: "Export As"), action: nil, keyEquivalent: "").submenu = export
        // File ▸ Export Folder As (folder windows, spec §21.8)
        let exportFolder = NSMenu(title: String(localized: "Export Folder As"))
        exportFolder.addItem(withTitle: String(localized: "PDF…"), action: #selector(FolderWindowController.exportFolderAsPDF(_:)), keyEquivalent: "")
        exportFolder.addItem(withTitle: String(localized: "EPUB…"), action: #selector(FolderWindowController.exportFolderAsEPUB(_:)), keyEquivalent: "")
        file.addItem(withTitle: String(localized: "Export Folder As"), action: nil, keyEquivalent: "").submenu = exportFolder
        file.addItem(withTitle: String(localized: "Compare With…"), action: #selector(DocumentViewController.compareWith(_:)), keyEquivalent: "")
        file.addItem(.separator())
        file.addItem(item(String(localized: "Page Setup…"), #selector(NSDocument.runPageLayout(_:)), "p", [.command, .shift]))
        file.addItem(withTitle: String(localized: "Print…"), action: #selector(NSDocument.printDocument(_:)), keyEquivalent: "p")

        // Edit
        let edit = submenu(String(localized: "Edit"), in: main)
        // NSWindow and NSTextView implement undo:/redo: (no public protocol to name with #selector).
        edit.addItem(withTitle: String(localized: "Undo"), action: NSSelectorFromString("undo:"), keyEquivalent: "z")
        edit.addItem(item(String(localized: "Redo"), NSSelectorFromString("redo:"), "z", [.command, .shift]))
        edit.addItem(.separator())
        edit.addItem(withTitle: String(localized: "Cut"), action: #selector(NSText.cut(_:)), keyEquivalent: "x")
        edit.addItem(withTitle: String(localized: "Copy"), action: #selector(NSText.copy(_:)), keyEquivalent: "c")
        edit.addItem(item(String(localized: "Copy as Rich Text"), #selector(DocumentViewController.copyAsRichText(_:)), "c", [.command, .option]))
        edit.addItem(withTitle: String(localized: "Paste"), action: #selector(NSText.paste(_:)), keyEquivalent: "v")
        edit.addItem(item(String(localized: "Paste and Match Style"), #selector(NSTextView.pasteAsPlainText(_:)), "v", [.command, .option, .shift]))
        edit.addItem(item(String(localized: "Paste as Markdown"), #selector(EditorTextView.pasteAsMarkdown(_:)), "v", [.command, .control]))
        edit.addItem(withTitle: String(localized: "Paste as Table"), action: #selector(EditorTextView.pasteAsTable(_:)), keyEquivalent: "")
        edit.addItem(withTitle: String(localized: "Delete"), action: #selector(NSText.delete(_:)), keyEquivalent: "")
        edit.addItem(withTitle: String(localized: "Select All"), action: #selector(NSText.selectAll(_:)), keyEquivalent: "a")
        edit.addItem(.separator())
        let find = NSMenu(title: String(localized: "Find"))
        find.addItem(finderItem(String(localized: "Find…"), .showFindInterface, "f"))
        find.addItem(finderItem(String(localized: "Find and Replace…"), .showReplaceInterface, "f", [.command, .option]))
        find.addItem(item(String(localized: "Find and Replace with Regular Expressions…"), #selector(DocumentViewController.showRegexFindReplace(_:)), "f", [.command, .option, .shift]))
        find.addItem(item(String(localized: "Find in Folder…"), #selector(FolderWindowController.showFindInFolder(_:)), "f", [.command, .shift]))
        find.addItem(finderItem(String(localized: "Find Next"), .nextMatch, "g"))
        find.addItem(finderItem(String(localized: "Find Previous"), .previousMatch, "g", [.command, .shift]))
        find.addItem(finderItem(String(localized: "Use Selection for Find"), .setSearchString, "e"))
        edit.addItem(withTitle: String(localized: "Find"), action: nil, keyEquivalent: "").submenu = find
        // Like TextEdit: spelling checks and case changes are explicit, undoable user actions.
        // (No Substitutions menu: automatic substitutions stay off in the editor, spec §18.3.)
        let spelling = NSMenu(title: String(localized: "Spelling and Grammar"))
        spelling.addItem(withTitle: String(localized: "Show Spelling and Grammar"), action: #selector(NSText.showGuessPanel(_:)), keyEquivalent: ":")
        spelling.addItem(withTitle: String(localized: "Check Document Now"), action: #selector(NSText.checkSpelling(_:)), keyEquivalent: ";")
        spelling.addItem(.separator())
        spelling.addItem(withTitle: String(localized: "Check Spelling While Typing"), action: #selector(NSTextView.toggleContinuousSpellChecking(_:)), keyEquivalent: "")
        edit.addItem(withTitle: String(localized: "Spelling and Grammar"), action: nil, keyEquivalent: "").submenu = spelling
        let transformations = NSMenu(title: String(localized: "Transformations"))
        transformations.addItem(withTitle: String(localized: "Make Upper Case"), action: #selector(NSResponder.uppercaseWord(_:)), keyEquivalent: "")
        transformations.addItem(withTitle: String(localized: "Make Lower Case"), action: #selector(NSResponder.lowercaseWord(_:)), keyEquivalent: "")
        transformations.addItem(withTitle: String(localized: "Capitalize"), action: #selector(NSResponder.capitalizeWord(_:)), keyEquivalent: "")
        edit.addItem(withTitle: String(localized: "Transformations"), action: nil, keyEquivalent: "").submenu = transformations
        let speech = NSMenu(title: String(localized: "Speech"))
        speech.addItem(withTitle: String(localized: "Start Speaking"), action: #selector(NSTextView.startSpeaking(_:)), keyEquivalent: "")
        speech.addItem(withTitle: String(localized: "Stop Speaking"), action: #selector(NSTextView.stopSpeaking(_:)), keyEquivalent: "")
        edit.addItem(withTitle: String(localized: "Speech"), action: nil, keyEquivalent: "").submenu = speech

        // Format (Edit mode; spec §18.4). Shortcuts follow Notes and Pages.
        let format = submenu(String(localized: "Format"), in: main)
        format.addItem(withTitle: String(localized: "Bold"), action: #selector(EditorTextView.formatBold(_:)), keyEquivalent: "b")
        format.addItem(withTitle: String(localized: "Italic"), action: #selector(EditorTextView.formatItalic(_:)), keyEquivalent: "i")
        format.addItem(item(String(localized: "Strikethrough"), #selector(EditorTextView.formatStrikethrough(_:)), "x", [.command, .shift]))
        format.addItem(withTitle: String(localized: "Inline Code"), action: #selector(EditorTextView.formatInlineCode(_:)), keyEquivalent: "")
        format.addItem(withTitle: String(localized: "Link"), action: #selector(EditorTextView.formatLink(_:)), keyEquivalent: "k")
        format.addItem(.separator())
        let heading = NSMenu(title: String(localized: "Heading"))
        for level in 1...6 {
            let entry = item(String(localized: "Heading \(level)"), #selector(EditorTextView.formatHeading(_:)), "\(level)", [.command, .option])
            entry.tag = level
            heading.addItem(entry)
        }
        heading.addItem(.separator())
        let body = item(String(localized: "Body"), #selector(EditorTextView.formatHeading(_:)), "0", [.command, .option])
        body.tag = 0
        heading.addItem(body)
        format.addItem(withTitle: String(localized: "Heading"), action: nil, keyEquivalent: "").submenu = heading
        format.addItem(.separator())
        format.addItem(item(String(localized: "Bulleted List"), #selector(EditorTextView.formatBulletedList(_:)), "7", [.command, .shift]))
        format.addItem(item(String(localized: "Numbered List"), #selector(EditorTextView.formatNumberedList(_:)), "9", [.command, .shift]))
        format.addItem(item(String(localized: "Task List"), #selector(EditorTextView.formatTaskList(_:)), "l", [.command, .shift]))
        format.addItem(withTitle: String(localized: "Quote"), action: #selector(EditorTextView.formatQuote(_:)), keyEquivalent: "'")
        format.addItem(item(String(localized: "Code Block"), #selector(EditorTextView.formatCodeBlock(_:)), "k", [.command, .option]))
        let section = NSMenu(title: String(localized: "Section"))
        section.addItem(item(String(localized: "Move Section Up"), #selector(EditorTextView.moveSectionUp(_:)),
                             String(Character(UnicodeScalar(NSUpArrowFunctionKey)!)), [.command, .control]))
        section.addItem(item(String(localized: "Move Section Down"), #selector(EditorTextView.moveSectionDown(_:)),
                             String(Character(UnicodeScalar(NSDownArrowFunctionKey)!)), [.command, .control]))
        section.addItem(.separator())
        section.addItem(item(String(localized: "Fold Section"), #selector(EditorTextView.foldSection(_:)),
                             String(Character(UnicodeScalar(NSLeftArrowFunctionKey)!)), [.command, .option]))
        section.addItem(item(String(localized: "Unfold Section"), #selector(EditorTextView.unfoldSection(_:)),
                             String(Character(UnicodeScalar(NSRightArrowFunctionKey)!)), [.command, .option]))
        section.addItem(withTitle: String(localized: "Unfold All"), action: #selector(EditorTextView.unfoldAllSections(_:)), keyEquivalent: "")
        format.addItem(withTitle: String(localized: "Section"), action: nil, keyEquivalent: "").submenu = section
        let table = NSMenu(title: String(localized: "Table"))
        table.addItem(withTitle: String(localized: "Insert Table…"), action: #selector(EditorTextView.insertTable(_:)), keyEquivalent: "")
        table.addItem(.separator())
        table.addItem(withTitle: String(localized: "Insert Row Above"), action: #selector(EditorTextView.insertTableRowAbove(_:)), keyEquivalent: "")
        table.addItem(withTitle: String(localized: "Insert Row Below"), action: #selector(EditorTextView.insertTableRowBelow(_:)), keyEquivalent: "")
        table.addItem(withTitle: String(localized: "Insert Column Left"), action: #selector(EditorTextView.insertTableColumnLeft(_:)), keyEquivalent: "")
        table.addItem(withTitle: String(localized: "Insert Column Right"), action: #selector(EditorTextView.insertTableColumnRight(_:)), keyEquivalent: "")
        table.addItem(withTitle: String(localized: "Delete Row"), action: #selector(EditorTextView.deleteTableRow(_:)), keyEquivalent: "")
        table.addItem(withTitle: String(localized: "Delete Column"), action: #selector(EditorTextView.deleteTableColumn(_:)), keyEquivalent: "")
        table.addItem(.separator())
        for (index, title) in [String(localized: "Align Column: Default"), String(localized: "Align Column Left"),
                               String(localized: "Align Column Center"), String(localized: "Align Column Right")].enumerated() {
            let entry = NSMenuItem(title: title, action: #selector(EditorTextView.alignTableColumn(_:)), keyEquivalent: "")
            entry.tag = index
            table.addItem(entry)
        }
        table.addItem(.separator())
        table.addItem(withTitle: String(localized: "Align Columns"), action: #selector(EditorTextView.alignTableColumns(_:)), keyEquivalent: "")
        format.addItem(withTitle: String(localized: "Table"), action: nil, keyEquivalent: "").submenu = table
        format.addItem(.separator())
        let endings = NSMenu(title: String(localized: "Convert Line Endings"))
        for (index, ending) in EditableText.LineEnding.allCases.enumerated() {
            let entry = NSMenuItem(title: ending.displayName, action: #selector(EditorTextView.convertLineEndings(_:)), keyEquivalent: "")
            entry.tag = index
            endings.addItem(entry)
        }
        format.addItem(withTitle: String(localized: "Convert Line Endings"), action: nil, keyEquivalent: "").submenu = endings

        // View
        let view = submenu(String(localized: "View"), in: main)
        view.addItem(item(String(localized: "Show Sidebar"), #selector(HostWindowController.toggleTableOfContents(_:)), "s", [.command, .control]))
        view.addItem(withTitle: String(localized: "Hide Files"), action: #selector(FolderWindowController.toggleFilesPane(_:)), keyEquivalent: "")
        view.addItem(withTitle: String(localized: "Hide Contents"), action: #selector(FolderWindowController.toggleContentsPane(_:)), keyEquivalent: "")
        view.addItem(withTitle: String(localized: "Files and Contents Side by Side"), action: #selector(FolderWindowController.toggleSideBySide(_:)), keyEquivalent: "")
        view.addItem(withTitle: String(localized: "Sort Files By"), action: nil, keyEquivalent: "").submenu = FilesPaneController.sortMenu(withButtonImage: false)
        view.addItem(withTitle: String(localized: "Show Ignored Files"), action: #selector(FolderWindowController.toggleIgnoredFiles(_:)), keyEquivalent: "")
        view.addItem(.separator())
        view.addItem(withTitle: String(localized: "Actual Size"), action: #selector(DocumentViewController.actualSize(_:)), keyEquivalent: "0")
        view.addItem(withTitle: String(localized: "Zoom In"), action: #selector(DocumentViewController.zoomIn(_:)), keyEquivalent: "+")
        let zoomInAlt = item(String(localized: "Zoom In"), #selector(DocumentViewController.zoomIn(_:)), "=", [.command])
        zoomInAlt.isAlternate = false
        zoomInAlt.isHidden = true
        zoomInAlt.allowsKeyEquivalentWhenHidden = true
        view.addItem(zoomInAlt)
        view.addItem(withTitle: String(localized: "Zoom Out"), action: #selector(DocumentViewController.zoomOut(_:)), keyEquivalent: "-")
        view.addItem(withTitle: String(localized: "Zoom to Fit Width"), action: #selector(DocumentViewController.zoomToFitWidth(_:)), keyEquivalent: "9")
        view.addItem(.separator())
        let appearance = NSMenu(title: String(localized: "Appearance"))
        appearance.addItem(withTitle: String(localized: "System"), action: #selector(DocumentViewController.setAppearanceSystem(_:)), keyEquivalent: "")
        appearance.addItem(withTitle: String(localized: "Light"), action: #selector(DocumentViewController.setAppearanceLight(_:)), keyEquivalent: "")
        appearance.addItem(withTitle: String(localized: "Dark"), action: #selector(DocumentViewController.setAppearanceDark(_:)), keyEquivalent: "")
        view.addItem(withTitle: String(localized: "Appearance"), action: nil, keyEquivalent: "").submenu = appearance
        view.addItem(item(String(localized: "Show Source"), #selector(DocumentViewController.toggleSource(_:)), "u", [.command, .option]))
        view.addItem(item(String(localized: "Edit"), #selector(DocumentViewController.toggleEditMode(_:)), "e", [.command, .shift]))
        view.addItem(item(String(localized: "Show Invisibles"), #selector(DocumentViewController.toggleInvisibles(_:)), "i", [.command, .option]))
        view.addItem(item(String(localized: "Show Properties"), #selector(DocumentViewController.toggleProperties(_:)), "p", [.command, .option]))
        view.addItem(withTitle: String(localized: "Show Word Count"), action: #selector(DocumentViewController.toggleWordCount(_:)), keyEquivalent: "")
        view.addItem(withTitle: String(localized: "Show Cursor in Preview"), action: #selector(DocumentViewController.toggleCursorInPreview(_:)), keyEquivalent: "")
        view.addItem(item(String(localized: "Hide Editor"), #selector(DocumentViewController.toggleEditorPane(_:)), "1", [.command, .control]))
        view.addItem(item(String(localized: "Hide Preview"), #selector(DocumentViewController.togglePreviewPane(_:)), "2", [.command, .control]))
        view.addItem(.separator())
        view.addItem(item(String(localized: "Enter Full Screen"), #selector(NSWindow.toggleFullScreen(_:)), "f", [.command, .control]))

        if AppDelegate.isUITesting {
            // UI tests only: stand in for another app changing the open file.
            view.addItem(.separator())
            view.addItem(item("Simulate External Change", #selector(DocumentViewController.simulateExternalChange(_:)), "x", [.command, .option, .control]))
            view.addItem(item("Simulate git checkout", #selector(DocumentViewController.simulateUncoordinatedReplace(_:)), "g", [.command, .option, .control]))
            view.addItem(item("Simulate Terminal Append", #selector(DocumentViewController.simulateTerminalAppend(_:)), "a", [.command, .option, .control]))
            view.addItem(withTitle: "Run Shortcuts Actions Self-Test", action: #selector(DocumentViewController.runIntentsSelfTest(_:)), keyEquivalent: "")

        }

        // Go (spec §20.4, §20.5)
        let go = submenu(String(localized: "Go"), in: main)
        go.addItem(withTitle: String(localized: "Back"), action: #selector(HostWindowController.navigateBack(_:)), keyEquivalent: "[")
        go.addItem(withTitle: String(localized: "Forward"), action: #selector(HostWindowController.navigateForward(_:)), keyEquivalent: "]")
        go.addItem(.separator())
        go.addItem(item(String(localized: "Open Quickly…"), #selector(HostWindowController.showOpenQuickly(_:)), "o", [.command, .shift]))
        go.addItem(withTitle: String(localized: "Go to Line…"), action: #selector(DocumentViewController.goToLine(_:)), keyEquivalent: "l")

        // Window
        let window = submenu(String(localized: "Window"), in: main)
        window.addItem(withTitle: String(localized: "Minimize"), action: #selector(NSWindow.performMiniaturize(_:)), keyEquivalent: "m")
        window.addItem(withTitle: String(localized: "Zoom"), action: #selector(NSWindow.performZoom(_:)), keyEquivalent: "")
        window.addItem(.separator())
        window.addItem(item(String(localized: "Issues"), #selector(HostWindowController.showLinkReport(_:)), "l", [.command, .option]))
        window.addItem(.separator())
        window.addItem(withTitle: String(localized: "Bring All to Front"), action: #selector(NSApplication.arrangeInFront(_:)), keyEquivalent: "")
        NSApp.windowsMenu = window

        // Help (system adds the search field)
        let help = submenu(String(localized: "Help"), in: main)
        help.addItem(withTitle: String(localized: "\(appName) Help"), action: #selector(AppDelegate.showHelp(_:)), keyEquivalent: "?")
        NSApp.helpMenu = help

        return main
    }

    /// Key equivalents used by more than one menu item (UI tests assert there are none).
    static func duplicateShortcuts(in menu: NSMenu) -> [String] {
        var seen: [String: String] = [:]
        var duplicates: [String] = []
        func visit(_ menu: NSMenu) {
            for item in menu.items {
                if let submenu = item.submenu { visit(submenu) }
                guard !item.keyEquivalent.isEmpty, !item.isHidden || item.allowsKeyEquivalentWhenHidden else { continue }
                let modifiers = item.keyEquivalentModifierMask.intersection([.command, .option, .control, .shift])
                let key = "\(modifiers.rawValue)-\(item.keyEquivalent.lowercased())\(item.keyEquivalent != item.keyEquivalent.lowercased() ? "⇧" : "")"
                if let other = seen[key], other != item.title { duplicates.append("\(other) / \(item.title)") } else { seen[key] = item.title }
            }
        }
        visit(menu)
        return duplicates
    }

    private static func submenu(_ title: String, in parent: NSMenu) -> NSMenu {
        let menu = NSMenu(title: title)
        let item = NSMenuItem(title: title, action: nil, keyEquivalent: "")
        item.submenu = menu
        parent.addItem(item)
        return menu
    }

    private static func item(_ title: String, _ action: Selector, _ key: String, _ modifiers: NSEvent.ModifierFlags) -> NSMenuItem {
        let item = NSMenuItem(title: title, action: action, keyEquivalent: key)
        item.keyEquivalentModifierMask = modifiers
        return item
    }

    private static func finderItem(_ title: String, _ action: NSTextFinder.Action, _ key: String, _ modifiers: NSEvent.ModifierFlags = [.command]) -> NSMenuItem {
        let item = NSMenuItem(title: title, action: #selector(NSResponder.performTextFinderAction(_:)), keyEquivalent: key)
        item.keyEquivalentModifierMask = modifiers
        item.tag = action.rawValue
        return item
    }
}
