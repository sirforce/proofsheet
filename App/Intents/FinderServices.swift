import AppKit
import MarkdownRenderKit
import UniformTypeIdentifiers

/// Finder Quick Actions (spec §19.14): "Convert to PDF / HTML with Proofsheet" as Services, because
/// App Intents can't add Finder Quick Actions on macOS 26–27 (DECISIONS.md). The sandbox grants
/// the files Finder hands over, not their folder, so Proofsheet asks once where to save (starting in
/// the files' folder) and then shows the results in Finder.
@MainActor
final class FinderServices: NSObject {
    private static let logger = MarkdownRenderKit.logger(category: "services")

    @objc func convertToPDF(_ pasteboard: NSPasteboard, userData: String?, error: AutoreleasingUnsafeMutablePointer<NSString?>) {
        run(pasteboard, format: .pdf)
    }

    @objc func convertToHTML(_ pasteboard: NSPasteboard, userData: String?, error: AutoreleasingUnsafeMutablePointer<NSString?>) {
        run(pasteboard, format: .html)
    }

    private func run(_ pasteboard: NSPasteboard, format: MarkdownConverter.Format) {
        let files = (pasteboard.readObjects(forClasses: [NSURL.self], options: [.urlReadingFileURLsOnly: true]) as? [URL] ?? [])
            .filter { MarkdownFiles.isMarkdown($0) }
        guard !files.isEmpty else { NSSound.beep(); return }
        Task { @MainActor in await convert(files, to: format) }
    }

    private func convert(_ files: [URL], to format: MarkdownConverter.Format) async {
        NSApp.activate()
        let panel = NSOpenPanel()
        panel.canChooseFiles = false
        panel.canChooseDirectories = true
        panel.canCreateDirectories = true
        panel.directoryURL = files[0].deletingLastPathComponent()
        panel.prompt = String(localized: "Save Here")
        panel.message = files.count == 1
            ? String(localized: "Where should Proofsheet save “\(files[0].deletingPathExtension().lastPathComponent).\(format.fileExtension)”?")
            : String(localized: "Where should Proofsheet save the \(files.count) converted files?")
        guard panel.runModal() == .OK, let folder = panel.url else { return }
        var written: [URL] = []
        var failed: [String] = []
        for file in files {
            let scoped = file.startAccessingSecurityScopedResource()
            defer { if scoped { file.stopAccessingSecurityScopedResource() } }
            do {
                let data = try await MarkdownConverter.convert(fileURL: file, to: format)
                let destination = Self.unusedURL(folder.appending(path: file.deletingPathExtension().lastPathComponent + "." + format.fileExtension))
                try data.write(to: destination, options: .withoutOverwriting)
                written.append(destination)
            } catch {
                Self.logger.error("Service conversion failed: \(error.localizedDescription, privacy: .public)")
                failed.append(file.lastPathComponent)
            }
        }
        if !written.isEmpty { NSWorkspace.shared.activateFileViewerSelecting(written) }
        if !failed.isEmpty {
            let alert = NSAlert()
            alert.messageText = String(localized: "Some files couldn't be converted")
            alert.informativeText = failed.joined(separator: ", ")
            alert.runModal()
        }
    }

    /// Never overwrites: "name 2.pdf", "name 3.pdf", …
    static func unusedURL(_ url: URL) -> URL {
        guard FileManager.default.fileExists(atPath: url.path(percentEncoded: false)) else { return url }
        let base = url.deletingPathExtension().lastPathComponent, ext = url.pathExtension, folder = url.deletingLastPathComponent()
        var n = 2
        while FileManager.default.fileExists(atPath: folder.appending(path: "\(base) \(n).\(ext)").path(percentEncoded: false)) { n += 1 }
        return folder.appending(path: "\(base) \(n).\(ext)")
    }
}
