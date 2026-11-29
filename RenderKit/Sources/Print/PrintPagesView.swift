import AppKit
import PDFKit

/// The view the print panel previews and prints: the pages of the job's laid-out PDF, one
/// per printed page. Pages are drawn as vector PDF, so text stays sharp and selectable.
///
/// WebKit's own printing view caches its page layout and restores the margins it first saw,
/// so the panel's preview didn't follow option changes (docs/DECISIONS.md). Printing the
/// finished pages makes the preview and the output the same pages by construction.
@MainActor
final class PrintPagesView: NSView {
    private var document: PDFDocument?
    private var pageSize = NSSize(width: 612, height: 792)
    /// The panel's scale (NSPrintInfo.scalingFactor). AppKit scales this view by it when
    /// printing, while the pages were already laid out at that scale, so pages are reported
    /// larger by the same factor and drawn to fill the paper exactly once.
    private var scale: CGFloat = 1
    private var decorations: Decorations?

    /// The printed header (title left, date right) and footer ("Page n of N", centered), drawn
    /// in the band between the printer's printable edge and the body.
    struct Decorations {
        var title: String
        var date: String
        var margins: PrintMargins
        var insets: PrintMargins
    }

    override var isFlipped: Bool { true }

    func show(_ document: PDFDocument?, scale: CGFloat, decorations: Decorations? = nil) {
        self.document = document
        self.decorations = decorations
        self.scale = max(scale, 0.01)
        if let size = document?.page(at: 0)?.bounds(for: .mediaBox).size { pageSize = size }
        let count = CGFloat(max(document?.pageCount ?? 0, 1))
        setFrameSize(NSSize(width: pageSize.width / self.scale, height: pageSize.height / self.scale * count))
        needsDisplay = true
    }

    var pageCount: Int { document?.pageCount ?? 0 }

    override func knowsPageRange(_ range: NSRangePointer) -> Bool {
        range.pointee = NSRange(location: 1, length: pageCount)
        return true
    }

    override func rectForPage(_ page: Int) -> NSRect {
        pageRect(page - 1)
    }

    /// Each page already spans the whole sheet (margins included), so it goes at the paper's
    /// origin. AppKit's default placement shifted it about 12 pt right and down, squeezing the
    /// right and bottom margins.
    override func locationOfPrintRect(_ rect: NSRect) -> NSPoint {
        .zero
    }

    private func pageRect(_ index: Int) -> NSRect {
        let height = pageSize.height / scale
        return NSRect(x: 0, y: CGFloat(index) * height, width: pageSize.width / scale, height: height)
    }

    override func draw(_ dirtyRect: NSRect) {
        guard let document, let context = NSGraphicsContext.current?.cgContext else { return }
        for index in 0..<document.pageCount {
            let rect = pageRect(index)
            guard rect.intersects(dirtyRect), let page = document.page(at: index)?.pageRef else { continue }
            context.saveGState()
            // PDF space is bottom-up; this view is flipped. Core Graphics draws the page in its own
            // coordinates (PDFPage.draw(with:to:) applied a display transform that shifted the
            // printed page by about 12 pt, squeezing the right and bottom margins).
            context.translateBy(x: rect.minX, y: rect.maxY)
            context.scaleBy(x: 1 / scale, y: -1 / scale)
            let box = page.getBoxRect(.mediaBox)
            context.translateBy(x: -box.minX, y: -box.minY)
            context.drawPDFPage(page)
            context.restoreGState()
            if let decorations {
                context.saveGState()
                context.translateBy(x: rect.minX, y: rect.minY)
                context.scaleBy(x: 1 / scale, y: 1 / scale)
                draw(decorations, page: index + 1, of: document.pageCount)
                context.restoreGState()
            }
        }
    }

    /// Draws in page points, origin at the top left (this view is flipped).
    private func draw(_ decorations: Decorations, page: Int, of count: Int) {
        let font = NSFont.systemFont(ofSize: 9)
        let color = NSColor(white: 0.25, alpha: 1)
        func text(_ string: String, alignment: NSTextAlignment) -> NSAttributedString {
            let style = NSMutableParagraphStyle()
            style.alignment = alignment
            style.lineBreakMode = .byTruncatingMiddle
            return NSAttributedString(string: string, attributes: [.font: font, .foregroundColor: color, .paragraphStyle: style])
        }
        let m = decorations.margins, insets = decorations.insets
        let lineHeight = ceil(font.ascender - font.descender + font.leading)
        let width = pageSize.width - m.left - m.right
        // Centered in the band between the printable edge and the body.
        let headerY = insets.top + max(0, (m.top - insets.top - lineHeight) / 2)
        let footerY = pageSize.height - m.bottom + max(0, (m.bottom - insets.bottom - lineHeight) / 2)
        let date = text(decorations.date, alignment: .right)
        let dateWidth = ceil(date.size().width)
        text(decorations.title, alignment: .left).draw(in: NSRect(x: m.left, y: headerY, width: max(0, width - dateWidth - 12), height: lineHeight))
        date.draw(in: NSRect(x: m.left + width - dateWidth, y: headerY, width: dateWidth, height: lineHeight))
        let footer = String(localized: "Page \(page) of \(count)")
        text(footer, alignment: .center).draw(in: NSRect(x: m.left, y: footerY, width: width, height: lineHeight))
    }
}
