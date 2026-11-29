import AppKit
import MarkdownRenderKit
import Quartz
import os

/// Quick Look preview (spec §6): rendered Markdown in a hardened WKWebView,
/// with plain-text and unreadable-file fallbacks. No chrome of its own.
final class PreviewViewController: NSViewController, QLPreviewingController {
    private let logger = MarkdownRenderKit.logger(category: "preview")
    private let signposter = OSSignposter(subsystem: Bundle.main.bundleIdentifier ?? "preview", category: .pointsOfInterest)
    private var renderer: WebRenderer?
    private var fallbackView: NSView?
    private var banner: NSView?
    private static let firstPaintBudget: Duration = .milliseconds(250)

    override func loadView() {
        let root = NSView()
        root.wantsLayer = true
        view = root
    }

    override func viewDidLayout() {
        super.viewDidLayout()
        view.layer?.backgroundColor = NSColor.textBackgroundColor.cgColor
    }

    func preparePreviewOfFile(at url: URL) async throws {
        let interval = signposter.beginInterval("preparePreview")
        let clock = ContinuousClock()
        let start = clock.now
        reset()

        let settings = ProofsheetSettings.load()
        applyAppearance(settings.appearance)
        let settingsLoaded = clock.now - start

        // Parse off-main first, then create the web view (and its WebContent process) in parallel.
        let renderOptions = RenderOptions(profile: .fileView, showFrontMatter: settings.showFrontMatter)
        let pageOptions = PageTemplate.Options(allowRemoteImages: settings.loadRemoteImagesInQuickLook,
                                               renderMermaid: settings.renderMermaid, renderMath: settings.renderMath)
        let parse = Task.detached(priority: .userInitiated) {
            DocumentLoader.prepare(fileURL: url, renderOptions: renderOptions, pageOptions: pageOptions)
        }
        let renderer = WebRenderer(configuration: .init(
            allowRemoteImages: settings.loadRemoteImagesInQuickLook,
            readableRoots: [url.deletingLastPathComponent()]
        ))
        renderer.onLinkActivated = { _, _ in } // Links are inert in Quick Look (spec §6).
        // Right-click ▸ Appearance: Auto / Light / Dark, shared with the viewer and remembered.
        renderer.webView.additionalMenuItems = { [weak self] in
            guard let self else { return [] }
            let item = NSMenuItem(title: String(localized: "Appearance"), action: nil, keyEquivalent: "")
            item.submenu = ProofsheetSettings.appearanceMenu(target: self, action: #selector(self.chooseAppearance(_:)))
            return [item]
        }
        renderer.prewarm()
        let webViewCreated = clock.now - start
        let prepared = await parse.value
        let parsed = clock.now - start

        switch prepared {
        case .page(let html, _, let truncated):
            self.renderer = renderer
            let webView = renderer.webView
            webView.isHidden = true // never show an unpainted (white) view
            install(webView, below: truncated ? showTruncationBanner() : nil)
            renderer.load(page: html, documentURL: url)
            let loaded = await renderer.waitForContent(timeout: .seconds(2))
            webView.isHidden = false
            let painted = clock.now - start
            // Wait for highlighting only while still inside the first-paint budget (spec §11:
            // 250 ms); after that the panel appears and enhancement finishes live.
            let remaining = Self.firstPaintBudget - (clock.now - start)
            if remaining > .zero { _ = await renderer.waitForRenderComplete(timeout: remaining) }
            let complete = clock.now - start
            logger.info("Preview \(url.lastPathComponent, privacy: .private): settings \(settingsLoaded.ms, privacy: .public) ms, webview \(webViewCreated.ms, privacy: .public) ms, parse \(parsed.ms, privacy: .public) ms, content \(painted.ms, privacy: .public) ms, complete \(complete.ms, privacy: .public) ms, loaded=\(loaded != nil, privacy: .public)")
            if complete < .seconds(5) {
                // Diagrams and math keep rendering in the visible panel; log when they settle.
                let logger = self.logger
                Task { @MainActor [weak renderer] in
                    guard let result = await renderer?.waitForRenderComplete(timeout: .seconds(10)) else { return }
                    let total = clock.now - start
                    logger.info("Preview fully rendered: \(total.ms, privacy: .public) ms (diagrams \(result.diagramsRendered, privacy: .public)/\(result.diagramsFailed, privacy: .public) failed, math \(result.mathRendered, privacy: .public), highlighted \(result.highlighted, privacy: .public))")
                }
            }
            if loaded == nil {
                logger.error("Web content did not load in time; showing source")
                renderer.tearDown()
                self.renderer = nil
                showPlainText((try? String(contentsOf: url, encoding: .utf8)) ?? "")
            }
        case .plainText(let text):
            renderer.tearDown()
            showPlainText(text)
        case .unreadable(let reason):
            renderer.tearDown()
            showMessage(url.lastPathComponent, detail: reason)
        }
        signposter.endInterval("preparePreview", interval)
    }

    @objc private func chooseAppearance(_ sender: NSMenuItem) {
        guard let raw = sender.representedObject as? String, let value = ProofsheetSettings.Appearance(rawValue: raw) else { return }
        ProofsheetSettings.setAppearance(value)
        applyAppearance(value) // diagrams re-render via the page's color-scheme listener
    }

    // MARK: - Views

    private func reset() {
        renderer?.tearDown()
        renderer = nil
        fallbackView?.removeFromSuperview()
        fallbackView = nil
        banner?.removeFromSuperview()
        banner = nil
    }

    private func applyAppearance(_ appearance: ProofsheetSettings.Appearance) {
        view.appearance = appearance.nsAppearance
    }

    private func install(_ content: NSView, below top: NSView?) {
        content.translatesAutoresizingMaskIntoConstraints = false
        view.addSubview(content)
        var constraints = [
            content.leadingAnchor.constraint(equalTo: view.leadingAnchor),
            content.trailingAnchor.constraint(equalTo: view.trailingAnchor),
            content.bottomAnchor.constraint(equalTo: view.bottomAnchor),
        ]
        if let top {
            constraints.append(content.topAnchor.constraint(equalTo: top.bottomAnchor))
        } else {
            constraints.append(content.topAnchor.constraint(equalTo: view.topAnchor))
        }
        NSLayoutConstraint.activate(constraints)
    }

    /// Native banner for files over the Quick Look size limit (spec §11).
    private func showTruncationBanner() -> NSView {
        let icon = NSImageView(image: NSImage(systemSymbolName: "info.circle", accessibilityDescription: nil) ?? NSImage())
        icon.contentTintColor = .secondaryLabelColor
        let label = NSTextField(labelWithString: String(localized: "Preview truncated — open in \(MarkdownRenderKit.displayName) to see the whole file"))
        label.font = .preferredFont(forTextStyle: .callout)
        label.textColor = .secondaryLabelColor
        label.lineBreakMode = .byTruncatingTail
        let stack = NSStackView(views: [icon, label])
        stack.spacing = 6
        stack.edgeInsets = NSEdgeInsets(top: 6, left: 12, bottom: 6, right: 12)
        let box = NSVisualEffectView()
        box.material = .headerView
        box.translatesAutoresizingMaskIntoConstraints = false
        stack.translatesAutoresizingMaskIntoConstraints = false
        box.addSubview(stack)
        view.addSubview(box)
        NSLayoutConstraint.activate([
            box.topAnchor.constraint(equalTo: view.topAnchor),
            box.leadingAnchor.constraint(equalTo: view.leadingAnchor),
            box.trailingAnchor.constraint(equalTo: view.trailingAnchor),
            stack.topAnchor.constraint(equalTo: box.topAnchor),
            stack.bottomAnchor.constraint(equalTo: box.bottomAnchor),
            stack.centerXAnchor.constraint(equalTo: box.centerXAnchor),
            stack.leadingAnchor.constraint(greaterThanOrEqualTo: box.leadingAnchor),
        ])
        banner = box
        return box
    }

    /// Monospaced, selectable source text (render failure fallback; never a blank panel).
    private func showPlainText(_ text: String) {
        let scroll = NSTextView.scrollableTextView()
        if let textView = scroll.documentView as? NSTextView {
            textView.isEditable = false
            textView.isSelectable = true
            textView.font = .monospacedSystemFont(ofSize: NSFont.systemFontSize, weight: .regular)
            textView.textContainerInset = NSSize(width: 16, height: 16)
            textView.string = text
        }
        install(scroll, below: banner)
        fallbackView = scroll
    }

    private func showMessage(_ title: String, detail: String) {
        let titleLabel = NSTextField(labelWithString: title)
        titleLabel.font = .preferredFont(forTextStyle: .title2)
        titleLabel.alignment = .center
        titleLabel.lineBreakMode = .byTruncatingMiddle
        let detailLabel = NSTextField(wrappingLabelWithString: detail)
        detailLabel.textColor = .secondaryLabelColor
        detailLabel.alignment = .center
        let stack = NSStackView(views: [titleLabel, detailLabel])
        stack.orientation = .vertical
        stack.spacing = 6
        stack.translatesAutoresizingMaskIntoConstraints = false
        view.addSubview(stack)
        NSLayoutConstraint.activate([
            stack.centerXAnchor.constraint(equalTo: view.centerXAnchor),
            stack.centerYAnchor.constraint(equalTo: view.centerYAnchor),
            stack.widthAnchor.constraint(lessThanOrEqualTo: view.widthAnchor, constant: -40),
        ])
        fallbackView = stack
    }
}

extension Duration {
    var ms: Int { Int(components.seconds * 1000 + components.attoseconds / 1_000_000_000_000_000) }
}
