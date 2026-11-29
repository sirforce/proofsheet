import AppKit
import Foundation
import PDFKit
import Testing
@testable import MarkdownRenderKit

/// Printing and PDF export (spec §8, §14): real PDFs generated through PrintJob/PDFExporter.
@MainActor
@Suite(.serialized) struct PrintTests {
    func job(_ fixture: String, options: PrintOptions = PrintOptions(), paper: NSSize = NSSize(width: 612, height: 792)) async throws -> PrintJob {
        let url = FixtureCorpus.root.appending(path: fixture)
        guard case .page(let html, _, _) = DocumentLoader.prepare(fileURL: url, limits: .unlimited) else { throw CocoaError(.fileReadCorruptFile) }
        let info = NSPrintInfo()
        info.paperSize = paper
        let job = PrintJob(content: .page(html), title: url.lastPathComponent, documentURL: url, printInfo: info, options: options, allowRemoteImages: false)
        #expect(await job.prepare())
        return job
    }

    func export(_ job: PrintJob, title: String = "Test") async throws -> (PDFDocument, PDFExporter.Result) {
        let out = FileManager.default.temporaryDirectory.appending(path: "print-\(UUID().uuidString).pdf")
        let result = try await PDFExporter.export(job, to: out, documentTitle: title)
        return (try #require(PDFDocument(url: out)), result)
    }

    @Test func exportHasOutlineMetadataTextAndLinks() async throws {
        let (pdf, result) = try await export(try await job("readmes/BurntSushi-ripgrep.md"), title: "ripgrep (rg)")
        #expect(pdf.pageCount == result.pageCount)
        #expect(pdf.pageCount > 5)
        #expect(result.outlineEntries >= 10, "outline: \(result.outlineEntries)")
        #expect(pdf.outlineRoot?.numberOfChildren ?? 0 > 0)
        #expect(pdf.documentAttributes?[PDFDocumentAttribute.titleAttribute] as? String == "ripgrep (rg)")
        #expect(pdf.documentAttributes?[PDFDocumentAttribute.creatorAttribute] as? String == MarkdownRenderKit.displayName)
        // Vector, selectable text and clickable links.
        #expect(pdf.page(at: 0)?.string?.contains("ripgrep") == true)
        let links = (0..<pdf.pageCount).flatMap { pdf.page(at: $0)!.annotations }.filter { $0.type == "Link" }
        #expect(links.count > 20)
        // Outline entries point at the right pages (heading text is on the destination page).
        var entry = pdf.outlineRoot?.child(at: 0)
        var checked = 0
        while let item = entry, checked < 5, let page = item.destination?.page {
            let text = (page.string ?? "").split(whereSeparator: \.isWhitespace).joined(separator: " ")
            let label = (item.label ?? "").split(whereSeparator: \.isWhitespace).joined(separator: " ")
            #expect(text.localizedCaseInsensitiveContains(String(label.prefix(30))), "\(label)")
            checked += 1
            entry = item.parent.flatMap { parent in
                let index = (0..<parent.numberOfChildren).first { parent.child(at: $0) === item } ?? 0
                return index + 1 < parent.numberOfChildren ? parent.child(at: index + 1) : nil
            }
        }
    }

    @Test func marginsReflowAndAreHonored() async throws {
        var wide = PrintOptions(); wide.marginPreset = .wide
        var narrow = PrintOptions(); narrow.marginPreset = .narrow
        let (wideDoc, _) = try await export(try await job("readmes/BurntSushi-ripgrep.md", options: wide))
        let (narrowDoc, _) = try await export(try await job("readmes/BurntSushi-ripgrep.md", options: narrow))
        // Bigger margins → less room per page → more pages (text reflows rather than shrinking).
        #expect(wideDoc.pageCount > narrowDoc.pageCount, "wide \(wideDoc.pageCount) vs narrow \(narrowDoc.pageCount)")
        // Body text starts inside the 1 in margin box.
        let body = try #require(wideDoc.findString("ripgrep is a line-oriented", withOptions: []).first)
        let bounds = body.bounds(for: try #require(body.pages.first))
        #expect(bounds.minX >= 70, "left text edge \(bounds.minX)")
        let top = try #require(body.pages.first).bounds(for: .mediaBox).height - bounds.maxY
        #expect(top >= 70, "top text edge \(top)")
    }

    /// A job whose print info saves to a file (as the app does in UI-testing mode), so the
    /// operation handed to the print panel can run without a printer or save panel.
    func liveJob(_ fixture: String) async throws -> (PrintJob, URL) {
        let url = FixtureCorpus.root.appending(path: fixture)
        guard case .page(let html, _, _) = DocumentLoader.prepare(fileURL: url, limits: .unlimited) else { throw CocoaError(.fileReadCorruptFile) }
        let out = FileManager.default.temporaryDirectory.appending(path: "live-\(UUID().uuidString).pdf")
        let info = NSPrintInfo()
        info.paperSize = NSSize(width: 612, height: 792)
        info.jobDisposition = .save
        info.dictionary()[NSPrintInfo.AttributeKey.jobSavingURL] = out
        let job = PrintJob(content: .page(html), title: url.lastPathComponent, documentURL: url, printInfo: info, options: PrintOptions(), allowRemoteImages: false)
        #expect(await job.prepare())
        return (job, out)
    }

    /// Runs the operation like the app does (for a separate document window), panel hidden.
    func run(_ operation: NSPrintOperation, savingTo out: URL) async throws -> PDFDocument {
        operation.showsPrintPanel = false
        operation.showsProgressPanel = false
        let window = NSWindow(contentRect: .init(x: 0, y: 0, width: 400, height: 400), styleMask: [.titled], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        defer { window.close() }
        #expect(await PrintJob.run(operation, for: window))
        return try #require(PDFDocument(url: out))
    }

    func leftEdge(_ pdf: PDFDocument) throws -> CGFloat {
        let body = try #require(pdf.findString("ripgrep is a line-oriented", withOptions: []).first)
        return body.bounds(for: try #require(body.pages.first)).minX
    }

    /// The operation handed to the print panel prints the document (not blank pages).
    @Test(.timeLimit(.minutes(1))) func panelOperationPrintsContent() async throws {
        let (printJob, out) = try await liveJob("readmes/BurntSushi-ripgrep.md")
        let pdf = try await run(printJob.makeOperation(), savingTo: out)
        #expect(pdf.pageCount == printJob.measuredPageCount, "live \(pdf.pageCount) vs measured \(printJob.measuredPageCount ?? -1)")
        #expect(pdf.page(at: 0)?.string?.contains("ripgrep is a line-oriented") == true, "page 1: \(pdf.page(at: 0)?.string?.prefix(120) ?? "nil")")
    }

    /// Margin changes made in the panel reach the operation the panel runs.
    @Test(.timeLimit(.minutes(1))) func panelChangesReachTheLiveOperation() async throws {
        let (printJob, out) = try await liveJob("readmes/BurntSushi-ripgrep.md")
        let operation = printJob.makeOperation()
        let normalPages = try #require(printJob.pages).pageCount
        var wide = PrintOptions(); wide.marginPreset = .wide
        await printJob.update(options: wide) // what the accessory does for Margins: Wide
        // The panel's preview shows the job's pages; they follow the change.
        #expect(try #require(printJob.pages).pageCount > normalPages)
        var range = NSRange()
        #expect(operation.view?.knowsPageRange(&range) == true && range.length == printJob.pages?.pageCount, "\(range)")
        let wideDoc = try await run(operation, savingTo: out)
        let edge = try leftEdge(wideDoc)
        #expect(edge >= 70, "left text edge \(edge)")
        let (reference, _) = try await export(try await job("readmes/BurntSushi-ripgrep.md", options: wide))
        #expect(wideDoc.pageCount == reference.pageCount, "live \(wideDoc.pageCount) vs reference \(reference.pageCount)")
        #expect(printJob.printInfo === operation.printInfo)
    }

    /// Turning off headers and footers and fit-to-width in the panel reaches the output.
    @Test(.timeLimit(.minutes(1))) func panelOptionTogglesReachTheLiveOperation() async throws {
        let (printJob, out) = try await liveJob("readmes/BurntSushi-ripgrep.md")
        let operation = printJob.makeOperation()
        var options = PrintOptions()
        options.headersAndFooters = false
        options.fitToPageWidth = false
        await printJob.update(options: options)
        let pdf = try await run(operation, savingTo: out)
        let text = try #require(pdf.page(at: 0)?.string)
        #expect(!text.contains("Page 1 of"), "footer still printed")
        #expect(text.contains("ripgrep is a line-oriented"))
        // GitHub's 980 px column scaled to the page: smaller text, so fewer pages than fitted.
        let (fitted, _) = try await export(try await job("readmes/BurntSushi-ripgrep.md"))
        #expect(pdf.pageCount < fitted.pageCount, "unfitted \(pdf.pageCount) vs fitted \(fitted.pageCount)")
    }

    /// Paper size chosen in the panel itself reaches the output (A4 is narrower than Letter).
    @Test(.timeLimit(.minutes(1))) func panelPaperChangeReachesTheLiveOperation() async throws {
        let (printJob, out) = try await liveJob("readmes/BurntSushi-ripgrep.md")
        let operation = printJob.makeOperation()
        operation.printInfo.paperSize = NSSize(width: 595, height: 842)
        await printJob.printInfoDidChange() // what the accessory's paper-size observer does
        let pdf = try await run(operation, savingTo: out)
        let page = try #require(pdf.page(at: 0))
        #expect(abs(page.bounds(for: .mediaBox).width - 595) < 1)
        #expect(page.string?.contains("ripgrep is a line-oriented") == true)
        let edge = try leftEdge(pdf)
        #expect(edge >= 34 && edge < 60, "left text edge \(edge)")
    }

    /// Printed pages keep the margins on all four sides, widened where the printer can't reach,
    /// and the header and footer land inside the printer's printable area (owner reports: the
    /// right and bottom margins were squeezed; the footer could be clipped by the printer).
    @Test(.timeLimit(.minutes(1)), arguments: [PrintOptions.MarginPreset.narrow, .normal, .wide])
    func printedPagesStayInsideMarginsAndPrintableArea(_ preset: PrintOptions.MarginPreset) async throws {
        let url = FixtureCorpus.root.appending(path: "viewer/reflow.md")
        guard case .page(let html, _, _) = DocumentLoader.prepare(fileURL: url, limits: .unlimited) else { return }
        let info = NSPrintInfo.shared.copy() as! NSPrintInfo // the Mac's default printer and its printable area
        let out = FileManager.default.temporaryDirectory.appending(path: "edges-\(UUID().uuidString).pdf")
        info.paperSize = NSSize(width: 612, height: 792)
        info.jobDisposition = .save
        info.dictionary()[NSPrintInfo.AttributeKey.jobSavingURL] = out
        let printJob = PrintJob(content: .page(html), title: "reflow.md", documentURL: url, printInfo: info, options: PrintOptions(), allowRemoteImages: false)
        printJob.respectsPrintableArea = true
        #expect(await printJob.prepare())
        let operation = printJob.makeOperation()
        var options = PrintOptions(); options.marginPreset = preset
        await printJob.update(options: options) // changed in the panel, after it opened
        let printed = try await run(operation, savingTo: out)

        let chosen = try #require(preset.margins), insets = printJob.printerInsets, margins = printJob.effectiveMargins
        #expect(margins.left >= max(chosen.left, insets.left) && margins.right >= max(chosen.right, insets.right))
        #expect(margins.top >= insets.top + PrintJob.headerBand && margins.bottom >= insets.bottom + PrintJob.headerBand)

        let page = try #require(printed.page(at: 1)) // a full page of body text
        let box = page.bounds(for: .mediaBox)
        let lines = (page.selection(for: box)?.selectionsByLine() ?? []).filter { ($0.string ?? "").contains { !$0.isWhitespace } }
        let date = try #require(printJob.decorations).date
        let isDecoration = { (line: PDFSelection) in ["reflow.md", "Page 2 of", date].contains { (line.string ?? "").contains($0) } }
        let body = lines.filter { !isDecoration($0) }.map { $0.bounds(for: page) }
        let left = try #require(body.map(\.minX).min()), right = box.width - (try #require(body.map(\.maxX).max()))
        let top = box.height - (try #require(body.map(\.maxY).max())), bottom = try #require(body.map(\.minY).min())
        #expect(abs(left - margins.left) < 4, "left \(left) vs \(margins.left)")
        #expect(abs(right - margins.right) < 4, "right \(right) vs \(margins.right)")
        #expect(abs(top - margins.top) < 6, "top \(top) vs \(margins.top)")
        #expect(bottom >= margins.bottom - 2, "bottom \(bottom) vs \(margins.bottom)")

        // Header (title, date) and footer (page number) are all inside the printable area.
        let decorations = lines.filter(isDecoration).map { $0.bounds(for: page) }
        #expect(decorations.count >= 2, "\(lines.filter(isDecoration).map { $0.string ?? "" })")
        let printable = box.insetBy(dx: 0, dy: 0).inset(by: insets)
        for rect in decorations { #expect(printable.insetBy(dx: -1, dy: -1).contains(rect), "\(rect) outside \(printable)") }
    }

    @Test func customMarginsAndScaling() async throws {
        var custom = PrintOptions()
        custom.marginPreset = .custom
        custom.customMargins = PrintMargins(top: 50, bottom: 50, left: 100, right: 100)
        let printJob = try await job("features/tables.md", options: custom)
        #expect(printJob.printInfo.leftMargin == 100 && printJob.printInfo.topMargin == 50)
        #expect(printJob.printableSize.width == printJob.printInfo.paperSize.width - 200)
        let (normal, _) = try await export(try await job("readmes/BurntSushi-ripgrep.md"))
        let half = try await job("readmes/BurntSushi-ripgrep.md")
        half.printInfo.scalingFactor = 0.5
        let (halfDoc, _) = try await export(half)
        #expect(halfDoc.pageCount < normal.pageCount)
    }

    @Test func headersAndFootersToggle() async throws {
        let (with, _) = try await export(try await job("features/lists.md"))
        #expect(with.page(at: 0)?.string?.contains("Page 1 of") == true)
        var off = PrintOptions(); off.headersAndFooters = false
        let (without, _) = try await export(try await job("features/lists.md", options: off))
        #expect(without.page(at: 0)?.string?.contains("Page 1 of") == false)
    }

    @Test(arguments: ["features/images.md", "mermaid/wide.md", "mermaid/gantt.md", "features/tables.md", "features/math-advanced.md"])
    func nothingClippedOrOffPage(_ fixture: String) async throws {
        let printJob = try await job(fixture)
        let report = await printJob.applyPrintLayout()
        #expect(report.tooTall == 0 && report.tooWide == 0, "\(fixture): \(report)")
    }

    @Test func headingsNeverEndAPage() async throws {
        let printJob = try await job("viewer/long.md")
        let (pdf, _) = try await export(printJob)
        #expect(pdf.pageCount > 2)
        for index in 0..<(pdf.pageCount - 1) {
            let page = pdf.page(at: index)!
            let lines = (page.string ?? "").split(separator: "\n").map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty }
            // Ignore the footer ("Page n of N") and header lines.
            let body = lines.filter { !$0.hasPrefix("Page ") && !$0.contains("long.md") }
            let last = body.last ?? ""
            if last.hasPrefix("Section ") {
                print("STRANDED page \(index + 1)/\(pdf.pageCount): last lines \(body.suffix(3)) | next: \(pdf.page(at: index + 1)?.string?.prefix(80) ?? "")")
            }
            #expect(!last.hasPrefix("Section "), "page \(index + 1) of \(pdf.pageCount) ends with heading “\(last)”; next page starts “\(pdf.page(at: index + 1)?.string?.prefix(60) ?? "")”")
        }
    }

    @Test func fragmentPrintingKeepsRenderedOutput() async throws {
        // Section of a document with a diagram, taken as rendered HTML (like Print Section…).
        let url = FixtureCorpus.root.appending(path: "mermaid/multiple.md")
        guard case .page(let html, _, _) = DocumentLoader.prepare(fileURL: url, limits: .unlimited) else { return }
        let viewer = PrintJob(content: .page(html), title: "multiple", documentURL: url, printInfo: NSPrintInfo(), options: .init(), allowRemoteImages: false)
        #expect(await viewer.prepare())
        let body = try await viewer.renderer.webView.callAsyncJavaScript(
            "return document.querySelector('.markdown-body').innerHTML", arguments: [:], contentWorld: .page) as? String ?? ""
        let fragment = PrintJob(content: .fragment(body, features: .init(highlighting: false, mermaid: true, math: false)),
                                title: "fragment", documentURL: url, printInfo: NSPrintInfo(), options: .init(), allowRemoteImages: false)
        #expect(await fragment.prepare())
        let svgs = try await fragment.renderer.webView.callAsyncJavaScript(
            "return document.querySelectorAll('.ps-mermaid > svg').length", arguments: [:], contentWorld: .page) as? Int
        #expect(svgs == 3)
    }

    @Test func fragmentSanitizerRemovesActiveContent() {
        let dirty = """
        <p onclick="x()">Hi<script>alert(1)</script></p><a href="javascript:alert(1)">j</a><a href="https://e.com">ok</a>
        <img src="data:image/svg+xml,<svg onload=alert(1)>"><img src="data:image/png;base64,AAAA"><iframe src="x"></iframe>
        <svg viewBox="0 0 10 10"><style>.a{fill:red}</style><a xlink:href="javascript:alert(1)"><rect class="a" width="5" height="5"/></a></svg>
        <span style="--shiki-light:#000">code</span>
        """
        let clean = FragmentSanitizer.sanitize(dirty)
        #expect(!clean.contains("script") && !clean.contains("onclick") && !clean.contains("javascript:") && !clean.contains("iframe"))
        #expect(!clean.contains("data:image/svg"))
        #expect(clean.contains("data:image/png"))
        #expect(clean.contains("https://e.com") && clean.contains("<style>") && clean.contains("--shiki-light"))
    }
}

private extension CGRect {
    func inset(by m: PrintMargins) -> CGRect {
        CGRect(x: minX + m.left, y: minY + m.bottom, width: width - m.left - m.right, height: height - m.top - m.bottom)
    }
}
