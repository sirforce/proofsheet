import AppKit
import MarkdownRenderKit
import UniformTypeIdentifiers
import os

/// Open in Editor (spec §7): System Default (never this app), a chosen editor, or
/// ask each time; opens at the current heading's source line when the editor
/// has a known URL scheme.
@MainActor
enum EditorLauncher {
    private nonisolated static let logger = MarkdownRenderKit.logger(category: "editor")

    /// Editors with a "file at line" URL scheme. Verified on macOS 27 (see docs/DECISIONS.md).
    static let lineSchemes: [String: (URL, Int) -> URL?] = [
        "com.microsoft.VSCode": { file, line in URL(string: "vscode://file\(escapedPath(file)):\(line)") },
        "com.todesktop.230313mzl4w4u92": { file, line in URL(string: "cursor://file\(escapedPath(file)):\(line)") },
        "com.barebones.bbedit": { file, line in
            var components = URLComponents(string: "x-bbedit://open")
            components?.queryItems = [URLQueryItem(name: "url", value: file.absoluteString), URLQueryItem(name: "line", value: "\(line)")]
            return components?.url
        },
    ]

    private static func escapedPath(_ url: URL) -> String {
        url.path(percentEncoded: false).addingPercentEncoding(withAllowedCharacters: .urlPathAllowed) ?? url.path
    }

    static var ownBundleIdentifier: String { Bundle.main.bundleIdentifier ?? "" }

    /// The editor that would be used for `file`, honoring settings.
    static func editorURL(for file: URL?) -> URL? {
        let settings = ProofsheetSettings.load()
        let workspace = NSWorkspace.shared
        if let id = settings.editorBundleIdentifier, let url = workspace.urlForApplication(withBundleIdentifier: id) {
            return url
        }
        if let file, let url = workspace.urlForApplication(toOpen: file), Bundle(url: url)?.bundleIdentifier != ownBundleIdentifier {
            return url
        }
        if let url = workspace.urlForApplication(toOpen: .plainText), Bundle(url: url)?.bundleIdentifier != ownBundleIdentifier {
            return url
        }
        return workspace.urlForApplication(withBundleIdentifier: "com.apple.TextEdit")
    }

    /// Candidate editors for Settings (this app excluded).
    static func availableEditors(for sample: URL? = nil) -> [URL] {
        let type = UTType("net.daringfireball.markdown") ?? .plainText
        return NSWorkspace.shared.urlsForApplications(toOpen: type)
            .filter { Bundle(url: $0)?.bundleIdentifier != ownBundleIdentifier }
    }

    static func displayName(of app: URL) -> String {
        FileManager.default.displayName(atPath: app.path).replacingOccurrences(of: ".app", with: "")
    }

    static func menuTitle(for file: URL?) -> String {
        if ProofsheetSettings.load().askForEditorEachTime { return String(localized: "Open in Editor…") }
        guard let app = editorURL(for: file) else { return String(localized: "Open in Editor") }
        return String(localized: "Open in \(displayName(of: app))")
    }

    static func open(_ file: URL, line: Int?, presentingWindow: NSWindow?) {
        let settings = ProofsheetSettings.load()
        if settings.askForEditorEachTime {
            let panel = NSOpenPanel()
            panel.directoryURL = URL(fileURLWithPath: "/Applications")
            panel.allowedContentTypes = [.application]
            panel.message = String(localized: "Choose an app to open “\(file.lastPathComponent)”.")
            panel.prompt = String(localized: "Open")
            let handler: (NSApplication.ModalResponse) -> Void = { response in
                guard response == .OK, let app = panel.url else { return }
                launch(file, line: line, app: app, atPosition: settings.openEditorAtPosition)
            }
            if let presentingWindow { panel.beginSheetModal(for: presentingWindow, completionHandler: handler) } else { handler(panel.runModal()) }
            return
        }
        guard let app = editorURL(for: file) else { NSSound.beep(); return }
        launch(file, line: line, app: app, atPosition: settings.openEditorAtPosition)
    }

    private static func launch(_ file: URL, line: Int?, app: URL, atPosition: Bool) {
        if atPosition, let line, let id = Bundle(url: app)?.bundleIdentifier, let make = lineSchemes[id], let url = make(file, line) {
            NSWorkspace.shared.open(url)
            return
        }
        let configuration = NSWorkspace.OpenConfiguration()
        configuration.activates = true
        NSWorkspace.shared.open([file], withApplicationAt: app, configuration: configuration) { _, error in
            if let error { Self.logger.error("Open in editor failed: \(error.localizedDescription, privacy: .public)") }
        }
    }
}
