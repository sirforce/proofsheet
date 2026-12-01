import AppKit
import MarkdownRenderKit

/// Hosts the rendered document (spec §7 Window layout): WKWebView with page zoom,
/// link-hover status overlay, find indicator, and the Show Source text view.
final class ContentViewController: NSViewController {
    private(set) var renderer: WebRenderer?
    var headings: [RenderedDocument.Heading] = []
    var onSectionChange: ((String?) -> Void)?
    /// Edit mode: the user scrolled the preview to this source line.
    var onSourceLine: ((Double) -> Void)?
    /// An in-page #anchor link is about to scroll (the top line before it).
    var onAnchorJump: ((Double?) -> Void)?
    /// The source line at the top of the page, as of the last scroll.
    var topSourceLine: Double? { renderer?.topSourceLine }
    /// Edit mode: the user clicked in the preview (click to type).
    var onSourceClick: ((WebRenderer.SourceClick) -> Void)?
    var onLinkActivated: ((URL, NSEvent.ModifierFlags) -> Void)?
    var editorMenuItems: () -> [NSMenuItem] = { [] }
    /// A heading's link icon was clicked: its anchor and the point (in the web view) for a menu.
    var onHeadingLink: ((String, NSPoint) -> Void)?
    /// Edit mode: a task box in the preview was clicked (spec §21.6).
    var onToggleTask: ((Int, Bool) -> Void)?
    /// The heading under the last right-click, for Copy Link to Heading (spec §21.5).
    var contextHeading: String? { renderer?.contextHeading }

    private let container = NSView()
    private let statusOverlay = StatusOverlay()
    private let findIndicator = StatusOverlay()
    /// View ▸ Show Word Count (spec §19.7), bottom right.
    private let wordCountOverlay = StatusOverlay()
    private var sourceScroll: NSScrollView?
    private var messageLabel: NSTextField?
    private var currentRemoteImagesSetting: Bool?
    private(set) var isShowingSource = false
    private var sourceText = ""

    /// Page zoom (text reflows, like Safari's zoom), 50–400%.
    var zoom: Double = 1.0 {
        didSet {
            zoom = min(4, max(0.5, zoom))
            renderer?.webView.pageZoom = zoom
            updateTestingState()
        }
    }

    override func loadView() {
        container.wantsLayer = true
        statusOverlay.translatesAutoresizingMaskIntoConstraints = false
        statusOverlay.isHidden = true
        findIndicator.translatesAutoresizingMaskIntoConstraints = false
        findIndicator.isHidden = true
        findIndicator.setAccessibilityIdentifier("FindIndicator")
        wordCountOverlay.translatesAutoresizingMaskIntoConstraints = false
        wordCountOverlay.isHidden = true
        wordCountOverlay.setAccessibilityIdentifier("WordCount")
        view = container
    }

    override func viewDidLayout() {
        super.viewDidLayout()
        container.layer?.backgroundColor = NSColor.textBackgroundColor.cgColor
    }

    // MARK: Linked scrolling (Edit mode)

    func scrollPreview(toSourceLine line: Double) async {
        await renderer?.scrollToSourceLine(line)
    }

    // MARK: Showing content

    /// - Parameters:
    ///   - sourceMap: each top-level block's source line (linked scrolling, showing a source line).
    ///   - syncLine: Edit mode only: show this source line at the top (follows the editor).
    func show(page html: String, documentURL: URL?, allowRemoteImages: Bool, source: String, preservingScroll: Bool,
              sourceMap: [Int]? = nil, sourceDetails: [[RenderedDocument.SourceDetail]] = [], sourceLineCount: Int = 0,
              syncLine: Double? = nil) async {
        sourceText = source
        let anchor = preservingScroll ? await renderer?.scrollAnchor() : nil
        // Remote image policy is part of the web view configuration; recreate if it changed.
        if renderer == nil || currentRemoteImagesSetting != allowRemoteImages {
            installRenderer(allowRemoteImages: allowRemoteImages, documentURL: documentURL)
        }
        guard let renderer else { return }
        renderer.readableRoots = documentURL.map { [$0.deletingLastPathComponent()] } ?? []
        messageLabel?.removeFromSuperview()
        renderer.load(page: html, documentURL: documentURL)
        _ = await renderer.waitForContent(timeout: .seconds(5))
        renderer.webView.isHidden = isShowingSource
        if let sourceMap {
            await renderer.setSourceMap(sourceMap, lineCount: sourceLineCount, details: sourceDetails)
            if let syncLine { await renderer.scrollToSourceLine(syncLine) } else if let anchor { await renderer.restoreScrollAnchor(anchor) }
        } else if let anchor {
            await renderer.restoreScrollAnchor(anchor)
        }
        if isShowingSource, let textView = sourceScroll?.documentView as? NSTextView { textView.string = source }
        updateTestingState()
    }

    private func installRenderer(allowRemoteImages: Bool, documentURL: URL?) {
        renderer?.tearDown()
        let renderer = WebRenderer(configuration: .init(allowRemoteImages: allowRemoteImages,
                                                        readableRoots: documentURL.map { [$0.deletingLastPathComponent()] } ?? []))
        currentRemoteImagesSetting = allowRemoteImages
        let webView = renderer.webView
        webView.isHidden = true
        webView.pageZoom = zoom
        webView.allowsMagnification = false // pinch maps to page zoom instead
        webView.onPinch = { [weak self] magnification in self?.pinch(magnification) }
        webView.additionalMenuItems = { [weak self] in self?.editorMenuItems() ?? [] }
        webView.setAccessibilityIdentifier("DocumentContent")
        renderer.onSectionChange = { [weak self] anchor in
            self?.onSectionChange?(anchor)
            self?.lastSection = anchor
            self?.updateTestingState()
        }
        renderer.onLinkActivated = { [weak self] url, flags in self?.onLinkActivated?(url, flags) }
        renderer.onSourceLine = { [weak self] line in self?.onSourceLine?(line) }
        renderer.onAnchorJump = { [weak self] line in self?.onAnchorJump?(line) }
        renderer.onSourceClick = { [weak self] click in self?.onSourceClick?(click) }
        renderer.onHoverLink = { [weak self] href in self?.showStatus(href) }
        renderer.onToggleTask = { [weak self] line, checked in self?.onToggleTask?(line, checked) }
        renderer.onHeadingLink = { [weak self, weak webView] anchor, point in
            guard let self, let webView else { return }
            let scaled = NSPoint(x: point.x * webView.pageZoom, y: point.y * webView.pageZoom)
            onHeadingLink?(anchor, webView.isFlipped ? scaled : NSPoint(x: scaled.x, y: webView.bounds.height - scaled.y))
        }
        webView.translatesAutoresizingMaskIntoConstraints = false
        container.addSubview(webView, positioned: .below, relativeTo: nil)
        NSLayoutConstraint.activate([
            webView.topAnchor.constraint(equalTo: container.topAnchor),
            webView.bottomAnchor.constraint(equalTo: container.bottomAnchor),
            webView.leadingAnchor.constraint(equalTo: container.leadingAnchor),
            webView.trailingAnchor.constraint(equalTo: container.trailingAnchor),
        ])
        for overlay in [statusOverlay, findIndicator, wordCountOverlay] where overlay.superview == nil {
            container.addSubview(overlay)
        }
        NSLayoutConstraint.activate([
            statusOverlay.leadingAnchor.constraint(equalTo: container.leadingAnchor, constant: 6),
            statusOverlay.bottomAnchor.constraint(equalTo: container.bottomAnchor, constant: -6),
            statusOverlay.widthAnchor.constraint(lessThanOrEqualTo: container.widthAnchor, multiplier: 0.7),
            findIndicator.trailingAnchor.constraint(equalTo: container.trailingAnchor, constant: -12),
            findIndicator.topAnchor.constraint(equalTo: container.safeAreaLayoutGuide.topAnchor, constant: 8),
            wordCountOverlay.trailingAnchor.constraint(equalTo: container.trailingAnchor, constant: -6),
            wordCountOverlay.bottomAnchor.constraint(equalTo: container.bottomAnchor, constant: -6),
        ])
        self.renderer = renderer
    }

    /// The word count badge (nil hides it).
    func showWordCount(_ text: String?) {
        wordCountOverlay.text = text ?? ""
        wordCountOverlay.isHidden = text == nil
    }

    func showSource(_ text: String) {
        sourceText = text
        isShowingSource = true
        installSourceView()
    }

    func showMessage(_ message: String) {
        renderer?.webView.isHidden = true
        let label = NSTextField(wrappingLabelWithString: message)
        label.alignment = .center
        label.textColor = .secondaryLabelColor
        label.translatesAutoresizingMaskIntoConstraints = false
        container.addSubview(label)
        NSLayoutConstraint.activate([
            label.centerXAnchor.constraint(equalTo: container.centerXAnchor),
            label.centerYAnchor.constraint(equalTo: container.centerYAnchor),
            label.widthAnchor.constraint(lessThanOrEqualTo: container.widthAnchor, constant: -40),
        ])
        messageLabel = label
    }

    // MARK: Show Source (⌥⌘U)

    func toggleSource() {
        isShowingSource.toggle()
        if isShowingSource {
            installSourceView()
            renderer?.webView.isHidden = true
        } else {
            sourceScroll?.isHidden = true
            renderer?.webView.isHidden = false
        }
        updateTestingState()
    }

    private func installSourceView() {
        if sourceScroll == nil {
            let scroll = NSTextView.scrollableTextView()
            scroll.translatesAutoresizingMaskIntoConstraints = false
            if let textView = scroll.documentView as? NSTextView {
                textView.isEditable = false
                textView.isSelectable = true
                textView.font = .monospacedSystemFont(ofSize: NSFont.systemFontSize, weight: .regular)
                textView.textContainerInset = NSSize(width: 24, height: 24)
                textView.setAccessibilityIdentifier("SourceText")
            }
            container.addSubview(scroll)
            NSLayoutConstraint.activate([
                scroll.topAnchor.constraint(equalTo: container.topAnchor),
                scroll.bottomAnchor.constraint(equalTo: container.bottomAnchor),
                scroll.leadingAnchor.constraint(equalTo: container.leadingAnchor),
                scroll.trailingAnchor.constraint(equalTo: container.trailingAnchor),
            ])
            sourceScroll = scroll
        }
        (sourceScroll?.documentView as? NSTextView)?.string = sourceText
        sourceScroll?.isHidden = false
    }

    // MARK: Zoom

    private var pinchAccumulator = 0.0
    private func pinch(_ magnification: CGFloat) {
        pinchAccumulator += magnification
        guard abs(pinchAccumulator) >= 0.08 else { return }
        zoom = (zoom * (1 + pinchAccumulator) * 100).rounded() / 100
        pinchAccumulator = 0
    }

    func zoomToFitWidth() {
        // GitHub's reading column is 980 px plus 32 px padding on each side.
        let available = container.bounds.width
        zoom = (available / 1044 * 100).rounded(.down) / 100
    }

    // MARK: Navigation and find

    func scrollToHeading(_ anchor: String) async {
        await renderer?.scrollToHeading(anchor)
    }

    /// Searches the page; the find bar shows the result (spec §20.3).
    @discardableResult
    func find(_ query: String, direction: WebRenderer.FindDirection, options: WebRenderer.FindOptions = .init()) async -> WebRenderer.FindResult {
        guard let renderer else { return .init(count: 0, index: 0) }
        findIndicator.isHidden = true
        if query.isEmpty {
            await renderer.clearFind()
            lastFind = nil
            updateTestingState()
            return .init(count: 0, index: 0)
        }
        let result = await renderer.find(query, direction: direction, options: options)
        lastFind = result
        updateTestingState()
        return result
    }

    // MARK: Status overlay (Safari-style link URL)

    private func showStatus(_ href: String?) {
        guard let href, !href.isEmpty else {
            statusOverlay.isHidden = true
            return
        }
        var display = href
        if let url = URL(string: href), url.scheme == PageTemplate.scheme {
            display = url.path(percentEncoded: false)
        } else if href.hasPrefix("mailto:") {
            display = String(href.dropFirst("mailto:".count))
        }
        statusOverlay.text = display
        statusOverlay.isHidden = false
    }

    func appearanceDidChange() { updateTestingState() }

    func tearDown() {
        renderer?.tearDown()
        renderer = nil
    }

    // MARK: UI testing hook

    private var lastSection: String?
    var lastExport: String? { didSet { updateTestingState() } }
    var lastPrint: String? { didSet { updateTestingState() } }
    /// The saved file's bytes (base64) after an Edit-mode save, for UI tests.
    var lastSave: String? { didSet { updateTestingState() } }
    /// Files a paste or drop wrote ("path:bytes,…"), for UI tests.
    var lastInsert: String? { didSet { updateTestingState() } }
    /// The editor's cursor in the preview (spec §20.2); nil removes the marker.
    func markSourceLine(_ line: Int?) async {
        let marked = await renderer?.markSourceLine(line)
        if AppDelegate.isUITesting { lastMarker = marked }
    }

    /// The marked block's source line (UI tests).
    var lastMarker: Int? { didSet { updateTestingState() } }
    /// UI testing: back/forward list sizes ("2/1").
    var lastHistory: String? { didSet { updateTestingState() } }
    /// UI testing: the editor cursor's line.
    var lastCursorLine: Int? { didSet { updateTestingState() } }

    /// Folded sections in the editor (UI tests).
    var lastFolds = 0 { didSet { updateTestingState() } }
    /// UI testing: the last Copy Link to Heading.
    var lastCopiedLink: String? { didSet { updateTestingState() } }
    /// Performance (UI tests): keystroke p95/max in ms, and the last preview refresh in ms.
    var keystrokeStats: String? { didSet { updateTestingState() } }
    var lastPreviewMilliseconds: Int? { didSet { updateTestingState() } }
    private var lastFind: WebRenderer.FindResult?

    private lazy var testingStateView: NSView = {
        let view = NSView(frame: NSRect(x: 0, y: 0, width: 1, height: 1))
        view.setAccessibilityElement(true)
        view.setAccessibilityRole(.staticText)
        view.setAccessibilityIdentifier("ViewerState")
        container.addSubview(view)
        return view
    }()

    /// In UI-testing mode, exposes viewer state on a 1×1 accessibility element (invisible to users;
    /// a separate view so the document's own accessibility tree stays intact).
    private func updateTestingState() {
        guard ProcessInfo.processInfo.arguments.contains("-ProofsheetUITesting") else { return }
        let find = lastFind.map { "\($0.index)/\($0.count)" } ?? "-"
        testingStateView.setAccessibilityValue("zoom=\(Int((zoom * 100).rounded())) section=\(lastSection ?? "-") find=\(find) source=\(isShowingSource) appearance=\(view.effectiveAppearance.bestMatch(from: [.aqua, .darkAqua]) == .darkAqua ? "dark" : "light") export=\(lastExport ?? "-") print=\(lastPrint ?? "-") saved=\(lastSave ?? "-") insert=\(lastInsert ?? "-") folds=\(lastFolds) copiedLink=\(lastCopiedLink ?? "-") marker=\(lastMarker.map(String.init) ?? "-") history=\(lastHistory ?? "0/0") cursor=\(lastCursorLine.map(String.init) ?? "-") keys=\(keystrokeStats ?? "-") preview=\(lastPreviewMilliseconds.map(String.init) ?? "-") shortcutClashes=\(NSApp.mainMenu.map { MainMenu.duplicateShortcuts(in: $0).joined(separator: ",").replacingOccurrences(of: " ", with: "_") }.flatMap { $0.isEmpty ? nil : $0 } ?? "none")")
    }
}

/// Small rounded overlay with a material background (link status, find count).
final class StatusOverlay: NSVisualEffectView {
    private let label = NSTextField(labelWithString: "")

    var text: String {
        get { label.stringValue }
        set { label.stringValue = newValue; setAccessibilityValue(newValue) }
    }

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        material = .toolTip
        blendingMode = .withinWindow
        state = .active
        wantsLayer = true
        layer?.cornerRadius = 6
        label.font = .systemFont(ofSize: NSFont.smallSystemFontSize)
        label.textColor = .secondaryLabelColor
        label.lineBreakMode = .byTruncatingMiddle
        label.translatesAutoresizingMaskIntoConstraints = false
        addSubview(label)
        NSLayoutConstraint.activate([
            label.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 8),
            label.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -8),
            label.topAnchor.constraint(equalTo: topAnchor, constant: 3),
            label.bottomAnchor.constraint(equalTo: bottomAnchor, constant: -3),
        ])
        setAccessibilityElement(true)
        setAccessibilityRole(.staticText)
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) is not used") }
}
