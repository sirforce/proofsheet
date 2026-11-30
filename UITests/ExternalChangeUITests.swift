import XCTest

/// Files changed by another app while edited, and reverting to the original (spec §18.5).
/// The app edits a copy in its own container (`-ProofsheetEditCopy`); ⌃⌥⌘X (UI-testing only)
/// rewrites it through a separate file coordinator, as another app's save would. Saved bytes
/// are read back through the `ViewerState` testing hook.
final class ExternalChangeUITests: XCTestCase {
    var app: XCUIApplication!
    var file: URL!
    let original = Data("# Notes\n\nFirst line\n".utf8)

    override func setUpWithError() throws {
        continueAfterFailure = false
        let directory = FileManager.default.temporaryDirectory.appending(path: "ui-external-\(UUID().uuidString)", directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        file = directory.appending(path: "notes.md")
        try original.write(to: file)
    }

    @MainActor
    override func tearDown() async throws {
        app?.terminate()
        if let file { try? FileManager.default.removeItem(at: file.deletingLastPathComponent()) }
    }

    @MainActor
    func openAndEdit() -> (XCUIElement, XCUIElement) {
        app = XCUIApplication()
        app.launchArguments = ["-ProofsheetUITesting", "-ProofsheetEditCopy", file.path]
        app.launch()
        let window = app.windows["notes.md"]
        XCTAssertTrue(window.waitForExistence(timeout: 10))
        app.typeKey("e", modifierFlags: [.command, .shift])
        let editor = window.textViews["MarkdownEditor"]
        XCTAssertTrue(editor.waitForExistence(timeout: 5))
        editor.click()
        return (window, editor)
    }

    /// Types an unsaved change, then another app rewrites the file.
    @MainActor
    func makeConflict(_ editor: XCUIElement, _ window: XCUIElement) throws {
        editor.typeKey(.downArrow, modifierFlags: .command)
        editor.typeText("Mine")
        app.typeKey("x", modifierFlags: [.command, .option, .control]) // another app saves the file
        XCTAssertTrue(window.buttons["KeepMyVersion"].waitForExistence(timeout: 8), "change bar appears")
    }

    /// The bytes most recently saved by the app (from the testing hook), waiting for a new save.
    @MainActor
    func savedBytes(after action: () -> Void) -> Data? {
        let state = app.windows["notes.md"].descendants(matching: .any).matching(identifier: "ViewerState").firstMatch
        let token = { (state.value as? String ?? "").split(separator: " ").first { $0.hasPrefix("saved=") } }
        let previous = token()
        action()
        let deadline = Date().addingTimeInterval(6)
        while Date() < deadline {
            if let current = token(), current != previous, current != "saved=-" {
                return Data(base64Encoded: String(current.dropFirst("saved=".count)))
            }
            RunLoop.current.run(until: Date().addingTimeInterval(0.1))
        }
        return nil
    }

    @MainActor
    func testUseOtherVersionTakesTheFileOnDisk() throws {
        let (window, editor) = openAndEdit()
        try makeConflict(editor, window)
        window.buttons["UseOtherVersion"].click()
        XCTAssertFalse(window.buttons["KeepMyVersion"].waitForExistence(timeout: 1))
        XCTAssertEqual(editor.value as? String, "# Notes\n\nChanged elsewhere\n")
    }

    @MainActor
    func testKeepMyVersionThenSaveReplacesTheFileOnDisk() throws {
        let (window, editor) = openAndEdit()
        try makeConflict(editor, window)
        window.buttons["KeepMyVersion"].click()
        let saved = savedBytes { app.typeKey("s", modifierFlags: .command) }
        XCTAssertEqual(saved, Data("# Notes\n\nFirst line\nMine".utf8))
    }

    @MainActor
    func testCompareShowsBothVersionsSideBySide() throws {
        let (window, editor) = openAndEdit()
        try makeConflict(editor, window)
        window.buttons["CompareVersions"].click()
        let compare = app.windows["Compare: notes.md"]
        XCTAssertTrue(compare.waitForExistence(timeout: 5))
        RunLoop.current.run(until: Date().addingTimeInterval(1))
        XCTAssertTrue(compare.exists, "the window stays open (a recheck doesn't report the same change again)")
        let table = compare.tables["CompareTable"]
        XCTAssertTrue(table.staticTexts["Changed elsewhere"].exists)
        XCTAssertTrue(table.staticTexts["First line"].exists)
        XCTAssertTrue(table.staticTexts["Mine"].exists)
        compare.buttons["Keep My Version"].click()
        XCTAssertFalse(compare.waitForExistence(timeout: 1))
        XCTAssertFalse(window.buttons["KeepMyVersion"].exists, "choosing in Compare resolves the change")
    }

    /// No unsaved edits: the editor takes the other version, says so, and Undo brings back the
    /// text it had (which the next save writes).
    @MainActor
    func testReloadWithoutUnsavedEditsIsAnnouncedAndUndoable() throws {
        let (window, editor) = openAndEdit()
        editor.typeKey(.downArrow, modifierFlags: .command)
        editor.typeText("Mine")
        let mine = "# Notes\n\nFirst line\nMine"
        XCTAssertEqual(savedBytes { app.typeKey("s", modifierFlags: .command) }, Data(mine.utf8))
        app.typeKey("x", modifierFlags: [.command, .option, .control]) // another app saves the file
        XCTAssertTrue(window.buttons["UndoReload"].waitForExistence(timeout: 8), "notice appears")
        XCTAssertEqual(editor.value as? String, "# Notes\n\nChanged elsewhere\n")
        window.buttons["UndoReload"].click()
        XCTAssertFalse(window.buttons["UndoReload"].waitForExistence(timeout: 1), "notice goes away")
        XCTAssertEqual(editor.value as? String, mine)
        // One more character, so this save differs from the earlier one (the hook reports changes).
        editor.typeKey(.downArrow, modifierFlags: .command)
        editor.typeText("!")
        XCTAssertEqual(savedBytes { app.typeKey("s", modifierFlags: .command) }, Data((mine + "!").utf8), "saving keeps my version")
    }

    @MainActor
    func testRevertToOriginalVersionRestoresTheBytesFromBeforeEditing() throws {
        let (window, editor) = openAndEdit()
        editor.typeKey(.downArrow, modifierFlags: .command)
        editor.typeText("Edit one")
        XCTAssertEqual(savedBytes { app.typeKey("s", modifierFlags: .command) }, original + Data("Edit one".utf8))
        editor.typeText(" and two")
        XCTAssertEqual(savedBytes { app.typeKey("s", modifierFlags: .command) }, original + Data("Edit one and two".utf8))
        let fileMenu = app.menuBars.menuBarItems["File"]
        fileMenu.click()
        fileMenu.menuItems["Revert To"].hover()
        fileMenu.menuItems["Original Version (Before Editing)…"].click()
        let sheet = window.sheets.firstMatch
        XCTAssertTrue(sheet.waitForExistence(timeout: 5))
        sheet.buttons["Revert"].click()
        XCTAssertEqual(savedBytes { app.typeKey("s", modifierFlags: .command) }, original, "byte-identical to before editing")
    }
}
