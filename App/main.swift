import AppKit

MainActor.assumeIsolated {
    // The first document controller created becomes the shared one (folders open as windows).
    _ = ProofsheetDocumentController()
    let app = NSApplication.shared
    let delegate = AppDelegate()
    app.delegate = delegate
    app.mainMenu = MainMenu.make()
    withExtendedLifetime(delegate) {
        _ = NSApplicationMain(CommandLine.argc, CommandLine.unsafeArgv)
    }
}
