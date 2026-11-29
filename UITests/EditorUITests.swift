import XCTest

/// Edit mode in the real app (spec §18.7): what is typed is exactly what is saved.
final class EditorUITests: XCTestCase {
    var app: XCUIApplication!
    var directory: URL!

    override func setUpWithError() throws {
        continueAfterFailure = false
        directory = FileManager.default.temporaryDirectory.appending(path: "ui-edit-\(UUID().uuidString)", directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
    }

    @MainActor
    override func tearDown() async throws {
        app?.terminate()
        try? FileManager.default.removeItem(at: directory)
    }

    /// Opens these bytes for editing. The app edits a copy in its own container (the sandbox
    /// writes only files the user chose) and reports saved bytes through the testing hook.
    @MainActor
    func openForEditing(_ bytes: Data, name: String = "doc.md") throws -> (URL, XCUIElement) {
        let file = directory.appending(path: name)
        try bytes.write(to: file)
        app = XCUIApplication()
        app.launchArguments = ["-ProofsheetUITesting", "-ProofsheetEditCopy", file.path]
        app.launch()
        let window = app.windows.firstMatch
        XCTAssertTrue(window.webViews.firstMatch.waitForExistence(timeout: 10))
        app.typeKey("e", modifierFlags: [.command, .shift])
        let editor = window.textViews["MarkdownEditor"]
        XCTAssertTrue(editor.waitForExistence(timeout: 5))
        editor.click()
        return (file, editor)
    }

    /// Saves with ⌘S and returns the bytes the app wrote (nil if nothing was saved).
    @MainActor
    func save() -> Data? {
        app.typeKey("s", modifierFlags: .command)
        let state = app.windows.firstMatch.descendants(matching: .any)["ViewerState"]
        let deadline = Date().addingTimeInterval(5)
        while Date() < deadline {
            let value = state.value as? String ?? ""
            if let token = value.split(separator: " ").first(where: { $0.hasPrefix("saved=") }), token != "saved=-" {
                return Data(base64Encoded: String(token.dropFirst("saved=".count)))
            }
            RunLoop.current.run(until: Date().addingTimeInterval(0.1))
        }
        return nil
    }

    @MainActor
    func testSavingChangesOnlyTheTypedCharacters() throws {
        let original = Data("# Title\r\n\r\nFirst line  \r\n\tTabbed line\r\nLast line without newline".utf8)
        let (file, editor) = try openForEditing(original)
        editor.typeKey(.upArrow, modifierFlags: .command) // start of document
        editor.typeText("X")
        XCTAssertEqual(save(), Data("X".utf8) + original, "only the typed character changed")
        _ = file
    }

    @MainActor
    func testReturnContinuesTheListWithTheFilesLineEnding() throws {
        let (file, editor) = try openForEditing(Data("- one\r\nend\r\n".utf8))
        editor.typeKey(.upArrow, modifierFlags: .command)
        editor.typeKey(.rightArrow, modifierFlags: .command) // end of "- one"
        editor.typeKey(.return, modifierFlags: [])
        editor.typeText("two")
        XCTAssertEqual(save().map { String(decoding: $0, as: UTF8.self) }, "- one\r\n- two\r\nend\r\n")
        _ = file
    }

    @MainActor
    func testNoAutomaticSubstitutions() throws {
        let (file, editor) = try openForEditing(Data("\n".utf8))
        editor.typeKey(.upArrow, modifierFlags: .command)
        editor.typeText("\"Quotes\" and 'single' -- dash ... teh")
        XCTAssertEqual(save().map { String(decoding: $0, as: UTF8.self) }, "\"Quotes\" and 'single' -- dash ... teh\n")
        _ = file
    }

    @MainActor
    func testFilesThatCantRoundTripOpenReadOnly() throws {
        let latin1 = Data([0x23, 0x20, 0x43, 0x61, 0x66, 0xE9, 0x0A]) // "# Café" in Latin-1
        let (file, editor) = try openForEditing(latin1)
        XCTAssertTrue(app.windows.firstMatch.staticTexts.containing(NSPredicate(format: "value BEGINSWITH 'Read only'")).firstMatch.waitForExistence(timeout: 3))
        editor.typeText("typed")
        XCTAssertNil(save(), "a read-only file is never written")
        _ = file
    }
}
