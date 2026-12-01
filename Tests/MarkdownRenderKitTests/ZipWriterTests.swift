import Foundation
import Testing
@testable import MarkdownRenderKit

/// The stored ZIP writer behind EPUB and DOCX (spec §19.12).
@Suite struct ZipWriterTests {
    @Test func crcMatchesTheStandard() {
        #expect(CRC32.checksum(Data("123456789".utf8)) == 0xCBF4_3926)
        #expect(CRC32.checksum(Data()) == 0)
    }

    /// `unzip` reads it back byte for byte; the first entry is stored first; output is deterministic.
    @Test func unzipReadsItBackAndOutputIsDeterministic() throws {
        let entries = [
            ZipWriter.Entry(path: "mimetype", data: Data("application/epub+zip".utf8)),
            ZipWriter.Entry(path: "OEBPS/chapter one.xhtml", data: Data("<p>héllo</p>".utf8)),
            ZipWriter.Entry(path: "OEBPS/images/a.png", data: Data((0..<2000).map { UInt8($0 % 251) })),
        ]
        let archive = try ZipWriter.archive(entries)
        #expect(try ZipWriter.archive(entries) == archive, "same bytes every time")
        // EPUB: "mimetype" uncompressed at offset 38, right after its local header.
        #expect(String(decoding: archive[30..<38], as: UTF8.self) == "mimetype")
        #expect(String(decoding: archive[38..<58], as: UTF8.self) == "application/epub+zip")

        let folder = FileManager.default.temporaryDirectory.appending(path: "zip-\(UUID().uuidString)", directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        let file = folder.appending(path: "test.zip")
        try archive.write(to: file)
        let test = Process()
        test.executableURL = URL(fileURLWithPath: "/usr/bin/unzip")
        test.arguments = ["-tq", file.path]
        let pipe = Pipe()
        test.standardOutput = pipe
        try test.run()
        test.waitUntilExit()
        #expect(test.terminationStatus == 0, "\(String(decoding: pipe.fileHandleForReading.readDataToEndOfFile(), as: UTF8.self))")
        let extract = Process()
        extract.executableURL = URL(fileURLWithPath: "/usr/bin/unzip")
        extract.arguments = ["-q", file.path, "-d", folder.appending(path: "out").path]
        try extract.run()
        extract.waitUntilExit()
        for entry in entries {
            #expect(try Data(contentsOf: folder.appending(path: "out/" + entry.path)) == entry.data, "\(entry.path)")
        }
        #expect(throws: ZipWriter.ZipError.duplicatePath("mimetype")) { try ZipWriter.archive([entries[0], entries[0]]) }
    }
}
