import Foundation
import Testing
@testable import MarkdownRenderKit

/// Paste and drop images (spec §19.3, §19.18): naming and collisions.
@Suite struct ImageInsertionTests {
    @Test func picksTheFolderTheDocumentAlreadyUses() {
        #expect(ImageInsertion.imageFolder(for: "# No images\n", fallback: "images") == "images")
        #expect(ImageInsertion.imageFolder(for: "# x\n", fallback: " /media/ ") == "media")
        let source = """
            ![a](assets/a.png) ![b](./assets/b.png) ![c](img/c.png)
            <img src="assets/d.png"> ![web](https://example.com/x.png) ![up](../shared/e.png)
            ```
            ![in code](code/z.png) ![in code](code/y.png) ![in code](code/x.png)
            ```
            """
        #expect(ImageInsertion.imageFolder(for: source, fallback: "images") == "assets")
        #expect(ImageInsertion.imageFolder(for: "![x](Notes.assets/x.png)", fallback: "images") == "Notes.assets")
    }

    @Test func namesAreSafeAndPastedNamesUseTheClock() {
        #expect(ImageInsertion.sanitize("My Screen Shot (2).png") == "My-Screen-Shot-2.png")
        #expect(ImageInsertion.sanitize("Café über.jpg") == "Caf-ber.jpg")
        #expect(ImageInsertion.sanitize("..hidden.png") == "hidden.png")
        #expect(ImageInsertion.sanitize("日本.png") == "image.png")
        let date = Date(timeIntervalSince1970: 1_796_000_000) // 2026-11-30 00:53:20 UTC
        #expect(ImageInsertion.pastedName(at: date, extension: "png", timeZone: TimeZone(identifier: "UTC")!) == "image-20261130-005320.png")
        #expect(ImageInsertion.altText(fromFileName: "my-screen_shot.png") == "my screen shot")
    }

    @Test func neverOverwritesAndReusesIdenticalFiles() throws {
        let folder = FileManager.default.temporaryDirectory.appending(path: "images-\(UUID().uuidString)", directoryHint: .isDirectory)
        defer { try? FileManager.default.removeItem(at: folder) }
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let a = Data("a".utf8), b = Data("b".utf8)
        #expect(ImageInsertion.placement(name: "pic.png", data: a, in: folder) == .write(folder.appending(path: "pic.png")))
        try a.write(to: folder.appending(path: "pic.png"))
        #expect(ImageInsertion.placement(name: "pic.png", data: a, in: folder) == .reuse(folder.appending(path: "pic.png")))
        #expect(ImageInsertion.placement(name: "pic.png", data: b, in: folder) == .write(folder.appending(path: "pic-2.png")))
        try b.write(to: folder.appending(path: "pic-2.png"))
        #expect(ImageInsertion.placement(name: "pic.png", data: Data("c".utf8), in: folder) == .write(folder.appending(path: "pic-3.png")))
        #expect(ImageInsertion.placement(name: "pic.png", data: b, in: folder) == .reuse(folder.appending(path: "pic-2.png")))
    }

    @Test func linksAreRelativeAndEncoded() {
        let doc = URL(fileURLWithPath: "/repo/docs", isDirectory: true)
        #expect(ImageInsertion.relativeLink(from: doc, to: URL(fileURLWithPath: "/repo/docs/images/a b.png")) == "images/a%20b.png")
        #expect(ImageInsertion.relativeLink(from: doc, to: URL(fileURLWithPath: "/repo/shared/x(1).pdf")) == "../shared/x%281%29.pdf")
        #expect(ImageInsertion.markdown(for: "images/a.png", fileName: "my-chart.png", isImage: true) == "![my chart](images/a.png)")
        #expect(ImageInsertion.markdown(for: "../spec.pdf", fileName: "spec.pdf", isImage: false) == "[spec](../spec.pdf)")
    }
}
