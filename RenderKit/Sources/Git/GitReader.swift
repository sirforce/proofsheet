import Compression
import Foundation

/// A read-only git object reader (spec §19.15): finds a file's repository, resolves HEAD and reads
/// the committed version of the file. Loose objects and pack files (v2 index, OFS/REF deltas) are
/// read directly; it never runs `git` and never writes inside `.git`.
public struct GitRepository: Sendable {
    public enum Unsupported: Error, Equatable, Sendable {
        case notInRepository
        case sha256Repository
        case partialClone
        case noCommits
        case notInCommit
        case missingObject(String)
        case lfsPointer
        case corrupt(String)

        /// One line for the Compare window's tooltip.
        public var reason: String {
            switch self {
            case .notInRepository: String(localized: "Not in a git repository.")
            case .sha256Repository: String(localized: "SHA-256 repositories aren't supported.")
            case .partialClone: String(localized: "Partial clones aren't supported.")
            case .noCommits: String(localized: "The repository has no commits yet.")
            case .notInCommit: String(localized: "The file isn't in the last commit.")
            case .missingObject(let id): String(localized: "Object \(id.prefix(7)) is missing from the repository.")
            case .lfsPointer: String(localized: "The file is stored with Git LFS.")
            case .corrupt(let detail): String(localized: "The repository couldn't be read (\(detail)).")
            }
        }
    }

    /// The working tree root, the git directory (per worktree) and the common directory (objects, refs).
    public let workTree: URL
    public let gitDirectory: URL
    public let commonDirectory: URL

    /// The repository containing `fileURL`, if any (a `.git` directory, or a `gitdir:` file for
    /// worktrees and submodules).
    public static func find(containing fileURL: URL) throws -> GitRepository {
        var folder = fileURL.standardizedFileURL.deletingLastPathComponent()
        let fileManager = FileManager.default
        while true {
            let dotGit = folder.appending(path: ".git")
            var isDirectory: ObjCBool = false
            if fileManager.fileExists(atPath: dotGit.path(percentEncoded: false), isDirectory: &isDirectory) {
                let gitDirectory: URL
                if isDirectory.boolValue {
                    gitDirectory = dotGit
                } else {
                    guard let text = try? String(contentsOf: dotGit, encoding: .utf8), let line = text.split(separator: "\n").first,
                          line.hasPrefix("gitdir:") else { throw Unsupported.corrupt(".git file") }
                    let path = line.dropFirst("gitdir:".count).trimmingCharacters(in: .whitespaces)
                    gitDirectory = URL(fileURLWithPath: path, relativeTo: folder).standardizedFileURL
                }
                var common = gitDirectory
                if let text = try? String(contentsOf: gitDirectory.appending(path: "commondir"), encoding: .utf8) {
                    common = URL(fileURLWithPath: text.trimmingCharacters(in: .whitespacesAndNewlines), relativeTo: gitDirectory.appending(path: "x")).standardizedFileURL
                }
                let repository = GitRepository(workTree: folder, gitDirectory: gitDirectory, commonDirectory: common)
                try repository.checkSupported()
                return repository
            }
            // Stop at the top: the parent of "/" is "/.." as a URL, never "/" again.
            let path = folder.path(percentEncoded: false)
            if path == "/" || path.isEmpty { throw Unsupported.notInRepository }
            let parent = folder.deletingLastPathComponent().standardizedFileURL
            if parent.path(percentEncoded: false) == path { throw Unsupported.notInRepository }
            folder = parent
        }
    }

    private func checkSupported() throws {
        guard let config = try? String(contentsOf: commonDirectory.appending(path: "config"), encoding: .utf8) else { return }
        let lower = config.lowercased()
        if lower.range(of: #"objectformat\s*=\s*sha256"#, options: .regularExpression) != nil { throw Unsupported.sha256Repository }
        if lower.range(of: #"partialclone(filter)?\s*="#, options: .regularExpression) != nil || lower.contains("promisor = true") { throw Unsupported.partialClone }
    }

    /// The bytes of `fileURL` as committed at HEAD.
    public func headContents(of fileURL: URL) throws -> Data {
        let base = workTree.standardizedFileURL.resolvingSymlinksInPath().path(percentEncoded: false)
        let path = fileURL.standardizedFileURL.resolvingSymlinksInPath().path(percentEncoded: false)
        let prefix = base.hasSuffix("/") ? base : base + "/"
        guard path.hasPrefix(prefix) else { throw Unsupported.notInRepository }
        let relative = String(path.dropFirst(prefix.count))
        var store = ObjectStore(repository: self)
        let commit = try store.read(try resolveHEAD())
        guard commit.type == "commit", let treeLine = String(decoding: commit.data.prefix(64), as: UTF8.self).split(separator: "\n").first,
              treeLine.hasPrefix("tree ") else { throw Unsupported.corrupt("commit") }
        var tree = String(treeLine.dropFirst(5))
        let components = relative.split(separator: "/").map(String.init)
        for (index, component) in components.enumerated() {
            let object = try store.read(tree)
            guard object.type == "tree" else { throw Unsupported.notInCommit }
            guard let entry = Self.treeEntries(object.data).first(where: { $0.name == component }) else { throw Unsupported.notInCommit }
            if index == components.count - 1 {
                let blob = try store.read(entry.id)
                guard blob.type == "blob" else { throw Unsupported.notInCommit }
                if blob.data.starts(with: Data("version https://git-lfs.github.com/spec/".utf8)) { throw Unsupported.lfsPointer }
                return blob.data
            }
            tree = entry.id
        }
        throw Unsupported.notInCommit
    }

    /// HEAD's commit id (a branch through loose or packed refs, or detached).
    public func resolveHEAD() throws -> String {
        guard var value = try? String(contentsOf: gitDirectory.appending(path: "HEAD"), encoding: .utf8).trimmingCharacters(in: .whitespacesAndNewlines) else {
            throw Unsupported.corrupt("HEAD")
        }
        for _ in 0..<10 {
            guard value.hasPrefix("ref: ") else { break }
            let name = String(value.dropFirst(5))
            if let loose = [gitDirectory, commonDirectory].lazy.compactMap({ try? String(contentsOf: $0.appending(path: name), encoding: .utf8) }).first {
                value = loose.trimmingCharacters(in: .whitespacesAndNewlines)
                continue
            }
            guard let packed = try? String(contentsOf: commonDirectory.appending(path: "packed-refs"), encoding: .utf8),
                  let line = packed.split(separator: "\n").first(where: { $0.hasSuffix(" " + name) && !$0.hasPrefix("#") && !$0.hasPrefix("^") }) else {
                throw Unsupported.noCommits
            }
            value = String(line.prefix(40))
        }
        guard value.count == 40, value.allSatisfy(\.isHexDigit) else { throw Unsupported.noCommits }
        return value.lowercased()
    }

    static func treeEntries(_ data: Data) -> [(mode: String, name: String, id: String)] {
        var entries: [(String, String, String)] = []
        var index = data.startIndex
        while index < data.endIndex {
            guard let space = data[index...].firstIndex(of: 0x20), let nul = data[space...].firstIndex(of: 0), nul + 21 <= data.endIndex else { break }
            let mode = String(decoding: data[index..<space], as: UTF8.self)
            let name = String(decoding: data[(space + 1)..<nul], as: UTF8.self)
            let id = data[(nul + 1)..<(nul + 21)].map { String(format: "%02x", $0) }.joined()
            entries.append((mode, name, id))
            index = nul + 21
        }
        return entries
    }
}

/// Loose and packed objects of one repository.
struct ObjectStore {
    struct Object { var type: String; var data: Data }

    let repository: GitRepository
    private var packs: [Pack]?

    init(repository: GitRepository) { self.repository = repository }

    mutating func read(_ id: String) throws -> Object {
        let objects = repository.commonDirectory.appending(path: "objects")
        let loose = objects.appending(path: String(id.prefix(2))).appending(path: String(id.dropFirst(2)))
        if let compressed = try? Data(contentsOf: loose) {
            let raw = try Inflate.zlib(compressed)
            guard let nul = raw.firstIndex(of: 0), let header = String(data: raw[raw.startIndex..<nul], encoding: .ascii),
                  let type = header.split(separator: " ").first else { throw GitRepository.Unsupported.corrupt("loose object") }
            return Object(type: String(type), data: Data(raw[(nul + 1)...]))
        }
        if packs == nil {
            let folder = objects.appending(path: "pack")
            let names = (try? FileManager.default.contentsOfDirectory(atPath: folder.path(percentEncoded: false))) ?? []
            packs = names.filter { $0.hasSuffix(".idx") }.sorted().compactMap { try? Pack(index: folder.appending(path: $0)) }
        }
        guard let binary = Self.binaryID(id) else { throw GitRepository.Unsupported.corrupt("object id") }
        for pack in packs ?? [] {
            if let offset = pack.offset(of: binary) { return try pack.object(at: offset, store: &self) }
        }
        throw GitRepository.Unsupported.missingObject(id)
    }

    static func binaryID(_ hex: String) -> [UInt8]? {
        guard hex.count == 40 else { return nil }
        var bytes: [UInt8] = []
        var index = hex.startIndex
        while index < hex.endIndex {
            let next = hex.index(index, offsetBy: 2)
            guard let byte = UInt8(hex[index..<next], radix: 16) else { return nil }
            bytes.append(byte)
            index = next
        }
        return bytes
    }
}

/// A pack (`.pack` + v2 `.idx`).
struct Pack {
    let pack: Data
    private let names: Data
    private let offsets: Data
    private let largeOffsets: Data
    private let fanout: [UInt32]
    let count: Int

    init(index url: URL) throws {
        let index = try Data(contentsOf: url, options: .mappedIfSafe)
        guard index.count > 1032, index.starts(with: [0xFF, 0x74, 0x4F, 0x63]), index.readUInt32(at: 4) == 2 else { throw GitRepository.Unsupported.corrupt("pack index") }
        var fanout: [UInt32] = []
        for i in 0..<256 { fanout.append(index.readUInt32(at: 8 + i * 4)) }
        count = Int(fanout[255])
        let namesStart = 8 + 1024
        let crcStart = namesStart + count * 20
        let offsetsStart = crcStart + count * 4
        let largeStart = offsetsStart + count * 4
        guard index.count >= largeStart + 40 else { throw GitRepository.Unsupported.corrupt("pack index") }
        self.fanout = fanout
        names = index.subdata(in: namesStart..<crcStart)
        offsets = index.subdata(in: offsetsStart..<largeStart)
        largeOffsets = index.subdata(in: largeStart..<(index.count - 40))
        pack = try Data(contentsOf: url.deletingPathExtension().appendingPathExtension("pack"), options: .mappedIfSafe)
        guard pack.starts(with: Array("PACK".utf8)) else { throw GitRepository.Unsupported.corrupt("pack") }
    }

    func offset(of id: [UInt8]) -> Int? {
        var low = id[0] == 0 ? 0 : Int(fanout[Int(id[0]) - 1])
        var high = Int(fanout[Int(id[0])]) - 1
        while low <= high {
            let middle = (low + high) / 2
            let start = middle * 20
            var order = 0
            for i in 0..<20 {
                let a = names[names.startIndex + start + i], b = id[i]
                if a != b { order = a < b ? -1 : 1; break }
            }
            if order == 0 {
                let small = offsets.readUInt32(at: middle * 4)
                if small & 0x8000_0000 == 0 { return Int(small) }
                return Int(largeOffsets.readUInt64(at: Int(small & 0x7FFF_FFFF) * 8))
            }
            if order < 0 { low = middle + 1 } else { high = middle - 1 }
        }
        return nil
    }

    func object(at offset: Int, store: inout ObjectStore, depth: Int = 0) throws -> ObjectStore.Object {
        guard depth < 64 else { throw GitRepository.Unsupported.corrupt("delta chain") }
        var position = pack.startIndex + offset
        guard position < pack.endIndex else { throw GitRepository.Unsupported.corrupt("pack offset") }
        var byte = pack[position]; position += 1
        let type = Int((byte >> 4) & 0x7)
        var size = Int(byte & 0x0F)
        var shift = 4
        while byte & 0x80 != 0 {
            byte = pack[position]; position += 1
            size |= Int(byte & 0x7F) << shift
            shift += 7
        }
        switch type {
        case 1, 2, 3, 4:
            let data = try Inflate.zlib(pack[position...], expectedSize: size)
            return ObjectStore.Object(type: ["", "commit", "tree", "blob", "tag"][type], data: data)
        case 6: // OFS_DELTA: base at a negative offset
            byte = pack[position]; position += 1
            var distance = Int(byte & 0x7F)
            while byte & 0x80 != 0 {
                byte = pack[position]; position += 1
                distance = ((distance + 1) << 7) | Int(byte & 0x7F)
            }
            let base = try object(at: offset - distance, store: &store, depth: depth + 1)
            let delta = try Inflate.zlib(pack[position...], expectedSize: size)
            return ObjectStore.Object(type: base.type, data: try Delta.apply(delta, to: base.data))
        case 7: // REF_DELTA: base by id
            let baseID = pack[position..<(position + 20)].map { String(format: "%02x", $0) }.joined()
            position += 20
            let base = try store.read(baseID)
            let delta = try Inflate.zlib(pack[position...], expectedSize: size)
            return ObjectStore.Object(type: base.type, data: try Delta.apply(delta, to: base.data))
        default:
            throw GitRepository.Unsupported.corrupt("pack object type \(type)")
        }
    }
}

enum Delta {
    static func apply(_ delta: Data, to base: Data) throws -> Data {
        var index = delta.startIndex
        func varint() -> Int {
            var value = 0, shift = 0
            while index < delta.endIndex {
                let byte = delta[index]; index += 1
                value |= Int(byte & 0x7F) << shift
                shift += 7
                if byte & 0x80 == 0 { break }
            }
            return value
        }
        let sourceSize = varint()
        let targetSize = varint()
        guard sourceSize == base.count else { throw GitRepository.Unsupported.corrupt("delta base size") }
        var out = Data()
        out.reserveCapacity(targetSize)
        while index < delta.endIndex {
            let op = delta[index]; index += 1
            if op & 0x80 != 0 {
                var offset = 0, size = 0
                for bit in 0..<4 where op & (1 << bit) != 0 { offset |= Int(delta[index]) << (8 * bit); index += 1 }
                for bit in 0..<3 where op & (1 << (4 + bit)) != 0 { size |= Int(delta[index]) << (8 * bit); index += 1 }
                if size == 0 { size = 0x10000 }
                guard offset + size <= base.count else { throw GitRepository.Unsupported.corrupt("delta copy") }
                out.append(base[(base.startIndex + offset)..<(base.startIndex + offset + size)])
            } else if op != 0 {
                let count = Int(op)
                guard index + count <= delta.endIndex else { throw GitRepository.Unsupported.corrupt("delta insert") }
                out.append(delta[index..<(index + count)])
                index += count
            } else {
                throw GitRepository.Unsupported.corrupt("delta opcode")
            }
        }
        guard out.count == targetSize else { throw GitRepository.Unsupported.corrupt("delta size") }
        return out
    }
}

/// zlib (RFC 1950) inflate with the Compression framework (which reads raw deflate): skips the
/// two-byte header and stops at `expectedSize` when known (pack entries have no length).
enum Inflate {
    static func zlib(_ input: Data, expectedSize: Int? = nil) throws -> Data {
        guard input.count >= 2 else { throw GitRepository.Unsupported.corrupt("zlib") }
        let body = input.dropFirst(2)
        var output = Data()
        let chunk = 64 * 1024
        let destination = UnsafeMutablePointer<UInt8>.allocate(capacity: chunk)
        defer { destination.deallocate() }
        var stream = compression_stream(dst_ptr: destination, dst_size: chunk, src_ptr: destination, src_size: 0, state: nil)
        guard compression_stream_init(&stream, COMPRESSION_STREAM_DECODE, COMPRESSION_ZLIB) == COMPRESSION_STATUS_OK else { throw GitRepository.Unsupported.corrupt("zlib") }
        defer { compression_stream_destroy(&stream) }
        try body.withUnsafeBytes { (source: UnsafeRawBufferPointer) in
            guard let base = source.bindMemory(to: UInt8.self).baseAddress else { return }
            stream.src_ptr = base
            stream.src_size = source.count
            while true {
                stream.dst_ptr = destination
                stream.dst_size = chunk
                let status = compression_stream_process(&stream, 0)
                output.append(destination, count: chunk - stream.dst_size)
                if let expectedSize, output.count >= expectedSize { break }
                switch status {
                case COMPRESSION_STATUS_END: return
                case COMPRESSION_STATUS_OK:
                    if stream.src_size == 0 && stream.dst_size == chunk { return }
                default: throw GitRepository.Unsupported.corrupt("zlib")
                }
            }
        }
        if let expectedSize {
            guard output.count >= expectedSize else { throw GitRepository.Unsupported.corrupt("zlib size") }
            return output.prefix(expectedSize)
        }
        return output
    }
}

extension Data {
    func readUInt32(at offset: Int) -> UInt32 {
        let i = startIndex + offset
        return UInt32(self[i]) << 24 | UInt32(self[i + 1]) << 16 | UInt32(self[i + 2]) << 8 | UInt32(self[i + 3])
    }

    func readUInt64(at offset: Int) -> UInt64 {
        UInt64(readUInt32(at: offset)) << 32 | UInt64(readUInt32(at: offset + 4))
    }
}
