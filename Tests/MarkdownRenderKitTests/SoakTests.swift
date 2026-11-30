import Darwin
import Foundation
import Testing
@testable import MarkdownRenderKit

/// Soak test (spec §18.7: hours of scripted editing, no leaks, no corrupted saves), library
/// level: random editing, Format commands, Replace All, line-ending conversion, rendering,
/// syntax coloring and safe saves, verified byte for byte after every save, while watching
/// memory. Runs only on request: TEST_RUNNER_PROOFSHEET_SOAK_SECONDS=<seconds>.
@Suite(.serialized, .enabled(if: ProcessInfo.processInfo.environment["PROOFSHEET_SOAK_SECONDS"] != nil))
struct SoakTests {
    static var residentMegabytes: Double {
        var info = mach_task_basic_info()
        var count = mach_msg_type_number_t(MemoryLayout<mach_task_basic_info>.size / MemoryLayout<natural_t>.size)
        let result = withUnsafeMutablePointer(to: &info) {
            $0.withMemoryRebound(to: integer_t.self, capacity: Int(count)) { task_info(mach_task_self_, task_flavor_t(MACH_TASK_BASIC_INFO), $0, &count) }
        }
        return result == KERN_SUCCESS ? Double(info.resident_size) / 1_048_576 : 0
    }

    @Test(.timeLimit(.minutes(600)))
    func scriptedEditingForAWhile() throws {
        let seconds = Double(ProcessInfo.processInfo.environment["PROOFSHEET_SOAK_SECONDS"] ?? "60") ?? 60
        let directory = FileManager.default.temporaryDirectory.appending(path: "soak-\(UUID().uuidString)", directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: directory) }
        let fixtures = EditingTests.fixtures.filter { $0.path.contains("/features/") || $0.path.contains("/readmes/") || $0.path.contains("/viewer/") }
        let backups = SafeSave.Backups(directory: directory.appending(path: "Backups"))
        var generator = SeededGenerator(seed: UInt64(Date().timeIntervalSince1970))
        let alphabet = ["a", "Z", " ", "\t", "\n", "\r\n", "é", "e\u{301}", "😀", "**", "- [ ] ", "> ", "|", "`", "[x](y)", "\u{200B}"]
        let commands: [MarkdownFormat.Command] = [.bold, .italic, .strikethrough, .inlineCode, .link, .heading(2), .heading(0),
                                                  .bulletedList, .numberedList, .taskList, .quote, .codeBlock]
        let deadline = Date().addingTimeInterval(seconds)
        var rounds = 0, saves = 0, edits = 0
        var baseline = 0.0, peak = 0.0
        while Date() < deadline {
          // A real run loop drains the autorelease pool every pass; this loop must do it itself,
          // or temporary Foundation objects pile up and look like a leak.
          try autoreleasepool {
            let fixture = fixtures[rounds % fixtures.count]
            let original = try Data(contentsOf: fixture)
            guard case .success(let opened) = EditableText.open(original) else { rounds += 1; return }
            let file = directory.appending(path: "doc.md")
            try original.write(to: file)
            var onDisk = original
            let storage = NSMutableString(string: opened.text)
            let ending = opened.dominantLineEnding.rawValue
            for _ in 0..<Int.random(in: 20...80, using: &generator) {
                let length = storage.length
                switch Int.random(in: 0..<10, using: &generator) {
                case 0...4:
                    let text = alphabet.randomElement(using: &generator)!
                    storage.insert(text, at: Int.random(in: 0...length, using: &generator))
                case 5, 6:
                    guard length > 0 else { continue }
                    let start = Int.random(in: 0..<length, using: &generator)
                    storage.deleteCharacters(in: NSRange(location: start, length: Int.random(in: 1...min(10, length - start), using: &generator)))
                case 7:
                    let start = Int.random(in: 0...length, using: &generator)
                    let selection = NSRange(location: start, length: Int.random(in: 0...min(20, length - start), using: &generator))
                    let edit = MarkdownFormat.apply(commands.randomElement(using: &generator)!, to: storage as String, selection: selection, lineEnding: ending)
                    storage.replaceCharacters(in: edit.range, with: edit.replacement)
                case 8:
                    let search = TextSearch(pattern: ["the", "(\\w+)ing", "a", "\\d+"].randomElement(using: &generator)!, replacement: "$0",
                                            isRegularExpression: Bool.random(using: &generator))
                    for replacement in (try? search.replaceAll(in: storage as String))?.reversed() ?? [] {
                        storage.replaceCharacters(in: replacement.range, with: replacement.replacement)
                    }
                default:
                    _ = MarkdownSyntax.tokens(in: storage as String)
                    _ = MarkdownRenderer().render(storage as String)
                }
                edits += 1
                // Skip states with a split surrogate pair (the editor never produces them).
                let text = storage as String
                // A split surrogate pair can't be encoded; the editor never produces one.
                guard text.utf16.count == storage.length, Array(text.utf16) == Array((storage as String).utf16) else { continue }
                if Int.random(in: 0..<8, using: &generator) == 0 {
                    let bytes = EditableText(text: text, encoding: opened.encoding).encoded()
                    try SafeSave.write(bytes, to: file, expectedOriginal: onDisk, backup: backups)
                    onDisk = bytes
                    let saved = try Data(contentsOf: file)
                    #expect(saved == bytes, "corrupted save in round \(rounds)")
                    if saved != bytes { return }
                    saves += 1
                }
            }
            rounds += 1
            if rounds == 20 { baseline = Self.residentMegabytes }
            peak = max(peak, Self.residentMegabytes)
          }
        }
        let final = Self.residentMegabytes
        print("SOAK \(Int(seconds)) s: rounds=\(rounds) edits=\(edits) saves=\(saves) memory baseline=\(Int(baseline)) MB peak=\(Int(peak)) MB final=\(Int(final)) MB")
        #expect(saves > 0)
        if baseline > 0 { #expect(final - baseline < 150, "memory grew \(Int(final - baseline)) MB") }
    }
}
