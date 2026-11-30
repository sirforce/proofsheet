import AppKit

/// "This file was changed by another app." (spec §18.5): a non-modal bar under the toolbar,
/// shown when the file changes on disk while there are unsaved edits. Nothing is merged; the
/// user keeps their version, takes the other one, or compares them first.
@MainActor
final class ExternalChangeBar: NSTitlebarAccessoryViewController {
    enum Style {
        /// Unsaved edits and a change on disk: the user chooses (spec §18.5).
        case conflict
        /// No unsaved edits: the editor took the other version; this says so and offers Undo.
        case reloaded
        /// Unsaved changes kept from an earlier session (spec §20.1).
        case recovered(Date)
    }

    let style: Style
    var onKeepMine: (() -> Void)?
    var onUseOther: (() -> Void)?
    var onCompare: (() -> Void)?
    var onUndo: (() -> Void)?
    var onDismiss: (() -> Void)?
    var onRestore: (() -> Void)?
    var onDiscard: (() -> Void)?

    init(style: Style) {
        self.style = style
        super.init(nibName: nil, bundle: nil)
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) is not used") }

    override func loadView() {
        if case .recovered(let date) = style { loadRecoveredView(date); return }
        let conflict: Bool = { if case .conflict = style { return true } else { return false } }()
        let icon = NSImageView(image: NSImage(systemSymbolName: conflict ? "exclamationmark.triangle.fill" : "arrow.triangle.2.circlepath",
                                              accessibilityDescription: nil) ?? NSImage())
        icon.contentTintColor = conflict ? .systemOrange : .secondaryLabelColor
        let label = NSTextField(labelWithString: conflict ? String(localized: "This file was changed by another app.")
                                                          : String(localized: "Updated with changes made by another app."))
        label.font = .systemFont(ofSize: NSFont.systemFontSize, weight: .medium)
        let detail = NSTextField(labelWithString: conflict ? String(localized: "You have unsaved changes. Nothing is merged automatically.")
                                                           : String(localized: "Undo brings back the text you had."))
        detail.textColor = .secondaryLabelColor
        detail.lineBreakMode = .byTruncatingTail
        detail.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        func button(_ title: String, _ action: Selector, _ identifier: String) -> NSButton {
            let button = NSButton(title: title, target: self, action: action)
            button.bezelStyle = .push
            button.controlSize = .small
            button.setAccessibilityIdentifier(identifier)
            return button
        }
        let compare = button(String(localized: "Compare…"), #selector(compare(_:)), "CompareVersions")
        let buttons: [NSView]
        if conflict {
            buttons = [compare, button(String(localized: "Use Other Version"), #selector(useOther(_:)), "UseOtherVersion"),
                       button(String(localized: "Keep My Version"), #selector(keepMine(_:)), "KeepMyVersion")]
        } else {
            buttons = [compare, button(String(localized: "Undo"), #selector(undo(_:)), "UndoReload"),
                       button(String(localized: "OK"), #selector(dismissNotice(_:)), "DismissReloadNotice")]
        }
        let stack = NSStackView(views: [icon, label, detail, NSView()] + buttons)
        stack.orientation = .horizontal
        stack.spacing = 8
        stack.edgeInsets = NSEdgeInsets(top: 6, left: 12, bottom: 6, right: 12)
        stack.setHuggingPriority(.defaultLow, for: .horizontal)
        let background = NSVisualEffectView()
        background.material = .headerView
        background.blendingMode = .withinWindow
        stack.translatesAutoresizingMaskIntoConstraints = false
        background.addSubview(stack)
        NSLayoutConstraint.activate([
            stack.topAnchor.constraint(equalTo: background.topAnchor),
            stack.bottomAnchor.constraint(equalTo: background.bottomAnchor),
            stack.leadingAnchor.constraint(equalTo: background.leadingAnchor),
            stack.trailingAnchor.constraint(equalTo: background.trailingAnchor),
        ])
        background.setAccessibilityIdentifier(conflict ? "ExternalChangeBar" : "ReloadNoticeBar")
        background.setAccessibilityElement(true)
        background.setAccessibilityRole(.group)
        background.setAccessibilityLabel(label.stringValue)
        view = background
        layoutAttribute = .bottom
    }

    private func loadRecoveredView(_ date: Date) {
        let icon = NSImageView(image: NSImage(systemSymbolName: "clock.arrow.circlepath", accessibilityDescription: nil) ?? NSImage())
        icon.contentTintColor = .controlAccentColor
        let label = NSTextField(labelWithString: String(localized: "Unsaved changes from \(date.formatted(date: .abbreviated, time: .shortened)) were recovered."))
        label.font = .systemFont(ofSize: NSFont.systemFontSize, weight: .medium)
        let detail = NSTextField(labelWithString: String(localized: "They were never written to the file."))
        detail.textColor = .secondaryLabelColor
        detail.lineBreakMode = .byTruncatingTail
        detail.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        func button(_ title: String, _ action: Selector, _ identifier: String) -> NSButton {
            let button = NSButton(title: title, target: self, action: action)
            button.bezelStyle = .push
            button.controlSize = .small
            button.setAccessibilityIdentifier(identifier)
            return button
        }
        let restore = button(String(localized: "Restore"), #selector(restore(_:)), "RestoreRecovered")
        restore.keyEquivalent = "\r"
        let stack = NSStackView(views: [icon, label, detail, NSView(),
                                        button(String(localized: "Compare…"), #selector(compare(_:)), "CompareRecovered"),
                                        button(String(localized: "Discard"), #selector(discard(_:)), "DiscardRecovered"), restore])
        stack.orientation = .horizontal
        stack.spacing = 8
        stack.edgeInsets = NSEdgeInsets(top: 6, left: 12, bottom: 6, right: 12)
        let background = NSVisualEffectView()
        background.material = .headerView
        background.blendingMode = .withinWindow
        stack.translatesAutoresizingMaskIntoConstraints = false
        background.addSubview(stack)
        NSLayoutConstraint.activate([
            stack.topAnchor.constraint(equalTo: background.topAnchor),
            stack.bottomAnchor.constraint(equalTo: background.bottomAnchor),
            stack.leadingAnchor.constraint(equalTo: background.leadingAnchor),
            stack.trailingAnchor.constraint(equalTo: background.trailingAnchor),
        ])
        background.setAccessibilityIdentifier("RecoveredBar")
        background.setAccessibilityElement(true)
        background.setAccessibilityRole(.group)
        background.setAccessibilityLabel(label.stringValue)
        view = background
        layoutAttribute = .bottom
    }

    @objc private func restore(_ sender: Any?) { onRestore?() }
    @objc private func discard(_ sender: Any?) { onDiscard?() }
    @objc private func keepMine(_ sender: Any?) { onKeepMine?() }
    @objc private func useOther(_ sender: Any?) { onUseOther?() }
    @objc private func compare(_ sender: Any?) { onCompare?() }
    @objc private func undo(_ sender: Any?) { onUndo?() }
    @objc private func dismissNotice(_ sender: Any?) { onDismiss?() }
}
