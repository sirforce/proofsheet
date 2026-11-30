import Darwin
import Foundation

/// Writes a file without ever leaving a partial one and without losing its metadata
/// (spec §18.2, §18.5): symlinks are written through to their target, hard-linked files are
/// written in place (after a backup) so every link sees the change, everything else goes
/// through a temporary file on the same volume and an atomic replace. The result is read
/// back and compared; on any mismatch the original bytes are restored and an error thrown.
public enum SafeSave {
    public enum Failure: Error, LocalizedError, Equatable {
        case verificationFailed(URL)
        case changedOnDisk(URL)

        public var errorDescription: String? {
            switch self {
            case .verificationFailed(let url):
                String(localized: "“\(url.lastPathComponent)” couldn't be saved correctly, so the previous version was restored. Your edits are still in the window.")
            case .changedOnDisk(let url):
                String(localized: "“\(url.lastPathComponent)” was changed by another app while it was being saved.")
            }
        }
    }

    public struct Result: Sendable, Equatable {
        /// Where the bytes were written (the symlink's target for a symlink).
        public let writtenURL: URL
        public let wroteInPlace: Bool
    }

    /// Writes `data` to `url`.
    /// - Parameters:
    ///   - expectedOriginal: when given, the file's current bytes must equal this (nothing changed
    ///     it since it was read); otherwise `Failure.changedOnDisk` is thrown and nothing is written.
    ///   - backupDirectory: when given, the original bytes are copied there before writing
    ///     (once per editing session; see `Backups`).
    @discardableResult
    public static func write(_ data: Data, to url: URL, expectedOriginal: Data? = nil, backup: Backups? = nil) throws -> Result {
        let target = url.resolvingSymlinksInPath()
        let original = try? Data(contentsOf: target)
        if let expectedOriginal, let original, original != expectedOriginal {
            throw Failure.changedOnDisk(url)
        }
        if let original { try backup?.storeIfNeeded(original, for: target) }

        // `written` is the identity of the file we produced, taken from the write itself, so a
        // replacement by another program right afterwards is recognized as theirs.
        let inPlace = linkCount(target) > 1
        let written: UInt64?
        if inPlace {
            written = fileNumber(target)
            try writeInPlace(data, to: target)
        } else if FileManager.default.fileExists(atPath: target.path) {
            written = try replace(target, with: data)
        } else {
            try data.write(to: target, options: .atomic)
            written = fileNumber(target)
        }

        // Verify: the file must now hold exactly the bytes we meant to write.
        let readBack = try? Data(contentsOf: target)
        guard readBack == data else {
            // Another program replaced the file right after our write (a different file now has
            // the name): leave theirs alone. Only a bad write of our own file is restored.
            guard written != nil, fileNumber(target) == written else { throw Failure.changedOnDisk(url) }
            if let original { try? writeInPlace(original, to: target) }
            throw Failure.verificationFailed(url)
        }
        return Result(writtenURL: target, wroteInPlace: inPlace)
    }

    /// Writes through a temporary file next to the original, then swaps it in atomically, so an
    /// interruption leaves either the complete old file or the complete new one.
    /// Returns the identity (inode) of the new file, which keeps it through the swap.
    @discardableResult
    private static func replace(_ target: URL, with data: Data) throws -> UInt64? {
        let fileManager = FileManager.default
        let directory = try fileManager.url(for: .itemReplacementDirectory, in: .userDomainMask, appropriateFor: target, create: true)
        defer { try? fileManager.removeItem(at: directory) }
        let temporary = directory.appending(path: target.lastPathComponent)
        try data.write(to: temporary)
        // Carry the original's metadata (permissions, extended attributes incl. Finder tags,
        // quarantine and ACLs) over to the new file before swapping it in.
        copyMetadata(from: target, to: temporary)
        let identity = fileNumber(temporary)
        _ = try fileManager.replaceItemAt(target, withItemAt: temporary, backupItemName: nil, options: [])
        return identity
    }

    /// Hard links: every name must see the new bytes, so the file is rewritten in place.
    private static func writeInPlace(_ data: Data, to target: URL) throws {
        let handle = try FileHandle(forWritingTo: target)
        defer { try? handle.close() }
        try handle.truncate(atOffset: 0)
        try handle.write(contentsOf: data)
        try handle.synchronize()
    }

    private static func copyMetadata(from source: URL, to destination: URL) {
        let state = copyfile_state_alloc()
        defer { copyfile_state_free(state) }
        _ = copyfile(source.path, destination.path, state, copyfile_flags_t(COPYFILE_METADATA))
    }

    /// The file's identity (inode); changes when another program replaces the file by name.
    static func fileNumber(_ url: URL) -> UInt64? {
        var info = stat()
        guard stat(url.path, &info) == 0 else { return nil }
        return UInt64(info.st_ino)
    }

    static func linkCount(_ url: URL) -> Int {
        var info = stat()
        guard stat(url.path, &info) == 0 else { return 0 }
        return Int(info.st_nlink)
    }

    // MARK: Backups (spec §18.5)

    /// "Backup before first save": the first save of an editing session keeps the original
    /// bytes in the app's container for 7 days, so File ▸ Revert to Original Version can restore
    /// them, also after the app was quit (an index maps each file's path to its latest backup).
    public final class Backups: @unchecked Sendable {
        public let directory: URL
        public let retention: TimeInterval
        private let lock = NSLock()
        /// Backups made in this session (one per file).
        private var stored: [URL: URL] = [:]
        private var indexURL: URL { directory.appending(path: "index.plist") }

        public init(directory: URL, retention: TimeInterval = 7 * 24 * 3600) {
            self.directory = directory
            self.retention = retention
        }

        /// The latest backup for `url` (this session's, or one from an earlier session that is
        /// still within the retention period), if any.
        public func backup(for url: URL) -> URL? {
            lock.lock(); defer { lock.unlock() }
            let target = url.resolvingSymlinksInPath()
            if let file = stored[target] { return file }
            guard let entry = readIndex()[target.path], let name = entry["file"] as? String,
                  let date = entry["date"] as? Date, Date().timeIntervalSince(date) <= retention else { return nil }
            let file = directory.appending(path: name)
            return FileManager.default.fileExists(atPath: file.path) ? file : nil
        }

        private func readIndex() -> [String: [String: Any]] {
            guard let data = try? Data(contentsOf: indexURL),
                  let plist = try? PropertyListSerialization.propertyList(from: data, format: nil) as? [String: [String: Any]] else { return [:] }
            return plist
        }

        private func writeIndex(_ index: [String: [String: Any]]) {
            guard let data = try? PropertyListSerialization.data(fromPropertyList: index, format: .binary, options: 0) else { return }
            try? data.write(to: indexURL, options: .atomic)
        }

        func storeIfNeeded(_ original: Data, for target: URL) throws {
            lock.lock(); defer { lock.unlock() }
            guard stored[target] == nil else { return }
            try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
            let stamp = ISO8601DateFormatter().string(from: Date()).replacingOccurrences(of: ":", with: "-")
            let name = "\(stamp) \(UUID().uuidString.prefix(8)) \(target.lastPathComponent)"
            let file = directory.appending(path: name)
            try original.write(to: file, options: .atomic)
            stored[target] = file
            var index = readIndex()
            index[target.path] = ["file": name, "date": Date()]
            writeIndex(index)
        }

        /// Removes backups older than the retention period.
        public func prune(now: Date = Date()) {
            guard let files = try? FileManager.default.contentsOfDirectory(at: directory, includingPropertiesForKeys: [.contentModificationDateKey]) else { return }
            for file in files where file.lastPathComponent != "index.plist" {
                let modified = (try? file.resourceValues(forKeys: [.contentModificationDateKey]))?.contentModificationDate ?? now
                if now.timeIntervalSince(modified) > retention { try? FileManager.default.removeItem(at: file) }
            }
            lock.lock(); defer { lock.unlock() }
            let index = readIndex().filter { _, entry in
                guard let name = entry["file"] as? String else { return false }
                return FileManager.default.fileExists(atPath: directory.appending(path: name).path)
            }
            writeIndex(index)
        }
    }
}
