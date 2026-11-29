import Foundation
import Testing
@testable import MarkdownRenderKit

@Suite struct SkeletonTests {
    @Test func versionIsPresent() {
        #expect(!MarkdownRenderKit.version.isEmpty)
    }

    @Test func documentInfoReadsNameAndSize() throws {
        let dir = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString, directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: dir) }
        let file = dir.appending(path: "readme.md")
        try Data("# Hello\n".utf8).write(to: file)

        let info = DocumentInfo(url: file)
        #expect(info.displayName.hasPrefix("readme"))
        #expect(info.byteCount == 8)
    }

    @Test func appGroupIgnoresMissingOrUnexpandedValues() {
        // The test bundle declares no group, so settings fall back to standard defaults.
        #expect(SharedSettings.appGroupIdentifier(in: Bundle(for: Token.self)) == nil)
    }
}

private final class Token {}
