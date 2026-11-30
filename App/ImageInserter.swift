import AppKit
import MarkdownRenderKit

/// Encoding pasted bitmaps (spec §19.3): PNG, or JPEG at 0.9 for photos over 2 megapixels
/// (Automatic); always PNG; or the original bytes when the pasteboard has a web format.
enum PastedImage {
    static func encode(_ data: Data, type: NSPasteboard.PasteboardType, format: String) -> (data: Data, extension: String)? {
        let original: String? = switch type.rawValue {
        case "public.png": "png"
        case "public.jpeg": "jpg"
        case "public.heic": "heic"
        default: nil // TIFF isn't a web format: always converted
        }
        if format == "original", let original { return (data, original) }
        guard let rep = NSBitmapImageRep(data: data) else { return nil }
        if format == "automatic", rep.pixelsWide * rep.pixelsHigh > 2_000_000, !rep.hasAlpha,
           let jpeg = rep.representation(using: .jpeg, properties: [.compressionFactor: 0.9]) {
            return (jpeg, "jpg")
        }
        if original == "png" { return (data, "png") } // already PNG: keep the exact bytes
        guard let png = rep.representation(using: .png, properties: [:]) else { return nil }
        return (png, "png")
    }
}

/// Writing next to a document needs access to its folder. Folder windows and files inside the
/// app's container have it; otherwise Proofsheet asks once with an Open panel and keeps a
/// security-scoped bookmark (spec §19.3). Cancelling writes nothing.
@MainActor
enum WriteAccess {
    static func ensure(folder: URL, documentDirectory: URL, window: NSWindow?) async -> Bool {
        if canWrite(near: folder) { return true }
        if FolderBookmarks.startAccessingForWriting(documentDirectory), canWrite(near: folder) { return true }
        let panel = NSOpenPanel()
        panel.canChooseFiles = false
        panel.canChooseDirectories = true
        panel.canCreateDirectories = true
        panel.allowsMultipleSelection = false
        panel.directoryURL = documentDirectory
        panel.message = String(localized: "Allow Proofsheet to save images in this folder.")
        panel.prompt = String(localized: "Allow")
        let response: NSApplication.ModalResponse
        if let window { response = await panel.beginSheetModal(for: window) } else { response = panel.runModal() }
        guard response == .OK, let chosen = panel.url?.standardizedFileURL else { return false }
        let chosenPath = chosen.path(percentEncoded: false)
        let prefix = chosenPath.hasSuffix("/") ? chosenPath : chosenPath + "/"
        let documentPath = documentDirectory.standardizedFileURL.path(percentEncoded: false)
        guard documentPath == chosenPath || documentPath.hasPrefix(prefix) || (documentPath + "/") == prefix else {
            NSSound.beep() // a folder that doesn't contain the document doesn't help
            return false
        }
        FolderBookmarks.remember(chosen)
        return canWrite(near: folder)
    }

    /// The folder, or its nearest existing parent, can be written.
    static func canWrite(near folder: URL) -> Bool {
        var url = folder.standardizedFileURL
        while !FileManager.default.fileExists(atPath: url.path(percentEncoded: false)), url.pathComponents.count > 1 {
            url = url.deletingLastPathComponent()
        }
        return FileManager.default.isWritableFile(atPath: url.path(percentEncoded: false))
    }
}
