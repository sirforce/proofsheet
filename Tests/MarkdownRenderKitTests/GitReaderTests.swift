import Foundation
import Testing
@testable import MarkdownRenderKit

/// The read-only git reader (spec §19.15), checked against `git cat-file` (test-time only) on
/// generated repositories: loose objects, packs with OFS and REF deltas, packed refs, detached
/// HEAD and worktrees.
@Suite(.serialized) struct GitReaderTests {
    struct Repo {
        let root: URL
        func git(_ arguments: String...) throws -> Data { try git(arguments) }
        func git(_ arguments: [String], input: Data? = nil) throws -> Data {
            let process = Process()
            process.executableURL = URL(fileURLWithPath: "/usr/bin/git")
            process.arguments = arguments
            process.currentDirectoryURL = root
            process.environment = ["GIT_AUTHOR_NAME": "Test", "GIT_AUTHOR_EMAIL": "test@example.invalid", "GIT_COMMITTER_NAME": "Test",
                                   "GIT_COMMITTER_EMAIL": "test@example.invalid", "GIT_AUTHOR_DATE": "2026-01-01T00:00:00Z",
                                   "GIT_COMMITTER_DATE": "2026-01-01T00:00:00Z", "HOME": root.path, "GIT_CONFIG_NOSYSTEM": "1", "PATH": "/usr/bin:/bin"]
            let out = Pipe(), err = Pipe()
            process.standardOutput = out
            process.standardError = err
            if let input {
                let inPipe = Pipe()
                process.standardInput = inPipe
                try process.run()
                inPipe.fileHandleForWriting.write(input)
                try inPipe.fileHandleForWriting.close()
            } else {
                try process.run()
            }
            let data = out.fileHandleForReading.readDataToEndOfFile()
            _ = err.fileHandleForReading.readDataToEndOfFile()
            process.waitUntilExit()
            guard process.terminationStatus == 0 else { throw CocoaError(.executableLoad, userInfo: [NSLocalizedDescriptionKey: "git \(arguments.joined(separator: " ")) failed"]) }
            return data
        }
        func write(_ path: String, _ text: String) throws {
            let url = root.appending(path: path)
            try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
            try Data(text.utf8).write(to: url)
        }
        func commit(_ message: String) throws {
            _ = try git("add", "-A")
            _ = try git("commit", "-q", "-m", message)
        }
    }

    func makeRepo(_ extra: [String] = []) throws -> Repo {
        let root = FileManager.default.temporaryDirectory.appending(path: "git-\(UUID().uuidString)/repo", directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        let repo = Repo(root: root.resolvingSymlinksInPath())
        _ = try repo.git(["init", "-q", "-b", "main"] + extra)
        return repo
    }

    /// A long document with many small revisions (so packing makes delta chains).
    func history(_ repo: Repo, revisions: Int = 12) throws {
        var lines = (1...200).map { "Line \($0) of the document, with enough text to be worth deltifying." }
        for revision in 1...revisions {
            lines[revision * 7 % lines.count] = "Changed in revision \(revision)."
            try repo.write("docs/guide/README.md", "# Guide\n\n" + lines.joined(separator: "\n") + "\n")
            try repo.write("notes-\(revision % 3).md", "note \(revision)\n")
            try repo.commit("revision \(revision)")
        }
    }

    /// Every object in the repository reads the same as `git cat-file`.
    func expectAllObjectsMatch(_ repo: Repo) throws -> Int {
        let repository = try GitRepository.find(containing: repo.root.appending(path: "docs/guide/README.md"))
        var store = ObjectStore(repository: repository)
        let list = String(decoding: try repo.git("rev-list", "--objects", "--all"), as: UTF8.self)
        var checked = 0
        for line in list.split(separator: "\n") {
            let id = String(line.prefix(40))
            let type = String(decoding: try repo.git("cat-file", "-t", id), as: UTF8.self).trimmingCharacters(in: .whitespacesAndNewlines)
            let expected = try repo.git("cat-file", type, id)
            let object = try store.read(id)
            #expect(object.type == type, "\(id)")
            #expect(object.data == expected, "\(type) \(id)")
            checked += 1
        }
        return checked
    }

    @Test func looseObjects() throws {
        let repo = try makeRepo()
        try history(repo, revisions: 3)
        #expect(try expectAllObjectsMatch(repo) > 10)
        let file = repo.root.appending(path: "docs/guide/README.md")
        let head = try GitRepository.find(containing: file).headContents(of: file)
        #expect(head == (try repo.git("cat-file", "-p", "HEAD:docs/guide/README.md")))
    }

    @Test func packsWithOffsetDeltas() throws {
        let repo = try makeRepo()
        try history(repo)
        _ = try repo.git("gc", "-q", "--aggressive")
        let verify = String(decoding: try repo.git("verify-pack", "-v", try packIndex(repo)), as: UTF8.self)
        #expect(verify.contains("chain length"), "the pack has delta chains")
        #expect(try expectAllObjectsMatch(repo) > 30)
        let file = repo.root.appending(path: "docs/guide/README.md")
        #expect(try GitRepository.find(containing: file).headContents(of: file) == (try repo.git("cat-file", "-p", "HEAD:docs/guide/README.md")))
    }

    @Test func packsWithReferenceDeltasAndPackedRefs() throws {
        let repo = try makeRepo()
        try history(repo)
        _ = try repo.git("-c", "repack.useDeltaBaseOffset=false", "repack", "-a", "-d", "-q", "-f", "--depth=50", "--window=50")
        _ = try repo.git("pack-refs", "--all")
        #expect(!FileManager.default.fileExists(atPath: repo.root.appending(path: ".git/refs/heads/main").path), "main only in packed-refs")
        #expect(try expectAllObjectsMatch(repo) > 30)
        let repository = try GitRepository.find(containing: repo.root.appending(path: "notes-0.md"))
        #expect(try repository.resolveHEAD() == String(decoding: try repo.git("rev-parse", "HEAD"), as: UTF8.self).trimmingCharacters(in: .whitespacesAndNewlines))
    }

    @Test func detachedHeadAndWorktree() throws {
        let repo = try makeRepo()
        try history(repo, revisions: 2)
        let first = String(decoding: try repo.git("rev-list", "--max-parents=0", "HEAD"), as: UTF8.self).trimmingCharacters(in: .whitespacesAndNewlines)
        // A worktree on its own branch with its own change.
        let worktree = repo.root.deletingLastPathComponent().appending(path: "wt")
        _ = try repo.git("worktree", "add", "-q", "-b", "side", worktree.path)
        let side = Repo(root: worktree)
        try side.write("docs/guide/README.md", "# Side branch\n")
        try side.commit("side")
        let file = worktree.appending(path: "docs/guide/README.md")
        let repository = try GitRepository.find(containing: file)
        #expect(repository.gitDirectory.path.contains("/worktrees/"))
        #expect(try repository.headContents(of: file) == Data("# Side branch\n".utf8))
        // Detached HEAD in the main checkout.
        _ = try repo.git("checkout", "-q", "--detach", first)
        let main = repo.root.appending(path: "docs/guide/README.md")
        #expect(try GitRepository.find(containing: main).headContents(of: main) == (try repo.git("cat-file", "-p", "\(first):docs/guide/README.md")))
    }

    @Test func unsupportedCasesHaveReasons() throws {
        let repo = try makeRepo()
        try repo.write("tracked.md", "x\n")
        try repo.write("lfs.md", "version https://git-lfs.github.com/spec/v1\noid sha256:abc\nsize 3\n")
        try repo.commit("one")
        try repo.write("new.md", "not committed\n")
        let store = try GitRepository.find(containing: repo.root.appending(path: "tracked.md"))
        #expect(throws: GitRepository.Unsupported.notInCommit) { try store.headContents(of: repo.root.appending(path: "new.md")) }
        #expect(throws: GitRepository.Unsupported.lfsPointer) { try store.headContents(of: repo.root.appending(path: "lfs.md")) }
        let outside = FileManager.default.temporaryDirectory.appending(path: "nogit-\(UUID().uuidString)/a.md")
        #expect(throws: GitRepository.Unsupported.notInRepository) { try GitRepository.find(containing: outside) }
        let sha256 = try makeRepo(["--object-format=sha256"])
        try sha256.write("a.md", "x\n")
        #expect(throws: GitRepository.Unsupported.sha256Repository) { try GitRepository.find(containing: sha256.root.appending(path: "a.md")) }
        let empty = try makeRepo()
        try empty.write("a.md", "x\n")
        #expect(throws: GitRepository.Unsupported.noCommits) { try GitRepository.find(containing: empty.root.appending(path: "a.md")).headContents(of: empty.root.appending(path: "a.md")) }
        #expect(!GitRepository.Unsupported.lfsPointer.reason.isEmpty)
    }

    /// This project's own repository (real packs, real history), where it exists.
    @Test func readsThisRepository() throws {
        let root = FixtureCorpus.root.deletingLastPathComponent()
        guard FileManager.default.fileExists(atPath: root.appending(path: ".git").path) else { return }
        let repo = Repo(root: root)
        for path in ["spec.md", "README.md", "RenderKit/Sources/Git/GitReader.swift"] {
            let file = root.appending(path: path)
            guard let expected = try? repo.git("cat-file", "-p", "HEAD:\(path)") else { continue }
            #expect(try GitRepository.find(containing: file).headContents(of: file) == expected, "\(path)")
        }
    }

    func packIndex(_ repo: Repo) throws -> String {
        let folder = repo.root.appending(path: ".git/objects/pack")
        let name = try #require(try FileManager.default.contentsOfDirectory(atPath: folder.path).first { $0.hasSuffix(".idx") })
        return folder.appending(path: name).path
    }
}
