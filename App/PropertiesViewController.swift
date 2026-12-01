import AppKit
import MarkdownRenderKit

/// Properties (spec §19.6): the front matter above the editor as key/value rows. Editing a row
/// changes only that value in the source (one Undo); complex values are shown read-only with a
/// way to jump to them.
final class PropertiesViewController: NSViewController, NSTextFieldDelegate, NSTokenFieldDelegate {
    var onSetScalar: ((FrontMatterProperties.Property, String) -> Void)?
    var onSetList: ((FrontMatterProperties.Property, [String]) -> Void)?
    var onAdd: ((String, String) -> Void)?
    var onReveal: ((Int) -> Void)?

    private let grid = NSGridView()
    private let message = NSTextField(labelWithString: "")
    private var matter: FrontMatterProperties?
    /// The property behind each editable field.
    private var fieldProperties: [ObjectIdentifier: FrontMatterProperties.Property] = [:]
    private let newKey = NSTextField()
    private let newValue = NSTextField()

    override func loadView() {
        let box = NSVisualEffectView()
        box.material = .headerView
        grid.columnSpacing = 8
        grid.rowSpacing = 4
        grid.xPlacement = .fill
        grid.rowAlignment = .firstBaseline
        message.textColor = .secondaryLabelColor
        message.font = .systemFont(ofSize: NSFont.smallSystemFontSize)
        let scroll = NSScrollView()
        scroll.drawsBackground = false
        scroll.hasVerticalScroller = true
        scroll.autohidesScrollers = true
        let document = FlippedView()
        document.translatesAutoresizingMaskIntoConstraints = false
        grid.translatesAutoresizingMaskIntoConstraints = false
        document.addSubview(grid)
        scroll.documentView = document
        for view in [scroll, message] as [NSView] {
            view.translatesAutoresizingMaskIntoConstraints = false
            box.addSubview(view)
        }
        NSLayoutConstraint.activate([
            grid.topAnchor.constraint(equalTo: document.topAnchor, constant: 8),
            grid.leadingAnchor.constraint(equalTo: document.leadingAnchor, constant: 12),
            // The grid has a fixed content width; pinned edge to edge it held the whole editor
            // pane at that width (even hidden). It may be narrower than the pane, and fills it when it can.
            grid.trailingAnchor.constraint(lessThanOrEqualTo: document.trailingAnchor, constant: -12),
            grid.trailingAnchor.constraint(equalTo: document.trailingAnchor, constant: -12).withPriority(.init(249)),
            grid.bottomAnchor.constraint(equalTo: document.bottomAnchor, constant: -8),
            document.widthAnchor.constraint(equalTo: scroll.contentView.widthAnchor),
            scroll.topAnchor.constraint(equalTo: box.topAnchor),
            scroll.leadingAnchor.constraint(equalTo: box.leadingAnchor),
            scroll.trailingAnchor.constraint(equalTo: box.trailingAnchor),
            scroll.bottomAnchor.constraint(equalTo: message.topAnchor),
            message.leadingAnchor.constraint(equalTo: box.leadingAnchor, constant: 12),
            message.trailingAnchor.constraint(equalTo: box.trailingAnchor, constant: -12),
            message.bottomAnchor.constraint(equalTo: box.bottomAnchor, constant: -6),
            box.heightAnchor.constraint(lessThanOrEqualToConstant: 220),
            scroll.heightAnchor.constraint(equalTo: document.heightAnchor).withPriority(.defaultLow),
        ])
        box.setAccessibilityElement(true)
        box.setAccessibilityRole(.group)
        box.setAccessibilityLabel(String(localized: "Properties"))
        box.setAccessibilityIdentifier("PropertiesPanel")
        newKey.placeholderString = String(localized: "New property")
        newKey.setAccessibilityIdentifier("NewPropertyKey")
        newValue.placeholderString = String(localized: "Value")
        newValue.setAccessibilityIdentifier("NewPropertyValue")
        newValue.delegate = self
        view = box
    }

    /// True while one of the fields is being edited (refreshes wait).
    var isEditingField: Bool {
        guard let editor = view.window?.firstResponder as? NSText, let field = editor.delegate as? NSView else { return false }
        return field.isDescendant(of: view)
    }

    func update(_ matter: FrontMatterProperties?) {
        loadViewIfNeeded()
        guard !isEditingField, matter != self.matter || grid.numberOfRows == 0 else { return }
        self.matter = matter
        fieldProperties = [:]
        while grid.numberOfRows > 0 { grid.removeRow(at: 0) }
        guard let matter else {
            message.stringValue = String(localized: "This file has no front matter.")
            return
        }
        message.stringValue = matter.format == .toml ? String(localized: "TOML front matter is read-only here; edit it in the source.") : ""
        for property in matter.properties {
            let key = NSTextField(labelWithString: property.key + ":")
            key.alignment = .right
            key.textColor = .secondaryLabelColor
            grid.addRow(with: [key, control(for: property)])
        }
        if matter.format == .yaml {
            newKey.stringValue = ""
            newValue.stringValue = ""
            newKey.nextKeyView = newValue // Tab from the new key goes to its value
            grid.addRow(with: [newKey, newValue])
        }
        grid.column(at: 0).width = 110
        if grid.numberOfColumns > 1 { grid.column(at: 1).xPlacement = .fill }
    }

    private func control(for property: FrontMatterProperties.Property) -> NSView {
        switch property.value {
        case .scalar(let scalar):
            let field = NSTextField(string: scalar.value)
            field.delegate = self
            field.setAccessibilityLabel(property.key)
            field.setAccessibilityIdentifier("Property-" + property.key)
            fieldProperties[ObjectIdentifier(field)] = property
            return field
        case .flowList(let items, _), .blockList(let items, _, _):
            let field = NSTokenField()
            field.objectValue = items.map(\.value)
            field.tokenizingCharacterSet = CharacterSet(charactersIn: ",")
            // One line that scrolls: a wrapped second line had no room in the row and was hidden.
            field.cell?.wraps = false
            field.cell?.isScrollable = true
            field.delegate = self
            field.setAccessibilityLabel(property.key)
            field.setAccessibilityIdentifier("Property-" + property.key)
            fieldProperties[ObjectIdentifier(field)] = property
            return field
        case .readOnly(let text):
            let label = NSTextField(labelWithString: text.replacingOccurrences(of: "\n", with: " ⏎ "))
            label.font = .monospacedSystemFont(ofSize: NSFont.smallSystemFontSize, weight: .regular)
            label.textColor = .secondaryLabelColor
            label.lineBreakMode = .byTruncatingTail
            label.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
            let button = NSButton(title: String(localized: "Edit in Source"), target: self, action: #selector(reveal(_:)))
            button.controlSize = .small
            button.bezelStyle = .push
            button.tag = property.line
            let stack = NSStackView(views: [label, button])
            stack.setAccessibilityLabel(String(localized: "\(property.key), edit in source"))
            return stack
        }
    }

    @objc private func reveal(_ sender: NSButton) { onReveal?(sender.tag) }

    /// A field finished editing (Return, Tab or clicking away): one edit if its value changed.
    func controlTextDidEndEditing(_ notification: Notification) {
        guard let field = notification.object as? NSTextField else { return }
        if field === newValue || field === newKey {
            let key = newKey.stringValue.trimmingCharacters(in: .whitespaces)
            guard field === newValue, !key.isEmpty else { return }
            onAdd?(key, newValue.stringValue)
            return
        }
        guard let property = fieldProperties[ObjectIdentifier(field)] else { return }
        if let tokens = field as? NSTokenField {
            let values = (tokens.objectValue as? [Any] ?? []).map { "\($0)".trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty }
            if case .flowList(let items, _) = property.value, items.map(\.value) == values { return }
            if case .blockList(let items, _, _) = property.value, items.map(\.value) == values { return }
            onSetList?(property, values)
        } else if case .scalar(let scalar) = property.value, scalar.value != field.stringValue {
            onSetScalar?(property, field.stringValue)
        }
    }
}

/// A flipped document view so the rows start at the top of the scroll view.
private final class FlippedView: NSView {
    override var isFlipped: Bool { true }
}

private extension NSLayoutConstraint {
    func withPriority(_ priority: NSLayoutConstraint.Priority) -> NSLayoutConstraint {
        self.priority = priority
        return self
    }
}
