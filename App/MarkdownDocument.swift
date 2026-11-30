import AppKit
import MarkdownRenderKit

/// A Markdown document (spec §7, §18). Read-only until the user explicitly enters Edit mode;
/// then saving writes the editor's text back byte for byte (`EditableText`, `SafeSave`).
/// Rendering happens in the window controller so live reload can keep the scroll position.
final class MarkdownDocument: NSDocument {
    /// The file's bytes as last read or saved (the baseline a save must not overwrite blindly).
    private(set) var data = Data()
    /// Decoded source text (for Show Source and Open in Editor positions).
    private(set) var sourceText: String?

    /// Called on the main thread after the file changed on disk and was re-read.
    var onReload: (() -> Void)?

    // Standard Apple document behavior once editing: autosave in place and Versions (spec §18.5).
    // A document that was never edited is never written.
    /// Autosave is a setting (spec §20.1), off by default: then AppKit's classic save model
    /// applies (⌘S, Save / Don't Save / Cancel when closing or quitting).
    /// AppKit asks this many times per edit, so the setting is cached and refreshed when
    /// settings change (`settingsDidChange`).
    override class var autosavesInPlace: Bool { autosaveSetting }
    nonisolated(unsafe) private static var autosaveSetting = ProofsheetSettings.load().editorAutosave
    static func settingsDidChange() { autosaveSetting = ProofsheetSettings.load().editorAutosave }
    override class var autosavesDrafts: Bool { false }
    override var isEntireFileLoaded: Bool { true }

    // MARK: Edit mode (spec §18)

    /// Set while the window is in Edit mode with an editable file.
    private(set) var editingEncoding: EditableText.Encoding?
    var isEditing: Bool { editingEncoding != nil }
    /// The editor's current text, provided by the window controller.
    var editorText: (() -> String)?
    /// Called after a successful save over the document's file.
    var onSaved: (() -> Void)?

    /// Original bytes are kept for 7 days before the first save of each editing session.
    static let backups: SafeSave.Backups = {
        let directory = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            .appending(path: "Backups", directoryHint: .isDirectory)
        let backups = SafeSave.Backups(directory: directory)
        backups.prune()
        return backups
    }()

    /// Opens the current bytes for editing, or explains why they must stay read-only.
    func beginEditing() -> Result<EditableText, EditableText.ReadOnlyReason> {
        let result = EditableText.open(data)
        if case .success(let editable) = result {
            editingEncoding = editable.encoding
            writableType = fileType ?? "net.daringfireball.markdown"
        }
        return result
    }

    func endEditing() {
        editingEncoding = nil
        writableType = nil
    }

    /// The bytes the document currently represents (the editor's text while editing).
    var currentData: Data {
        guard let encoding = editingEncoding, let text = editorText?() else { return data }
        return EditableText(text: text, encoding: encoding).encoded()
    }

    var currentText: String? {
        guard isEditing, let text = editorText?() else { return sourceText }
        return text
    }

    override func data(ofType typeName: String) throws -> Data {
        guard isEditing else { throw CocoaError(.fileWriteNoPermission) }
        return currentData
    }

    /// AppKit declares this nonisolated; with asynchronous writing off (`canAsynchronouslyWrite`)
    /// it is always called on the main thread, so it runs on the main actor.
    nonisolated override func writeSafely(to url: URL, ofType typeName: String, for saveOperation: NSDocument.SaveOperationType) throws {
        try MainActor.assumeIsolated {
            // Saving over the document itself: byte-exact safe save (temp file + replace, metadata
            // kept, verified). Duplicates and exports to other locations use the standard path.
            guard isEditing, url.standardizedFileURL == fileURL?.standardizedFileURL,
                  saveOperation == .saveOperation || saveOperation == .autosaveInPlaceOperation else {
                return try super.writeSafely(to: url, ofType: typeName, for: saveOperation)
            }
            let bytes = try data(ofType: typeName)
            try SafeSave.write(bytes, to: url, expectedOriginal: data, backup: Self.backups)
            data = bytes
            sourceText = TextDecoding.decode(bytes)
            onSaved?()
        }
    }

    nonisolated override func read(from data: Data, ofType typeName: String) throws {
        let text = TextDecoding.decode(data)
        // Concurrent reading is off, so AppKit calls this on the main thread.
        MainActor.assumeIsolated {
            self.data = data
            self.sourceText = text
        }
    }

    /// The viewer showing this document (in its own window or a folder window).
    weak var viewController: DocumentViewController?
    /// The folder window holding this document, when it was opened from one (spec §19.1).
    weak var folderHost: FolderWindowController?

    /// Posted when the edited state may have changed (the Files sidebar's dots).
    static let editedStateDidChange = Notification.Name("MarkdownDocumentEditedStateDidChange")

    override func updateChangeCount(_ change: NSDocument.ChangeType) {
        super.updateChangeCount(change)
        postIfEditedStateChanged()
    }

    override func updateChangeCount(withToken changeCountToken: Any, for saveOperation: NSDocument.SaveOperationType) {
        super.updateChangeCount(withToken: changeCountToken, for: saveOperation)
        postIfEditedStateChanged()
    }

    /// Every keystroke updates the change count; observers only care when saved ⇄ unsaved flips.
    private var lastPostedEdited: Bool?
    private func postIfEditedStateChanged() {
        let edited = isDocumentEdited
        guard edited != lastPostedEdited else { return }
        lastPostedEdited = edited
        NotificationCenter.default.post(name: Self.editedStateDidChange, object: self)
    }

    /// Opening a file that a folder window holds in the background shows it there.
    override func showWindows() {
        if windowControllers.isEmpty, let folderHost, let url = fileURL {
            folderHost.showWindow(nil)
            folderHost.showFile(url)
            return
        }
        super.showWindows()
    }

    override func makeWindowControllers() {
        addWindowController(DocumentWindowController(document: self))
    }

    // MARK: Writing only in Edit mode (spec §18.6: only an explicit command enables writing)

    /// The type Edit mode may write (set on the main actor; AppKit may ask from any thread).
    nonisolated(unsafe) private var writableType: String?

    nonisolated override func writableTypes(for saveOperation: NSDocument.SaveOperationType) -> [String] {
        writableType.map { [$0] } ?? []
    }
    override func canAsynchronouslyWrite(to url: URL, ofType typeName: String, for saveOperation: NSDocument.SaveOperationType) -> Bool { false }
    override func validateUserInterfaceItem(_ item: any NSValidatedUserInterfaceItem) -> Bool {
        switch item.action {
        case #selector(save(_:)), #selector(saveAs(_:)), #selector(saveTo(_:)), #selector(revertToSaved(_:)),
             #selector(rename(_:)), #selector(move(_:)), #selector(lock(_:)), #selector(browseVersions(_:)):
            return isEditing && super.validateUserInterfaceItem(item)
        case #selector(duplicate(_:)):
            return isEditing && super.validateUserInterfaceItem(item)
        default:
            return super.validateUserInterfaceItem(item)
        }
    }

    // MARK: Printing (spec §8; completed in phase 6)

    /// Print goes through the window controller's print job (offscreen, print-sized web view).
    override func printDocument(_ sender: Any?) {
        viewController?.printWholeDocument(sender)
    }

    /// Page Setup: remember paper and orientation per document.
    override func shouldChangePrintInfo(_ newPrintInfo: NSPrintInfo) -> Bool {
        let (_, options) = PrintSettingsStore.settings(for: fileURL, base: newPrintInfo)
        PrintSettingsStore.save(newPrintInfo, options: options, for: fileURL)
        return true
    }

    // MARK: Live reload (spec §7)

    /// Proofsheet handles changes on disk itself (reload, or the change bar with unsaved edits).
    /// AppKit's default would also show its own "changed by another application" sheet for
    /// documents that don't autosave, so it isn't called.
    nonisolated override func presentedItemDidChange() {
        Task { @MainActor in self.reloadFromDisk() }
    }

    /// Called when the file changed on disk while there are unsaved edits (spec §18.5).
    var onExternalChangeWithUnsavedEdits: ((Data) -> Void)?
    /// Set while the user hasn't chosen a version yet; autosave waits until they do.
    var hasUnresolvedExternalChange = false { didSet { if !hasUnresolvedExternalChange { reportedDiskData = nil } } }
    /// The disk version the change bar is showing (so it's reported once).
    private var reportedDiskData: Data?

    /// AppKit autosaves only documents with unautosaved changes; while the user is choosing a
    /// version, there is nothing to autosave yet.
    override var hasUnautosavedChanges: Bool {
        hasUnresolvedExternalChange ? false : super.hasUnautosavedChanges
    }

    // MARK: Changes the system doesn't report (spec §7, §19.1)

    private var diskPoll: Timer?
    private var lastPolledDate: Date?

    /// File-system events and the file presenter catch changes from any local process (git,
    /// Terminal, editors). Changes made by another computer on a network volume produce no
    /// local events, so those files are checked every few seconds.
    func watchForUnreportedChanges() {
        guard diskPoll == nil, let url = fileURL,
              (try? url.resourceValues(forKeys: [.volumeIsLocalKey]))?.volumeIsLocal == false else { return }
        lastPolledDate = (try? url.resourceValues(forKeys: [.contentModificationDateKey]))?.contentModificationDate
        diskPoll = Timer.scheduledTimer(withTimeInterval: 3, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { self?.pollDisk() }
        }
    }

    private func pollDisk() {
        guard let url = fileURL else { return }
        let date = (try? url.resourceValues(forKeys: [.contentModificationDateKey]))?.contentModificationDate
        guard date != lastPolledDate else { return }
        lastPolledDate = date
        checkDisk()
    }

    /// Compares the file on disk with the document and takes in any change (also called when
    /// the app becomes active, in case an event was missed while asleep).
    func checkDisk() { reloadFromDisk() }

    override func close() {
        diskPoll?.invalidate()
        diskPoll = nil
        super.close()
    }

    private func reloadFromDisk() {
        guard let url = fileURL, let newData = try? Data(contentsOf: url), newData != data else { return }
        if isEditing {
            // Never merge automatically: with unsaved edits the user decides. A change already
            // waiting for that choice isn't reported again (rechecks on activation see it too).
            if isDocumentEdited {
                guard !(hasUnresolvedExternalChange && newData == reportedDiskData) else { return }
                reportedDiskData = newData
                onExternalChangeWithUnsavedEdits?(newData)
                return
            }
        } else {
            guard ProofsheetSettings.load().reloadAutomatically else { return }
        }
        adoptDiskVersion(newData)
    }

    /// Takes the version on disk as the document's content (reload, or "Use Other Version").
    func adoptDiskVersion(_ newData: Data) {
        hasUnresolvedExternalChange = false
        data = newData
        sourceText = TextDecoding.decode(newData)
        if let url = fileURL {
            fileModificationDate = (try? url.resourceValues(forKeys: [.contentModificationDateKey]))?.contentModificationDate
        }
        if isEditing, case .success(let editable) = EditableText.open(newData) { editingEncoding = editable.encoding }
        onReload?()
    }

    /// "Keep My Version": the next save may replace the file changed on disk.
    func keepMyVersion(over diskData: Data) {
        hasUnresolvedExternalChange = false
        data = diskData
        if let url = fileURL {
            fileModificationDate = (try? url.resourceValues(forKeys: [.contentModificationDateKey]))?.contentModificationDate
        }
    }
}
