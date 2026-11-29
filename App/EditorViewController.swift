import AppKit
import MarkdownRenderKit

/// The editor's text view (spec §18.3): plain text only, every automatic substitution off,
/// Return and Tab follow the file's own conventions. Every change is an ordinary undoable
/// text edit, so the buffer only ever differs from the file where the user typed.
final class EditorTextView: NSTextView {
    /// The ending new lines get (the file's dominant one).
    var lineEnding = EditableText.LineEnding.lf
    var indentation = EditorAssist.Indentation.tabs
    var continueLists = true

    /// Turns off everything that could change characters the user didn't type.
    func configureForPlainTextEditing() {
        isRichText = false
        importsGraphics = false
        allowsImageEditing = false
        usesFontPanel = false
        usesRuler = false
        allowsUndo = true
        isAutomaticQuoteSubstitutionEnabled = false
        isAutomaticDashSubstitutionEnabled = false
        isAutomaticTextReplacementEnabled = false
        isAutomaticSpellingCorrectionEnabled = false
        isAutomaticTextCompletionEnabled = false
        isAutomaticLinkDetectionEnabled = false
        isAutomaticDataDetectionEnabled = false
        smartInsertDeleteEnabled = false
        isGrammarCheckingEnabled = false
        isContinuousSpellCheckingEnabled = true // underline only; corrections are the user's choice
        displaysLinkToolTips = false
        usesFindBar = true
        isIncrementalSearchingEnabled = true
        writingToolsBehavior = .limited
        allowedWritingToolsResultOptions = [.plainText]
        textContainerInset = NSSize(width: 12, height: 14)
        isVerticallyResizable = true
        isHorizontallyResizable = false
        autoresizingMask = [.width]
        textContainer?.widthTracksTextView = true
        setAccessibilityIdentifier("MarkdownEditor")
        setAccessibilityLabel(String(localized: "Markdown source"))
    }

    // MARK: Typing rules

    override func insertNewline(_ sender: Any?) {
        guard isEditable else { return }
        let text = string as NSString
        let selection = selectedRange()
        let lineStart = text.lineRange(for: NSRange(location: selection.location, length: 0)).location
        let before = text.substring(with: NSRange(location: lineStart, length: selection.location - lineStart))
        switch EditorAssist.newline(lineBeforeCursor: before, lineEnding: lineEnding.rawValue, continueLists: continueLists) {
        case .insert(let insertion):
            insertText(insertion, replacementRange: selection)
        case .endList(let markerLength):
            // Remove only the marker; the line becomes empty and the list ends.
            let range = NSRange(location: selection.location - markerLength, length: markerLength + selection.length)
            insertText("", replacementRange: range)
        }
    }

    override func insertNewlineIgnoringFieldEditor(_ sender: Any?) { insertNewline(sender) }

    override func insertTab(_ sender: Any?) {
        guard isEditable else { return }
        insertText(indentation.text, replacementRange: selectedRange())
    }

    // MARK: Paste: plain text only (spec §18.4)

    override var readablePasteboardTypes: [NSPasteboard.PasteboardType] { [.string] }

    override func paste(_ sender: Any?) { pastePlainText() }
    override func pasteAsPlainText(_ sender: Any?) { pastePlainText() }
    override func pasteAsRichText(_ sender: Any?) { pastePlainText() }

    private func pastePlainText() {
        guard isEditable, let pasted = NSPasteboard.general.string(forType: .string) else { return }
        let selection = selectedRange()
        // Pasting a URL over a selection makes a link.
        if selection.length > 0, let url = URL(string: pasted.trimmingCharacters(in: .whitespacesAndNewlines)),
           let scheme = url.scheme?.lowercased(), ["http", "https", "mailto"].contains(scheme) {
            let label = (string as NSString).substring(with: selection)
            insertText("[\(label)](\(pasted.trimmingCharacters(in: .whitespacesAndNewlines)))", replacementRange: selection)
            return
        }
        insertText(pasted, replacementRange: selection)
    }
}

/// The source pane of Edit mode (spec §18.4).
final class EditorViewController: NSViewController, NSTextViewDelegate {
    let textView = EditorTextView(usingTextLayoutManager: true)
    private let banner = NSTextField(wrappingLabelWithString: "")
    private let bannerBox = NSVisualEffectView()
    /// Called after every change to the text (for the live preview and the document).
    var onTextChange: (() -> Void)?

    override func loadView() {
        let scroll = NSScrollView()
        scroll.hasVerticalScroller = true
        scroll.autohidesScrollers = true
        scroll.borderType = .noBorder
        scroll.drawsBackground = true
        textView.configureForPlainTextEditing()
        textView.delegate = self
        textView.font = Self.editorFont()
        textView.textColor = .textColor
        textView.backgroundColor = .textBackgroundColor
        textView.minSize = NSSize(width: 0, height: 0)
        textView.maxSize = NSSize(width: CGFloat.greatestFiniteMagnitude, height: CGFloat.greatestFiniteMagnitude)
        scroll.documentView = textView

        // Read-only explanation (spec §18.1 "fail safe").
        banner.font = .systemFont(ofSize: NSFont.smallSystemFontSize)
        banner.textColor = .secondaryLabelColor
        banner.translatesAutoresizingMaskIntoConstraints = false
        bannerBox.material = .headerView
        bannerBox.translatesAutoresizingMaskIntoConstraints = false
        bannerBox.addSubview(banner)
        bannerBox.isHidden = true

        let root = NSView()
        scroll.translatesAutoresizingMaskIntoConstraints = false
        root.addSubview(scroll)
        root.addSubview(bannerBox)
        NSLayoutConstraint.activate([
            bannerBox.topAnchor.constraint(equalTo: root.safeAreaLayoutGuide.topAnchor),
            bannerBox.leadingAnchor.constraint(equalTo: root.leadingAnchor),
            bannerBox.trailingAnchor.constraint(equalTo: root.trailingAnchor),
            banner.topAnchor.constraint(equalTo: bannerBox.topAnchor, constant: 8),
            banner.bottomAnchor.constraint(equalTo: bannerBox.bottomAnchor, constant: -8),
            banner.leadingAnchor.constraint(equalTo: bannerBox.leadingAnchor, constant: 14),
            banner.trailingAnchor.constraint(equalTo: bannerBox.trailingAnchor, constant: -14),
            scroll.topAnchor.constraint(equalTo: root.topAnchor),
            scroll.bottomAnchor.constraint(equalTo: root.bottomAnchor),
            scroll.leadingAnchor.constraint(equalTo: root.leadingAnchor),
            scroll.trailingAnchor.constraint(equalTo: root.trailingAnchor),
        ])
        view = root
    }

    /// SF Mono at the system's text size by default.
    static func editorFont() -> NSFont {
        .monospacedSystemFont(ofSize: NSFont.systemFontSize, weight: .regular)
    }

    /// Loads the file's text. Editable only when the file can be saved byte for byte.
    func load(text: String, readOnlyReason: String?) {
        _ = view
        textView.string = text
        textView.lineEnding = EditableText.dominantLineEnding(in: text)
        textView.indentation = EditorAssist.indentation(of: text)
        textView.isEditable = readOnlyReason == nil
        textView.undoManager?.removeAllActions()
        banner.stringValue = readOnlyReason.map { String(localized: "Read only: \($0)") } ?? ""
        bannerBox.isHidden = readOnlyReason == nil
        textView.setSelectedRange(NSRange(location: 0, length: 0))
        textView.scrollRangeToVisible(NSRange(location: 0, length: 0))
    }

    /// Replaces the text after an external change, keeping the cursor and scroll position.
    func replaceTextKeepingPosition(_ text: String) {
        let selection = textView.selectedRange()
        let visible = textView.enclosingScrollView?.contentView.bounds.origin ?? .zero
        textView.string = text
        textView.lineEnding = EditableText.dominantLineEnding(in: text)
        textView.indentation = EditorAssist.indentation(of: text)
        let length = (text as NSString).length
        textView.setSelectedRange(NSRange(location: min(selection.location, length), length: 0))
        textView.enclosingScrollView?.contentView.scroll(to: visible)
    }

    var text: String { textView.string }

    func textDidChange(_ notification: Notification) {
        onTextChange?()
    }

    // Spec §18.3: Writing Tools and other tools may only change the selection, through Undo.
    func textView(_ textView: NSTextView, shouldChangeTextIn affectedCharRange: NSRange, replacementString: String?) -> Bool {
        textView.isEditable
    }
}
