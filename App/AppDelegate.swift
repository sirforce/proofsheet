import AppKit
import CoreSpotlight
import MarkdownRenderKit
import os

@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate {
    private let logger = MarkdownRenderKit.logger(category: "app")
    private var settingsWindowController: SettingsWindowController?
    private var welcomeWindowController: WelcomeWindowController?
    private var acknowledgementsController: NSWindowController?
    /// A window controller doesn't retain its document (`assign`), and this one isn't in the
    /// document controller's list, so it's kept here while its window is open.
    private var acknowledgementsDocument: NSDocument?
    private var acknowledgementsCloseObserver: NSObjectProtocol?

    func applicationDidFinishLaunching(_ notification: Notification) {
        NSApp.servicesProvider = finderServices // Finder Quick Actions (spec §19.14)
        NSUpdateDynamicServices()
        logger.debug("Launched; RenderKit \(MarkdownRenderKit.version, privacy: .public)")
        RecoveryStore.prune()
        NotificationCenter.default.addObserver(forName: ProofsheetSettings.didChangeNotification, object: nil, queue: .main) { _ in
            MainActor.assumeIsolated { MarkdownDocument.settingsDidChange() }
        }
        let arguments = ProcessInfo.processInfo.arguments
        // UI tests: open a document by path.
        if let index = arguments.firstIndex(of: "-ProofsheetOpen"), index + 1 < arguments.count {
            NSDocumentController.shared.openDocument(withContentsOf: URL(fileURLWithPath: arguments[index + 1]), display: true) { _, _, _ in }
        } else if Self.isUITesting, let index = arguments.firstIndex(of: "-ProofsheetEditCopy"), index + 1 < arguments.count {
            // Edit-mode UI tests: the sandbox lets the app write only files the user chose (Finder,
            // Open panel), so tests edit a copy inside the app's own container and read the saved
            // bytes back through the testing hook.
            let source = URL(fileURLWithPath: arguments[index + 1])
            // -ProofsheetStableCopy: the same copy across launches (recovery tests);
            // -ProofsheetFreshCopy starts it over.
            let stable = arguments.contains("-ProofsheetStableCopy")
            let directory = FileManager.default.temporaryDirectory
                .appending(path: stable ? "ui-edit-stable" : "ui-edit-\(UUID().uuidString)", directoryHint: .isDirectory)
            if stable, arguments.contains("-ProofsheetFreshCopy") {
                try? FileManager.default.removeItem(at: directory)
                RecoveryStore.clear(for: directory.appending(path: source.lastPathComponent))
            }
            let copy = directory.appending(path: source.lastPathComponent)
            try? FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
            if !FileManager.default.fileExists(atPath: copy.path) { try? FileManager.default.copyItem(at: source, to: copy) }
            // Bring the document's images along (relative image links).
            let images = source.deletingLastPathComponent().appending(path: "images")
            if FileManager.default.fileExists(atPath: images.path) {
                try? FileManager.default.copyItem(at: images, to: directory.appending(path: "images"))
            }
            NSDocumentController.shared.openDocument(withContentsOf: copy, display: true) { _, _, _ in }
        } else if Self.isUITesting, let index = arguments.firstIndex(of: "-ProofsheetOpenFolder"), index + 1 < arguments.count {
            // Folder UI tests (read-only): the home folder is readable through the sandbox exception.
            FolderWindowController.open(URL(fileURLWithPath: arguments[index + 1], isDirectory: true))
        } else if Self.isUITesting, let index = arguments.firstIndex(of: "-ProofsheetEditFolderCopy"), index + 1 < arguments.count {
            // Folder UI tests that edit: a copy of the folder inside the app's container.
            let source = URL(fileURLWithPath: arguments[index + 1], isDirectory: true)
            let copy = FileManager.default.temporaryDirectory.appending(path: "ui-folder-\(UUID().uuidString)", directoryHint: .isDirectory)
                .appending(path: source.lastPathComponent, directoryHint: .isDirectory)
            try? FileManager.default.createDirectory(at: copy.deletingLastPathComponent(), withIntermediateDirectories: true)
            try? FileManager.default.copyItem(at: source, to: copy)
            FolderWindowController.open(copy)
        } else if !arguments.contains("-ProofsheetUITesting") {
            showWelcomeIfNeeded()
        }
    }

    func applicationShouldOpenUntitledFile(_ sender: NSApplication) -> Bool { false }

    /// A safety net for changes whose events were missed (sleep, network volumes): unchanged
    /// files cost one read and are left alone.
    func applicationDidBecomeActive(_ notification: Notification) {
        for case let document as MarkdownDocument in NSDocumentController.shared.documents { document.checkDisk() }
        FolderWindowController.rescanAll()
    }

    func applicationSupportsSecureRestorableState(_ app: NSApplication) -> Bool { true }

    private let finderServices = FinderServices()

    static var isUITesting: Bool { ProcessInfo.processInfo.arguments.contains("-ProofsheetUITesting") }

    /// UI tests start from a clean slate (no restored windows). Done in code rather than with
    /// "-Key value" launch arguments, which AppKit can mistake for files to open.
    func applicationWillFinishLaunching(_ notification: Notification) {
        if Self.isUITesting {
            UserDefaults.standard.set(false, forKey: "NSQuitAlwaysKeepsWindows")
            if !ProcessInfo.processInfo.arguments.contains("-ProofsheetKeepTestSettings") {
                SharedSettings.defaults().removePersistentDomain(forName: "com.ferree.proofsheet.uitesting") // fresh test settings
            }
        }
    }

    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
        if !flag { NSDocumentController.shared.openDocument(nil) }
        return true
    }

    // MARK: Menu actions

    @objc func showSettings(_ sender: Any?) {
        if settingsWindowController == nil { settingsWindowController = SettingsWindowController() }
        settingsWindowController?.showWindow(sender)
        settingsWindowController?.window?.makeKeyAndOrderFront(sender)
    }

    @objc func showAbout(_ sender: Any?) {
        NSApp.orderFrontStandardAboutPanel(options: [
            .applicationName: MarkdownRenderKit.descriptiveName,
            .credits: NSAttributedString(string: String(localized: "Quick Look previews and a viewer for GitHub-Flavored Markdown.\nPersonal project, provided as-is, without warranty or support."),
                                         attributes: [.font: NSFont.systemFont(ofSize: NSFont.smallSystemFontSize), .foregroundColor: NSColor.secondaryLabelColor]),
        ])
    }

    /// Third-party notices, rendered with Proofsheet's own renderer.
    @objc func showAcknowledgements(_ sender: Any?) {
        if let controller = acknowledgementsController {
            controller.showWindow(sender)
            return
        }
        guard let url = MarkdownRenderKit.resourceBundle.url(forResource: "THIRD_PARTY_NOTICES", withExtension: "md", subdirectory: "vendor"),
              let document = try? NSDocumentController.shared.makeDocument(withContentsOf: url, ofType: "net.daringfireball.markdown") else { return }
        acknowledgementsDocument = document
        document.makeWindowControllers()
        let controller = document.windowControllers.first
        controller?.window?.title = String(localized: "Acknowledgements")
        controller?.window?.setAccessibilityIdentifier("AcknowledgementsWindow")
        controller?.showWindow(sender)
        acknowledgementsController = controller
        acknowledgementsCloseObserver = NotificationCenter.default.addObserver(
            forName: NSWindow.willCloseNotification, object: controller?.window, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated {
                guard let self else { return }
                if let observer = self.acknowledgementsCloseObserver { NotificationCenter.default.removeObserver(observer) }
                self.acknowledgementsCloseObserver = nil
                self.acknowledgementsController = nil
                // Released after the window has finished closing.
                let document = self.acknowledgementsDocument
                self.acknowledgementsDocument = nil
                DispatchQueue.main.async { _ = document }
            }
        }
    }

    @objc func showHelp(_ sender: Any?) {
        if let url = URL(string: "https://github.com/sirforce/proofsheet#readme") { NSWorkspace.shared.open(url) }
    }

    // MARK: First launch (spec §15)

    /// A Spotlight result (spec §19.13): open the file in Proofsheet.
    func application(_ application: NSApplication, continue userActivity: NSUserActivity,
                     restorationHandler: @escaping ([any NSUserActivityRestoring]) -> Void) -> Bool {
        guard userActivity.activityType == CSSearchableItemActionType,
              let identifier = userActivity.userInfo?[CSSearchableItemActivityIdentifier] as? String else { return false }
        SpotlightIndexer.shared.open(identifier: identifier)
        return true
    }

    private func showWelcomeIfNeeded() {
        let key = "didShowWelcome"
        guard !UserDefaults.standard.bool(forKey: key) else { return }
        UserDefaults.standard.set(true, forKey: key)
        welcomeWindowController = WelcomeWindowController()
        welcomeWindowController?.showWindow(nil)
    }
}
