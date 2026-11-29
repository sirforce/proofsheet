import AppKit
import MarkdownRenderKit

/// Read-only Markdown document (spec §7). Holds the raw bytes; rendering happens
/// in the window controller so live reload can keep the scroll position.
final class MarkdownDocument: NSDocument {
    private(set) var data = Data()
    /// Decoded source text (for Show Source and Open in Editor positions).
    private(set) var sourceText: String?

    /// Called on the main thread after the file changed on disk and was re-read.
    var onReload: (() -> Void)?

    override class var autosavesInPlace: Bool { false }
    override class var autosavesDrafts: Bool { false }
    override var isEntireFileLoaded: Bool { true }

    nonisolated override func read(from data: Data, ofType typeName: String) throws {
        let text = TextDecoding.decode(data)
        // Concurrent reading is off, so AppKit calls this on the main thread.
        MainActor.assumeIsolated {
            self.data = data
            self.sourceText = text
        }
    }

    override func makeWindowControllers() {
        addWindowController(DocumentWindowController(document: self))
    }

    // MARK: Viewer only — never writes

    override func writableTypes(for saveOperation: NSDocument.SaveOperationType) -> [String] { [] }
    override func canAsynchronouslyWrite(to url: URL, ofType typeName: String, for saveOperation: NSDocument.SaveOperationType) -> Bool { false }
    override func validateUserInterfaceItem(_ item: any NSValidatedUserInterfaceItem) -> Bool {
        switch item.action {
        case #selector(save(_:)), #selector(saveAs(_:)), #selector(saveTo(_:)), #selector(duplicate(_:)),
             #selector(revertToSaved(_:)), #selector(rename(_:)), #selector(move(_:)), #selector(lock(_:)):
            return false
        default:
            return super.validateUserInterfaceItem(item)
        }
    }

    // MARK: Printing (spec §8; completed in phase 6)

    /// Print goes through the window controller's print job (offscreen, print-sized web view).
    override func printDocument(_ sender: Any?) {
        (windowControllers.first as? DocumentWindowController)?.printWholeDocument(sender)
    }

    /// Page Setup: remember paper and orientation per document.
    override func shouldChangePrintInfo(_ newPrintInfo: NSPrintInfo) -> Bool {
        let (_, options) = PrintSettingsStore.settings(for: fileURL, base: newPrintInfo)
        PrintSettingsStore.save(newPrintInfo, options: options, for: fileURL)
        return true
    }

    // MARK: Live reload (spec §7)

    nonisolated override func presentedItemDidChange() {
        super.presentedItemDidChange()
        Task { @MainActor in self.reloadFromDisk() }
    }

    private func reloadFromDisk() {
        guard ProofsheetSettings.load().reloadAutomatically, let url = fileURL,
              let newData = try? Data(contentsOf: url), newData != data else { return }
        data = newData
        sourceText = TextDecoding.decode(newData)
        fileModificationDate = (try? url.resourceValues(forKeys: [.contentModificationDateKey]))?.contentModificationDate
        onReload?()
    }
}
