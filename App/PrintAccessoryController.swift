import AppKit
import MarkdownRenderKit

/// Proofsheet's section of the print panel (spec §8), styled like Safari's: layout
/// options and margins. Every change updates the panel's live preview.
@MainActor
final class PrintAccessoryController: NSViewController, NSPrintPanelAccessorizing {
    private let job: PrintJob
    private let onChange: (PrintOptions) -> Void

    // KVO-observable state (drives the preview through keyPathsForValuesAffectingPreview).
    @objc dynamic var fitToWidth = true
    @objc dynamic var headersAndFooters = true
    @objc dynamic var backgrounds = true
    @objc dynamic var lightAppearance = true
    @objc dynamic var marginPresetIndex = 0
    @objc dynamic var marginTop = 0.5
    @objc dynamic var marginBottom = 0.5
    @objc dynamic var marginLeft = 0.5
    @objc dynamic var marginRight = 0.5
    /// Bumped when the print layout finished updating (asynchronously), to refresh the preview.
    @objc dynamic var layoutVersion = 0
    /// 0 = entire document, 1 = selected text (only offered when text is selected).
    @objc dynamic var contentIndex = 0
    private let offersSelection: Bool
    var onContentChange: ((Bool) -> Void)?

    private let presets = PrintOptions.MarginPreset.allCases
    private var customFields: NSGridView!
    private var observations: [NSKeyValueObservation] = []
    private var printInfoObservations: [NSKeyValueObservation] = []

    /// Inches or centimeters, following the user's region.
    private let usesMetric = Locale.current.measurementSystem != .us
    private var unitName: String { usesMetric ? String(localized: "cm") : String(localized: "in") }
    private var pointsPerUnit: Double { usesMetric ? 72 / 2.54 : 72 }

    init(job: PrintJob, offersSelection: Bool = false, onChange: @escaping (PrintOptions) -> Void) {
        self.job = job
        self.offersSelection = offersSelection
        self.onChange = onChange
        super.init(nibName: nil, bundle: nil)
        title = MarkdownRenderKit.displayName
        load(from: job.options)
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) is not used") }

    private func load(from options: PrintOptions) {
        fitToWidth = options.fitToPageWidth
        headersAndFooters = options.headersAndFooters
        backgrounds = options.backgrounds
        lightAppearance = options.lightAppearance
        marginPresetIndex = presets.firstIndex(of: options.marginPreset) ?? 0
        let margins = options.margins
        marginTop = margins.top / pointsPerUnit
        marginBottom = margins.bottom / pointsPerUnit
        marginLeft = margins.left / pointsPerUnit
        marginRight = margins.right / pointsPerUnit
    }

    var currentOptions: PrintOptions {
        var options = PrintOptions()
        options.fitToPageWidth = fitToWidth
        options.headersAndFooters = headersAndFooters
        options.backgrounds = backgrounds
        options.lightAppearance = lightAppearance
        options.marginPreset = presets[marginPresetIndex]
        options.customMargins = PrintMargins(top: marginTop * pointsPerUnit, bottom: marginBottom * pointsPerUnit,
                                             left: marginLeft * pointsPerUnit, right: marginRight * pointsPerUnit)
        return options
    }

    // MARK: View

    override func loadView() {
        func checkbox(_ title: String, _ key: String) -> NSButton {
            let button = NSButton(checkboxWithTitle: title, target: nil, action: nil)
            button.bind(.value, to: self, withKeyPath: key, options: nil)
            return button
        }

        let popup = NSPopUpButton(frame: .zero, pullsDown: false)
        for preset in presets {
            let item = NSMenuItem(title: describe(preset), action: nil, keyEquivalent: "")
            popup.menu?.addItem(item)
        }
        popup.bind(.selectedIndex, to: self, withKeyPath: "marginPresetIndex", options: nil)
        popup.setAccessibilityLabel(String(localized: "Margins"))

        func field(_ key: String, _ label: String) -> NSTextField {
            let field = NSTextField()
            let formatter = NumberFormatter()
            formatter.numberStyle = .decimal
            formatter.maximumFractionDigits = 2
            formatter.minimum = 0
            formatter.maximum = usesMetric ? 10 : 4
            field.formatter = formatter
            field.alignment = .right
            field.controlSize = .small
            field.widthAnchor.constraint(equalToConstant: 56).isActive = true
            field.bind(.value, to: self, withKeyPath: key, options: [.continuouslyUpdatesValue: false])
            field.setAccessibilityLabel(label)
            return field
        }
        func small(_ text: String) -> NSTextField {
            let label = NSTextField(labelWithString: text)
            label.font = .systemFont(ofSize: NSFont.smallSystemFontSize)
            label.textColor = .secondaryLabelColor
            return label
        }
        customFields = NSGridView(views: [
            [small(String(localized: "Top:")), field("marginTop", String(localized: "Top margin")), small(String(localized: "Bottom:")), field("marginBottom", String(localized: "Bottom margin")), small(unitName)],
            [small(String(localized: "Left:")), field("marginLeft", String(localized: "Left margin")), small(String(localized: "Right:")), field("marginRight", String(localized: "Right margin")), small(unitName)],
        ])
        customFields.rowSpacing = 6
        customFields.columnSpacing = 6
        // Always visible (Pages/Word style): fields show the current margins, and editing one
        // switches the preset to Custom.

        var rows: [[NSView]] = []
        if offersSelection {
            // macOS 27's native "Selection" option selects pages in the preview sidebar, so
            // printing the selected text is offered here.
            let contentPopup = NSPopUpButton(frame: .zero, pullsDown: false)
            contentPopup.addItems(withTitles: [String(localized: "Entire Document"), String(localized: "Selected Text")])
            contentPopup.bind(.selectedIndex, to: self, withKeyPath: "contentIndex", options: nil)
            contentPopup.setAccessibilityLabel(String(localized: "Print"))
            rows.append([NSTextField(labelWithString: String(localized: "Print:")), contentPopup])
        }
        let grid = NSGridView(views: rows + [
            [NSGridCell.emptyContentView, checkbox(String(localized: "Fit content to page width"), "fitToWidth")],
            [NSGridCell.emptyContentView, checkbox(String(localized: "Print headers and footers"), "headersAndFooters")],
            [NSGridCell.emptyContentView, checkbox(String(localized: "Print backgrounds"), "backgrounds")],
            [NSGridCell.emptyContentView, checkbox(String(localized: "Use light appearance"), "lightAppearance")],
            [NSTextField(labelWithString: String(localized: "Margins:")), popup],
            [NSGridCell.emptyContentView, customFields],
        ])
        grid.column(at: 0).xPlacement = .trailing
        grid.rowSpacing = 8
        grid.columnSpacing = 8
        grid.translatesAutoresizingMaskIntoConstraints = false

        let container = NSView()
        container.addSubview(grid)
        NSLayoutConstraint.activate([
            grid.topAnchor.constraint(equalTo: container.topAnchor, constant: 12),
            grid.bottomAnchor.constraint(equalTo: container.bottomAnchor, constant: -12),
            grid.leadingAnchor.constraint(equalTo: container.leadingAnchor, constant: 20),
            grid.trailingAnchor.constraint(lessThanOrEqualTo: container.trailingAnchor, constant: -20),
        ])
        view = container
        sizeToFit()

        observations = [
            observe(\.fitToWidth) { c, _ in MainActor.assumeIsolated { c.changed() } }, observe(\.headersAndFooters) { c, _ in MainActor.assumeIsolated { c.changed() } },
            observe(\.backgrounds) { c, _ in MainActor.assumeIsolated { c.changed() } }, observe(\.lightAppearance) { c, _ in MainActor.assumeIsolated { c.changed() } },
            observe(\.marginPresetIndex) { c, _ in MainActor.assumeIsolated { c.presetChanged() } },
            observe(\.contentIndex) { c, _ in MainActor.assumeIsolated { c.onContentChange?(c.contentIndex == 1) } },
            observe(\.marginTop) { c, _ in MainActor.assumeIsolated { c.customChanged() } }, observe(\.marginBottom) { c, _ in MainActor.assumeIsolated { c.customChanged() } },
            observe(\.marginLeft) { c, _ in MainActor.assumeIsolated { c.customChanged() } }, observe(\.marginRight) { c, _ in MainActor.assumeIsolated { c.customChanged() } },
        ]
        observePrintInfo(job.printInfo)
    }

    /// The panel hands its accessories the print info it is editing; its preview is drawn from
    /// that object, so margins and options must be applied there, not to a copy.
    override var representedObject: Any? {
        didSet {
            guard let info = representedObject as? NSPrintInfo, info !== job.printInfo else { return }
            observePrintInfo(info)
            Task { @MainActor in
                await job.adopt(panelPrintInfo: info)
                layoutVersion += 1
            }
        }
    }

    /// Paper size and orientation chosen in the panel itself.
    private func observePrintInfo(_ info: NSPrintInfo) {
        printInfoObservations = [
            // Only real changes (the job re-sets the same paper size to refresh the panel's page count).
            info.observe(\.paperSize, options: [.old, .new]) { [weak self] _, change in
                guard change.oldValue != change.newValue else { return }
                Task { @MainActor in await self?.printInfoChanged() }
            },
            info.observe(\.orientation, options: [.old, .new]) { [weak self] _, change in
                guard change.oldValue != change.newValue else { return }
                Task { @MainActor in await self?.printInfoChanged() }
            },
            // Another printer has a different printable area.
            info.observe(\.printer, options: [.old, .new]) { [weak self] _, change in
                guard change.oldValue?.name != change.newValue?.name else { return }
                Task { @MainActor in await self?.printInfoChanged() }
            },
        ]
    }

    /// The print panel lays accessories out by their frame, so give the view its fitting size.
    private func sizeToFit() {
        view.layoutSubtreeIfNeeded()
        let size = view.fittingSize
        view.setFrameSize(size)
        preferredContentSize = size
    }

    private func describe(_ preset: PrintOptions.MarginPreset) -> String {
        guard let margins = preset.margins else { return String(localized: "Custom…") }
        let value = margins.top / pointsPerUnit
        let formatted = value.formatted(.number.precision(.fractionLength(0...2)))
        return "\(preset.title) (\(formatted) \(unitName))"
    }

    private var suppressCustom = false

    private func presetChanged() {
        let preset = presets[marginPresetIndex]
        if let margins = preset.margins {
            suppressCustom = true
            marginTop = margins.top / pointsPerUnit
            marginBottom = margins.bottom / pointsPerUnit
            marginLeft = margins.left / pointsPerUnit
            marginRight = margins.right / pointsPerUnit
            suppressCustom = false
        }
        changed()
    }

    private func customChanged() {
        guard !suppressCustom else { return }
        if presets[marginPresetIndex] != .custom { marginPresetIndex = presets.firstIndex(of: .custom) ?? 3 }
        changed()
    }

    private func changed() {
        let options = currentOptions
        onChange(options)
        Task { @MainActor in
            await job.update(options: options)
            layoutVersion += 1
        }
    }

    private func printInfoChanged() async {
        await job.printInfoDidChange()
        layoutVersion += 1
    }

    // MARK: NSPrintPanelAccessorizing

    func localizedSummaryItems() -> [[NSPrintPanel.AccessorySummaryKey: String]] {
        let preset = presets[marginPresetIndex]
        let margins: String = preset == .custom
            ? String(localized: "Custom (\(marginTop.formatted()), \(marginBottom.formatted()), \(marginLeft.formatted()), \(marginRight.formatted()) \(unitName))")
            : describe(preset)
        func onOff(_ value: Bool) -> String { value ? String(localized: "On") : String(localized: "Off") }
        return [
            [.itemName: String(localized: "Fit Content to Page Width"), .itemDescription: onOff(fitToWidth)],
            [.itemName: String(localized: "Headers and Footers"), .itemDescription: onOff(headersAndFooters)],
            [.itemName: String(localized: "Backgrounds"), .itemDescription: onOff(backgrounds)],
            [.itemName: String(localized: "Appearance"), .itemDescription: lightAppearance ? String(localized: "Light") : String(localized: "Dark")],
            [.itemName: String(localized: "Margins"), .itemDescription: margins],
        ]
    }

    func keyPathsForValuesAffectingPreview() -> Set<String> {
        // Only "the new layout is ready": option changes re-lay out the pages asynchronously,
        // and refreshing on the option itself made AppKit read the old page count.
        ["layoutVersion"]
    }
}
