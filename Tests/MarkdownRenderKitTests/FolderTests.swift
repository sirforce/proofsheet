import Foundation
import Testing
@testable import MarkdownRenderKit

/// Folders (spec §19.1): `.gitignore` matching and the Files sidebar's scan.
@Suite struct FolderTests {
    func matches(_ pattern: String, _ path: String) -> Bool {
        GitIgnore.wildmatch(Array(pattern.utf8)[...], Array(path.utf8)[...])
    }

    @Test func wildcardsFollowGitsPathnameRules() {
        #expect(matches("*.md", "a.md"))
        #expect(!matches("*.md", "docs/a.md")) // * never crosses a slash
        #expect(matches("docs/*.md", "docs/a.md"))
        #expect(matches("?.md", "a.md") && !matches("?.md", "ab.md"))
        #expect(matches("**/a.md", "a.md") && matches("**/a.md", "x/y/a.md"))
        #expect(matches("docs/**", "docs/a/b.md") && !matches("docs/**", "other/a.md"))
        #expect(matches("a/**/b", "a/b") && matches("a/**/b", "a/x/y/b") && !matches("a/**/b", "a/xb"))
        #expect(matches("[abc].md", "b.md") && !matches("[abc].md", "d.md"))
        #expect(matches("[!abc].md", "d.md") && !matches("[!abc].md", "a.md"))
        #expect(matches("[a-c]x", "bx") && !matches("[a-c]x", "dx"))
        #expect(matches("[[:digit:]]*", "7up") && !matches("[[:digit:]]*", "up"))
        #expect(matches("\\*.md", "*.md") && !matches("\\*.md", "a.md"))
        #expect(matches("a**b", "axxb") && !matches("a**b", "a/b")) // not a "**" between slashes
    }

    @Test func rulesHandleNegationAnchorsAndFoldersOnly() {
        var ignore = GitIgnore()
        ignore.add("""
            # comment
            *.log

            build/
            /root-only.md
            docs/private/
            !keep.log
            \\#hash.md
            trailing.md
            [unclosed
            """, directory: "")
        #expect(ignore.isIgnored("a.log", isDirectory: false))
        #expect(!ignore.isIgnored("keep.log", isDirectory: false))
        #expect(ignore.isIgnored("build", isDirectory: true))
        #expect(!ignore.isIgnored("build", isDirectory: false)) // "build/" matches folders only
        #expect(ignore.isIgnored("build/readme.md", isDirectory: false)) // inside an ignored folder
        #expect(ignore.isIgnored("x/build/readme.md", isDirectory: false))
        #expect(ignore.isIgnored("root-only.md", isDirectory: false))
        #expect(!ignore.isIgnored("sub/root-only.md", isDirectory: false))
        #expect(ignore.isIgnored("docs/private/a.md", isDirectory: false))
        #expect(!ignore.isIgnored("x/docs/private/a.md", isDirectory: false)) // anchored by the inner slash
        #expect(ignore.isIgnored("#hash.md", isDirectory: false))
        #expect(ignore.isIgnored("trailing.md", isDirectory: false)) // trailing spaces trimmed
        #expect(!ignore.isIgnored("[unclosed", isDirectory: false)) // inert, hides nothing
    }

    @Test func nestedFilesApplyBelowTheirFolderAndOverrideParents() {
        var ignore = GitIgnore()
        ignore.add("*.draft.md\n", directory: "")
        ignore.add("!keep.draft.md\nlocal.md\n", directory: "docs")
        #expect(ignore.isIgnored("a.draft.md", isDirectory: false))
        #expect(ignore.isIgnored("docs/x.draft.md", isDirectory: false))
        #expect(!ignore.isIgnored("docs/keep.draft.md", isDirectory: false))
        #expect(ignore.isIgnored("docs/sub/local.md", isDirectory: false))
        #expect(!ignore.isIgnored("local.md", isDirectory: false)) // docs/.gitignore doesn't reach the root
    }

    /// The matcher agrees with git itself on a generated folder (spec §19.18).
    @Test func agreesWithGitOnAGeneratedFolder() throws {
        let root = FileManager.default.temporaryDirectory.appending(path: "gitignore-\(UUID().uuidString)", directoryHint: .isDirectory)
        defer { try? FileManager.default.removeItem(at: root) }
        let rules: [String: String] = [
            "": "*.tmp.md\n/drafts/\nnotes/**/secret*.md\n!notes/keep/secret-ok.md\nbuild/\n[Tt]emp*.md\n**/cache/*.md\n",
            "docs": "internal-*.md\n!internal-public.md\n/only-here.md\n",
            "docs/api": "*.md\n!index.md\n",
        ]
        let files = [
            "README.md", "a.tmp.md", "drafts/one.md", "sub/drafts/two.md", "notes/a/secret1.md", "notes/secret2.md",
            "notes/keep/secret-ok.md", "notes/keep/other.md", "build/out.md", "x/build/out.md", "Temp1.md", "temp2.md",
            "x/cache/c.md", "cache/d.md", "docs/internal-a.md", "docs/internal-public.md", "docs/only-here.md",
            "docs/more/only-here.md", "docs/api/a.md", "docs/api/index.md", "docs/api/v2/b.md", "docs/guide.md",
        ]
        for (directory, text) in rules {
            let folder = directory.isEmpty ? root : root.appending(path: directory)
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
            try Data(text.utf8).write(to: folder.appending(path: ".gitignore"))
        }
        for file in files {
            let url = root.appending(path: file)
            try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
            try Data("# x\n".utf8).write(to: url)
        }
        let git = { (arguments: [String]) throws -> String in
            let process = Process()
            process.executableURL = URL(fileURLWithPath: "/usr/bin/git")
            process.arguments = ["-c", "core.excludesFile=/dev/null"] + arguments
            process.currentDirectoryURL = root
            let pipe = Pipe()
            process.standardOutput = pipe
            process.standardError = Pipe()
            try process.run()
            let output = pipe.fileHandleForReading.readDataToEndOfFile()
            process.waitUntilExit()
            return String(decoding: output, as: UTF8.self)
        }
        _ = try git(["init", "-q"])
        let gitIgnored = Set(try git(["ls-files", "--others", "--ignored", "--exclude-standard"]).split(separator: "\n").map(String.init))
            .filter { $0.hasSuffix(".md") }

        var ignore = GitIgnore()
        for directory in rules.keys.sorted() { ignore.add(rules[directory]!, directory: directory) }
        let ours = Set(files.filter { ignore.isIgnored($0, isDirectory: false) })
        #expect(ours == gitIgnored, "only ours: \(ours.subtracting(gitIgnored).sorted()), only git: \(gitIgnored.subtracting(ours).sorted())")
        #expect(!gitIgnored.isEmpty)

        // The scan shows exactly the files git doesn't ignore.
        let tree = FolderScanner.scan(root)
        #expect(Set(tree.filePaths) == Set(files).subtracting(gitIgnored))
        // Show Ignored Files reveals them, marked as ignored.
        let all = FolderScanner.scan(root, options: .init(showIgnored: true))
        #expect(Set(all.filePaths) == Set(files))
    }

    @Test func scanListsMarkdownFoldersFirstAndSkipsTheUsualSuspects() throws {
        let root = FileManager.default.temporaryDirectory.appending(path: "scan-\(UUID().uuidString)", directoryHint: .isDirectory)
        defer { try? FileManager.default.removeItem(at: root) }
        for file in ["b.md", "A.markdown", "notes.txt", "docs/z.md", "docs/img/pic.png", "node_modules/pkg/README.md",
                     ".hidden/x.md", ".git/HEAD.md", "empty/readme.txt", "Pods/p.md", "file10.md", "file9.md"] {
            let url = root.appending(path: file)
            try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
            try Data("x".utf8).write(to: url)
        }
        let tree = FolderScanner.scan(root)
        #expect(tree.root.children.map(\.name) == ["docs", "A.markdown", "b.md", "file9.md", "file10.md"])
        #expect(tree.filePaths == ["docs/z.md", "A.markdown", "b.md", "file9.md", "file10.md"])
        #expect(!tree.isTruncated && tree.fileCount == 5)

        let all = FolderScanner.scan(root, options: .init(showIgnored: true))
        #expect(all.filePaths.contains("node_modules/pkg/README.md") && all.filePaths.contains(".hidden/x.md"))
        #expect(!all.filePaths.contains(".git/HEAD.md")) // never scanned
        #expect(all.root.children.first(where: { $0.name == "node_modules" })?.isIgnored == true)
        #expect(all.root.children.first(where: { $0.name == "docs" })?.isIgnored == false)

        let limited = FolderScanner.scan(root, options: .init(limit: 2))
        #expect(limited.isTruncated && limited.fileCount == 2 && limited.totalFileCount == 5)
        #expect(limited.filePaths == ["A.markdown", "b.md"]) // first two alphabetically
    }

    @Test func newEmptyFoldersAreShownWhereTheyBelong() throws {
        let root = FileManager.default.temporaryDirectory.appending(path: "insert-\(UUID().uuidString)", directoryHint: .isDirectory)
        defer { try? FileManager.default.removeItem(at: root) }
        for file in ["b.md", "docs/z.md"] {
            let url = root.appending(path: file)
            try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
            try Data("x".utf8).write(to: url)
        }
        let tree = FolderScanner.scan(root).inserting(folders: ["docs/new", "archive", "docs"])
        #expect(tree.root.children.map(\.name) == ["archive", "docs", "b.md"])
        let docs = try #require(tree.root.children.first { $0.name == "docs" })
        #expect(docs.children.map(\.relativePath) == ["docs/new", "docs/z.md"])
        #expect(tree.filePaths == ["docs/z.md", "b.md"], "folders add no files")
    }

    @Test func sortsByNameDateOrSizeWithOrWithoutFoldersFirst() throws {
        let root = FileManager.default.temporaryDirectory.appending(path: "sort-\(UUID().uuidString)", directoryHint: .isDirectory)
        defer { try? FileManager.default.removeItem(at: root) }
        let now = Date()
        for (path, size, age) in [("b.md", 30, 300.0), ("a.md", 10, 100.0), ("z-folder/new.md", 5, 10.0), ("c.md", 20, 200.0)] {
            let url = root.appending(path: path)
            try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
            try Data(repeating: 0x41, count: size).write(to: url)
            try FileManager.default.setAttributes([.modificationDate: now.addingTimeInterval(-age)], ofItemAtPath: url.path)
        }
        let tree = FolderScanner.scan(root)
        func names(_ order: FolderTree.SortOrder, _ foldersFirst: Bool) -> [String] {
            tree.sorted(by: order, foldersFirst: foldersFirst).root.children.map(\.name)
        }
        #expect(names(.name, true) == ["z-folder", "a.md", "b.md", "c.md"])
        #expect(names(.name, false) == ["a.md", "b.md", "c.md", "z-folder"])
        #expect(names(.dateModified, false) == ["z-folder", "a.md", "c.md", "b.md"], "a folder takes its newest file's date")
        #expect(names(.size, true) == ["z-folder", "b.md", "c.md", "a.md"])
        #expect(names(.size, false) == ["b.md", "c.md", "a.md", "z-folder"])
    }

    @Test func scanMeetsTheBudgetFor2000Files() throws {
        let root = FileManager.default.temporaryDirectory.appending(path: "scan-big-\(UUID().uuidString)", directoryHint: .isDirectory)
        defer { try? FileManager.default.removeItem(at: root) }
        for folder in 0..<40 {
            let directory = root.appending(path: "section-\(folder)/sub")
            try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
            for file in 0..<50 { try Data("# \(file)\n".utf8).write(to: directory.appending(path: "page-\(file).md")) }
        }
        try Data("*.tmp\n".utf8).write(to: root.appending(path: ".gitignore"))
        // Best of three: other tests run in parallel and write files of their own.
        var best = Duration.seconds(60)
        for _ in 0..<3 {
            let start = ContinuousClock.now
            let tree = FolderScanner.scan(root)
            best = min(best, ContinuousClock.now - start)
            #expect(tree.fileCount == 2000)
        }
        print("PERF folder scan, 2,000 files: \(best)")
        #expect(best < .milliseconds(500), "scan took \(best)")
    }
}
