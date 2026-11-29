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

        let inPlace = linkCount(target) > 1
        if inPlace {
            try writeInPlace(data, to: target)
        } else if FileManager.default.fileExists(atPath: target.path) {
            try replace(target, with: data)
        } else {
            try data.write(to: target, options: .atomic)
        }

        // Verify: the file must now hold exactly the bytes we meant to write.
        guard (try? Data(contentsOf: target)) == data else {
            if let original { try? writeInPlace(original, to: target) }
            throw Failure.verificationFailed(url)
        }
        return Result(writtenURL: target, wroteInPlace: inPlace)
    }

    /// Writes through a temporary file next to the original, then swaps it in atomically, so an
    /// interruption leaves either the complete old file or the complete new one.
    private static func replace(_ target: URL, with data: Data) throws {
        let fileManager = FileManager.default
        let directory = try fileManager.url(for: .itemReplacementDirectory, in: .userDomainMask, appropriateFor: target, create: true)
        defer { try? fileManager.removeItem(at: directory) }
        let temporary = directory.appending(path: target.lastPathComponent)
        try data.write(to: temporary)
        // Carry the original's metadata (permissions, extended attributes incl. Finder tags,
        // quarantine and ACLs) over to the new file before swapping it in.
        copyMetadata(from: target, to: temporary)
        _ = try fileManager.replaceItemAt(target, withItemAt: temporary, backupItemName: nil, options: [])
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

    static func linkCount(_ url: URL) -> Int {
        var info = stat()
        guard stat(url.path, &info) == 0 else { return 0 }
        return Int(info.st_nlink)
    }

    // MARK: Backups (spec §18.5)

    /// "Backup before first save": the first save of an editing session keeps the original
    /// bytes in the app's container for 7 days, so File ▸ Revert to Original Version can restore them.
    public final class Backups: @unchecked Sendable {
        public let directory: URL
        public let retention: TimeInterval
        private let lock = NSLock()
        private var stored: [URL: URL] = [:]

        public init(directory: URL, retention: TimeInterval = 7 * 24 * 3600) {
            self.directory = directory
            self.retention = retention
        }

        /// The backup made for `url` in this session, if any.
        public func backup(for url: URL) -> URL? {
            lock.lock(); defer { lock.unlock() }
            return stored[url.resolvingSymlinksInPath()]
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
        }

        /// Removes backups older than the retention period.
        public func prune(now: Date = Date()) {
            guard let files = try? FileManager.default.contentsOfDirectory(at: directory, includingPropertiesForKeys: [.contentModificationDateKey]) else { return }
            for file in files {
                let modified = (try? file.resourceValues(forKeys: [.contentModificationDateKey]))?.contentModificationDate ?? now
                if now.timeIntervalSince(modified) > retention { try? FileManager.default.removeItem(at: file) }
            }
        }
    }
}
