import Foundation

/// Minimal description of a Markdown file used by the phase 1 stubs.
public struct DocumentInfo: Sendable, Equatable {
    public let displayName: String
    public let byteCount: Int

    public init(displayName: String, byteCount: Int) {
        self.displayName = displayName
        self.byteCount = byteCount
    }

    /// Reads metadata only; never interprets document content.
    public init(url: URL) {
        let name = FileManager.default.displayName(atPath: url.path)
        let size = (try? url.resourceValues(forKeys: [.fileSizeKey]).fileSize) ?? 0
        self.init(displayName: name, byteCount: size)
    }

    public var formattedSize: String {
        ByteCountFormatter.string(fromByteCount: Int64(byteCount), countStyle: .file)
    }
}
