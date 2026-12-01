import AppKit
import MarkdownRenderKit

/// The find bar (spec §20.3): docked under the toolbar, like Safari's. Search field with a match
/// count, previous / next, Match Case · Whole Word · Regular Expression toggles, and in Edit mode
/// an expandable Replace row. One per document; it follows the document in a folder window.
@MainActor
final class FindBar: NSTitlebarAccessoryViewController, NSSearchFieldDelegate, NSTextFieldDelegate {
    struct Options: Equatable {
        var caseSensitive = false
        var wholeWord = false
        var regex = false
    }

    var onSearch: ((String, Options) -> Void)?
    var onNext: (() -> Void)?
    var onPrevious: (() -> Void)?
    var onReplace: ((String) -> Void)?
    var onReplaceAll: ((String) -> Void)?
    var onClose: (() -> Void)?

    let field = NSSearchField()
    let replaceField = NSTextField()
    private(set) var options = Options()
    /// Replace is offered in Edit mode only.
    var allowsReplace = false { didSet { updateReplaceRow() } }
    private(set) var showsReplace = false

    private let count = NSTextField(labelWithString: "")
    private let disclosure = NSButton()
    private var caseButton: NSButton!
    private var wordButton: NSButton!
    private var regexButton: NSButton!
    private let replaceRow = NSStackView()
    private let rows = NSStackView()
    private var searchTask: Task<Void, Never>?

    override func loadView() {
        disclosure.bezelStyle = .disclosure
        disclosure.setButtonType(.onOff)
        disclosure.title = ""
        disclosure.target = self
        disclosure.action = #selector(toggleReplace(_:))
        disclosure.toolTip = String(localized: "Show Replace (⌥⌘F)")
        disclosure.setAccessibilityLabel(String(localized: "Show Replace"))
        disclosure.setAccessibilityIdentifier("FindBarDisclosure")

        field.placeholderString = String(localized: "Find")
        field.sendsSearchStringImmediately = true
        field.delegate = self
        field.target = self
        field.action = #selector(fieldChanged(_:))
        field.setAccessibilityIdentifier("FindBarField")
        field.widthAnchor.constraint(greaterThanOrEqualToConstant: 220).isActive = true
        // Room for long patterns without stretching across a wide window.
        let preferred = field.widthAnchor.constraint(equalToConstant: 420)
        preferred.priority = .defaultHigh
        preferred.isActive = true
        field.widthAnchor.constraint(lessThanOrEqualToConstant: 520).isActive = true

        count.font = .monospacedDigitSystemFont(ofSize: NSFont.smallSystemFontSize, weight: .regular)
        count.textColor = .secondaryLabelColor
        count.setAccessibilityIdentifier("FindBarCount")
        count.widthAnchor.constraint(greaterThanOrEqualToConstant: 64).isActive = true

        func icon(_ symbol: String, _ label: String, _ action: Selector, _ id: String) -> NSButton {
            let button = NSButton(image: NSImage(systemSymbolName: symbol, accessibilityDescription: label) ?? NSImage(), target: self, action: action)
            button.bezelStyle = .accessoryBarAction
            button.isBordered = true
            button.toolTip = label
            button.setAccessibilityIdentifier(id)
            return button
        }
        func toggle(_ title: String, _ label: String, _ action: Selector, _ id: String) -> NSButton {
            let button = NSButton(title: title, target: self, action: action)
            button.setButtonType(.pushOnPushOff)
            button.bezelStyle = .accessoryBarAction
            button.font = .monospacedSystemFont(ofSize: NSFont.smallSystemFontSize, weight: .semibold)
            button.toolTip = label
            button.setAccessibilityLabel(label)
            button.setAccessibilityIdentifier(id)
            return button
        }
        let previous = icon("chevron.up", String(localized: "Previous (⇧⌘G)"), #selector(previous(_:)), "FindBarPrevious")
        let next = icon("chevron.down", String(localized: "Next (⌘G)"), #selector(next(_:)), "FindBarNext")
        caseButton = toggle("Aa", String(localized: "Match Case"), #selector(optionChanged(_:)), "FindBarMatchCase")
        wordButton = toggle("W", String(localized: "Whole Word"), #selector(optionChanged(_:)), "FindBarWholeWord")
        regexButton = toggle(".*", String(localized: "Regular Expression"), #selector(optionChanged(_:)), "FindBarRegex")
        let done = NSButton(title: String(localized: "Done"), target: self, action: #selector(close(_:)))
        done.bezelStyle = .accessoryBarAction
        done.setAccessibilityIdentifier("FindBarDone")

        let separator = { () -> NSView in
            let line = NSBox()
            line.boxType = .separator
            line.heightAnchor.constraint(equalToConstant: 16).isActive = true
            return line
        }
        let spacer = NSView()
        spacer.setContentHuggingPriority(.init(1), for: .horizontal)
        let findRow = NSStackView(views: [disclosure, field, count, previous, next, separator(), caseButton, wordButton, regexButton, spacer, done])
        findRow.spacing = 6
        findRow.setCustomSpacing(10, after: count)

        replaceField.placeholderString = String(localized: "Replace")
        replaceField.delegate = self
        replaceField.setAccessibilityIdentifier("FindBarReplaceField")
        let replace = NSButton(title: String(localized: "Replace"), target: self, action: #selector(replaceOne(_:)))
        replace.bezelStyle = .accessoryBarAction
        replace.setAccessibilityIdentifier("FindBarReplace")
        let replaceAll = NSButton(title: String(localized: "Replace All"), target: self, action: #selector(replaceAll(_:)))
        replaceAll.bezelStyle = .accessoryBarAction
        replaceAll.setAccessibilityIdentifier("FindBarReplaceAll")
        let indent = NSView()
        indent.widthAnchor.constraint(equalToConstant: 13).isActive = true
        replaceRow.setViews([indent, replaceField, replace, replaceAll], in: .leading)
        replaceRow.spacing = 6
        replaceRow.isHidden = true

        rows.orientation = .vertical
        rows.setViews([findRow, replaceRow], in: .top)
        rows.alignment = .leading
        rows.spacing = 6
        rows.edgeInsets = NSEdgeInsets(top: 6, left: 10, bottom: 6, right: 10)
        rows.translatesAutoresizingMaskIntoConstraints = false
        findRow.widthAnchor.constraint(equalTo: rows.widthAnchor, constant: -20).isActive = true
        // Both fields are in the bar now (a constraint needs a common ancestor).
        replaceField.widthAnchor.constraint(equalTo: field.widthAnchor).isActive = true
        let background = NSVisualEffectView()
        background.material = .headerView
        background.blendingMode = .withinWindow
        background.addSubview(rows)
        NSLayoutConstraint.activate([
            rows.topAnchor.constraint(equalTo: background.topAnchor),
            rows.bottomAnchor.constraint(equalTo: background.bottomAnchor),
            rows.leadingAnchor.constraint(equalTo: background.leadingAnchor),
            rows.trailingAnchor.constraint(equalTo: background.trailingAnchor),
        ])
        background.setAccessibilityElement(true)
        background.setAccessibilityRole(.group)
        background.setAccessibilityLabel(String(localized: "Find"))
        background.setAccessibilityIdentifier("FindBar")
        view = background
        layoutAttribute = .bottom
        updateReplaceRow()
    }

    // MARK: State

    func focus(selectingAll: Bool = true) {
        loadViewIfNeeded()
        view.window?.makeFirstResponder(field)
        if selectingAll { field.currentEditor()?.selectAll(nil) }
    }

    func setReplaceShown(_ shown: Bool) {
        loadViewIfNeeded()
        showsReplace = shown && allowsReplace
        updateReplaceRow()
    }

    func setOptions(_ new: Options) {
        loadViewIfNeeded()
        options = new
        caseButton.state = new.caseSensitive ? .on : .off
        wordButton.state = new.wholeWord ? .on : .off
        regexButton.state = new.regex ? .on : .off
    }

    /// "3 of 12", "No results", or an invalid pattern's reason (with a red outline).
    func showResult(index: Int, count total: Int, error: String?) {
        loadViewIfNeeded()
        if let error {
            count.stringValue = String(localized: "Invalid pattern")
            count.textColor = .systemRed
            field.toolTip = error
            field.wantsLayer = true
            field.layer?.borderColor = NSColor.systemRed.cgColor
            field.layer?.borderWidth = 1
            field.layer?.cornerRadius = 6
        } else {
            count.textColor = .secondaryLabelColor
            field.toolTip = nil
            field.layer?.borderWidth = 0
            count.stringValue = field.stringValue.isEmpty ? "" : total == 0 ? String(localized: "No results") : String(localized: "\(index) of \(total)")
        }
        count.setAccessibilityValue(count.stringValue)
        NSAccessibility.post(element: count, notification: .valueChanged)
    }

    private func updateReplaceRow() {
        guard isViewLoaded else { return }
        disclosure.isHidden = !allowsReplace
        if !allowsReplace { showsReplace = false }
        disclosure.state = showsReplace ? .on : .off
        replaceRow.isHidden = !showsReplace
        // A titlebar accessory keeps its frame height: grow and shrink it with the Replace row.
        rows.layoutSubtreeIfNeeded()
        view.setFrameSize(NSSize(width: view.frame.width, height: rows.fittingSize.height))
    }

    // MARK: Actions

    @objc private func fieldChanged(_ sender: Any?) { scheduleSearch(immediately: false) }

    func controlTextDidChange(_ notification: Notification) {
        if (notification.object as? NSSearchField) === field { scheduleSearch(immediately: false) }
    }

    private func scheduleSearch(immediately: Bool) {
        searchTask?.cancel()
        let query = field.stringValue, options = options
        searchTask = Task { @MainActor [weak self] in
            if !immediately { try? await Task.sleep(for: .milliseconds(100)) }
            guard !Task.isCancelled else { return }
            self?.onSearch?(query, options)
        }
    }

    /// Return = next, ⇧Return = previous, Esc = close (in either field).
    func control(_ control: NSControl, textView: NSTextView, doCommandBy selector: Selector) -> Bool {
        switch selector {
        case #selector(NSResponder.insertNewline(_:)):
            if control === replaceField { replaceOne(nil); return true }
            if NSApp.currentEvent?.modifierFlags.contains(.shift) == true { previous(nil) } else { next(nil) }
            return true
        case #selector(NSResponder.cancelOperation(_:)):
            close(nil)
            return true
        default:
            return false
        }
    }

    @objc private func optionChanged(_ sender: NSButton) {
        options = Options(caseSensitive: caseButton.state == .on, wholeWord: wordButton.state == .on, regex: regexButton.state == .on)
        scheduleSearch(immediately: true)
    }

    @objc private func toggleReplace(_ sender: Any?) {
        setReplaceShown(!showsReplace)
        if showsReplace { view.window?.makeFirstResponder(replaceField) }
    }

    @objc func next(_ sender: Any?) {
        searchTask?.cancel()
        onNext?()
    }

    @objc func previous(_ sender: Any?) {
        searchTask?.cancel()
        onPrevious?()
    }

    @objc private func replaceOne(_ sender: Any?) { onReplace?(replaceField.stringValue) }
    @objc private func replaceAll(_ sender: Any?) { onReplaceAll?(replaceField.stringValue) }
    @objc private func close(_ sender: Any?) { onClose?() }
}
