import AppKit

/// The editor's header bar (spec §20.1): file name with an unsaved-changes dot, the Autosave
/// switch, save status, and Close Editor.
@MainActor
final class EditorHeaderView: NSVisualEffectView {
    var onClose: (() -> Void)?
    var onAutosaveChange: ((Bool) -> Void)?

    private let nameLabel = NSTextField(labelWithString: "")
    private let editedDot = NSImageView()
    private let autosaveSwitch = NSSwitch()
    private let statusLabel = NSTextField(labelWithString: "")
    private let closeButton = NSButton()
    private var savedAt: Date?
    private var autosave = false
    private var edited = false
    private var timer: Timer?

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        material = .headerView
        blendingMode = .withinWindow

        nameLabel.font = .systemFont(ofSize: NSFont.systemFontSize, weight: .semibold)
        nameLabel.lineBreakMode = .byTruncatingMiddle
        nameLabel.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        editedDot.image = NSImage(systemSymbolName: "circle.fill", accessibilityDescription: String(localized: "Unsaved changes"))
        editedDot.symbolConfiguration = .init(pointSize: 7, weight: .regular)
        editedDot.contentTintColor = .secondaryLabelColor
        editedDot.isHidden = true

        let autosaveLabel = NSTextField(labelWithString: String(localized: "Autosave"))
        autosaveLabel.font = .systemFont(ofSize: NSFont.smallSystemFontSize)
        autosaveLabel.textColor = .secondaryLabelColor
        autosaveSwitch.controlSize = .mini
        autosaveSwitch.target = self
        autosaveSwitch.action = #selector(autosaveChanged(_:))
        autosaveSwitch.setAccessibilityLabel(String(localized: "Autosave"))
        autosaveSwitch.setAccessibilityIdentifier("AutosaveSwitch")
        autosaveSwitch.toolTip = String(localized: "Save automatically as you type")

        statusLabel.font = .systemFont(ofSize: NSFont.smallSystemFontSize)
        statusLabel.textColor = .secondaryLabelColor
        statusLabel.setAccessibilityIdentifier("SaveStatus")

        closeButton.image = NSImage(systemSymbolName: "xmark", accessibilityDescription: String(localized: "Close Editor"))
        closeButton.isBordered = false
        closeButton.bezelStyle = .accessoryBarAction
        closeButton.target = self
        closeButton.action = #selector(close(_:))
        closeButton.toolTip = String(localized: "Close Editor (⇧⌘E)")
        closeButton.setAccessibilityIdentifier("CloseEditor")

        let spacer = NSView()
        spacer.setContentHuggingPriority(.init(1), for: .horizontal)
        let stack = NSStackView(views: [nameLabel, editedDot, spacer, statusLabel, autosaveLabel, autosaveSwitch, closeButton])
        stack.orientation = .horizontal
        // Stretch with the editor pane; never hold the split at the header's own width.
        stack.setHuggingPriority(.init(1), for: .horizontal)
        stack.spacing = 8
        stack.setCustomSpacing(4, after: nameLabel)
        stack.setCustomSpacing(14, after: statusLabel)
        stack.setCustomSpacing(14, after: autosaveSwitch)
        stack.edgeInsets = NSEdgeInsets(top: 0, left: 12, bottom: 0, right: 8)
        stack.translatesAutoresizingMaskIntoConstraints = false
        addSubview(stack)
        let line = NSBox()
        line.boxType = .separator
        line.translatesAutoresizingMaskIntoConstraints = false
        addSubview(line)
        NSLayoutConstraint.activate([
            heightAnchor.constraint(equalToConstant: 30),
            stack.leadingAnchor.constraint(equalTo: leadingAnchor),
            stack.trailingAnchor.constraint(equalTo: trailingAnchor),
            stack.centerYAnchor.constraint(equalTo: centerYAnchor),
            line.leadingAnchor.constraint(equalTo: leadingAnchor),
            line.trailingAnchor.constraint(equalTo: trailingAnchor),
            line.bottomAnchor.constraint(equalTo: bottomAnchor),
        ])
        setAccessibilityElement(true)
        setAccessibilityRole(.group)
        setAccessibilityLabel(String(localized: "Editor"))
        setAccessibilityIdentifier("EditorHeader")
        // "2 min ago" stays current.
        timer = Timer.scheduledTimer(withTimeInterval: 30, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { self?.refreshStatus() }
        }
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("init(coder:) is not supported") }

    isolated deinit { timer?.invalidate() }

    func update(name: String, edited: Bool, autosave: Bool) {
        nameLabel.stringValue = name
        self.edited = edited
        self.autosave = autosave
        editedDot.isHidden = !edited
        autosaveSwitch.state = autosave ? .on : .off
        refreshStatus()
    }

    func didSave() {
        savedAt = Date()
        refreshStatus()
    }

    private func refreshStatus() {
        let status: String
        if autosave {
            if edited {
                status = String(localized: "Saving…")
            } else if let savedAt {
                let ago = Date().timeIntervalSince(savedAt) < 60 ? String(localized: "just now")
                    : RelativeDateTimeFormatter().localizedString(for: savedAt, relativeTo: Date())
                status = "✓ " + String(localized: "Autosaved \(ago)")
            } else {
                status = "✓ " + String(localized: "Autosave on")
            }
        } else {
            status = edited ? String(localized: "Unsaved changes · ⌘S to save") : ""
        }
        statusLabel.stringValue = status
        statusLabel.setAccessibilityValue(status)
    }

    @objc private func autosaveChanged(_ sender: NSSwitch) { onAutosaveChange?(sender.state == .on) }
    @objc private func close(_ sender: Any?) { onClose?() }
}
