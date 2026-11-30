import AppKit

/// "This file was changed by another app." (spec §18.5): a non-modal bar under the toolbar,
/// shown when the file changes on disk while there are unsaved edits. Nothing is merged; the
/// user keeps their version, takes the other one, or compares them first.
@MainActor
final class ExternalChangeBar: NSTitlebarAccessoryViewController {
    var onKeepMine: (() -> Void)?
    var onUseOther: (() -> Void)?
    var onCompare: (() -> Void)?

    override func loadView() {
        let icon = NSImageView(image: NSImage(systemSymbolName: "exclamationmark.triangle.fill", accessibilityDescription: nil) ?? NSImage())
        icon.contentTintColor = .systemOrange
        let label = NSTextField(labelWithString: String(localized: "This file was changed by another app."))
        label.font = .systemFont(ofSize: NSFont.systemFontSize, weight: .medium)
        let detail = NSTextField(labelWithString: String(localized: "You have unsaved changes. Nothing is merged automatically."))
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
        let other = button(String(localized: "Use Other Version"), #selector(useOther(_:)), "UseOtherVersion")
        let mine = button(String(localized: "Keep My Version"), #selector(keepMine(_:)), "KeepMyVersion")
        mine.keyEquivalent = ""
        let stack = NSStackView(views: [icon, label, detail, NSView(), compare, other, mine])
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
        background.setAccessibilityIdentifier("ExternalChangeBar")
        background.setAccessibilityElement(true)
        background.setAccessibilityRole(.group)
        background.setAccessibilityLabel(label.stringValue)
        view = background
        layoutAttribute = .bottom
    }

    @objc private func keepMine(_ sender: Any?) { onKeepMine?() }
    @objc private func useOther(_ sender: Any?) { onUseOther?() }
    @objc private func compare(_ sender: Any?) { onCompare?() }
}
