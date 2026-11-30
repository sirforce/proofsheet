import CryptoKit
import Darwin
import Foundation
import Testing
@testable import MarkdownRenderKit

/// Byte fidelity for Edit mode (spec §18.2, §18.7): what is read is what is written, and an
/// edit changes only what the user changed.
@Suite struct EditingTests {
    static let fixtures: [URL] = {
        let root = FixtureCorpus.root
        let all = FileManager.default.enumerator(at: root, includingPropertiesForKeys: nil)?.compactMap { $0 as? URL } ?? []
        return all.filter { $0.pathExtension == "md" && !$0.path.contains("/Reference/") }.sorted { $0.path < $1.path }
    }()

    func temporaryDirectory() throws -> URL {
        let directory = FileManager.default.temporaryDirectory.appending(path: "editing-\(UUID().uuidString)", directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        return directory
    }

    func sha256(_ data: Data) -> String { SHA256.hash(data: data).map { String(format: "%02x", $0) }.joined() }

    /// Byte variants of a document that stress every fidelity rule.
    static func variants(of text: String) -> [(String, Data)] {
        let lf = EditableText.convertLineEndings(text, to: .lf)
        let crlf = EditableText.convertLineEndings(text, to: .crlf)
        let cr = EditableText.convertLineEndings(text, to: .cr)
        var mixed = ""
        for (index, line) in lf.split(separator: "\n", omittingEmptySubsequences: false).enumerated() {
            mixed += line + ["\n", "\r\n", "\r"][index % 3]
        }
        let special = lf + "\ttab\tindented\n  two trailing spaces  \nzero\u{200B}width\u{200D}joiner e\u{301}combining \u{202E}bidi\u{202C} 🏳️‍🌈 \u{FEFF}inner-bom"
        func utf16(_ string: String, little: Bool) -> Data {
            var data = Data(little ? [0xFF, 0xFE] : [0xFE, 0xFF])
            for unit in string.utf16 { data.append(contentsOf: little ? [UInt8(unit & 0xFF), UInt8(unit >> 8)] : [UInt8(unit >> 8), UInt8(unit & 0xFF)]) }
            return data
        }
        return [
            ("lf", Data(lf.utf8)), ("crlf", Data(crlf.utf8)), ("cr", Data(cr.utf8)), ("mixed", Data(mixed.utf8)),
            ("bom", Data([0xEF, 0xBB, 0xBF]) + Data(lf.utf8)), ("no-final-newline", Data(lf.trimmingCharacters(in: .newlines).utf8)),
            ("special", Data(special.utf8)), ("utf16le", utf16(crlf, little: true)), ("utf16be", utf16(special, little: false)),
            ("empty", Data()), ("only-newlines", Data("\n\r\n\r".utf8)),
        ]
    }

    // MARK: Round trip (spec §18.7: open → save without changes is byte-identical)

    @Test func everyFixtureAndVariantRoundTripsByteForByte() throws {
        let directory = try temporaryDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }
        #expect(Self.fixtures.count > 700)
        var checked = 0
        for fixture in Self.fixtures {
            let original = try Data(contentsOf: fixture)
            var cases = [("as-is", original)]
            if let text = String(data: original, encoding: .utf8) { cases += Self.variants(of: text) }
            for (name, bytes) in cases {
                guard case .success(let editable) = EditableText.open(bytes) else {
                    // Only non-UTF-8 fixtures (encoding tests) may be read-only.
                    #expect(fixture.path.contains("/encoding/"), "\(fixture.lastPathComponent) \(name) opened read-only")
                    continue
                }
                let file = directory.appending(path: "\(checked).md")
                try bytes.write(to: file)
                try SafeSave.write(editable.encoded(), to: file, expectedOriginal: bytes)
                let saved = try Data(contentsOf: file)
                #expect(sha256(saved) == sha256(bytes), "\(fixture.lastPathComponent) [\(name)] changed on save")
                checked += 1
            }
        }
        #expect(checked > 7_000, "checked \(checked)")
    }

    static let readOnlyCases: [(String, Data, EditableText.ReadOnlyReason)] = [
        ("invalid UTF-8", Data([0x23, 0x20, 0xC3, 0x28, 0x0A]), .invalidBytes),
        ("Latin-1", Data([0x63, 0x61, 0x66, 0xE9, 0x0A]), .invalidBytes),
        ("UTF-16 without BOM", Data([0x23, 0x00, 0x20, 0x00, 0x48, 0x00, 0x69, 0x00, 0x0A, 0x00]), .unsupportedEncoding("UTF-16 without a byte-order mark")),
        ("UTF-16 lone surrogate", Data([0xFF, 0xFE, 0x41, 0x00, 0x00, 0xD8, 0x42, 0x00]), .invalidBytes),
        ("UTF-16 odd length", Data([0xFF, 0xFE, 0x41, 0x00, 0x42]), .invalidBytes),
        ("UTF-32", Data([0xFF, 0xFE, 0x00, 0x00, 0x41, 0x00, 0x00, 0x00]), .unsupportedEncoding("UTF-32")),
        ("binary", Data([0x89, 0x50, 0x4E, 0x47, 0x00, 0x01, 0x02, 0x00]), .binary),
    ]

    @Test(arguments: readOnlyCases.indices)
    func unsafeFilesOpenReadOnly(_ index: Int) {
        let (name, bytes, reason) = Self.readOnlyCases[index]
        #expect(EditableText.open(bytes) == .failure(reason), "\(name)")
    }

    @Test func oversizedFilesOpenReadOnly() {
        let bytes = Data(repeating: 0x61, count: 1_001)
        #expect(EditableText.open(bytes, sizeLimit: 1_000) == .failure(.tooLarge(bytes: 1_001, limit: 1_000)))
        #expect(EditableText.sizeLimit == 20 * 1024 * 1024)
    }

    // MARK: Single-edit diff (spec §18.7)

    @Test func oneInsertedCharacterChangesExactlyOneLine() throws {
        let directory = try temporaryDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }
        var generator = SeededGenerator(seed: 18_07)
        var checked = 0
        for fixture in Self.fixtures {
            let original = try Data(contentsOf: fixture)
            guard case .success(var editable) = EditableText.open(original), !editable.text.isEmpty else { continue }
            // Insert one character between two Unicode scalars, never inside a CRLF pair.
            var scalars = Array(editable.text.unicodeScalars)
            // Inserting after a final newline would add a new line; stay within existing lines.
            let last = editable.endsWithNewline ? scalars.count - 1 : scalars.count
            var position = Int.random(in: 0...last, using: &generator)
            if position > 0, position < scalars.count, scalars[position - 1] == "\r", scalars[position] == "\n" { position += 1 }
            scalars.insert("x", at: position)
            editable.text = String(String.UnicodeScalarView(scalars))
            let before = directory.appending(path: "before-\(checked).md"), after = directory.appending(path: "after-\(checked).md")
            try original.write(to: before)
            try original.write(to: after)
            try SafeSave.write(editable.encoded(), to: after, expectedOriginal: original)
            if editable.encoding != .utf8(bom: false), editable.encoding != .utf8(bom: true) {
                // git treats UTF-16 as binary; compare the lines of UTF-8 copies (the bytes
                // themselves are covered by the round-trip test).
                let decode = { (url: URL) in try EditableText.open(Data(contentsOf: url)).get().text }
                try Data(try decode(before).utf8).write(to: before)
                try Data(try decode(after).utf8).write(to: after)
            }
            let stat = try gitNumstat(before, after)
            #expect(stat == "1\t1", "\(fixture.lastPathComponent): git diff --numstat \(stat)")
            checked += 1
        }
        #expect(checked > 700)
    }

    func gitNumstat(_ a: URL, _ b: URL) throws -> String {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/usr/bin/git")
        process.arguments = ["diff", "--no-index", "--numstat", "--no-renames", "--text", a.path, b.path]
        let pipe = Pipe()
        process.standardOutput = pipe
        try process.run()
        let output = pipe.fileHandleForReading.readDataToEndOfFile()
        process.waitUntilExit()
        let line = String(decoding: output, as: UTF8.self).split(separator: "\n").first ?? ""
        return line.split(separator: "\t").prefix(2).joined(separator: "\t")
    }

    // MARK: Property-based fuzzing (spec §18.7)

    /// Random edit sequences applied to the editor's storage type (NSMutableString, what TextKit
    /// holds) and to a reference array of UTF-16 units; after each save the file must equal the
    /// reference exactly.
    @Test func randomEditSequencesSaveExactlyTheReference() throws {
        let directory = try temporaryDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }
        var generator = SeededGenerator(seed: 2026)
        let alphabet: [String] = ["a", "Z", " ", "\t", "\n", "\r\n", "\r", "  \n", "é", "e\u{301}", "😀", "🏳️‍🌈", "\u{200B}", "**", "- [ ] ", "> ", "|", "`", "\u{FEFF}"]
        let samples = Self.fixtures.filter { $0.path.contains("/features/") || $0.path.contains("/readmes/") }
        for sequence in 0..<2_000 {
            let fixture = samples[sequence % samples.count]
            let original = try Data(contentsOf: fixture)
            guard case .success(let opened) = EditableText.open(original) else { continue }
            let storage = NSMutableString(string: opened.text)
            var reference = Array(opened.text.utf16)
            for _ in 0..<Int.random(in: 1...25, using: &generator) {
                let length = reference.count
                switch Int.random(in: 0..<4, using: &generator) {
                case 0, 1: // type or paste
                    let insert = (0..<Int.random(in: 1...4, using: &generator)).map { _ in alphabet.randomElement(using: &generator)! }.joined()
                    let at = Int.random(in: 0...length, using: &generator)
                    storage.insert(insert, at: at)
                    reference.insert(contentsOf: insert.utf16, at: at)
                case 2: // delete
                    guard length > 0 else { continue }
                    let start = Int.random(in: 0..<length, using: &generator)
                    let count = Int.random(in: 1...min(8, length - start), using: &generator)
                    storage.deleteCharacters(in: NSRange(location: start, length: count))
                    reference.removeSubrange(start..<(start + count))
                default: // replace (find/replace, Format commands)
                    guard length > 0 else { continue }
                    let start = Int.random(in: 0..<length, using: &generator)
                    let count = Int.random(in: 0...min(6, length - start), using: &generator)
                    let replacement = alphabet.randomElement(using: &generator)!
                    storage.replaceCharacters(in: NSRange(location: start, length: count), with: replacement)
                    reference.replaceSubrange(start..<(start + count), with: replacement.utf16)
                }
            }
            // Edits can split surrogate pairs; the editor never does, so skip unencodable states.
            guard let text = String(utf16CodeUnits: reference, count: reference.count) as String?,
                  Array(text.utf16) == reference, Array((storage as String).utf16) == reference else { continue }
            let file = directory.appending(path: "\(sequence).md")
            try original.write(to: file)
            let edited = EditableText(text: storage as String, encoding: opened.encoding)
            try SafeSave.write(edited.encoded(), to: file, expectedOriginal: original)
            #expect(try Data(contentsOf: file) == EditableText(text: text, encoding: opened.encoding).encoded(), "sequence \(sequence)")
        }
    }

    // MARK: Metadata, links and conflicts (spec §18.2, §18.5)

    @Test func savesPreservePermissionsAttributesTagsAndDates() throws {
        let directory = try temporaryDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }
        let file = directory.appending(path: "doc.md")
        try Data("# Hi\n".utf8).write(to: file)
        try FileManager.default.setAttributes([.posixPermissions: 0o640, .creationDate: Date(timeIntervalSince1970: 1_000_000_000)], ofItemAtPath: file.path)
        func setXattr(_ name: String, _ value: Data) {
            _ = value.withUnsafeBytes { setxattr(file.path, name, $0.baseAddress, value.count, 0, 0) }
        }
        let tags = try PropertyListSerialization.data(fromPropertyList: ["Red\n6", "Project"], format: .binary, options: 0)
        setXattr("com.apple.metadata:_kMDItemUserTags", tags)
        setXattr("com.example.custom", Data("kept".utf8))
        setXattr("com.apple.quarantine", Data("0081;6527a1b0;Safari;".utf8))

        try SafeSave.write(Data("# Hi there\n".utf8), to: file, expectedOriginal: Data("# Hi\n".utf8))

        let attributes = try FileManager.default.attributesOfItem(atPath: file.path)
        #expect((attributes[.posixPermissions] as? Int) == 0o640)
        #expect((attributes[.creationDate] as? Date) == Date(timeIntervalSince1970: 1_000_000_000))
        func getXattr(_ name: String) -> Data? {
            let size = getxattr(file.path, name, nil, 0, 0, 0)
            guard size >= 0 else { return nil }
            var buffer = Data(count: size)
            _ = buffer.withUnsafeMutableBytes { getxattr(file.path, name, $0.baseAddress, size, 0, 0) }
            return buffer
        }
        #expect(getXattr("com.apple.metadata:_kMDItemUserTags") == tags)
        #expect(getXattr("com.example.custom") == Data("kept".utf8))
        #expect(getXattr("com.apple.quarantine") != nil)
        #expect(try Data(contentsOf: file) == Data("# Hi there\n".utf8))
    }

    @Test func symlinksStayLinksAndTheirTargetChanges() throws {
        let directory = try temporaryDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }
        let target = directory.appending(path: "target.md"), link = directory.appending(path: "link.md")
        try Data("old\n".utf8).write(to: target)
        try FileManager.default.createSymbolicLink(at: link, withDestinationURL: target)
        let result = try SafeSave.write(Data("new\n".utf8), to: link)
        #expect(result.writtenURL.lastPathComponent == "target.md")
        #expect((try? FileManager.default.destinationOfSymbolicLink(atPath: link.path)) != nil, "link replaced by a file")
        #expect(try Data(contentsOf: target) == Data("new\n".utf8))
    }

    @Test func hardLinkedFilesAreWrittenInPlaceForEveryName() throws {
        let directory = try temporaryDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }
        let first = directory.appending(path: "a.md"), second = directory.appending(path: "b.md")
        try Data("old\n".utf8).write(to: first)
        try FileManager.default.linkItem(at: first, to: second)
        let inode = { (url: URL) in (try? FileManager.default.attributesOfItem(atPath: url.path)[.systemFileNumber] as? Int) ?? -1 }
        let before = inode(first)
        let result = try SafeSave.write(Data("new\n".utf8), to: first)
        #expect(result.wroteInPlace)
        #expect(inode(first) == before && inode(second) == before)
        #expect(try Data(contentsOf: second) == Data("new\n".utf8))
    }

    @Test func refusesToOverwriteAFileChangedOnDisk() throws {
        let directory = try temporaryDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }
        let file = directory.appending(path: "doc.md")
        try Data("changed by another app\n".utf8).write(to: file)
        #expect(throws: SafeSave.Failure.changedOnDisk(file)) {
            try SafeSave.write(Data("mine\n".utf8), to: file, expectedOriginal: Data("what I opened\n".utf8))
        }
        #expect(try Data(contentsOf: file) == Data("changed by another app\n".utf8))
    }

    @Test func firstSaveBacksUpTheOriginalOnceAndOldBackupsArePruned() throws {
        let directory = try temporaryDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }
        let file = directory.appending(path: "doc.md")
        try Data("original\n".utf8).write(to: file)
        let backups = SafeSave.Backups(directory: directory.appending(path: "Backups"))
        try SafeSave.write(Data("one\n".utf8), to: file, backup: backups)
        try SafeSave.write(Data("two\n".utf8), to: file, backup: backups)
        let backup = try #require(backups.backup(for: file))
        #expect(try Data(contentsOf: backup) == Data("original\n".utf8), "keeps the bytes from before the first save")
        let backupFiles = { try FileManager.default.contentsOfDirectory(atPath: backups.directory.path).filter { $0 != "index.plist" } }
        #expect(try backupFiles().count == 1)
        // A later session (new Backups object) still finds it through the index.
        let later = SafeSave.Backups(directory: backups.directory)
        #expect(later.backup(for: file) == backup)
        backups.prune(now: Date().addingTimeInterval(8 * 24 * 3600))
        #expect(try backupFiles().isEmpty)
        #expect(later.backup(for: file) == nil)
    }

    // MARK: Line endings and document info

    @Test func lineEndingsAreCountedAndTheDominantOneIsUsedForNewLines() {
        #expect(EditableText.lineEndingCounts(in: "a\nb\r\nc\rd\r\n") == .init(lf: 1, crlf: 2, cr: 1))
        #expect(EditableText.dominantLineEnding(in: "a\r\nb\r\nc\n") == .crlf)
        #expect(EditableText.dominantLineEnding(in: "a\rb\rc\n") == .cr)
        #expect(EditableText.dominantLineEnding(in: "no breaks") == .lf)
        #expect(EditableText.convertLineEndings("a\r\nb\rc\n", to: .lf) == "a\nb\nc\n")
        #expect(EditableText.convertLineEndings("a\nb\r\n", to: .crlf) == "a\r\nb\r\n")
        let text = EditableText(text: "one\ntwo", encoding: .utf8(bom: false))
        #expect(text.lineCount == 2 && !text.endsWithNewline)
        #expect(EditableText(text: "one\ntwo\n", encoding: .utf8(bom: false)).lineCount == 2)
        #expect(EditableText(text: "", encoding: .utf8(bom: false)).lineCount == 1)
    }
}

/// Deterministic random numbers so failures reproduce.
struct SeededGenerator: RandomNumberGenerator {
    private var state: UInt64
    init(seed: UInt64) { state = seed &* 0x9E37_79B9_7F4A_7C15 | 1 }
    mutating func next() -> UInt64 {
        state ^= state << 13; state ^= state >> 7; state ^= state << 17
        return state
    }
}
