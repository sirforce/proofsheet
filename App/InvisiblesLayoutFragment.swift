import AppKit
import MarkdownRenderKit

/// View ▸ Show Invisibles (spec §18.4): draws tabs (→), trailing spaces (·) and each line's
/// ending (␊ LF, ␍␊ CRLF, ␍ CR) over the text, so users can trust what is in the file.
/// Nothing is inserted into the text; this only draws.
final class InvisiblesLayoutFragment: NSTextLayoutFragment {
    override var renderingSurfaceBounds: CGRect {
        // Room for the line-ending mark after the last glyph.
        var bounds = super.renderingSurfaceBounds
        bounds.size.width += 40
        return bounds
    }

    override func draw(at point: CGPoint, in context: CGContext) {
        super.draw(at: point, in: context)
        guard let paragraph = textElement as? NSTextParagraph else { return }
        let attributed = paragraph.attributedString
        let string = attributed.string as NSString
        let marks = EditorAssist.invisibleMarks(in: string as String)
        guard !marks.isEmpty else { return }
        let font = (attributed.length > 0 ? attributed.attribute(.font, at: 0, effectiveRange: nil) as? NSFont : nil)
            ?? .monospacedSystemFont(ofSize: NSFont.systemFontSize, weight: .regular)
        let attributes: [NSAttributedString.Key: Any] = [.font: font, .foregroundColor: NSColor.tertiaryLabelColor]
        NSGraphicsContext.saveGraphicsState()
        NSGraphicsContext.current = NSGraphicsContext(cgContext: context, flipped: true)
        for (index, symbol) in marks {
            guard let line = textLineFragments.first(where: { NSLocationInRange(index, $0.characterRange) }) ?? textLineFragments.last else { continue }
            let x = line.locationForCharacter(at: index).x
            let origin = CGPoint(x: point.x + line.typographicBounds.minX + x, y: point.y + line.typographicBounds.minY)
            NSAttributedString(string: symbol, attributes: attributes).draw(at: origin)
        }
        NSGraphicsContext.restoreGraphicsState()
    }
}
