import AppKit
import Foundation
import PDFKit
import Testing
@testable import MarkdownRenderKit

/// The conversions behind the Shortcuts actions and Finder services (spec §19.14).
@MainActor
@Suite(.serialized) struct MarkdownConverterTests {
    let book = FixtureCorpus.root.appending(path: "export/book.md")

    @Test func convertsToEveryFormat() async throws {
        let pdf = try await MarkdownConverter.convert(fileURL: book, to: .pdf)
        let document = try #require(PDFDocument(data: pdf))
        #expect(document.pageCount >= 1)
        #expect(document.string?.contains("Part Two") == true)
        let html = String(decoding: try await MarkdownConverter.convert(fileURL: book, to: .html), as: UTF8.self)
        #expect(html.hasPrefix("<!DOCTYPE html>") && StandaloneHTML.isStatic(html))
        let word = try await MarkdownConverter.convert(fileURL: book, to: .word)
        let epub = try await MarkdownConverter.convert(fileURL: book, to: .epub)
        #expect(word.starts(with: [0x50, 0x4B, 0x03, 0x04]) && epub.starts(with: [0x50, 0x4B, 0x03, 0x04]), "ZIP packages")
        #expect(String(decoding: epub[30..<38], as: UTF8.self) == "mimetype")
    }

    @Test func readsHeadingsFrontMatterLinksAndWords() throws {
        let source = try String(contentsOf: book, encoding: .utf8)
        #expect(MarkdownConverter.headings(of: source).first == "1\tPart One\t#part-one")
        #expect(MarkdownConverter.headings(of: source).contains("2\tSetup\t#setup"))
        let matter = MarkdownConverter.frontMatter(of: source)
        #expect(matter.first?.key == "title" && matter.first?.value == "A Small Book")
        #expect(MarkdownConverter.linkProblems(fileURL: book, source: source).contains { $0.hasPrefix("line ") && $0.contains("other.md") })
        #expect(MarkdownConverter.words(in: source) > 20)
    }

    @Test func refusesNonMarkdown() async {
        let binary = FileManager.default.temporaryDirectory.appending(path: "binary-\(UUID().uuidString).md")
        try? Data(contentsOf: FixtureCorpus.root.appending(path: "showcase/images/proofsheet-icon.png")).write(to: binary)
        defer { try? FileManager.default.removeItem(at: binary) }
        await #expect(throws: (any Error).self) { _ = try await MarkdownConverter.convert(fileURL: binary, to: .html) }
    }
}
