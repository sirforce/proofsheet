import Foundation
import Testing
@testable import MarkdownRenderKit

/// Git status for Files (spec §21.4), checked against `git status --porcelain` (test-time only)
/// for index versions 2, 3 (skip-worktree) and 4.
@Suite(.serialized) struct GitStatusTests {
    let helper = GitReaderTests()

    /// What git says, for the Markdown files under `folder` ("" or "docs/"), folder-relative.
    func porcelain(_ repo: GitReaderTests.Repo, under folder: String) throws -> (states: [String: GitStatus.State], deleted: [String]) {
        let output = String(decoding: try repo.git("--no-optional-locks", "status", "--porcelain", "--untracked-files=all", "--no-renames"), as: UTF8.self)
        var states: [String: GitStatus.State] = [:]
        var deleted: [String] = []
        for line in output.split(separator: "\n") {
            let code = String(line.prefix(2))
            let full = String(line.dropFirst(3))
            guard full.hasPrefix(folder), full.hasSuffix(".md") else { continue }
            let path = String(full.dropFirst(folder.count))
            if code.contains("D") { deleted.append(path) }
            else if code == "??" { states[path] = .untracked }
            else if code.hasPrefix("A") { states[path] = .added }
            else if code.contains("M") { states[path] = .modified }
        }
        return (states, deleted.sorted())
    }

    func listed(_ repo: GitReaderTests.Repo, under folder: String) -> [String] {
        let root = repo.root.appending(path: folder)
        return FolderScanner.scan(root, options: .init(showIgnored: false)).filePaths
    }

    func makeScene() throws -> GitReaderTests.Repo {
        let repo = try helper.makeRepo()
        for name in ["a", "b", "c", "f", "g", "docs/h", "docs/i", "docs/j"] { try repo.write("\(name).md", "# \(name)\n\nText of \(name).\n") }
        try repo.write("ignored/k.md", "# k\n")
        try repo.write(".gitignore", "ignored/\n")
        try repo.commit("one")
        try repo.write("b.md", "# b\n\nChanged in the working tree.\n")            // modified, unstaged
        try repo.write("c.md", "# c\n\nChanged and staged.\n"); _ = try repo.git("add", "c.md") // modified, staged
        try repo.write("d.md", "# d\n")                                             // untracked
        try repo.write("docs/e.md", "# e\n"); _ = try repo.git("add", "docs/e.md")  // added
        try FileManager.default.removeItem(at: repo.root.appending(path: "f.md"))   // deleted, unstaged
        _ = try repo.git("rm", "-q", "g.md")                                        // deleted, staged
        // Touched but the same bytes: not modified.
        try FileManager.default.setAttributes([.modificationDate: Date(timeIntervalSinceNow: 60)], ofItemAtPath: repo.root.appending(path: "docs/h.md").path)
        try repo.write("docs/i.md", "# i\n\nText of I.\n")                         // same size, other bytes
        return repo
    }

    @Test(arguments: [2, 3, 4]) func agreesWithGit(indexVersion: Int) throws {
        let repo = try makeScene()
        _ = try repo.git("update-index", "--index-version", "\(indexVersion)")
        for folder in ["", "docs/"] {
            let status = try GitStatus.read(folder: repo.root.appending(path: folder), paths: listed(repo, under: folder))
            let git = try porcelain(repo, under: folder)
            #expect(status.states == git.states, "folder '\(folder)'")
            #expect(status.deleted == git.deleted, "folder '\(folder)'")
        }
        let top = try GitStatus.read(folder: repo.root, paths: listed(repo, under: ""))
        #expect(top.states == ["b.md": .modified, "c.md": .modified, "d.md": .untracked, "docs/e.md": .added, "docs/i.md": .modified])
        #expect(top.deleted == ["f.md", "g.md"])
    }

    @Test func skipWorktreeEntriesAreLeftAlone() throws {
        let repo = try makeScene()
        _ = try repo.git("update-index", "--skip-worktree", "b.md") // writes an extended (v3) entry
        let status = try GitStatus.read(folder: repo.root, paths: listed(repo, under: ""))
        #expect(status.states["b.md"] == nil)
        #expect(try porcelain(repo, under: "").states["b.md"] == nil)
    }

    @Test func outsideARepositoryThrows() throws {
        let folder = FileManager.default.temporaryDirectory.appending(path: "nogit-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        #expect(throws: GitRepository.Unsupported.notInRepository) { try GitStatus.read(folder: folder, paths: []) }
    }

    @Test func blobIDsMatchGit() {
        #expect(GitStatus.blobID(Data("hello\n".utf8)) == "ce013625030ba8dba906f756967f9e9ca394464a")
        #expect(GitStatus.blobID(Data()) == "e69de29bb2d1d6434b8b29ae775ad8c2e48c5391")
    }
}
