import AppKit
import WebKit
import os

/// Hosts a hardened `WKWebView` for rendered Markdown (spec §3 step 6, §10).
///
/// - Every resource goes through `AssetSchemeHandler`; the website data store is
///   non-persistent; navigation away from the page is impossible.
/// - The page runtime posts `contentLoaded` (DOM ready) and `renderComplete`
///   (highlighting/diagrams/math settled); callers await either with a timeout.
/// - Link clicks are reported through `onLinkActivated`; nothing opens by itself.
@MainActor
public final class WebRenderer: NSObject {
    public struct Configuration: Sendable, Equatable {
        public var allowRemoteImages: Bool
        public var readableRoots: [URL]
        public init(allowRemoteImages: Bool = false, readableRoots: [URL] = []) {
            self.allowRemoteImages = allowRemoteImages
            self.readableRoots = readableRoots
        }
    }

    public struct RenderResult: Sendable, Equatable {
        public let highlighted: Int
        public let diagramsRendered: Int
        public let diagramsFailed: Int
        public let mathRendered: Int
        public let mathFailed: Int
        public let errors: [String]
        public let elapsedMilliseconds: Int
    }

    public enum Event: Sendable, Equatable {
        case contentLoaded
        case renderComplete(RenderResult)
    }

    public let webView: DocumentWebView
    public var onLinkActivated: ((URL, NSEvent.ModifierFlags) -> Void)?
    /// Heading anchor of the section at the top of the viewport changed (nil = before the first heading).
    public var onSectionChange: ((String?) -> Void)?
    /// Edit mode: the user scrolled the preview; the source line now at its top.
    public var onSourceLine: ((Double) -> Void)?
    /// An in-page `#anchor` link is about to scroll; the line at the top before it (back/forward).
    public var onAnchorJump: ((Double?) -> Void)?
    /// The source line at the top of the page as of the last scroll (nil before any).
    public private(set) var topSourceLine: Double?

    /// Edit mode: a click in the preview, as the clicked block's source lines and the rendered
    /// text around the click point.
    public struct SourceClick: Sendable, Equatable {
        public var line: Int
        public var endLine: Int
        public var before: String
        public var after: String
    }
    public var onSourceClick: ((SourceClick) -> Void)?
    /// Pointer moved over a link (nil when it leaves) — for a status overlay.
    public var onHoverLink: ((String?) -> Void)?
    /// A heading's link icon was clicked (spec §21.5): its anchor and where to show the menu (page coordinates).
    public var onHeadingLink: ((String, CGPoint) -> Void)?
    /// Edit mode: a task box was clicked (the list item's source line, and whether it showed checked).
    public var onToggleTask: ((Int, Bool) -> Void)?
    /// Writes a code block's text (its Copy button); tests replace it to keep the pasteboard alone.
    public var copyText: (String) -> Void = { text in
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(text, forType: .string)
    }
    /// The heading under the last right-click (its anchor), for the context menu.
    public private(set) var contextHeading: String?

    /// Folders relative images may load from (change before each `load` when reusing).
    public var readableRoots: [URL] {
        get { schemeHandler.readableRoots }
        set { schemeHandler.readableRoots = newValue.map { $0.standardizedFileURL.resolvingSymlinksInPath() } }
    }

    private let logger = MarkdownRenderKit.logger(category: "web")
    private let schemeHandler: AssetSchemeHandler
    private var contentLoaded = false
    private var renderResult: RenderResult?
    private var waiters: [(id: UUID, wantsComplete: Bool, continuation: CheckedContinuation<Event?, Never>)] = []
    private var allowedInitialURL: URL?
    /// Resources the page tried to load that the CSP blocked (for tests and diagnostics).
    public private(set) var cspViolations: [String] = []
    private var prewarming = false
    /// The navigation started by the latest `load`. Until it commits, page messages come from
    /// the previous page (a reused renderer) and must not count as this load's events.
    private var pendingNavigation: WKNavigation?

    public init(configuration: Configuration = .init(), frame: NSRect = .zero) {
        schemeHandler = AssetSchemeHandler(readableRoots: configuration.readableRoots)
        let config = WKWebViewConfiguration()
        config.websiteDataStore = .nonPersistent()
        config.setURLSchemeHandler(schemeHandler, forURLScheme: PageTemplate.scheme)
        config.suppressesIncrementalRendering = true
        config.preferences.isElementFullscreenEnabled = false
        config.defaultWebpagePreferences.allowsContentJavaScript = true
        let proxy = MessageProxy()
        config.userContentController.add(proxy, name: "proofsheet")
        webView = DocumentWebView(frame: frame, configuration: config)
        super.init()
        proxy.target = self
        webView.navigationDelegate = self
        webView.uiDelegate = self
        webView.allowsMagnification = true
        webView.allowsBackForwardNavigationGestures = false
        webView.underPageBackgroundColor = .textBackgroundColor
        #if DEBUG
        webView.isInspectable = true
        #endif
    }

    /// Starts the WebContent process early (a blank load) so it overlaps file parsing.
    public func prewarm() {
        prewarming = true
        webView.loadHTMLString("", baseURL: nil)
    }

    /// Loads a full page (from `PageTemplate.page`) for the document at `fileURL`.
    public func load(page html: String, documentURL: URL?) {
        contentLoaded = false
        renderResult = nil
        let base = PageTemplate.baseURL(forDocumentAt: documentURL)
        allowedInitialURL = base
        logger.debug("Loading page (\(html.utf8.count, privacy: .public) bytes)")
        pendingNavigation = webView.loadHTMLString(html, baseURL: base)
    }

    /// Waits for `contentLoaded` (or a later event). Returns nil on timeout.
    public func waitForContent(timeout: Duration) async -> Event? {
        if let renderResult { return .renderComplete(renderResult) }
        if contentLoaded { return .contentLoaded }
        return await wait(wantsComplete: false, timeout: timeout)
    }

    /// Waits for `renderComplete`. Returns nil on timeout.
    public func waitForRenderComplete(timeout: Duration) async -> RenderResult? {
        if let renderResult { return renderResult }
        if case .renderComplete(let result)? = await wait(wantsComplete: true, timeout: timeout) { return result }
        return nil
    }

    /// Stops loading and releases web content (call when the preview goes away).
    public func tearDown() {
        webView.stopLoading()
        webView.navigationDelegate = nil
        webView.uiDelegate = nil
        webView.configuration.userContentController.removeAllScriptMessageHandlers()
        resumeAll(with: nil)
        webView.removeFromSuperview()
    }

    // MARK: - Host API

    public struct FindResult: Sendable, Equatable {
        public let count: Int
        /// 1-based index of the current match (0 when there is none).
        public let index: Int
        /// An invalid regular expression's message.
        public var error: String? = nil

        public init(count: Int, index: Int, error: String? = nil) {
            self.count = count
            self.index = index
            self.error = error
        }
    }

    /// Find options (spec §20.3).
    public struct FindOptions: Sendable, Equatable {
        public var caseSensitive = false
        public var wholeWord = false
        public var regex = false
        public init(caseSensitive: Bool = false, wholeWord: Bool = false, regex: Bool = false) {
            self.caseSensitive = caseSensitive
            self.wholeWord = wholeWord
            self.regex = regex
        }
    }

    public enum FindDirection: String, Sendable { case next, previous }

    /// Finds `query` (case-insensitive), highlighting every match; repeated calls step through matches.
    public func find(_ query: String, direction: FindDirection = .next, options: FindOptions = .init()) async -> FindResult {
        let result = try? await webView.callAsyncJavaScript(
            "return window.Proofsheet?.find(query, direction, options) ?? { count: 0, index: 0 }",
            arguments: ["query": query, "direction": direction.rawValue,
                        "options": ["caseSensitive": options.caseSensitive, "wholeWord": options.wholeWord, "regex": options.regex]],
            contentWorld: .page)
        let dict = result as? [String: Any]
        return FindResult(count: dict?["count"] as? Int ?? 0, index: dict?["index"] as? Int ?? 0, error: dict?["error"] as? String)
    }

    public func clearFind() async {
        _ = try? await webView.callAsyncJavaScript("window.Proofsheet?.clearFind()", arguments: [:], contentWorld: .page)
    }

    public func selectedText() async -> String {
        (try? await webView.callAsyncJavaScript("return window.Proofsheet?.selectionText() ?? ''", arguments: [:], contentWorld: .page)) as? String ?? ""
    }

    /// Opaque scroll position anchored to the nearest heading.
    public func scrollAnchor() async -> [String: Any]? {
        (try? await webView.callAsyncJavaScript("return window.Proofsheet?.scrollAnchor() ?? null", arguments: [:], contentWorld: .page)) as? [String: Any]
    }

    public func restoreScrollAnchor(_ anchor: [String: Any]) async {
        _ = try? await webView.callAsyncJavaScript("window.Proofsheet?.restoreScrollAnchor(anchor)", arguments: ["anchor": anchor], contentWorld: .page)
    }

    @discardableResult
    public func scrollToHeading(_ anchor: String, smooth: Bool = true) async -> Bool {
        (try? await webView.callAsyncJavaScript("return window.Proofsheet?.scrollToAnchor(id, smooth) ?? false",
                                                arguments: ["id": anchor, "smooth": smooth], contentWorld: .page)) as? Bool ?? false
    }

    /// Edit mode: gives the page each top-level block's source line. Returns false if the map
    /// doesn't match the rendered blocks (then linked scrolling stays off for this page).
    @discardableResult
    public func setSourceMap(_ lines: [Int], lineCount: Int, details: [[RenderedDocument.SourceDetail]] = []) async -> Bool {
        let detailArgs = details.map { $0.map { ["tag": $0.tag, "ordinal": $0.ordinal, "line": $0.line] as [String: Any] } }
        return (try? await webView.callAsyncJavaScript("return window.Proofsheet?.setSourceMap(lines, count, details) ?? false",
                                                       arguments: ["lines": lines, "count": lineCount, "details": detailArgs], contentWorld: .page)) as? Bool ?? false
    }

    /// Marks the block holding this source line (the editor's cursor, spec §20.2); nil removes
    /// the marker. Returns the marked element's source line.
    @discardableResult
    public func markSourceLine(_ line: Int?) async -> Int? {
        let result = try? await webView.callAsyncJavaScript("return window.Proofsheet?.markSourceLine(line) ?? null",
                                                            arguments: ["line": line.map { $0 as Any } ?? NSNull()], contentWorld: .page)
        return (result as? NSNumber)?.intValue
    }

    /// Scrolls so this source line (1-based, may be fractional) is at the top.
    public func scrollToSourceLine(_ line: Double) async {
        _ = try? await webView.callAsyncJavaScript("return window.Proofsheet?.scrollToSourceLine(line)", arguments: ["line": line], contentWorld: .page)
    }

    static func sourceClick(from body: [String: Any]) -> SourceClick? {
        guard let line = (body["line"] as? NSNumber)?.intValue else { return nil }
        return SourceClick(line: line, endLine: (body["endLine"] as? NSNumber)?.intValue ?? line,
                           before: body["before"] as? String ?? "", after: body["after"] as? String ?? "")
    }

    /// For tests: the click information for the first occurrence of `word` in the page.
    public func sourceClick(forWord word: String, offset: Int = 0) async -> SourceClick? {
        let result = try? await webView.callAsyncJavaScript("return window.Proofsheet?.sourceClickForWord(word, offset) ?? null",
                                                            arguments: ["word": word, "offset": offset], contentWorld: .page)
        return (result as? [String: Any]).flatMap(Self.sourceClick(from:))
    }

    public func sourceLineAtTop() async -> Double? {
        (try? await webView.callAsyncJavaScript("return window.Proofsheet?.sourceLineAtTop() ?? null", arguments: [:], contentWorld: .page)) as? Double
    }

    /// Export as HTML (spec §19.10): the rendered article, made static by the page runtime, and
    /// MathJax's SVG stylesheet when there is math.
    public func exportDocument() async -> (html: String, mathStyle: String)? {
        let result = try? await webView.callAsyncJavaScript("return await window.Proofsheet?.exportDocument() ?? null",
                                                            arguments: [:], contentWorld: .page)
        guard let dictionary = result as? [String: Any], let html = dictionary["html"] as? String else { return nil }
        return (html, dictionary["mathStyle"] as? String ?? "")
    }

    /// Export as EPUB (spec §19.12): XHTML chapters, the headings for the navigation document,
    /// and MathJax's stylesheet.
    public func exportEPUB() async -> (chapters: [(title: String, xhtml: String)], headings: [EPUBWriter.Heading], mathStyle: String)? {
        let result = try? await webView.callAsyncJavaScript("return window.Proofsheet?.exportEPUB() ?? null", arguments: [:], contentWorld: .page)
        guard let dictionary = result as? [String: Any], let chapters = dictionary["chapters"] as? [[String: Any]] else { return nil }
        let headings = (dictionary["headings"] as? [[String: Any]] ?? []).compactMap { item -> EPUBWriter.Heading? in
            guard let chapter = (item["chapter"] as? NSNumber)?.intValue, let level = (item["level"] as? NSNumber)?.intValue else { return nil }
            return EPUBWriter.Heading(chapter: chapter, id: item["id"] as? String ?? "", level: level, text: item["text"] as? String ?? "")
        }
        return (chapters.map { ($0["title"] as? String ?? "", $0["xhtml"] as? String ?? "") }, headings, dictionary["mathStyle"] as? String ?? "")
    }

    /// Rendered comparison: tints blocks by index ("added", "removed", "changed").
    @discardableResult
    public func tintBlocks(_ tints: [Int: String]) async -> Int {
        let argument = Dictionary(uniqueKeysWithValues: tints.map { (String($0.key), $0.value) })
        return (try? await webView.callAsyncJavaScript("return window.Proofsheet?.tintBlocks(tints) ?? 0", arguments: ["tints": argument], contentWorld: .page) as? Int) ?? 0
    }

    public func currentSection() async -> String? {
        (try? await webView.callAsyncJavaScript("return window.Proofsheet?.currentSection() ?? null", arguments: [:], contentWorld: .page)) as? String
    }

    // MARK: - Waiting

    private func wait(wantsComplete: Bool, timeout: Duration) async -> Event? {
        let id = UUID()
        return await withCheckedContinuation { continuation in
            waiters.append((id, wantsComplete, continuation))
            Task { @MainActor [weak self] in
                try? await Task.sleep(for: timeout)
                self?.resume(id: id, with: nil)
            }
        }
    }

    private func resume(id: UUID, with event: Event?) {
        guard let index = waiters.firstIndex(where: { $0.id == id }) else { return }
        waiters.remove(at: index).continuation.resume(returning: event)
    }

    private func resumeAll(with event: Event?) {
        let pending = waiters
        waiters.removeAll()
        for waiter in pending { waiter.continuation.resume(returning: event) }
    }

    fileprivate func handle(_ body: [String: Any]) {
        guard pendingNavigation == nil else {
            logger.debug("Ignoring \(body["type"] as? String ?? "?", privacy: .public) from the previous page")
            return
        }
        switch body["type"] as? String {
        case "contentLoaded":
            contentLoaded = true
            topSourceLine = nil
            let ready = waiters.filter { !$0.wantsComplete }
            waiters.removeAll { !$0.wantsComplete }
            for waiter in ready { waiter.continuation.resume(returning: .contentLoaded) }
        case "renderComplete":
            let diagrams = body["diagrams"] as? [String: Int] ?? [:]
            let math = body["math"] as? [String: Int] ?? [:]
            let result = RenderResult(
                highlighted: body["highlighted"] as? Int ?? 0,
                diagramsRendered: diagrams["rendered"] ?? 0,
                diagramsFailed: diagrams["failed"] ?? 0,
                mathRendered: math["rendered"] ?? 0,
                mathFailed: math["failed"] ?? 0,
                errors: body["errors"] as? [String] ?? [],
                elapsedMilliseconds: body["elapsed"] as? Int ?? 0
            )
            renderResult = result
            contentLoaded = true
            resumeAll(with: .renderComplete(result))
            if !result.errors.isEmpty {
                logger.error("Render finished with errors: \(result.errors.joined(separator: "; "), privacy: .public)")
            }
        case "link":
            guard let href = body["href"] as? String, let url = URL(string: href) else { return }
            var flags: NSEvent.ModifierFlags = []
            if let mods = body["modifiers"] as? [String: Bool] {
                if mods["command"] == true { flags.insert(.command) }
                if mods["option"] == true { flags.insert(.option) }
                if mods["shift"] == true { flags.insert(.shift) }
            }
            onLinkActivated?(url, flags)
        case "cspViolation":
            let entry = "\(body["directive"] as? String ?? "?") \(body["uri"] as? String ?? "?")"
            cspViolations.append(entry)
            logger.info("CSP blocked: \(entry, privacy: .private)")
        case "section":
            onSectionChange?(body["anchor"] as? String)
        case "sourceLine":
            if let line = (body["line"] as? NSNumber)?.doubleValue {
                topSourceLine = line
                if body["user"] as? Bool != false { onSourceLine?(line) }
            }
        case "anchorJump":
            onAnchorJump?((body["line"] as? NSNumber)?.doubleValue)
        case "sourceClick":
            if let click = Self.sourceClick(from: body) { onSourceClick?(click) }
        case "hover":
            onHoverLink?(body["href"] as? String)
        case "copyText":
            // A code block's Copy button (spec §21.5).
            guard let text = body["text"] as? String else { return }
            copyText(text)
        case "toggleTask":
            guard let line = (body["line"] as? NSNumber)?.intValue else { return }
            onToggleTask?(line, body["checked"] as? Bool ?? false)
        case "contextHeading":
            contextHeading = body["anchor"] as? String
        case "headingLink":
            guard let anchor = body["anchor"] as? String else { return }
            let x = (body["x"] as? NSNumber)?.doubleValue ?? 0, y = (body["y"] as? NSNumber)?.doubleValue ?? 0
            onHeadingLink?(anchor, CGPoint(x: x, y: y))
        case "log":
            logger.debug("page: \(body["message"] as? String ?? "", privacy: .public)")
        default:
            break
        }
    }
}

// MARK: - Delegates

extension WebRenderer: WKNavigationDelegate, WKUIDelegate {
    public func webView(_ webView: WKWebView, decidePolicyFor navigationAction: WKNavigationAction) async -> WKNavigationActionPolicy {
        // Only the prewarm blank page and the initial page load are allowed; everything else is routed or refused.
        if prewarming, navigationAction.request.url?.absoluteString == "about:blank" {
            prewarming = false
            return .allow
        }
        if navigationAction.navigationType == .other, navigationAction.targetFrame?.isMainFrame == true,
           let url = navigationAction.request.url, let allowed = allowedInitialURL, url == allowed {
            allowedInitialURL = nil
            return .allow
        }
        if navigationAction.navigationType == .linkActivated, let url = navigationAction.request.url {
            onLinkActivated?(url, navigationAction.modifierFlags)
        }
        return .cancel
    }

    public func webView(_ webView: WKWebView, createWebViewWith configuration: WKWebViewConfiguration,
                        for navigationAction: WKNavigationAction, windowFeatures: WKWindowFeatures) -> WKWebView? {
        nil
    }

    public func webView(_ webView: WKWebView, didCommit navigation: WKNavigation!) {
        if navigation === pendingNavigation { pendingNavigation = nil }
    }

    public func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) {
        logger.debug("Page finished loading")
    }

    public func webView(_ webView: WKWebView, didFail navigation: WKNavigation!, withError error: any Error) {
        logger.error("Page failed: \(error.localizedDescription, privacy: .public)")
    }

    public func webView(_ webView: WKWebView, didFailProvisionalNavigation navigation: WKNavigation!, withError error: any Error) {
        logger.error("Page failed to start: \(error.localizedDescription, privacy: .public)")
    }

    public func webViewWebContentProcessDidTerminate(_ webView: WKWebView) {
        logger.error("WebContent process terminated")
        resumeAll(with: nil)
    }
}

/// Breaks the WKUserContentController → handler retain cycle.
private final class MessageProxy: NSObject, WKScriptMessageHandler {
    weak var target: WebRenderer?
    func userContentController(_ controller: WKUserContentController, didReceive message: WKScriptMessage) {
        guard let body = message.body as? [String: Any] else { return }
        MainActor.assumeIsolated { target?.handle(body) }
    }
}
