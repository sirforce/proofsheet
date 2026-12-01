import AppKit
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
    func openForEditing(_ bytes: Data, name: String = "doc.md", arguments: [String] = []) throws -> (URL, XCUIElement) {
        let file = directory.appending(path: name)
        try bytes.write(to: file)
        app = XCUIApplication()
        app.launchArguments = ["-ProofsheetUITesting"] + arguments + ["-ProofsheetEditCopy", file.path]
        app.launch()
        let window = app.windows.firstMatch
        XCTAssertTrue(window.webViews.firstMatch.waitForExistence(timeout: 10))
        app.typeKey("e", modifierFlags: [.command, .shift])
        let editor = window.textViews["MarkdownEditor"]
        XCTAssertTrue(editor.waitForExistence(timeout: 5))
        editor.click()
        return (file, editor)
    }

    /// Saves again and returns the newly saved bytes (waits for a different saved value).
    @MainActor
    func saveAgain() -> Data? {
        let state = app.descendants(matching: .any).matching(identifier: "ViewerState").firstMatch // any window (panels may be in front)
        let previous = (state.value as? String ?? "").split(separator: " ").first { $0.hasPrefix("saved=") }
        app.typeKey("s", modifierFlags: .command)
        let deadline = Date().addingTimeInterval(5)
        while Date() < deadline {
            let token = (state.value as? String ?? "").split(separator: " ").first { $0.hasPrefix("saved=") }
            if let token, token != previous { return Data(base64Encoded: String(token.dropFirst("saved=".count))) }
            RunLoop.current.run(until: Date().addingTimeInterval(0.1))
        }
        return nil
    }

    /// Saves with ⌘S and returns the bytes the app wrote (nil if nothing was saved).
    @MainActor
    func save() -> Data? {
        app.typeKey("s", modifierFlags: .command)
        let state = app.descendants(matching: .any).matching(identifier: "ViewerState").firstMatch // any window (panels may be in front)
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
    func testFormatCommandsChangeOnlyMarkersAndUndoRestoresTheBytes() throws {
        let original = Data("one two\r\nthree\r\n".utf8)
        let (_, editor) = try openForEditing(original)
        editor.typeKey(.upArrow, modifierFlags: .command)
        editor.typeKey(.rightArrow, modifierFlags: [.command, .shift]) // select "one two"
        app.typeKey("b", modifierFlags: .command)
        XCTAssertEqual(save().map { String(decoding: $0, as: UTF8.self) }, "**one two**\r\nthree\r\n")
        app.typeKey("z", modifierFlags: .command)
        XCTAssertEqual(saveAgain(), original, "undo restores the exact bytes")
    }

    @MainActor
    func testConvertLineEndingsFromTheFormatMenu() throws {
        let (_, _) = try openForEditing(Data("a\nb\rc\r\n".utf8))
        let format = app.menuBars.menuBarItems["Format"]
        format.click()
        format.menuItems["Convert Line Endings"].hover()
        format.menuItems["CRLF (Windows)"].click()
        XCTAssertEqual(save().map { String(decoding: $0, as: UTF8.self) }, "a\r\nb\r\nc\r\n")
    }

    @MainActor
    func testSyntaxColoringNeverChangesTheText() throws {
        let original = Data("# Heading\n\n- [ ] task with `code` and [link](https://example.com)\n> quote **bold**\n```swift\nlet x = 1\n```\n".utf8)
        let (_, editor) = try openForEditing(original)
        RunLoop.current.run(until: Date().addingTimeInterval(1.0)) // coloring applied
        editor.typeKey(.downArrow, modifierFlags: .command) // end of document
        editor.typeText("Z")
        XCTAssertEqual(save(), original + Data("Z".utf8))
    }

    @MainActor
    func testShowInvisiblesNeverChangesTheText() throws {
        let original = Data("a\tb  \r\nc\rd\n".utf8)
        let (_, editor) = try openForEditing(original)
        app.typeKey("i", modifierFlags: [.command, .option]) // View ▸ Show Invisibles
        RunLoop.current.run(until: Date().addingTimeInterval(0.5))
        editor.typeKey(.downArrow, modifierFlags: .command)
        editor.typeText("Z")
        XCTAssertEqual(save(), original + Data("Z".utf8))
        app.typeKey("i", modifierFlags: [.command, .option]) // off again
    }

    @MainActor
    func testDocumentInfoShowsEncodingLineEndingsAndLiveCounts() throws {
        // The screenshots' large window: the panel used to open off the screen's right edge beside it.
        _ = try openForEditing(Data([0xEF, 0xBB, 0xBF]) + Data("one\r\ntwo\r\n".utf8), arguments: ["-ProofsheetWindowSize=1600x1000"])
        // The Info panel becomes the first window, so find the editor across all windows.
        let editor = app.textViews["MarkdownEditor"].firstMatch
        app.typeKey("i", modifierFlags: [.command, .shift]) // File ▸ Show Document Info
        let panel = app.windows.matching(NSPredicate(format: "title BEGINSWITH 'Info'")).firstMatch
        XCTAssertTrue(panel.waitForExistence(timeout: 5))
        // Fully on screen and full width, even beside a large window (it used to open off the right edge).
        if let screen = NSScreen.main?.frame {
            XCTAssertGreaterThanOrEqual(panel.frame.width, 300)
            XCTAssertGreaterThanOrEqual(panel.frame.minX, screen.minX)
            XCTAssertLessThanOrEqual(panel.frame.maxX, screen.maxX)
        }
        XCTAssertTrue(panel.staticTexts["UTF-8 with BOM"].waitForExistence(timeout: 3))
        XCTAssertTrue(panel.staticTexts["CRLF (Windows)"].exists)
        XCTAssertTrue(panel.staticTexts["2"].exists, "two lines")
        editor.click()
        editor.typeKey(.downArrow, modifierFlags: .command)
        editor.typeText("three")
        XCTAssertTrue(panel.staticTexts["3"].waitForExistence(timeout: 3), "line count updates while typing")
    }

    /// Editing and saving a file on another volume (external or network drive). Runs when
    /// PROOFSHEET_EXTERNAL_FILE names a file on a mounted test volume containing
    /// "# On another volume\r\n\r\nText\r\n" (the sandboxed test runner can't create it). The
    /// file is opened the way Finder opens it (LaunchServices), which grants the app write access.
    @MainActor
    func testSavingOnAnExternalVolume() throws {
        guard let path = ProcessInfo.processInfo.environment["PROOFSHEET_EXTERNAL_FILE"] else {
            throw XCTSkip("set PROOFSHEET_EXTERNAL_FILE to a prepared file on a mounted test volume")
        }
        let file = URL(fileURLWithPath: path)
        let original = Data("# On another volume\r\n\r\nText\r\n".utf8)
        app = XCUIApplication()
        app.launchArguments = ["-ProofsheetUITesting"]
        app.launch()
        app.open(file)
        let window = app.windows[file.lastPathComponent]
        XCTAssertTrue(window.waitForExistence(timeout: 10))
        app.typeKey("e", modifierFlags: [.command, .shift])
        let editor = window.textViews["MarkdownEditor"]
        XCTAssertTrue(editor.waitForExistence(timeout: 5))
        editor.click()
        editor.typeKey(.downArrow, modifierFlags: .command)
        editor.typeText("More")
        XCTAssertEqual(save(), original + Data("More".utf8), "saved on the external volume")
        XCTAssertFalse(window.sheets.firstMatch.exists, "no error sheet")
    }

    /// Linked scrolling: moving through the source moves the preview to the same place.
    @MainActor
    func testPreviewFollowsTheEditor() throws {
        let long = try Data(contentsOf: URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
            .appending(path: "Fixtures/viewer/long.md"))
        let (_, editor) = try openForEditing(long, name: "long.md")
        let state = app.windows.firstMatch.descendants(matching: .any).matching(identifier: "ViewerState").firstMatch
        func section() -> String {
            ((state.value as? String ?? "").split(separator: " ").first { $0.hasPrefix("section=") }).map { String($0.dropFirst(8)) } ?? ""
        }
        func waitForSection(_ predicate: (String) -> Bool) -> Bool {
            let deadline = Date().addingTimeInterval(5)
            while Date() < deadline {
                if predicate(section()) { return true }
                RunLoop.current.run(until: Date().addingTimeInterval(0.1))
            }
            return false
        }
        editor.typeKey(.downArrow, modifierFlags: .command) // end of the source
        // The panes' top lines are linked, so the preview shows the section at the editor's top.
        XCTAssertTrue(waitForSection { (Int($0.split(separator: "-").last ?? "") ?? 0) >= 20 }, "preview near the end: \(section())")
        editor.typeKey(.upArrow, modifierFlags: .command) // back to the top
        XCTAssertTrue(waitForSection { $0 == "-" || $0.hasSuffix("long-document") }, "preview at the top: \(section())")
    }

    @MainActor
    func testEitherPaneCanBeHidden() throws {
        let (_, editor) = try openForEditing(Data("# Panes\n\ntext\n".utf8))
        let preview = app.windows.firstMatch.webViews.firstMatch
        XCTAssertTrue(preview.isHittable)
        app.typeKey("2", modifierFlags: [.command, .control]) // Hide Preview
        XCTAssertTrue(waitUntil { !preview.exists || !preview.isHittable })
        XCTAssertTrue(editor.isHittable)
        app.typeKey("2", modifierFlags: [.command, .control]) // Show Preview
        XCTAssertTrue(waitUntil { preview.exists && preview.isHittable })
        app.typeKey("1", modifierFlags: [.command, .control]) // Hide Editor
        XCTAssertTrue(waitUntil { !editor.exists || !editor.isHittable })
        XCTAssertTrue(preview.isHittable, "the preview stays")
        app.typeKey("1", modifierFlags: [.command, .control]) // Show Editor
        XCTAssertTrue(waitUntil { editor.exists && editor.isHittable })
    }

    @MainActor
    func waitUntil(_ condition: () -> Bool) -> Bool {
        let deadline = Date().addingTimeInterval(3)
        while Date() < deadline {
            if condition() { return true }
            RunLoop.current.run(until: Date().addingTimeInterval(0.1))
        }
        return false
    }

    /// Paste as Markdown: copied web content becomes Markdown at the cursor (replaces the clipboard).
    @MainActor
    func testPasteAsMarkdownConvertsCopiedHTML() throws {
        let (_, editor) = try openForEditing(Data("Start\n".utf8))
        let pasteboard = NSPasteboard.general
        pasteboard.clearContents()
        pasteboard.setString("<h2>Title</h2><p>Some <b>bold</b> and <a href=\"https://example.com\">a link</a>.</p><ul><li>one</li><li>two</li></ul>", forType: .html)
        pasteboard.setString("Title Some bold and a link. one two", forType: .string)
        editor.typeKey(.downArrow, modifierFlags: .command)
        app.typeKey("v", modifierFlags: [.command, .control]) // Edit ▸ Paste as Markdown
        XCTAssertEqual(save().map { String(decoding: $0, as: UTF8.self) },
                       "Start\n## Title\n\nSome **bold** and [a link](https://example.com).\n\n- one\n- two")
        pasteboard.clearContents()
    }

    // MARK: Paste images and files (spec §19.3)

    /// A small PNG made in the test.
    func pngData() -> Data {
        let rep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: 4, pixelsHigh: 4, bitsPerSample: 8, samplesPerPixel: 4,
                                   hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)!
        return rep.representation(using: .png, properties: [:])!
    }

    @MainActor
    func viewerState(_ key: String, _ predicate: (String) -> Bool, timeout: TimeInterval = 8) -> String {
        let state = app.descendants(matching: .any).matching(identifier: "ViewerState").firstMatch
        let deadline = Date().addingTimeInterval(timeout)
        var value = ""
        while Date() < deadline {
            value = (state.value as? String ?? "").split(separator: " ").first { $0.hasPrefix(key + "=") }.map { String($0.dropFirst(key.count + 1)) } ?? ""
            if predicate(value) { return value }
            RunLoop.current.run(until: Date().addingTimeInterval(0.1))
        }
        return value
    }

    /// A pasted screenshot becomes images/image-…png next to the document (the exact PNG bytes)
    /// and a Markdown image at the cursor; Undo removes the text.
    @MainActor
    func testPastingAnImageSavesItNextToTheDocument() throws {
        let original = "# Doc\n\n"
        let (_, editor) = try openForEditing(Data(original.utf8))
        let png = pngData()
        let pasteboard = NSPasteboard.general
        pasteboard.clearContents()
        pasteboard.setData(png, forType: .png)
        editor.typeKey(.downArrow, modifierFlags: .command)
        app.typeKey("v", modifierFlags: .command)
        let inserted = viewerState("insert") { $0 != "-" && !$0.isEmpty }
        XCTAssertTrue(inserted.range(of: #"^images/image-\d{8}-\d{6}\.png:\#(png.count)$"#, options: .regularExpression) != nil, inserted)
        let text = editor.value as? String ?? ""
        XCTAssertTrue(text.range(of: #"^# Doc\n\n!\[image \d{8} \d{6}\]\(images/image-\d{8}-\d{6}\.png\)$"#, options: .regularExpression) != nil, text)
        app.typeKey("z", modifierFlags: .command)
        XCTAssertEqual(editor.value as? String, original, "Undo removes the inserted text")
        pasteboard.clearContents()
    }

    /// A file copied in Finder (outside the document's folder) is copied in with a safe name;
    /// pasting it again reuses the identical file instead of making a second one.
    @MainActor
    func testPastingAFileCopiesItInAndReusesIdenticalCopies() throws {
        let (_, editor) = try openForEditing(Data("# Doc\n".utf8))
        let source = directory.appending(path: "My Diagram.png")
        try pngData().write(to: source)
        let pasteboard = NSPasteboard.general
        pasteboard.clearContents()
        pasteboard.writeObjects([source as NSURL])
        editor.typeKey(.downArrow, modifierFlags: .command)
        app.typeKey("v", modifierFlags: .command)
        XCTAssertEqual(viewerState("insert") { $0.hasPrefix("images/") }, "images/My-Diagram.png:\(pngData().count)")
        app.typeKey(.return, modifierFlags: [])
        app.typeKey("v", modifierFlags: .command)
        RunLoop.current.run(until: Date().addingTimeInterval(1))
        XCTAssertEqual(editor.value as? String, "# Doc\n![My Diagram](images/My-Diagram.png)\n![My Diagram](images/My-Diagram.png)")
        pasteboard.clearContents()
    }

    // MARK: Saving model (spec §20.1)

    /// Autosave off (the default): closing the editor with changes asks Save / Don't Save /
    /// Cancel; without changes it just closes.
    @MainActor
    func testClosingTheEditorAsksAboutUnsavedChanges() throws {
        let original = "# Doc\n"
        let (_, editor) = try openForEditing(Data(original.utf8))
        app.typeKey("e", modifierFlags: [.command, .shift])            // no changes: closes at once
        XCTAssertFalse(app.sheets.firstMatch.waitForExistence(timeout: 1.5))
        XCTAssertFalse(editor.exists)
        app.typeKey("e", modifierFlags: [.command, .shift])
        XCTAssertTrue(editor.waitForExistence(timeout: 5))
        editor.click()
        editor.typeKey(.downArrow, modifierFlags: .command)
        editor.typeText("X")
        app.typeKey("e", modifierFlags: [.command, .shift])
        let sheet = app.sheets.firstMatch
        XCTAssertTrue(sheet.waitForExistence(timeout: 5), "Save / Don't Save / Cancel")
        sheet.buttons["Cancel"].click()
        XCTAssertTrue(editor.exists, "Cancel keeps editing")
        XCTAssertEqual(editor.value as? String, original + "X")
        app.typeKey("e", modifierFlags: [.command, .shift])
        XCTAssertTrue(sheet.waitForExistence(timeout: 5))
        sheet.buttons["Don't Save"].click()
        let gone = NSPredicate(format: "exists == false")
        expectation(for: gone, evaluatedWith: editor)
        waitForExpectations(timeout: 5)
        XCTAssertEqual(viewerState("saved") { _ in true }, "-", "nothing was written")
        app.typeKey("e", modifierFlags: [.command, .shift])
        XCTAssertTrue(editor.waitForExistence(timeout: 5))
        XCTAssertEqual(editor.value as? String, original, "Don't Save went back to the file")
        editor.click()
        editor.typeKey(.downArrow, modifierFlags: .command)
        editor.typeText("Y")
        app.typeKey("e", modifierFlags: [.command, .shift])
        XCTAssertTrue(sheet.waitForExistence(timeout: 5))
        sheet.buttons["Save"].click()
        XCTAssertEqual(Data(base64Encoded: viewerState("saved") { $0 != "-" }), Data((original + "Y").utf8))
    }

    /// The header's Autosave switch saves while typing and says so.
    @MainActor
    func testAutosaveSwitchSavesWhileTyping() throws {
        let (_, editor) = try openForEditing(Data("# Doc\n".utf8))
        let toggle = app.descendants(matching: .any)["AutosaveSwitch"].firstMatch
        XCTAssertTrue(toggle.waitForExistence(timeout: 5))
        toggle.click()
        editor.click()
        editor.typeKey(.downArrow, modifierFlags: .command)
        editor.typeText("Z")
        XCTAssertEqual(Data(base64Encoded: viewerState("saved", { $0 != "-" }, timeout: 6)), Data("# Doc\nZ".utf8), "saved without ⌘S")
        let status = app.descendants(matching: .any)["SaveStatus"].firstMatch
        XCTAssertTrue((status.value as? String ?? "").contains("Autosaved"), "\(status.value as? String ?? "")")
    }

    /// Unsaved changes survive the app being killed, without touching the file; reopening offers
    /// Restore.
    @MainActor
    func testUnsavedChangesAreRecoveredAfterACrash() throws {
        let file = directory.appending(path: "recover.md")
        try Data("# Doc\n".utf8).write(to: file)
        app = XCUIApplication()
        app.launchArguments = ["-ProofsheetUITesting", "-ProofsheetEditCopy", file.path, "-ProofsheetStableCopy", "-ProofsheetFreshCopy"]
        app.launch()
        XCTAssertTrue(app.windows.firstMatch.webViews.firstMatch.waitForExistence(timeout: 10))
        app.typeKey("e", modifierFlags: [.command, .shift])
        let editor = app.textViews["MarkdownEditor"].firstMatch
        XCTAssertTrue(editor.waitForExistence(timeout: 5))
        editor.click()
        editor.typeKey(.downArrow, modifierFlags: .command)
        editor.typeText("Recovered")
        RunLoop.current.run(until: Date().addingTimeInterval(7)) // the recovery copy is kept after 5 s
        app.terminate()

        app = XCUIApplication()
        app.launchArguments = ["-ProofsheetUITesting", "-ProofsheetEditCopy", file.path, "-ProofsheetStableCopy"]
        app.launch()
        let restore = app.buttons["RestoreRecovered"]
        XCTAssertTrue(restore.waitForExistence(timeout: 10), "the recovered bar appears")
        XCTAssertEqual(viewerState("saved") { _ in true }, "-", "the file wasn't written")
        restore.click()
        let restored = app.textViews["MarkdownEditor"].firstMatch
        XCTAssertTrue(restored.waitForExistence(timeout: 5))
        XCTAssertEqual(restored.value as? String, "# Doc\nRecovered")
    }

    // MARK: Cursor marker (spec §20.2)

    /// The preview marks the block holding the editor's cursor and follows it.
    @MainActor
    func testPreviewMarksTheCursorsBlock() throws {
        let (_, editor) = try openForEditing(Data("# Title\n\n- one\n- two\n\nEnd\n".utf8))
        editor.typeKey(.upArrow, modifierFlags: .command)
        XCTAssertEqual(viewerState("marker") { $0 == "1" }, "1")
        editor.typeKey(.downArrow, modifierFlags: [])
        editor.typeKey(.downArrow, modifierFlags: [])
        editor.typeKey(.downArrow, modifierFlags: [])                  // on "- two"
        XCTAssertEqual(viewerState("marker") { $0 == "4" }, "4", "the list item, not the whole list")
        editor.typeKey(.downArrow, modifierFlags: .command)
        XCTAssertEqual(viewerState("marker") { $0 == "6" }, "6")
        app.menuBars.menuBarItems["View"].click()
        app.menuBars.menuItems["Show Cursor in Preview"].click()
        XCTAssertEqual(viewerState("marker") { $0 == "-" }, "-", "turned off")
    }

    // MARK: Sections (spec §19.5)

    /// ⌃⌘↑ moves the section under the cursor above its sibling; the file still ends without
    /// a newline; one Undo restores the bytes.
    @MainActor
    func testMoveSectionUpIsOneUndoAndKeepsTheFinalNewlineState() throws {
        let original = "# A\na\n\n# B\nb"
        let (_, editor) = try openForEditing(Data(original.utf8))
        editor.typeKey(.downArrow, modifierFlags: .command) // in section B
        app.typeKey(.upArrow, modifierFlags: [.command, .control])
        XCTAssertEqual(editor.value as? String, "# B\nb\n\n# A\na")
        app.typeKey("z", modifierFlags: .command)
        XCTAssertEqual(editor.value as? String, original)
        editor.typeKey(.downArrow, modifierFlags: .command)          // in B, the last section
        app.typeKey(.downArrow, modifierFlags: [.command, .control]) // nothing below it: no change
        XCTAssertEqual(editor.value as? String, original)
    }

    /// Folding is display only: the text and saving are untouched; typing elsewhere keeps the
    /// fold; selecting text inside it opens it.
    @MainActor
    func testFoldingIsDisplayOnly() throws {
        let original = "# A\nalpha\n\n# B\nbeta\n"
        let (_, editor) = try openForEditing(Data(original.utf8))
        editor.typeKey(.upArrow, modifierFlags: .command)
        editor.typeKey(.downArrow, modifierFlags: [])                  // in section A
        app.typeKey(.leftArrow, modifierFlags: [.command, .option])    // Fold Section
        XCTAssertEqual(viewerState("folds") { $0 == "1" }, "1")
        XCTAssertEqual(editor.value as? String, original, "folding changes no text")
        editor.typeKey(.downArrow, modifierFlags: .command)
        editor.typeText("x")
        XCTAssertEqual(viewerState("folds") { $0 == "1" }, "1", "an edit elsewhere keeps the fold")
        XCTAssertEqual(save().map { String(decoding: $0, as: UTF8.self) }, original + "x", "the folded text is saved as it is")
        app.typeKey("a", modifierFlags: .command)                      // a selection inside the fold opens it
        XCTAssertEqual(viewerState("folds") { $0 == "0" }, "0")
        editor.typeKey(.upArrow, modifierFlags: .command)
        app.typeKey(.leftArrow, modifierFlags: [.command, .option])
        XCTAssertEqual(viewerState("folds") { $0 == "1" }, "1")
        app.typeKey(.rightArrow, modifierFlags: [.command, .option])   // Unfold Section
        XCTAssertEqual(viewerState("folds") { $0 == "0" }, "0")
    }

    // MARK: Properties (spec §19.6)

    /// Editing a property changes only its value (quoted only because it needs it), one Undo;
    /// a new property goes at the end of the front matter.
    @MainActor
    func testPropertiesEditOnlyTheValue() throws {
        let original = "---\ntitle: Old # keep\ntags: [a, b]\n---\n# X\n"
        let (_, editor) = try openForEditing(Data(original.utf8))
        app.typeKey("p", modifierFlags: [.command, .option])
        let title = app.textFields["Property-title"]
        XCTAssertTrue(title.waitForExistence(timeout: 5))
        title.click()
        title.typeKey("a", modifierFlags: .command)
        title.typeText("New: x\t")
        XCTAssertEqual(editor.value as? String, "---\ntitle: \"New: x\" # keep\ntags: [a, b]\n---\n# X\n")
        editor.click()
        app.typeKey("z", modifierFlags: .command)
        XCTAssertEqual(editor.value as? String, original, "one Undo")
        let key = app.textFields["NewPropertyKey"]
        XCTAssertTrue(key.waitForExistence(timeout: 5))
        key.click()
        key.typeText("lang")
        let value = app.textFields["NewPropertyValue"]
        value.click()
        value.typeText("en\r")
        XCTAssertEqual(editor.value as? String, "---\ntitle: Old # keep\ntags: [a, b]\nlang: en\n---\n# X\n")
    }

    // MARK: Word count (spec §19.7)

    @MainActor
    func testWordCountCountsProseAndTheSelection() throws {
        let (_, editor) = try openForEditing(Data("# Hello world\n\nOne two three.\n\n```\nlet x = 1\n```\n".utf8))
        app.menuBars.menuBarItems["View"].click()
        app.menuBars.menuItems["Show Word Count"].click()
        let badge = app.descendants(matching: .any)["WordCount"].firstMatch
        let deadline = Date().addingTimeInterval(8)
        while Date() < deadline, !((badge.value as? String ?? "").contains("words")) { RunLoop.current.run(until: Date().addingTimeInterval(0.1)) }
        XCTAssertEqual(badge.value as? String, "5 words · 1 min read · + 1 line of code")
        editor.typeKey(.upArrow, modifierFlags: .command)
        editor.typeKey(.rightArrow, modifierFlags: [.command, .shift]) // select the first line
        let selected = Date().addingTimeInterval(8)
        while Date() < selected, !((badge.value as? String ?? "").hasPrefix("Selection")) { RunLoop.current.run(until: Date().addingTimeInterval(0.1)) }
        XCTAssertEqual(badge.value as? String, "Selection: 2 words · 1 min read")
    }

    // MARK: Tables (spec §19.4)

    /// Tab moves between cells (and adds a row after the last one); Align Columns pads the
    /// table so the pipes line up, as one Undo.
    @MainActor
    func testTableTabAddsRowsAndAlignColumnsIsOneUndo() throws {
        let (_, editor) = try openForEditing(Data("| A | B |\n| - | - |\n| 1 | 2 |\n".utf8))
        editor.typeKey(.upArrow, modifierFlags: .command) // in the header row
        editor.typeKey(.tab, modifierFlags: [])           // selects "B"
        editor.typeText("Z")
        editor.typeKey(.tab, modifierFlags: [])           // "1"
        editor.typeKey(.tab, modifierFlags: [])           // "2"
        editor.typeKey(.tab, modifierFlags: [])           // past the last cell: a new row
        editor.typeText("n")
        let typed = "| A | Z |\n| - | - |\n| 1 | 2 |\n| n    |     |\n"
        XCTAssertEqual(editor.value as? String, typed)
        app.menuBars.menuBarItems["Format"].click()
        app.menuBars.menuItems["Table"].hover()
        app.menuBars.menuItems["Align Columns"].click()
        XCTAssertEqual(editor.value as? String, "| A   | Z   |\n| --- | --- |\n| 1   | 2   |\n| n   |     |\n")
        app.typeKey("z", modifierFlags: .command)
        XCTAssertEqual(editor.value as? String, typed, "one Undo")
        XCTAssertEqual(save().map { String(decoding: $0, as: UTF8.self) }, typed)
    }

    /// Regular-expression Replace All with a $1 template is one undoable edit (find bar, spec §20.3).
    @MainActor
    func testRegexReplaceAllIsOneUndo() throws {
        let original = "a1 b22 c333\n"
        let (_, editor) = try openForEditing(Data(original.utf8))
        app.typeKey("f", modifierFlags: [.command, .option, .shift]) // Find and Replace with Regular Expressions
        let find = app.searchFields["FindBarField"].firstMatch
        XCTAssertTrue(find.waitForExistence(timeout: 5))
        find.typeText("(\\d+)")
        let count = app.staticTexts["FindBarCount"].firstMatch
        let deadline = Date().addingTimeInterval(5)
        while Date() < deadline, !((count.value as? String ?? "").hasSuffix("of 3")) { RunLoop.current.run(until: Date().addingTimeInterval(0.1)) }
        XCTAssertTrue((count.value as? String ?? "").hasSuffix("of 3"), "\(count.value as? String ?? "")")
        let replace = app.textFields["FindBarReplaceField"].firstMatch
        replace.click()
        replace.typeText("<$1>")
        app.buttons["FindBarReplaceAll"].firstMatch.click()
        XCTAssertEqual(editor.value as? String, "a<1> b<22> c<333>\n")
        XCTAssertEqual(save().map { String(decoding: $0, as: UTF8.self) }, "a<1> b<22> c<333>\n")
        editor.click()
        app.typeKey("z", modifierFlags: .command)
        XCTAssertEqual(saveAgain().map { String(decoding: $0, as: UTF8.self) }, original, "one undo restores everything")
    }

    /// Copy as Rich Text from the editor (spec §19.11): the rendered selection in four flavors,
    /// diagrams and math as images.
    @MainActor
    func testCopyAsRichTextFromTheEditor() throws {
        let text = "# Copy\n\nSome **bold** and $x^2$.\n\n```mermaid\nflowchart LR\n  A --> B\n```\n"
        let (_, editor) = try openForEditing(Data(text.utf8))
        editor.typeKey("a", modifierFlags: .command)
        app.typeKey("c", modifierFlags: [.command, .option])
        XCTAssertEqual(viewerState("export", { $0.hasPrefix("copy:") }, timeout: 15), "copy:html+rtf+utf8-plain-text+markdown:images=2")
    }

    /// Back returns to where you were typing before Go to Line (spec §20.5).
    @MainActor
    func testBackReturnsToTheEditPosition() throws {
        let text = (1...120).map { "Line \($0) of the document." }.joined(separator: "\n") + "\n"
        let (_, editor) = try openForEditing(Data(text.utf8))
        editor.typeKey(.upArrow, modifierFlags: .command)
        for _ in 0..<4 { editor.typeKey(.downArrow, modifierFlags: []) }
        XCTAssertEqual(viewerState("cursor", { $0 == "5" }), "5")
        app.typeKey("l", modifierFlags: .command)
        let field = app.textFields["GoToLineField"]
        XCTAssertTrue(field.waitForExistence(timeout: 5))
        field.typeText("100\r")
        XCTAssertEqual(viewerState("cursor", { $0 == "100" }), "100")
        XCTAssertEqual(viewerState("history", { $0 == "1/0" }), "1/0")
        app.typeKey("[", modifierFlags: .command)
        XCTAssertEqual(viewerState("cursor", { $0 == "5" }), "5", "back to where the cursor was")
        app.typeKey("]", modifierFlags: .command)
        XCTAssertEqual(viewerState("cursor", { $0 == "100" }), "100")
    }

    /// The find bar in the editor: count, next and previous, Match Case, Replace, invalid patterns.
    @MainActor
    func testFindBarInTheEditor() throws {
        let (_, editor) = try openForEditing(Data("Two two TWO\nend two\n".utf8))
        app.typeKey("f", modifierFlags: .command)
        let find = app.searchFields["FindBarField"].firstMatch
        XCTAssertTrue(find.waitForExistence(timeout: 5))
        find.typeText("two")
        let count = app.staticTexts["FindBarCount"].firstMatch
        func waitCount(_ expected: String) -> String {
            let deadline = Date().addingTimeInterval(5)
            while Date() < deadline, count.value as? String != expected { RunLoop.current.run(until: Date().addingTimeInterval(0.1)) }
            return count.value as? String ?? ""
        }
        XCTAssertEqual(waitCount("1 of 4"), "1 of 4")
        app.typeKey("g", modifierFlags: .command)
        XCTAssertEqual(waitCount("2 of 4"), "2 of 4", "⌘G with the field focused")
        app.typeKey("g", modifierFlags: [.command, .shift])
        XCTAssertEqual(waitCount("1 of 4"), "1 of 4")
        app.descendants(matching: .any)["FindBarMatchCase"].firstMatch.click() // an on/off button: a toggle
        XCTAssertEqual(waitCount("1 of 2"), "1 of 2", "Match Case")
        app.descendants(matching: .any)["FindBarRegex"].firstMatch.click()
        find.typeKey("a", modifierFlags: .command)
        find.typeText("(")
        XCTAssertEqual(waitCount("Invalid pattern"), "Invalid pattern")
        find.typeKey("a", modifierFlags: .command)
        find.typeText("end")
        XCTAssertEqual(waitCount("1 of 1"), "1 of 1")
        app.descendants(matching: .any)["FindBarDisclosure"].firstMatch.click() // a disclosure triangle
        let replace = app.textFields["FindBarReplaceField"].firstMatch
        XCTAssertTrue(replace.waitForExistence(timeout: 2))
        replace.typeText("END")
        app.buttons["FindBarReplace"].firstMatch.click()
        XCTAssertEqual(editor.value as? String, "Two two TWO\nEND two\n")
    }

    /// Click to type (owner request): clicking text in the preview puts the cursor there.
    @MainActor
    func testClickingThePreviewPlacesTheCursor() throws {
        let original = "# Click\n\nFirst paragraph stays.\n\nTarget paragraph alpha beta gamma.\n\nLast paragraph stays.\n"
        _ = try openForEditing(Data(original.utf8))
        let preview = app.windows.firstMatch.webViews.firstMatch
        let target = preview.staticTexts["Target paragraph alpha beta gamma."]
        XCTAssertTrue(target.waitForExistence(timeout: 5))
        target.click()
        RunLoop.current.run(until: Date().addingTimeInterval(0.5))
        app.typeText("X")
        let saved = try XCTUnwrap(save().map { String(decoding: $0, as: UTF8.self) })
        let lines = saved.components(separatedBy: "\n")
        XCTAssertEqual(saved.count, original.count + 1, "one character added")
        XCTAssertTrue(lines[4].contains("X") && lines[4].replacingOccurrences(of: "X", with: "") == "Target paragraph alpha beta gamma.",
                      "typed into the clicked paragraph: \(lines[4])")
        XCTAssertEqual(lines[2], "First paragraph stays.")
        XCTAssertEqual(lines[6], "Last paragraph stays.")
    }

    // MARK: Phase 12 editing (spec §21.6, §21.7)

    /// Clicking a task box in the preview changes one character in the source; Undo puts it back.
    @MainActor
    func testClickingATaskBoxTogglesItInTheSource() throws {
        let original = "# Tasks\n\n- [ ] first\n- [X] second\n"
        _ = try openForEditing(Data(original.utf8))
        let boxes = app.windows.firstMatch.webViews.firstMatch.checkBoxes
        XCTAssertTrue(boxes.firstMatch.waitForExistence(timeout: 5))
        boxes.element(boundBy: 0).click()
        XCTAssertEqual(save().map { String(decoding: $0, as: UTF8.self) }, "# Tasks\n\n- [x] first\n- [X] second\n")
        RunLoop.current.run(until: Date().addingTimeInterval(0.5)) // the preview refreshes
        app.windows.firstMatch.webViews.firstMatch.checkBoxes.element(boundBy: 1).click()
        XCTAssertEqual(saveAgain().map { String(decoding: $0, as: UTF8.self) }, "# Tasks\n\n- [x] first\n- [ ] second\n")
        app.typeKey("z", modifierFlags: .command)
        XCTAssertEqual(saveAgain().map { String(decoding: $0, as: UTF8.self) }, "# Tasks\n\n- [x] first\n- [X] second\n", "one Undo per toggle")
    }

    /// `:` and two letters offer emoji; choosing one inserts the shortcode.
    @MainActor
    func testEmojiAutocompleteInsertsTheShortcode() throws {
        let (_, editor) = try openForEditing(Data("Start\n".utf8))
        editor.typeKey(.downArrow, modifierFlags: .command)
        editor.typeText("Nice :tad")
        RunLoop.current.run(until: Date().addingTimeInterval(1)) // the completion list opens
        XCTAssertEqual(editor.value as? String, "Start\nNice :tad", "nothing is inserted until one is chosen")
        editor.typeKey(.downArrow, modifierFlags: [])
        editor.typeKey(.return, modifierFlags: [])
        XCTAssertEqual(save().map { String(decoding: $0, as: UTF8.self) }, "Start\nNice :tada:")
    }

    /// Spreadsheet cells (TSV on the pasteboard) paste as a table, one Undo; ⌥⇧⌘V keeps the text.
    @MainActor
    func testPastingSpreadsheetCellsMakesATable() throws {
        let (_, editor) = try openForEditing(Data("Intro\n\n".utf8))
        let pasteboard = NSPasteboard.general
        pasteboard.clearContents()
        let tsv = "Fruit\tQty\nApple\t3\n"
        pasteboard.setString(tsv, forType: NSPasteboard.PasteboardType("public.utf8-tab-separated-values-text"))
        pasteboard.setString(tsv, forType: .string)
        defer { pasteboard.clearContents() }
        editor.typeKey(.downArrow, modifierFlags: .command)
        app.typeKey("v", modifierFlags: .command)
        XCTAssertEqual(save().map { String(decoding: $0, as: UTF8.self) }, "Intro\n\n| Fruit | Qty |\n| ----- | --- |\n| Apple | 3   |\n")
        app.typeKey("z", modifierFlags: .command)
        app.menuBars.menuBarItems["Edit"].click()
        app.menuBars.menuItems["Paste and Match Style"].click() // the text as it is
        XCTAssertEqual(saveAgain().map { String(decoding: $0, as: UTF8.self) }, "Intro\n\n" + tsv)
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
