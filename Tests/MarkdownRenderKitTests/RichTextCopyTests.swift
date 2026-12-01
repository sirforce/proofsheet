import AppKit
import Foundation
import Testing
@testable import MarkdownRenderKit

/// Copy as Rich Text (spec §19.11).
@MainActor
@Suite(.serialized) struct RichTextCopyTests {
    static let markdown = """
    ## Plan

    Some **bold**, *italic* and `code` with a [link](https://example.com).

    | Name | Done |
    | --- | :---: |
    | alpha | yes |

    - [x] shipped
    - [ ] next

    Inline $E = mc^2$ math.

    ```mermaid
    flowchart LR
      A[Start] --> B[Finish]
    ```

    """

    @Test func clipboardHasInlineStylesImagesAndAllFlavors() async throws {
        let fragment = try await HTMLExporter.renderFragment(markdown: Self.markdown, documentURL: nil)
        let clipboard = try #require(await RichTextCopier.make(fragment: fragment.html, mathStyle: fragment.mathStyle, documentURL: nil, markdown: Self.markdown))
        // HTML: inline styles, no classes, diagram and math as PNG images with alt text.
        #expect(clipboard.html.contains("style=\""))
        #expect(clipboard.html.contains("font-weight: 600") || clipboard.html.contains("font-weight: 700"), "bold and headings keep their weight")
        #expect(clipboard.html.contains("monospace") || clipboard.html.contains("Menlo"), "code keeps a monospaced font")
        #expect(!clipboard.html.contains("class=\""))
        #expect(!clipboard.html.lowercased().contains("<script"))
        #expect(!clipboard.html.contains("<svg"), "diagrams and math become images")
        let images = clipboard.html.components(separatedBy: "<img src=\"data:image/png;base64,").count - 1
        #expect(images == 2, "one diagram, one formula: \(images)")
        // The diagram image is real: 2× its layout size, with drawn (non-white) pixels.
        let marker = "<img src=\"data:image/png;base64,"
        let parts = clipboard.html.components(separatedBy: marker)
        var drawnImages = 0
        for part in parts.dropFirst() {
            let base64 = String(part.prefix { $0 != "\"" })
            guard let data = Data(base64Encoded: base64), let bitmap = NSBitmapImageRep(data: data) else { continue }
            let width = part.range(of: #"width="(\d+)""#, options: .regularExpression).map { Int(part[$0].filter(\.isNumber)) ?? 0 } ?? 0
            #expect(bitmap.pixelsWide >= width * 2 - 2, "2× pixels: \(bitmap.pixelsWide) for width \(width)")
            var dark = 0
            for x in stride(from: 0, to: bitmap.pixelsWide, by: 3) {
                for y in stride(from: 0, to: bitmap.pixelsHigh, by: 3) {
                    if let color = bitmap.colorAt(x: x, y: y), color.brightnessComponent < 0.6 { dark += 1 }
                }
            }
            if dark > 5 { drawnImages += 1 }
        }
        #expect(drawnImages == 2, "both images have drawn content: \(drawnImages)")
        #expect(clipboard.html.contains("<table"))
        #expect(clipboard.html.contains("☑") && clipboard.html.contains("☐"))
        // Plain text: the rendered text, task boxes as ☐/☑.
        #expect(clipboard.text.contains("Some bold, italic and code with a link."))
        #expect(clipboard.text.contains("☑ shipped") && clipboard.text.contains("☐ next"))
        #expect(!clipboard.text.contains("**"))
        // RTF and the Markdown source.
        let rtf = try #require(clipboard.rtf)
        let rtfText = String(decoding: rtf, as: UTF8.self)
        #expect(rtfText.hasPrefix("{\\rtf"))
        #expect(rtfText.contains("\\b"), "bold survives in RTF")
        #expect(clipboard.markdown == Self.markdown)
    }
}
