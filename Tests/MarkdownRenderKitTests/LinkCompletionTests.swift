import Foundation
import Testing
@testable import MarkdownRenderKit

/// Link entry (spec §19.8).
@Suite struct LinkCompletionTests {
    @Test func findsTheDestinationBeingTyped() throws {
        let text = "See [the guide](docs/gu"
        let context = try #require(LinkCompletion.context(in: text, at: (text as NSString).length))
        #expect(context.partial == "docs/gu" && !context.isImage)
        #expect((text as NSString).substring(with: context.range) == "docs/gu")
        let image = "Logo ![logo]("
        #expect(LinkCompletion.context(in: image, at: (image as NSString).length)?.isImage == true)
        #expect(LinkCompletion.context(in: image, at: (image as NSString).length)?.partial == "")
        #expect(LinkCompletion.context(in: "[a](done) more", at: 14) == nil, "the link is finished")
        #expect(LinkCompletion.context(in: "no link here", at: 5) == nil)
        #expect(LinkCompletion.context(in: "[a](two words", at: 13) == nil)
        let multiline = "first line\n[x]("
        #expect(LinkCompletion.context(in: multiline, at: (multiline as NSString).length)?.range.location == 15)
    }

    @Test func offersAnchorsFilesOtherFilesAnchorsAndImages() {
        let files = ["README.md", "docs/guide.md", "docs/api/index.md", "docs/my notes.md"]
        let images = ["docs/images/chart.png", "logo.png"]
        let anchorsOf = { (path: String) in path == "docs/api/index.md" ? ["endpoints", "errors"] : [] }
        func complete(_ partial: String, image: Bool = false) -> [String] {
            let context = LinkCompletion.Context(partial: partial, range: NSRange(location: 0, length: 0), isImage: image)
            return LinkCompletion.candidates(for: context, documentPath: "docs/guide.md", anchors: ["install", "usage"],
                                             files: files, images: images, anchorsOfFile: anchorsOf)
        }
        #expect(complete("") == ["#install", "#usage", "my%20notes.md", "api/index.md", "../README.md"],
                "own anchors, then files nearest first; not the document itself")
        #expect(complete("#u") == ["#usage"])
        #expect(complete("api/index.md#e") == ["api/index.md#endpoints", "api/index.md#errors"])
        #expect(complete("api/index.md#er") == ["api/index.md#errors"])
        #expect(complete("my") == ["my%20notes.md"], "matches typed names; inserts encoded paths")
        #expect(complete("ind") == ["api/index.md"], "matches the file name too")
        #expect(complete("", image: true) == ["images/chart.png", "../logo.png"])
    }
}
