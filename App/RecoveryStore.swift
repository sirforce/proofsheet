import CryptoKit
import Foundation
import MarkdownRenderKit

/// Recovery copies of unsaved edits (spec §20.1), like VS Code's hot exit: with Autosave off,
/// unsaved bytes are kept in the app's container, never in the file. Reopening the file offers
/// Restore / Compare / Discard. Kept 7 days.
enum RecoveryStore {
    struct Entry: Codable, Equatable {
        var path: String
        var savedAt: Date
        /// SHA-256 of the file's bytes the edits were based on (to notice changes on disk since).
        var baseHash: String
    }

    static var directory: URL {
        FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            .appending(path: "Recovery", directoryHint: .isDirectory)
    }

    static func hash(_ data: Data) -> String {
        SHA256.hash(data: data).map { String(format: "%02x", $0) }.joined()
    }

    private static func key(for url: URL) -> String {
        hash(Data(url.standardizedFileURL.path(percentEncoded: false).utf8))
    }

    static func save(_ bytes: Data, basedOn base: Data, for url: URL) {
        let key = key(for: url)
        let entry = Entry(path: url.standardizedFileURL.path(percentEncoded: false), savedAt: Date(), baseHash: hash(base))
        do {
            try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
            try bytes.write(to: directory.appending(path: key + ".data"), options: .atomic)
            try JSONEncoder().encode(entry).write(to: directory.appending(path: key + ".json"), options: .atomic)
        } catch {
            MarkdownRenderKit.logger(category: "recovery").error("Couldn't keep a recovery copy: \(error.localizedDescription, privacy: .public)")
        }
    }

    static func load(for url: URL) -> (bytes: Data, entry: Entry)? {
        let key = key(for: url)
        guard let json = try? Data(contentsOf: directory.appending(path: key + ".json")),
              let entry = try? JSONDecoder().decode(Entry.self, from: json),
              let bytes = try? Data(contentsOf: directory.appending(path: key + ".data")) else { return nil }
        return (bytes, entry)
    }

    static func clear(for url: URL) {
        let key = key(for: url)
        for ext in [".data", ".json"] { try? FileManager.default.removeItem(at: directory.appending(path: key + ext)) }
    }

    static func prune(now: Date = Date()) {
        guard let files = try? FileManager.default.contentsOfDirectory(at: directory, includingPropertiesForKeys: [.contentModificationDateKey]) else { return }
        for file in files {
            let date = (try? file.resourceValues(forKeys: [.contentModificationDateKey]))?.contentModificationDate ?? .distantPast
            if now.timeIntervalSince(date) > 7 * 24 * 3600 { try? FileManager.default.removeItem(at: file) }
        }
    }
}
