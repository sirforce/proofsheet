import Darwin
import Foundation
import Testing
@testable import MarkdownRenderKit

/// Crash and race safety of saving (spec §18.5, §18.7): an interruption at any point leaves
/// either the complete old file or the complete new one; other writers never produce a mixture.
@Suite(.serialized) struct CrashSafetyTests {
    static let versionA = Data(repeating: 0x41, count: 3_000_000) + Data("\nA-END\n".utf8)
    static let versionB = Data(repeating: 0x42, count: 2_000_000) + Data("\nB-END\n".utf8)

    func temporaryDirectory() throws -> URL {
        let directory = FileManager.default.temporaryDirectory.appending(path: "crash-\(UUID().uuidString)", directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        return directory
    }

    /// The SaveTorture tool, built next to the framework.
    func tool() throws -> URL {
        let products = try #require(Bundle(for: SafeSave.Backups.self).bundleURL.deletingLastPathComponent() as URL?)
        let url = products.appending(path: "SaveTorture")
        try #require(FileManager.default.isExecutableFile(atPath: url.path), "SaveTorture not built at \(url.path)")
        return url
    }

    @Test(.timeLimit(.minutes(3)))
    func killingTheProcessMidSaveNeverLeavesAPartialFile() throws {
        let directory = try temporaryDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }
        let file = directory.appending(path: "doc.md")
        let original = Data("# Original\n".utf8)
        try original.write(to: file)
        let tool = try tool()
        var generator = SeededGenerator(seed: 1807)
        var outcomes: [String: Int] = [:]
        for _ in 0..<150 {
            let process = Process()
            process.executableURL = tool
            process.arguments = [file.path]
            let output = Pipe()
            process.standardOutput = output
            try process.run()
            _ = output.fileHandleForReading.availableData // "ready"
            usleep(UInt32.random(in: 0...60_000, using: &generator))
            kill(process.processIdentifier, SIGKILL)
            process.waitUntilExit()
            let bytes = try Data(contentsOf: file)
            let outcome = bytes == original ? "original" : bytes == Self.versionA ? "A" : bytes == Self.versionB ? "B" : "CORRUPT(\(bytes.count) bytes)"
            outcomes[outcome, default: 0] += 1
            #expect(!outcome.hasPrefix("CORRUPT"), "\(outcome)")
            // No partial siblings left next to the document.
            let siblings = try FileManager.default.contentsOfDirectory(atPath: directory.path)
            #expect(siblings == ["doc.md"], "\(siblings)")
        }
        print("CRASH outcomes: \(outcomes)")
        #expect((outcomes["A"] ?? 0) + (outcomes["B"] ?? 0) > 50, "kills landed during the save loop")
    }

    /// Another process replaces the file (as `git checkout` or an editor's atomic save does)
    /// while we save: the result is always one complete version, and a save based on an old
    /// read is refused rather than overwriting the other writer's file.
    @Test(.timeLimit(.minutes(2)))
    func concurrentWritersNeverProduceAMixture() async throws {
        let directory = try temporaryDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }
        let file = directory.appending(path: "doc.md")
        let original = Data("# Original\n".utf8)
        try original.write(to: file)
        let theirs = Data(repeating: 0x43, count: 1_000_000) + Data("\nC-END\n".utf8)
        let stop = Date().addingTimeInterval(3)
        // The other writer: write a temp file, then rename over the document (git's way).
        let writer = Task.detached {
            var count = 0
            while Date() < stop {
                let temporary = directory.appending(path: ".tmp-\(count)")
                try? theirs.write(to: temporary)
                _ = rename(temporary.path, file.path)
                count += 1
                usleep(2_000)
            }
            return count
        }
        var saved = 0, refused = 0
        var expected = original
        while Date() < stop {
            let mine = saved.isMultiple(of: 2) ? Self.versionA : Self.versionB
            do {
                try SafeSave.write(mine, to: file, expectedOriginal: expected)
                expected = mine
                saved += 1
            } catch SafeSave.Failure.changedOnDisk {
                refused += 1
                expected = try Data(contentsOf: file) // re-read, as the document does after the user decides
            } catch SafeSave.Failure.verificationFailed {
                // Our own write would have been bad; never expected here.
                Issue.record("verification failed: a replacement by the other writer was mistaken for a bad write")
                expected = try Data(contentsOf: file)
            }
            let bytes = try Data(contentsOf: file)
            #expect([original, Self.versionA, Self.versionB, theirs].contains(bytes), "mixture of \(bytes.count) bytes")
        }
        let writes = await writer.value
        print("RACE saved=\(saved) refused=\(refused) theirWrites=\(writes)")
        #expect(saved > 0 && refused > 0, "both sides wrote")
    }
}
