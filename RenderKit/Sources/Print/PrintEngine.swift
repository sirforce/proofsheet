import AppKit
import PDFKit
import WebKit
import os

/// Margins in points (1/72 in).
public struct PrintMargins: Codable, Equatable, Sendable {
    public var top: Double
    public var bottom: Double
    public var left: Double
    public var right: Double
    public init(top: Double, bottom: Double, left: Double, right: Double) {
        self.top = top; self.bottom = bottom; self.left = left; self.right = right
    }
    public init(all value: Double) { self.init(top: value, bottom: value, left: value, right: value) }

    /// Writes these margins into a print info, including the copies WKPrintingView stashes
    /// under `WebKitOriginal…Margin` and restores on every later layout pass (without them,
    /// margins changed after a first layout would be ignored).
    func write(to info: NSPrintInfo) {
        info.topMargin = top
        info.bottomMargin = bottom
        info.leftMargin = left
        info.rightMargin = right
        let dictionary = info.dictionary()
        dictionary[NSPrintInfo.AttributeKey("WebKitOriginalTopMargin")] = top
        dictionary[NSPrintInfo.AttributeKey("WebKitOriginalBottomMargin")] = bottom
        dictionary[NSPrintInfo.AttributeKey("WebKitOriginalLeftMargin")] = left
        dictionary[NSPrintInfo.AttributeKey("WebKitOriginalRightMargin")] = right
    }
}

/// Options shown in the print panel's accessory and used for Export as PDF (spec §8).
public struct PrintOptions: Codable, Equatable, Sendable {
    public enum MarginPreset: String, Codable, CaseIterable, Sendable {
        case normal, narrow, wide, custom

        public var title: String {
            switch self {
            case .normal: String(localized: "Normal")
            case .narrow: String(localized: "Narrow")
            case .wide: String(localized: "Wide")
            case .custom: String(localized: "Custom")
            }
        }

        /// Preset values; `custom` uses `PrintOptions.customMargins`.
        public var margins: PrintMargins? {
            switch self {
            case .normal: PrintMargins(all: 36)   // 0.5 in (spec default)
            case .narrow: PrintMargins(all: 18)   // 0.25 in
            case .wide: PrintMargins(all: 72)     // 1 in
            case .custom: nil
            }
        }
    }

    public var fitToPageWidth = true
    public var headersAndFooters = true
    public var backgrounds = true
    public var lightAppearance = true
    public var marginPreset: MarginPreset = .normal
    public var customMargins = PrintMargins(all: 36)

    public init() {}

    public var margins: PrintMargins { marginPreset.margins ?? customMargins }

    /// Defaults from Settings ▸ Printing.
    public static func defaults(from settings: ProofsheetSettings = .load()) -> PrintOptions {
        var options = PrintOptions()
        options.headersAndFooters = settings.printHeadersAndFooters
        options.backgrounds = settings.printBackgrounds
        options.lightAppearance = settings.printLightAppearance
        options.marginPreset = MarginPreset(rawValue: settings.printMarginPreset) ?? .normal
        return options
    }

    /// Writes margins and header/footer choice into a print info.
    public func apply(to info: NSPrintInfo) {
        margins.write(to: info)
        info.dictionary()[NSPrintInfo.AttributeKey.headerAndFooter] = headersAndFooters
        info.isHorizontallyCentered = false
        info.isVerticallyCentered = false
        info.horizontalPagination = .fit
        info.verticalPagination = .automatic
    }
}

/// What to print.
public enum PrintContent: Sendable {
    /// A complete page from `PageTemplate.page` (the whole document).
    case page(String)
    /// Already-rendered body HTML taken from the viewer (selection or one section).
    case fragment(String, features: RenderedDocument.Features)
}

/// Prints rendered Markdown through an offscreen, print-sized web view (spec §8).
///
/// The web view is as wide as the printable area at 96 CSS px per inch (Safari's print
/// scale), so text reflows when margins change and prints at its true point size; with
/// "Fit content to page width" off, GitHub's 980 px column is scaled to fit instead.
@MainActor
public final class PrintJob: NSObject {
    public let title: String
    public let documentURL: URL?
    /// Paper, orientation and scale (and, before `makeOperation()`, margins). Once the print
    /// panel's operation exists, this is the print info the panel edits.
    public private(set) var printInfo: NSPrintInfo
    /// The laid-out pages from the last layout pass: what the print panel previews and prints.
    public private(set) var pages: PDFDocument? {
        didSet {
            guard let pagesView else { return }
            pagesView.show(pages, scale: printInfo.scalingFactor, decorations: decorations)
            // Make the open print panel count the pages again: AppKit doesn't re-ask the view
            // for its page range when an accessory changes, but it does when the print info's
            // paper size is set (here to the same value, so nothing else changes).
            let paper = printInfo.paperSize
            printInfo.paperSize = paper
        }
    }
    /// The print panel's view (set by `makeOperation()`).
    private var pagesView: PrintPagesView?
    public private(set) var options: PrintOptions
    /// Printing to a printer (not exporting): keep text, header and footer inside the
    /// printer's printable area, and draw the header and footer in that area.
    public var respectsPrintableArea = false
    /// When the job was created (shown in the printed header).
    private let printDate = Date()

    private let logger = MarkdownRenderKit.logger(category: "print")
    let window: NSWindow
    /// Page count from the last measuring pass (see `keepHeadingsWithContent`).
    public private(set) var measuredPageCount: Int?
    public let renderer: WebRenderer
    private var content: PrintContent

    public init(content: PrintContent, title: String, documentURL: URL?, printInfo: NSPrintInfo,
                options: PrintOptions, allowRemoteImages: Bool) {
        self.content = content
        self.title = title
        self.documentURL = documentURL
        self.printInfo = printInfo
        self.options = options
        window = NSWindow(contentRect: CGRect(x: -10_000, y: 0, width: 816, height: 1056), styleMask: [.borderless],
                          backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        renderer = WebRenderer(configuration: .init(allowRemoteImages: allowRemoteImages,
                                                    readableRoots: documentURL.map { [$0.deletingLastPathComponent()] } ?? []),
                               frame: CGRect(x: 0, y: 0, width: 816, height: 1056))
        super.init()
        window.contentView = renderer.webView
        options.apply(to: printInfo)
        applyAppearanceAndBackgrounds()
    }

    deinit {
        MainActor.assumeIsolated {
            renderer.tearDown()
            window.close()
        }
    }

    // MARK: Geometry

    /// Height reserved between the printer's edge and the body for the header or footer line.
    static let headerBand = 18.0

    /// How far in from each paper edge the printer can print (from `imageablePageBounds`).
    public var printerInsets: PrintMargins {
        let paper = printInfo.paperSize
        let area = printInfo.imageablePageBounds
        guard area.width > 0, area.height > 0, area.maxX <= paper.width + 1, area.maxY <= paper.height + 1 else { return PrintMargins(all: 0) }
        return PrintMargins(top: max(0, paper.height - area.maxY), bottom: max(0, area.minY),
                            left: max(0, area.minX), right: max(0, paper.width - area.maxX))
    }

    /// The margins actually used: the chosen ones, widened where needed so the body, header and
    /// footer stay inside the printer's printable area (when printing to a printer).
    public var effectiveMargins: PrintMargins {
        let chosen = options.margins
        guard respectsPrintableArea else { return chosen }
        let insets = printerInsets
        let band = options.headersAndFooters ? Self.headerBand : 0
        return PrintMargins(top: max(chosen.top, insets.top + band), bottom: max(chosen.bottom, insets.bottom + band),
                            left: max(chosen.left, insets.left), right: max(chosen.right, insets.right))
    }

    /// The header and footer Proofsheet draws on printed pages (inside the printable area).
    var decorations: PrintPagesView.Decorations? {
        guard respectsPrintableArea, options.headersAndFooters else { return nil }
        return .init(title: title, date: printDate.formatted(date: .numeric, time: .shortened),
                     margins: effectiveMargins, insets: printerInsets)
    }

    /// Printable size in points for the current paper, orientation and margins.
    public var printableSize: CGSize {
        let paper = printInfo.paperSize
        let margins = effectiveMargins
        return CGSize(width: max(72, paper.width - margins.left - margins.right),
                      height: max(72, paper.height - margins.top - margins.bottom))
    }

    /// CSS pixels per printed point at 100% scale (96 px per inch / 72 pt per inch).
    static let cssPixelsPerPoint = 96.0 / 72.0

    private var layoutWidth: CGFloat {
        let fitted = printableSize.width * Self.cssPixelsPerPoint
        return options.fitToPageWidth ? fitted : max(fitted, 980)
    }

    private var pageHeightInCSSPixels: CGFloat {
        // Height of one page in layout pixels (the web view is scaled to the printable width).
        printableSize.height * layoutWidth / printableSize.width
    }

    private func resize() {
        let frame = CGRect(x: 0, y: 0, width: layoutWidth, height: pageHeightInCSSPixels)
        window.setContentSize(frame.size)
        renderer.webView.frame = frame
    }

    private func applyAppearanceAndBackgrounds() {
        let appearance = NSAppearance(named: options.lightAppearance ? .aqua : .darkAqua)
        window.appearance = appearance
        renderer.webView.appearance = appearance
        renderer.webView.configuration.preferences.shouldPrintBackgrounds = options.backgrounds
    }

    // MARK: Loading

    /// Loads the content and prepares it for printing. Returns false if it never rendered.
    @discardableResult
    public func prepare() async -> Bool {
        resize()
        let html: String
        switch content {
        case .page(let page):
            html = page
        case .fragment(let body, let features):
            html = PageTemplate.fragmentPage(body: FragmentSanitizer.sanitize(body), title: title, features: features)
        }
        renderer.load(page: html, documentURL: documentURL)
        guard await renderer.waitForRenderComplete(timeout: .seconds(20)) != nil else {
            logger.error("Print content did not finish rendering")
            return false
        }
        await applyPrintLayout()
        await keepHeadingsWithContent()
        return true
    }

    /// Prints to a temporary PDF, finds pages whose last body line is a heading, forces a
    /// break before those headings and repeats (WebKit ignores `break-after: avoid`, and a
    /// simulation can't match its pagination exactly). Runs before the panel is shown so the
    /// preview matches the output.
    public func keepHeadingsWithContent(maxPasses: Int = 3) async {
        let headings = await headingOutline()
        guard !headings.isEmpty else { await layOutPages(); return }
        let byText = Dictionary(headings.map { (normalize($0.text), $0.id) }, uniquingKeysWith: { first, _ in first })
        for _ in 0..<maxPasses {
            guard let pdf = await printToTemporaryPDF() else { return }
            measuredPageCount = pdf.pageCount
            pages = pdf
            var stranded: [String] = []
            for index in 0..<max(0, pdf.pageCount - 1) {
                guard let text = pdf.page(at: index)?.string else { continue }
                let lines = text.split(separator: "\n").map { normalize(String($0)) }.filter { !$0.isEmpty && !isHeaderOrFooter($0) }
                if let last = lines.last, let id = byText[last] { stranded.append(id) }
            }
            guard !stranded.isEmpty else { return }
            logger.debug("Forcing page breaks before \(stranded.count, privacy: .public) stranded heading(s)")
            _ = try? await renderer.webView.callAsyncJavaScript("return window.Proofsheet?.forceBreaksBefore(ids)",
                                                               arguments: ["ids": stranded], contentWorld: .page)
        }
        await layOutPages() // the last pass forced breaks; lay out once more
    }

    /// Prints the current layout to the pages the panel previews and prints.
    private func layOutPages() async {
        guard let pdf = await printToTemporaryPDF() else { return }
        measuredPageCount = pdf.pageCount
        pages = pdf
    }

    /// Print info for WebKit's layout passes: the panel's paper, orientation and scale with
    /// Proofsheet's margins and header/footer choice.
    func layoutPrintInfo() -> NSPrintInfo {
        let info = printInfo.copy() as! NSPrintInfo
        options.apply(to: info)
        effectiveMargins.write(to: info)
        // When printing, the header and footer are drawn by PrintPagesView inside the printable area.
        if respectsPrintableArea { info.dictionary()[NSPrintInfo.AttributeKey.headerAndFooter] = false }
        return info
    }

    private func normalize(_ text: String) -> String {
        text.split(whereSeparator: \.isWhitespace).joined(separator: " ")
    }

    private func isHeaderOrFooter(_ line: String) -> Bool {
        line.hasPrefix("Page ") && line.contains(" of ") || line.hasPrefix(title)
    }

    private func printToTemporaryPDF() async -> PDFDocument? {
        let url = FileManager.default.temporaryDirectory.appending(path: "proofsheet-measure-\(UUID().uuidString).pdf")
        defer { try? FileManager.default.removeItem(at: url) }
        let info = layoutPrintInfo()
        info.jobDisposition = .save
        info.dictionary()[NSPrintInfo.AttributeKey.jobSavingURL] = url
        let operation = renderer.webView.printOperation(with: info)
        operation.view?.frame = renderer.webView.bounds
        operation.showsPrintPanel = false
        operation.showsProgressPanel = false
        guard await Self.run(operation, for: window) else { return nil }
        return PDFDocument(url: url)
    }

    /// Swaps what is printed (e.g. the panel's Selection option was toggled) and re-prepares.
    public func replaceContent(_ newContent: PrintContent) async {
        content = newContent
        _ = try? await renderer.webView.callAsyncJavaScript("window.Proofsheet?.resetForcedBreaks()", arguments: [:], contentWorld: .page)
        await prepare()
    }

    /// Re-applies options after the user changed them in the print panel.
    public func update(options newOptions: PrintOptions) async {
        let marginsChanged = newOptions.margins != options.margins || newOptions.headersAndFooters != options.headersAndFooters
        options = newOptions
        if marginsChanged, pagesView == nil { options.apply(to: printInfo) }
        applyAppearanceAndBackgrounds()
        await relayout()
    }

    /// Switches to the print info the print panel is editing (an accessory's `representedObject`).
    public func adopt(panelPrintInfo info: NSPrintInfo) async {
        printInfo = info
        Self.configureForPages(info)
        await relayout()
    }

    /// Paper size, orientation or scale changed in the panel itself.
    public func printInfoDidChange() async {
        await relayout()
    }

    private func relayout() async {
        resize()
        _ = try? await renderer.webView.callAsyncJavaScript("window.Proofsheet?.resetForcedBreaks()", arguments: [:], contentWorld: .page)
        await applyPrintLayout()
        await keepHeadingsWithContent()
    }

    public struct LayoutReport: Sendable, Equatable {
        public let tooTall: Int
        public let tooWide: Int
    }

    @discardableResult
    public func applyPrintLayout() async -> LayoutReport {
        let result = try? await renderer.webView.callAsyncJavaScript(
            "return window.Proofsheet?.preparePrint(options) ?? null",
            arguments: ["options": ["fitToWidth": options.fitToPageWidth, "backgrounds": options.backgrounds,
                                    "pageHeight": Double(pageHeightInCSSPixels)]],
            contentWorld: .page) as? [String: Any]
        return LayoutReport(tooTall: result?["tooTall"] as? Int ?? 0, tooWide: result?["tooWide"] as? Int ?? 0)
    }

    // MARK: Operations

    /// The operation for the print panel (call `prepare()` first). It prints the laid-out
    /// pages, so the panel's preview always matches the output; option, margin, paper and
    /// orientation changes re-lay out the pages and refresh the preview.
    public func makeOperation() -> NSPrintOperation {
        let view = PrintPagesView()
        pagesView = view
        let operation = NSPrintOperation(view: view, printInfo: printInfo)
        operation.jobTitle = title
        operation.canSpawnSeparateThread = false
        // The panel edits the operation's copy; adopt it so paper and orientation changes are seen.
        printInfo = operation.printInfo
        Self.configureForPages(printInfo)
        view.show(pages, scale: printInfo.scalingFactor, decorations: decorations)
        return operation
    }

    /// The laid-out pages already contain Proofsheet's margins, header and footer.
    private static func configureForPages(_ info: NSPrintInfo) {
        info.topMargin = 0
        info.bottomMargin = 0
        info.leftMargin = 0
        info.rightMargin = 0
        info.dictionary()[NSPrintInfo.AttributeKey.headerAndFooter] = false
        info.isHorizontallyCentered = false
        info.isVerticallyCentered = false
    }

    /// Runs `operation` modally for `window` (a sheet when shown) and returns success.
    public static func run(_ operation: NSPrintOperation, for window: NSWindow) async -> Bool {
        let completion = PrintCompletion()
        return await withCheckedContinuation { continuation in
            completion.continuation = continuation
            operation.runModal(for: window, delegate: completion,
                               didRun: #selector(PrintCompletion.printOperationDidRun(_:success:contextInfo:)), contextInfo: nil)
        }
    }

    /// Headings currently in the print content (for the PDF outline).
    func headingOutline() async -> [(level: Int, text: String, id: String)] {
        let result = try? await renderer.webView.callAsyncJavaScript("return window.Proofsheet?.headingOutline() ?? []", arguments: [:], contentWorld: .page)
        return (result as? [[String: Any]] ?? []).compactMap { item in
            guard let level = item["level"] as? Int, let text = item["text"] as? String, !text.isEmpty else { return nil }
            return (level, text, item["id"] as? String ?? "")
        }
    }

    /// The offscreen host window (print operations need one to run).
    public var hostWindow: NSWindow { window }
}

private final class PrintCompletion: NSObject {
    var continuation: CheckedContinuation<Bool, Never>?
    @objc func printOperationDidRun(_ operation: NSPrintOperation, success: Bool, contextInfo: UnsafeMutableRawPointer?) {
        continuation?.resume(returning: success)
        continuation = nil
    }
}

// MARK: - PDF export

/// Export as PDF (spec §8): the same pagination as printing, then a heading outline
/// (bookmarks) and document metadata added with PDFKit.
@MainActor
public enum PDFExporter {
    public struct Result: Sendable {
        public let pageCount: Int
        public let outlineEntries: Int
    }

    /// `files`: a folder exported as one document (spec §21.8): a bookmark per file, its headings inside.
    public static func export(_ job: PrintJob, to url: URL, documentTitle: String, files: [FolderExport.File]? = nil) async throws -> Result {
        // WebKit prints to a temporary file in the app's own container; the finished PDF is then
        // written straight into the chosen file. A sandboxed app may write only the file the
        // user chose (not hidden siblings an atomic write would create), on any volume.
        let scratch = FileManager.default.temporaryDirectory.appending(path: "proofsheet-export-\(UUID().uuidString).pdf")
        defer { try? FileManager.default.removeItem(at: scratch) }
        let info = job.layoutPrintInfo()
        info.jobDisposition = .save
        info.dictionary()[NSPrintInfo.AttributeKey.jobSavingURL] = scratch
        let operation = job.renderer.webView.printOperation(with: info)
        operation.jobTitle = job.title
        operation.view?.frame = job.renderer.webView.bounds
        operation.showsPrintPanel = false
        operation.showsProgressPanel = false
        guard await PrintJob.run(operation, for: job.hostWindow) else { throw CocoaError(.fileWriteUnknown) }
        guard let printed = PDFDocument(url: scratch) else { throw CocoaError(.fileReadCorruptFile) }
        // PDFKit (macOS 27) silently drops an outline added to the PDF WebKit wrote; copying the
        // pages into a fresh document keeps text, links and the new outline (docs/DECISIONS.md).
        let pdf = PDFDocument()
        for index in 0..<printed.pageCount {
            if let page = printed.page(at: index)?.copy() as? PDFPage { pdf.insert(page, at: index) }
        }

        let headings = await job.headingOutline()
        let entries: Int
        if let files {
            entries = addOutline(to: pdf, entries: fileOutline(files: files, headings: headings.map { ($0.level, $0.text) }))
        } else {
            entries = addOutline(to: pdf, headings: headings.map { ($0.level, $0.text) })
        }
        var attributes = pdf.documentAttributes ?? [:]
        attributes[PDFDocumentAttribute.titleAttribute] = documentTitle
        attributes[PDFDocumentAttribute.creatorAttribute] = MarkdownRenderKit.displayName
        attributes[PDFDocumentAttribute.producerAttribute] = "\(MarkdownRenderKit.displayName) (WebKit, PDFKit)"
        pdf.documentAttributes = attributes
        // Serialize from memory, then write into the chosen file itself.
        guard let data = pdf.dataRepresentation() else { throw CocoaError(.fileWriteUnknown) }
        try data.write(to: url)
        return Result(pageCount: pdf.pageCount, outlineEntries: entries)
    }

    /// An outline entry: found in the PDF by `text` (or placed where the entry before it is),
    /// shown as `label`.
    struct OutlineEntry {
        var level: Int
        var text: String
        var label: String
        var atPrevious = false
    }

    /// Outline entries for a folder export: each file (labeled with its path, placed at its first
    /// heading) holds its headings one level down. Files without headings get no bookmark.
    static func fileOutline(files: [FolderExport.File], headings: [(level: Int, text: String)]) -> [OutlineEntry] {
        var entries: [OutlineEntry] = []
        var index = 0
        for file in files {
            let own = Array(headings[min(index, headings.count)..<min(index + file.headingCount, headings.count)])
            index += file.headingCount
            guard let first = own.first else { continue }
            entries.append(OutlineEntry(level: 1, text: first.text, label: file.path))
            for (k, heading) in own.enumerated() {
                entries.append(OutlineEntry(level: heading.level + 1, text: heading.text, label: heading.text, atPrevious: k == 0))
            }
        }
        return entries
    }

    /// Builds a nested outline by finding each heading's text, in order, in the PDF.
    static func addOutline(to pdf: PDFDocument, headings: [(level: Int, text: String)]) -> Int {
        addOutline(to: pdf, entries: headings.map { OutlineEntry(level: $0.level, text: $0.text, label: $0.text) })
    }

    static func addOutline(to pdf: PDFDocument, entries headings: [OutlineEntry]) -> Int {
        let root = PDFOutline()
        // The root must be attached to the document before children are added, or PDFKit
        // drops the outline when writing.
        pdf.outlineRoot = root
        var stack: [(level: Int, item: PDFOutline)] = [(0, root)]
        var searchFrom: PDFSelection?
        var count = 0
        var previous: PDFDestination?
        for heading in headings {
            let needle = heading.text.split(whereSeparator: \.isWhitespace).joined(separator: " ")
            guard !needle.isEmpty else { continue }
            let destination: PDFDestination
            if heading.atPrevious, let previous {
                destination = previous
            } else {
                // As written first (body text often mentions a heading in lower case before it).
                let found = pdf.findString(needle, fromSelection: searchFrom, withOptions: [])
                    ?? pdf.findString(needle, fromSelection: searchFrom, withOptions: [.caseInsensitive])
                    ?? pdf.findString(String(needle.prefix(40)), fromSelection: searchFrom, withOptions: [.caseInsensitive])
                guard let selection = found, let page = selection.pages.first else { continue }
                searchFrom = selection
                let bounds = selection.bounds(for: page)
                destination = PDFDestination(page: page, at: CGPoint(x: 0, y: min(page.bounds(for: .mediaBox).height, bounds.maxY + 12)))
            }
            previous = destination
            let item = PDFOutline()
            item.label = heading.label
            item.destination = destination
            while let last = stack.last, last.level >= heading.level { stack.removeLast() }
            let parent = stack.last!.item
            parent.insertChild(item, at: parent.numberOfChildren)
            stack.append((heading.level, item))
            count += 1
        }
        if count == 0 { pdf.outlineRoot = nil }
        return count
    }
}
