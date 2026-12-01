import CryptoKit
import Foundation

/// The index (`.git/index`, versions 2–4) as the in-house reader sees it (spec §21.4).
struct GitIndex {
    struct Entry {
        var mtimeSeconds: UInt32
        var mtimeNanoseconds: UInt32
        var size: UInt32
        var id: String
        /// Merge stage (non-zero during a conflict).
        var stage: Int
        /// skip-worktree or assume-valid: git doesn't look at the working file.
        var skipsWorktree: Bool
    }

    var entries: [String: Entry] = [:]

    init(data: Data) throws {
        let bytes = [UInt8](data)
        guard bytes.count >= 12, bytes[0..<4] == [0x44, 0x49, 0x52, 0x43] else { throw GitRepository.Unsupported.corrupt("index header") } // "DIRC"
        func u32(_ offset: Int) -> UInt32 {
            UInt32(bytes[offset]) << 24 | UInt32(bytes[offset + 1]) << 16 | UInt32(bytes[offset + 2]) << 8 | UInt32(bytes[offset + 3])
        }
        func u16(_ offset: Int) -> Int { Int(bytes[offset]) << 8 | Int(bytes[offset + 1]) }
        let version = u32(4)
        guard (2...4).contains(version) else { throw GitRepository.Unsupported.corrupt("index version \(version)") }
        let count = Int(u32(8))
        var offset = 12
        var previous: [UInt8] = []
        for _ in 0..<count {
            let start = offset
            guard offset + 62 <= bytes.count else { throw GitRepository.Unsupported.corrupt("index entry") }
            let mtime = u32(offset + 8), mtimeNs = u32(offset + 12), size = u32(offset + 36)
            let id = bytes[(offset + 40)..<(offset + 60)].map { String(format: "%02x", $0) }.joined()
            let flags = u16(offset + 60)
            offset += 62
            var extended = 0
            if flags & 0x4000 != 0 {
                guard version >= 3, offset + 2 <= bytes.count else { throw GitRepository.Unsupported.corrupt("index flags") }
                extended = u16(offset)
                offset += 2
            }
            var name: [UInt8]
            if version == 4 {
                // A varint of bytes to drop from the previous path, then the rest, NUL-terminated.
                guard offset < bytes.count else { throw GitRepository.Unsupported.corrupt("index path") }
                var byte = bytes[offset]; offset += 1
                var strip = Int(byte & 0x7f)
                while byte & 0x80 != 0 {
                    guard offset < bytes.count else { throw GitRepository.Unsupported.corrupt("index path") }
                    byte = bytes[offset]; offset += 1
                    strip = ((strip + 1) << 7) | Int(byte & 0x7f)
                }
                guard strip <= previous.count, let nul = bytes[offset...].firstIndex(of: 0) else { throw GitRepository.Unsupported.corrupt("index path") }
                name = Array(previous.dropLast(strip)) + bytes[offset..<nul]
                offset = nul + 1
            } else {
                guard let nul = bytes[offset...].firstIndex(of: 0) else { throw GitRepository.Unsupported.corrupt("index path") }
                name = Array(bytes[offset..<nul])
                // Entries are padded with 1–8 NULs to a multiple of eight bytes.
                let length = nul - start + 1
                offset = start + ((length + 7) / 8) * 8
            }
            previous = name
            let skips = flags & 0x8000 != 0 || extended & 0x4000 != 0
            entries[String(decoding: name, as: UTF8.self)] = Entry(mtimeSeconds: mtime, mtimeNanoseconds: mtimeNs, size: size, id: id,
                                                                   stage: (flags >> 12) & 3, skipsWorktree: skips)
        }
    }
}

/// Git status for a folder window's Files pane (spec §21.4): modified, added or untracked, and
/// deleted Markdown files, read from HEAD, the index and the working files. Never runs git.
public struct GitStatus: Sendable, Equatable {
    public enum State: String, Sendable {
        case modified, added, untracked
    }

    /// Folder-relative paths of listed files that differ from the last commit.
    public var states: [String: State] = [:]
    /// Folder-relative paths of Markdown files in the index or HEAD that are gone from disk.
    public var deleted: [String] = []

    public init(states: [String: State] = [:], deleted: [String] = []) {
        self.states = states
        self.deleted = deleted
    }

    /// The status of `paths` (folder-relative, as Files lists them) in the repository holding `folder`.
    public static func read(folder: URL, paths: [String]) throws -> GitStatus {
        let repository = try GitRepository.find(containing: folder.appending(path: ".placeholder"))
        let base = repository.workTree.standardizedFileURL.resolvingSymlinksInPath().path(percentEncoded: false)
        let root = folder.standardizedFileURL.resolvingSymlinksInPath().path(percentEncoded: false)
        let basePrefix = base.hasSuffix("/") ? base : base + "/"
        let rootSlash = root.hasSuffix("/") ? root : root + "/"
        guard rootSlash.hasPrefix(basePrefix) else { throw GitRepository.Unsupported.notInRepository }
        // The folder's path inside the work tree ("" at the top, else "docs/").
        let prefix = String(rootSlash.dropFirst(basePrefix.count))

        let index: GitIndex
        if let data = try? Data(contentsOf: repository.gitDirectory.appending(path: "index")) {
            index = try GitIndex(data: data)
        } else {
            index = try GitIndex(data: Data([0x44, 0x49, 0x52, 0x43, 0, 0, 0, 2, 0, 0, 0, 0]))
        }
        let head = (try? repository.headBlobs(under: prefix)) ?? [:]

        var status = GitStatus()
        let fileManager = FileManager.default
        for path in paths {
            let full = prefix + path
            guard let entry = index.entries[full] else {
                status.states[path] = .untracked
                continue
            }
            if head[full] == nil {
                status.states[path] = .added
            } else if entry.stage != 0 || head[full] != entry.id {
                status.states[path] = .modified // staged changes and conflicts
            } else if !entry.skipsWorktree, workingFileDiffers(URL(fileURLWithPath: root).appending(path: path), entry, fileManager) {
                status.states[path] = .modified
            }
        }
        var gone = Set<String>()
        for full in Set(index.entries.keys).union(head.keys) where full.hasPrefix(prefix) {
            let path = String(full.dropFirst(prefix.count))
            guard MarkdownFiles.isMarkdown(name: (path as NSString).lastPathComponent), index.entries[full]?.skipsWorktree != true,
                  !fileManager.fileExists(atPath: root + "/" + path) else { continue }
            gone.insert(path)
        }
        status.deleted = gone.sorted()
        return status
    }

    /// Size and modification time first (as git does); the content hash when they differ.
    static func workingFileDiffers(_ url: URL, _ entry: GitIndex.Entry, _ fileManager: FileManager) -> Bool {
        guard let attributes = try? fileManager.attributesOfItem(atPath: url.path(percentEncoded: false)),
              let size = attributes[.size] as? Int, let modified = attributes[.modificationDate] as? Date else { return true }
        let seconds = modified.timeIntervalSince1970
        let wholeSeconds = UInt32(truncatingIfNeeded: Int64(seconds.rounded(.down)))
        let nanoseconds = UInt32(((seconds - seconds.rounded(.down)) * 1_000_000_000).rounded())
        // Nanoseconds through a Double are approximate; a near match falls through to the hash.
        if UInt32(truncatingIfNeeded: size) == entry.size, wholeSeconds == entry.mtimeSeconds,
           abs(Int64(nanoseconds) - Int64(entry.mtimeNanoseconds)) < 1000 {
            return false
        }
        guard UInt32(truncatingIfNeeded: size) == entry.size, let data = try? Data(contentsOf: url) else { return true }
        return blobID(data) != entry.id
    }

    /// Git's object id for file contents: SHA-1 of "blob <size>\0" and the bytes.
    static func blobID(_ data: Data) -> String {
        var hasher = Insecure.SHA1()
        hasher.update(data: Data("blob \(data.count)\0".utf8))
        hasher.update(data: data)
        return hasher.finalize().map { String(format: "%02x", $0) }.joined()
    }
}

extension GitRepository {
    /// Every blob at HEAD under `prefix` (a work-tree folder path ending in "/", or ""), by work-tree path.
    func headBlobs(under prefix: String) throws -> [String: String] {
        var store = ObjectStore(repository: self)
        let commit = try store.read(try resolveHEAD())
        guard commit.type == "commit", let treeLine = String(decoding: commit.data.prefix(64), as: UTF8.self).split(separator: "\n").first,
              treeLine.hasPrefix("tree ") else { throw Unsupported.corrupt("commit") }
        var tree = String(treeLine.dropFirst(5))
        for component in prefix.split(separator: "/").map(String.init) {
            let object = try store.read(tree)
            guard object.type == "tree", let entry = Self.treeEntries(object.data).first(where: { $0.name == component && $0.mode == "40000" }) else { return [:] }
            tree = entry.id
        }
        var blobs: [String: String] = [:]
        var pending: [(id: String, path: String)] = [(tree, prefix)]
        while let (id, path) = pending.popLast() {
            let object = try store.read(id)
            guard object.type == "tree" else { continue }
            for entry in Self.treeEntries(object.data) {
                switch entry.mode {
                case "40000": pending.append((entry.id, path + entry.name + "/"))
                case "160000": continue // submodule
                default: blobs[path + entry.name] = entry.id
                }
            }
        }
        return blobs
    }
}
