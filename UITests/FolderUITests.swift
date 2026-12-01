import AppKit
import XCTest

/// Folder windows in the real app (spec §19.1, §19.18).
final class FolderUITests: XCTestCase {
    var app: XCUIApplication!

    /// The fixture folder in the repository (this file is UITests/FolderUITests.swift).
    var fixture: URL {
        URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
            .appending(path: "Fixtures/folder", directoryHint: .isDirectory)
    }

    override func setUpWithError() throws {
        continueAfterFailure = false
    }

    @MainActor
    override func tearDown() async throws {
        app?.terminate()
    }

    @MainActor
    func launch(_ argument: String) -> XCUIElement {
        app = XCUIApplication()
        app.launchArguments = ["-ProofsheetUITesting", argument, fixture.path]
        app.launch()
        let window = app.windows.firstMatch
        XCTAssertTrue(window.waitForExistence(timeout: 10))
        return window
    }

    @MainActor
    var files: XCUIElement { app.outlines["FilesSidebar"] }

    /// A row of the Files sidebar by its name.
    @MainActor
    func row(_ name: String) -> XCUIElement {
        files.descendants(matching: .any).matching(NSPredicate(format: "label == %@ OR value == %@", name, name)).firstMatch
    }

    @MainActor
    func waitForTitle(containing text: String, timeout: TimeInterval = 10) -> Bool {
        let deadline = Date().addingTimeInterval(timeout)
        // Any window but the Issues panel (which can be in front and has the folder's name).
        let matching = app.windows.matching(NSPredicate(format: "title CONTAINS %@ AND NOT (title BEGINSWITH %@)", text, "Issues"))
        while Date() < deadline {
            if matching.count > 0 { return true }
            RunLoop.current.run(until: Date().addingTimeInterval(0.1))
        }
        return false
    }

    @MainActor
    func testFolderWindowListsMarkdownFilesAndOpensTheReadme() throws {
        _ = launch("-ProofsheetOpenFolder")
        XCTAssertTrue(files.waitForExistence(timeout: 10))
        XCTAssertTrue(row("README.md").waitForExistence(timeout: 5))
        XCTAssertTrue(row("notes.md").exists)
        XCTAssertTrue(row("docs").exists, "folders that contain Markdown are listed")
        XCTAssertFalse(row("drafts").exists, ".gitignore is honored")
        XCTAssertFalse(row("node_modules").exists, "dependency folders are skipped")
        XCTAssertFalse(row("readme.txt").exists, "only Markdown files are listed")
        XCTAssertTrue(waitForTitle(containing: "README"), "the README opens first")
        XCTAssertTrue(app.windows.firstMatch.webViews.firstMatch.waitForExistence(timeout: 10))
    }

    @MainActor
    func testSelectingFilesShowsThemInTheSameWindow() throws {
        _ = launch("-ProofsheetOpenFolder")
        XCTAssertTrue(row("notes.md").waitForExistence(timeout: 10))
        row("notes.md").click()
        XCTAssertTrue(waitForTitle(containing: "notes"))
        // Folders expand; a nested file opens.
        row("docs").doubleClick()
        XCTAssertTrue(row("guide.md").waitForExistence(timeout: 5))
        row("guide.md").click()
        XCTAssertTrue(waitForTitle(containing: "guide"))
        XCTAssertEqual(app.windows.count, 1, "files open in the folder window, not new windows")
    }

    @MainActor
    func testLinksToFilesInTheFolderOpenInTheSameWindow() throws {
        let window = launch("-ProofsheetOpenFolder")
        XCTAssertTrue(waitForTitle(containing: "README"))
        let link = window.webViews.firstMatch.links["Notes"]
        XCTAssertTrue(link.waitForExistence(timeout: 10))
        link.click()
        XCTAssertTrue(waitForTitle(containing: "notes"))
        XCTAssertEqual(app.windows.count, 1)
    }

    @MainActor
    func testShowIgnoredFilesRevealsThem() throws {
        _ = launch("-ProofsheetOpenFolder")
        XCTAssertTrue(row("README.md").waitForExistence(timeout: 10))
        XCTAssertFalse(row("drafts").exists)
        app.menuBars.menuBarItems["View"].click()
        app.menuBars.menuItems["Show Ignored Files"].click()
        XCTAssertTrue(row("drafts").waitForExistence(timeout: 5))
        XCTAssertTrue(row("node_modules").exists)
    }

    /// Unsaved changes in one file stay when another is selected (spec §19.1), and saving
    /// writes exactly what was typed.
    @MainActor
    func testEditsSurviveSwitchingFiles() throws {
        let window = launch("-ProofsheetEditFolderCopy")
        XCTAssertTrue(row("notes.md").waitForExistence(timeout: 10))
        row("notes.md").click()
        XCTAssertTrue(waitForTitle(containing: "notes"))
        app.typeKey("e", modifierFlags: [.command, .shift])
        let editor = window.textViews["MarkdownEditor"]
        XCTAssertTrue(editor.waitForExistence(timeout: 5))
        editor.click()
        editor.typeKey(.upArrow, modifierFlags: .command)
        editor.typeText("X")

        row("README.md").click()
        XCTAssertTrue(waitForTitle(containing: "README"))
        XCTAssertFalse(window.textViews["MarkdownEditor"].exists, "the README isn't in Edit mode")

        row("notes.md").click()
        XCTAssertTrue(waitForTitle(containing: "notes"))
        let back = window.textViews["MarkdownEditor"]
        XCTAssertTrue(back.waitForExistence(timeout: 5), "notes.md is still in Edit mode")
        XCTAssertTrue((back.value as? String ?? "").hasPrefix("X# Notes"), "the typed text is still there")

        back.click()
        app.typeKey("s", modifierFlags: .command)
        let state = window.descendants(matching: .any).matching(identifier: "ViewerState").firstMatch
        let deadline = Date().addingTimeInterval(5)
        var saved: Data?
        while Date() < deadline, saved == nil {
            if let token = (state.value as? String ?? "").split(separator: " ").first(where: { $0.hasPrefix("saved=") }), token != "saved=-" {
                saved = Data(base64Encoded: String(token.dropFirst("saved=".count)))
            }
            RunLoop.current.run(until: Date().addingTimeInterval(0.1))
        }
        // Fixtures/folder/notes.md, with the one typed character.
        XCTAssertEqual(saved, Data("X# Notes\n\nPlain notes at the top of the folder.\n".utf8))
    }

    // MARK: Find and Replace in Folder (spec §19.1.2)

    @MainActor
    func folderState(_ key: String, _ condition: (String) -> Bool, timeout: TimeInterval = 10) -> String {
        let state = app.descendants(matching: .any).matching(identifier: "FolderState").firstMatch
        let deadline = Date().addingTimeInterval(timeout)
        var last = ""
        while Date() < deadline {
            let tokens = (state.value as? String ?? "").split(separator: " ")
            last = tokens.first(where: { $0.hasPrefix(key + "=") }).map { String($0.dropFirst(key.count + 1)) } ?? ""
            if condition(last) { return last }
            RunLoop.current.run(until: Date().addingTimeInterval(0.1))
        }
        return last
    }

    @MainActor
    func testFindInFolderSearchesWhatTheReaderSeesAndOpensTheMatch() throws {
        _ = launch("-ProofsheetOpenFolder")
        XCTAssertTrue(waitForTitle(containing: "README"))
        app.typeKey("f", modifierFlags: [.command, .shift])
        let field = app.searchFields["FolderSearchField"]
        XCTAssertTrue(field.waitForExistence(timeout: 5))
        XCTAssertTrue(files.exists, "Search is its own pane: Files stays in view")
        field.typeText("endpoints")
        // Rendered text: the heading counts; the README's link URL (#endpoints) doesn't.
        XCTAssertEqual(folderState("files", { $0 != "-" }), "docs/api/index.md")
        XCTAssertEqual(folderState("results", { $0 == "1" }), "1")

        app.radioButtons["Source"].click() // a segmented control's segments are radio buttons
        XCTAssertEqual(folderState("results", { $0 == "2" }), "2", "the source includes the link URL")
        XCTAssertEqual(folderState("files", { $0.contains("README.md") }), "docs/api/index.md,README.md", "results follow the sidebar's order")

        let match = app.outlines["FolderSearchResults"].descendants(matching: .any)
            .matching(NSPredicate(format: "label BEGINSWITH %@", "docs/api/index.md, line 3:")).firstMatch
        XCTAssertTrue(match.waitForExistence(timeout: 5))
        match.click()
        XCTAssertTrue(waitForTitle(containing: "index"), "clicking a match opens its file")
        XCTAssertTrue(files.exists)

        // Clearing the field and pressing Esc closes the Search pane; Files remains.
        field.click()
        field.typeKey("a", modifierFlags: .command)
        field.typeKey(.delete, modifierFlags: [])
        field.typeKey(.escape, modifierFlags: []) // empty field: Esc closes the pane
        let gone = NSPredicate(format: "exists == false") // a closed pane takes its controls out of the window
        expectation(for: gone, evaluatedWith: field)
        waitForExpectations(timeout: 5)
        XCTAssertTrue(files.exists)
    }

    /// Replace in Folder previews every change, writes exactly them, and can be reverted.
    @MainActor
    func testReplaceInFolderPreviewsWritesAndReverts() throws {
        _ = launch("-ProofsheetEditFolderCopy")
        XCTAssertTrue(waitForTitle(containing: "README"))
        app.typeKey("f", modifierFlags: [.command, .shift])
        let field = app.searchFields["FolderSearchField"]
        XCTAssertTrue(field.waitForExistence(timeout: 5))
        field.typeText("Plain")
        XCTAssertEqual(folderState("results", { $0 == "1" }), "1")
        app.descendants(matching: .any)["FolderReplaceToggle"].click() // an on/off button: a toggle
        let replacement = app.textFields["FolderReplaceField"]
        XCTAssertTrue(replacement.waitForExistence(timeout: 5))
        replacement.click()
        replacement.typeText("Simple")
        app.buttons["FolderReplaceButton"].click()
        let confirm = app.buttons["ConfirmReplace"]
        XCTAssertTrue(confirm.waitForExistence(timeout: 5), "a preview comes before any change")
        confirm.click()

        let original = Data("# Notes\n\nPlain notes at the top of the folder.\n".utf8)
        let replaced = Data("# Notes\n\nSimple notes at the top of the folder.\n".utf8)
        let state = app.descendants(matching: .any).matching(identifier: "FolderState").firstMatch
        let written = { () -> Data? in
            let token = (state.value as? String ?? "").split(separator: " ").first { $0.hasPrefix("bytes:notes.md=") }
            return token.flatMap { Data(base64Encoded: String($0.dropFirst("bytes:notes.md=".count))) }
        }
        var deadline = Date().addingTimeInterval(10)
        while Date() < deadline, written() != replaced { RunLoop.current.run(until: Date().addingTimeInterval(0.1)) }
        XCTAssertEqual(written(), replaced, "only the matched word changed")

        app.buttons["FolderReplaceRevert"].click()
        deadline = Date().addingTimeInterval(10)
        while Date() < deadline, written() != original { RunLoop.current.run(until: Date().addingTimeInterval(0.1)) }
        XCTAssertEqual(written(), original, "Revert puts the file back byte for byte")
    }

    // MARK: File management (spec §21.1, §21.2)

    /// Renaming a file offers to update the links to it, previewed, and writes only those links.
    @MainActor
    func testRenameUpdatesLinksAfterAPreview() throws {
        _ = launch("-ProofsheetEditFolderCopy")
        XCTAssertTrue(waitForTitle(containing: "README"))
        app.typeKey("f", modifierFlags: [.command, .shift]) // the Search pane carries the testing state
        XCTAssertTrue(app.searchFields["FolderSearchField"].waitForExistence(timeout: 5))
        row("notes.md").rightClick()
        app.menuItems["Rename"].click()
        let field = files.textFields["RenameField"]
        XCTAssertTrue(field.waitForExistence(timeout: 5))
        field.typeText("journal\r") // the stem is selected; the extension stays
        XCTAssertTrue(row("journal.md").waitForExistence(timeout: 10))
        XCTAssertFalse(row("notes.md").exists)
        XCTAssertEqual(folderState("linkUpdates", { $0 == "1" }), "1", "README links to notes.md")
        let confirm = app.buttons["ConfirmReplace"]
        XCTAssertTrue(confirm.waitForExistence(timeout: 5), "a preview comes before any link changes")
        let readmeLabel = files.descendants(matching: .any).matching(NSPredicate(format: "label BEGINSWITH %@", "README.md")).firstMatch.label
        XCTAssertFalse(readmeLabel.contains("edited"), "nothing is changed before the preview is confirmed: \(readmeLabel)")
        confirm.click()
        let readme = Data(base64Encoded: folderState("bytes:README.md", { !$0.isEmpty })).map { String(decoding: $0, as: UTF8.self) } ?? ""
        XCTAssertTrue(readme.contains("- [Notes](journal.md)"), readme)
        XCTAssertTrue(readme.contains("- [Guide](docs/guide.md)"), "other links are untouched")
    }

    /// Redirect Links to a file points every link to it at another file, after a preview (spec §21.10).
    @MainActor
    func testRedirectLinksToAnotherFile() throws {
        _ = launch("-ProofsheetEditFolderCopy")
        XCTAssertTrue(waitForTitle(containing: "README"))
        app.typeKey("f", modifierFlags: [.command, .shift]) // the Search pane carries the testing state
        XCTAssertTrue(app.searchFields["FolderSearchField"].waitForExistence(timeout: 5))
        row("notes.md").rightClick()
        app.menuItems["Redirect Links to “notes.md”…"].click()
        let target = app.comboBoxes["RedirectTarget"]
        XCTAssertTrue(target.waitForExistence(timeout: 5))
        target.typeText("docs/guide.md")
        app.buttons["Continue"].click()
        XCTAssertEqual(folderState("linkUpdates", { $0 == "1" }), "1", "README links to notes.md")
        let confirm = app.buttons["ConfirmReplace"]
        XCTAssertTrue(confirm.waitForExistence(timeout: 5))
        confirm.click()
        let readme = Data(base64Encoded: folderState("bytes:README.md", { !$0.isEmpty })).map { String(decoding: $0, as: UTF8.self) } ?? ""
        XCTAssertTrue(readme.contains("- [Notes](docs/guide.md)"), readme)
        XCTAssertTrue(row("notes.md").exists, "no file moved")
    }

    /// Move to Trash (⌘⌫) and Undo puts the file back.
    @MainActor
    func testTrashAndUndo() throws {
        _ = launch("-ProofsheetEditFolderCopy")
        XCTAssertTrue(waitForTitle(containing: "README"))
        row("notes.md").click()
        XCTAssertTrue(waitForTitle(containing: "notes"))
        files.typeKey(.delete, modifierFlags: .command)
        let gone = NSPredicate(format: "exists == false")
        expectation(for: gone, evaluatedWith: row("notes.md"))
        waitForExpectations(timeout: 10)
        app.typeKey("z", modifierFlags: .command)
        XCTAssertTrue(row("notes.md").waitForExistence(timeout: 10), "Undo restores it from the Trash")
    }

    /// "Linked From" lists the files linking to the one shown; clicking one opens it (spec §21.3).
    @MainActor
    func testLinkedFromListsAndOpensBacklinks() throws {
        _ = launch("-ProofsheetOpenFolder")
        XCTAssertTrue(waitForTitle(containing: "README"))
        let backlinks = app.tables["Backlinks"]
        XCTAssertTrue(backlinks.waitForExistence(timeout: 10))
        let link = backlinks.descendants(matching: .any).matching(NSPredicate(format: "label BEGINSWITH %@", "docs/guide.md, line 5")).firstMatch
        XCTAssertTrue(link.waitForExistence(timeout: 10), "docs/guide.md links back to the README")
        link.click()
        XCTAssertTrue(waitForTitle(containing: "guide"))
    }

    /// Contents rows copy links to their headings, with the file's path for other files (spec §21.5).
    @MainActor
    func testCopyLinkToHeadingFromContents() throws {
        _ = launch("-ProofsheetOpenFolder")
        XCTAssertTrue(waitForTitle(containing: "README"))
        row("docs").click()
        app.typeKey(.rightArrow, modifierFlags: []) // expand docs
        XCTAssertTrue(row("guide.md").waitForExistence(timeout: 5))
        row("guide.md").click()
        XCTAssertTrue(waitForTitle(containing: "guide"))
        let contents = app.outlines["TableOfContents"]
        XCTAssertTrue(contents.waitForExistence(timeout: 5))
        let first = contents.cells.firstMatch
        XCTAssertTrue(first.waitForExistence(timeout: 5))
        first.rightClick()
        app.menuItems["Copy Link to Heading from Another File"].click()
        let state = app.descendants(matching: .any).matching(identifier: "ViewerState").firstMatch
        let deadline = Date().addingTimeInterval(5)
        var link = ""
        while Date() < deadline {
            link = (state.value as? String ?? "").split(separator: " ").first { $0.hasPrefix("copiedLink=") }.map { String($0.dropFirst("copiedLink=".count)) } ?? ""
            if link != "-" && !link.isEmpty { break }
            RunLoop.current.run(until: Date().addingTimeInterval(0.1))
        }
        XCTAssertTrue(link.hasPrefix("docs/guide.md#"), link)
    }

    /// File ▸ Export Folder As ▸ PDF… and EPUB… (spec §21.8).
    @MainActor
    func testExportFolderAsPDFAndEPUB() throws {
        _ = launch("-ProofsheetOpenFolder")
        XCTAssertTrue(waitForTitle(containing: "README"))
        app.typeKey("f", modifierFlags: [.command, .shift]) // the Search pane carries the testing state
        XCTAssertTrue(app.searchFields["FolderSearchField"].waitForExistence(timeout: 5))
        app.menuBars.menuBarItems["File"].click()
        app.menuBars.menuItems["Export Folder As"].hover()
        app.menuBars.menuItems["Export Folder As"].menuItems["PDF…"].click()
        let pdf = folderState("folderExport", { $0.hasPrefix("pdf:") }, timeout: 30)
        XCTAssertTrue(pdf.hasPrefix("pdf:pages:"), pdf)
        app.menuBars.menuBarItems["File"].click()
        app.menuBars.menuItems["Export Folder As"].hover()
        app.menuBars.menuItems["Export Folder As"].menuItems["EPUB…"].click()
        let epub = folderState("folderExport", { $0.hasPrefix("epub:") }, timeout: 30)
        XCTAssertTrue(epub.hasPrefix("epub:") && epub != "epub:0files", epub)
    }

    /// The Search pane (spec §20.3): dismissing a result, excluding files, inline previews of a
    /// replacement, and Replace This Match writing just that change.
    @MainActor
    func testSearchPaneFiltersPreviewsAndReplacesOneMatch() throws {
        _ = launch("-ProofsheetEditFolderCopy")
        XCTAssertTrue(waitForTitle(containing: "README"))
        app.typeKey("f", modifierFlags: [.command, .shift])
        let field = app.searchFields["FolderSearchField"]
        XCTAssertTrue(field.waitForExistence(timeout: 5))
        field.typeText("folder")
        XCTAssertEqual(folderState("results", { $0 == "3" }), "3", "two in README.md, one in notes.md")

        // ⌘⌫ dismisses the selected result; the file is untouched.
        field.typeKey(.downArrow, modifierFlags: [])
        app.typeKey(.delete, modifierFlags: .command)
        XCTAssertEqual(folderState("results", { $0 == "2" }), "2")

        // Exclude README.md: only notes.md is searched.
        app.descendants(matching: .any)["FolderSearchFilters"].click()
        let exclude = app.textFields["FolderSearchExclude"]
        XCTAssertTrue(exclude.waitForExistence(timeout: 5))
        exclude.click()
        exclude.typeText("README.md")
        XCTAssertEqual(folderState("files", { $0 == "notes.md" }), "notes.md")

        // Replace shows each change inline, and one match can be replaced on its own.
        app.descendants(matching: .any)["FolderReplaceToggle"].click()
        let replacement = app.textFields["FolderReplaceField"]
        XCTAssertTrue(replacement.waitForExistence(timeout: 5))
        replacement.click()
        replacement.typeText("directory")
        XCTAssertEqual(folderState("previews", { $0 == "1" }), "1")
        let one = app.outlines["FolderSearchResults"].buttons["SearchReplaceOne"].firstMatch
        XCTAssertTrue(one.waitForExistence(timeout: 5))
        one.click()

        let replaced = Data("# Notes\n\nPlain notes at the top of the directory.\n".utf8)
        let state = app.descendants(matching: .any).matching(identifier: "FolderState").firstMatch
        let written = { () -> Data? in
            let token = (state.value as? String ?? "").split(separator: " ").first { $0.hasPrefix("bytes:notes.md=") }
            return token.flatMap { Data(base64Encoded: String($0.dropFirst("bytes:notes.md=".count))) }
        }
        let deadline = Date().addingTimeInterval(10)
        while Date() < deadline, written() != replaced { RunLoop.current.run(until: Date().addingTimeInterval(0.1)) }
        XCTAssertEqual(written(), replaced)
        XCTAssertEqual(folderState("results", { $0 == "0" }), "0", "the results follow the change on disk")
    }

    // MARK: Open Quickly (spec §20.4)

    @MainActor
    func quickState(_ key: String, _ condition: (String) -> Bool, timeout: TimeInterval = 10) -> String {
        let state = app.descendants(matching: .any).matching(identifier: "OpenQuicklyState").firstMatch
        let deadline = Date().addingTimeInterval(timeout)
        var last = ""
        while Date() < deadline {
            let value = state.value as? String ?? ""
            let token = value.split(separator: " ").first { $0.hasPrefix(key + "=") }.map { String($0.dropFirst(key.count + 1)) } ?? ""
            last = token
            if condition(token) { return token }
            RunLoop.current.run(until: Date().addingTimeInterval(0.1))
        }
        return last
    }

    /// Files, headings and text; prefixes and chips; ↩ here, ⌥↩ in a new window.
    @MainActor
    func testOpenQuicklyFindsFilesHeadingsAndLines() throws {
        _ = launch("-ProofsheetOpenFolder")
        XCTAssertTrue(waitForTitle(containing: "README"))
        app.typeKey("o", modifierFlags: [.command, .shift])
        let field = app.textFields["OpenQuicklyField"]
        XCTAssertTrue(field.waitForExistence(timeout: 5))

        // A fuzzy file name: the file ranks first and ↩ opens it here.
        field.typeText("gde")
        XCTAssertEqual(quickState("selected", { $0 == "file:docs/guide.md" }), "file:docs/guide.md")
        field.typeKey(.return, modifierFlags: [])
        XCTAssertTrue(waitForTitle(containing: "guide"))
        XCTAssertFalse(field.exists, "the palette closes")

        // # narrows to headings, in any file.
        app.typeKey("o", modifierFlags: [.command, .shift])
        XCTAssertTrue(field.waitForExistence(timeout: 5))
        field.typeText("#endpoints")
        XCTAssertEqual(quickState("headings", { $0 == "1" }), "1")
        XCTAssertEqual(quickState("files", { _ in true }), "0")
        XCTAssertEqual(quickState("selected", { $0.hasPrefix("heading:") }), "heading:docs/api/index.md:3")
        field.typeKey(.return, modifierFlags: [])
        XCTAssertTrue(waitForTitle(containing: "index"))

        // Tab cycles the chips; the Text chip finds words in the rendered text.
        app.typeKey("o", modifierFlags: [.command, .shift])
        XCTAssertTrue(field.waitForExistence(timeout: 5))
        field.typeText("plain")
        field.typeKey(.tab, modifierFlags: [])
        XCTAssertEqual(quickState("chip", { $0 == "files" }), "files")
        XCTAssertEqual(quickState("results", { $0 == "0" }), "0", "no file is named like that")
        field.typeKey(.tab, modifierFlags: [])
        field.typeKey(.tab, modifierFlags: [])
        XCTAssertEqual(quickState("chip", { $0 == "text" }), "text")
        XCTAssertEqual(quickState("selected", { $0.hasPrefix("text:") }), "text:notes.md:3")

        // :line goes to a line of the file in front.
        field.typeKey("a", modifierFlags: .command)
        field.typeText(":3")
        XCTAssertEqual(quickState("selected", { $0.hasPrefix("line:") }), "line:docs/api/index.md:3")
        field.typeKey(.escape, modifierFlags: [])
        XCTAssertFalse(field.waitForExistence(timeout: 1))

        // ⌥↩ opens the file in its own window.
        app.typeKey("o", modifierFlags: [.command, .shift])
        XCTAssertTrue(field.waitForExistence(timeout: 5))
        field.typeText("notes")
        XCTAssertEqual(quickState("selected", { $0 == "file:notes.md" }), "file:notes.md")
        field.typeKey(.return, modifierFlags: .option)
        XCTAssertTrue(waitForTitle(containing: "notes"))
        let deadline = Date().addingTimeInterval(5)
        while Date() < deadline, app.windows.count < 2 { RunLoop.current.run(until: Date().addingTimeInterval(0.1)) }
        XCTAssertEqual(app.windows.count, 2, "a window of its own")
    }

    // MARK: Compare With (spec §19.15)

    /// Compare With… against the last commit, read by Proofsheet's own git reader, in source and
    /// rendered views. The repository lives under ~/Library/Caches (readable by the sandboxed app).
    /// Runs git for a test repository. The real binary: /usr/bin/git runs xcrun, which refuses to
    /// run in the (sandboxed) test runner.
    func runGit(_ arguments: [String], in repo: URL, home: URL) throws {
        let process = Process()
        let candidates = ["/Applications/Xcode.app/Contents/Developer/usr/bin/git", "/Library/Developer/CommandLineTools/usr/bin/git",
                          "/opt/homebrew/bin/git", "/usr/local/bin/git"]
        let binary = try XCTUnwrap(candidates.first { FileManager.default.isExecutableFile(atPath: $0) }, "no git binary for the test")
        process.executableURL = URL(fileURLWithPath: binary)
        process.arguments = arguments
        process.currentDirectoryURL = repo
        process.environment = ["GIT_AUTHOR_NAME": "Test", "GIT_AUTHOR_EMAIL": "test@example.invalid", "GIT_COMMITTER_NAME": "Test",
                               "GIT_COMMITTER_EMAIL": "test@example.invalid", "HOME": home.path, "PATH": "/usr/bin:/bin"]
        let errors = Pipe()
        process.standardError = errors
        try process.run()
        let message = String(decoding: errors.fileHandleForReading.readDataToEndOfFile(), as: UTF8.self)
        process.waitUntilExit()
        XCTAssertEqual(process.terminationStatus, 0, "git \(arguments.joined(separator: " ")): \(message)")
    }

    /// Files marks modified, untracked and deleted files and follows changes (spec §21.4).
    @MainActor
    func testGitStatusMarksInFiles() throws {
        let base = FileManager.default.homeDirectoryForCurrentUser.appending(path: "Library/Caches/ProofsheetUITests-\(UUID().uuidString)", directoryHint: .isDirectory)
        let repo = base.appending(path: "project", directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: repo.appending(path: "docs"), withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: base) }
        func git(_ arguments: String...) throws { try runGit(arguments, in: repo, home: base) }
        func write(_ path: String, _ text: String) throws { try Data(text.utf8).write(to: repo.appending(path: path)) }
        try git("init", "-q", "-b", "main")
        for name in ["README.md", "docs/guide.md", "old.md"] { try write(name, "# \(name)\n") }
        try git("add", "-A")
        try git("commit", "-q", "-m", "first")
        try write("docs/guide.md", "# Guide, changed\n")
        try write("new.md", "# New\n")
        try FileManager.default.removeItem(at: repo.appending(path: "old.md"))

        app = XCUIApplication()
        app.launchArguments = ["-ProofsheetUITesting", "-ProofsheetOpenFolder", repo.path]
        app.launch()
        XCTAssertTrue(waitForTitle(containing: "README"))
        func marks(_ expected: String) -> String {
            let deadline = Date().addingTimeInterval(10)
            var value = ""
            while Date() < deadline {
                value = files.value as? String ?? ""
                if value == expected { break }
                RunLoop.current.run(until: Date().addingTimeInterval(0.2))
            }
            return value
        }
        XCTAssertEqual(marks("docs/guide.md:modified,new.md:untracked,old.md:deleted"), "docs/guide.md:modified,new.md:untracked,old.md:deleted")
        XCTAssertTrue(row("Deleted").exists, "deleted files are listed in their own group")
        XCTAssertTrue(files.descendants(matching: .any).matching(NSPredicate(format: "label CONTAINS %@", "docs, changes inside")).firstMatch.exists)

        // View ▸ Show Only Changed Files (spec §21.10).
        app.menuBars.menuBarItems["View"].click()
        app.menuBars.menuItems["Sort Files By"].menuItems["Show Only Changed Files"].click()
        let gone = NSPredicate(format: "exists == false")
        expectation(for: gone, evaluatedWith: row("README.md"))
        waitForExpectations(timeout: 5)
        XCTAssertTrue(row("new.md").exists && row("docs").exists && row("Deleted").exists)
        app.menuBars.menuBarItems["View"].click()
        app.menuBars.menuItems["Sort Files By"].menuItems["Show Only Changed Files"].click()
        XCTAssertTrue(row("README.md").waitForExistence(timeout: 5))

        try git("add", "-A") // staging: index only, the tree doesn't change
        try git("commit", "-q", "-m", "second")
        XCTAssertEqual(marks("-"), "-", "a commit clears the marks")
    }

    @MainActor
    func testCompareWithLastCommit() throws {
        let base = FileManager.default.homeDirectoryForCurrentUser.appending(path: "Library/Caches/ProofsheetUITests-\(UUID().uuidString)", directoryHint: .isDirectory)
        let repo = base.appending(path: "project", directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: repo, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: base) }
        func git(_ arguments: String...) throws { try runGit(arguments, in: repo, home: base) }
        try git("init", "-q", "-b", "main")
        try Data("# Project\n\nThe old paragraph.\n\nUnchanged ending.\n".utf8).write(to: repo.appending(path: "README.md"))
        try git("add", "-A")
        try git("commit", "-q", "-m", "first")
        try Data("# Project\n\nThe new paragraph.\n\nUnchanged ending.\n\nAn added paragraph.\n".utf8).write(to: repo.appending(path: "README.md"))

        app = XCUIApplication()
        app.launchArguments = ["-ProofsheetUITesting", "-ProofsheetOpenFolder", repo.path]
        app.launch()
        XCTAssertTrue(waitForTitle(containing: "README"))
        app.menuBars.menuBarItems["File"].click()
        app.menuBars.menuItems["Compare With…"].click()
        let summary = app.staticTexts["CompareSummary"].firstMatch
        XCTAssertTrue(summary.waitForExistence(timeout: 10))
        let text = summary.value as? String ?? summary.label
        XCTAssertTrue(text.contains("1 changed") && text.contains("Last Commit"), text)
        app.radioButtons["Rendered"].click()
        let compare = app.descendants(matching: .any).matching(identifier: "CompareState").firstMatch
        let deadline = Date().addingTimeInterval(20)
        while Date() < deadline, !((compare.value as? String ?? "").hasPrefix("tints=")) { RunLoop.current.run(until: Date().addingTimeInterval(0.2)) }
        let tints = compare.value as? String ?? ""
        XCTAssertTrue(tints.hasPrefix("tints=") && tints != "tints=0/0", "changed blocks are tinted: \(tints)")
        let left = app.descendants(matching: .any)["CompareRenderedLeft"], right = app.descendants(matching: .any)["CompareRenderedRight"]
        XCTAssertGreaterThan(left.frame.width, 200, "both versions are shown side by side")
        XCTAssertGreaterThan(right.frame.width, 200)
        XCTAssertEqual(left.frame.width, right.frame.width, accuracy: 20)
    }

    // MARK: Spotlight (spec §19.13)

    /// Opening a folder makes its Markdown files searchable in Spotlight by title (Core Spotlight,
    /// in a separate index for UI tests).
    @MainActor
    func testOpenedFolderIsSearchableInSpotlight() throws {
        _ = launch("-ProofsheetOpenFolder")
        XCTAssertTrue(waitForTitle(containing: "README"))
        app.typeKey("f", modifierFlags: [.command, .shift]) // the testing hook lives in the Search pane
        XCTAssertEqual(folderState("spotlight", { $0 == "1" }, timeout: 30), "1", "README's title \"Sample Project\" is found by a Spotlight query")
    }

    // MARK: Back and forward (spec §20.5)

    @MainActor
    func viewerHistory(_ expected: String) -> String {
        let state = app.descendants(matching: .any).matching(identifier: "ViewerState").firstMatch
        let deadline = Date().addingTimeInterval(8)
        var value = ""
        while Date() < deadline {
            value = (state.value as? String ?? "").split(separator: " ").first { $0.hasPrefix("history=") }.map { String($0.dropFirst(8)) } ?? ""
            if value == expected { return value }
            RunLoop.current.run(until: Date().addingTimeInterval(0.1))
        }
        return value
    }

    /// Switching files adds places; ⌘[ and ⌘] and the toolbar buttons move through them.
    @MainActor
    func testBackAndForwardAcrossFiles() throws {
        let window = launch("-ProofsheetOpenFolder")
        XCTAssertTrue(waitForTitle(containing: "README"))
        XCTAssertTrue(row("notes.md").waitForExistence(timeout: 10))
        row("notes.md").click()
        XCTAssertTrue(waitForTitle(containing: "notes"))
        XCTAssertEqual(viewerHistory("1/0"), "1/0")

        // A heading in another file (Open Quickly) is another place.
        app.typeKey("o", modifierFlags: [.command, .shift])
        let field = app.textFields["OpenQuicklyField"]
        XCTAssertTrue(field.waitForExistence(timeout: 5))
        field.typeText("#endpoints")
        XCTAssertEqual(quickState("selected", { $0.hasPrefix("heading:") }), "heading:docs/api/index.md:3")
        field.typeKey(.return, modifierFlags: [])
        XCTAssertTrue(waitForTitle(containing: "index"))
        XCTAssertEqual(viewerHistory("2/0"), "2/0")

        app.typeKey("[", modifierFlags: .command)
        XCTAssertTrue(waitForTitle(containing: "notes"))
        XCTAssertEqual(viewerHistory("1/1"), "1/1")
        app.typeKey("[", modifierFlags: .command)
        XCTAssertEqual(viewerHistory("0/2"), "0/2")
        XCTAssertTrue(waitForTitle(containing: "README"), app.windows.allElementsBoundByIndex.map(\.title).joined(separator: " | "))
        app.typeKey("]", modifierFlags: .command)
        XCTAssertTrue(waitForTitle(containing: "notes"))

        // The toolbar's Forward button.
        let forward = window.descendants(matching: .any)["BackForward"].descendants(matching: .any).matching(NSPredicate(format: "label == %@", "Forward")).firstMatch
        XCTAssertTrue(forward.waitForExistence(timeout: 5))
        forward.click()
        XCTAssertTrue(waitForTitle(containing: "index"))
        XCTAssertEqual(viewerHistory("2/0"), "2/0")

        // Before typing, Open Quickly lists recent places.
        app.typeKey("o", modifierFlags: [.command, .shift])
        XCTAssertTrue(field.waitForExistence(timeout: 5))
        field.typeKey("a", modifierFlags: .command)
        field.typeKey(.delete, modifierFlags: [])
        XCTAssertEqual(quickState("selected", { $0.hasPrefix("place:") }), "place:notes.md:1")
        field.typeKey(.escape, modifierFlags: [])
    }

    // MARK: Link checking (spec §19.2)

    @MainActor
    func linkReportState(_ condition: (String) -> Bool, timeout: TimeInterval = 10) -> String {
        let state = app.descendants(matching: .any).matching(identifier: "LinkReportState").firstMatch
        let deadline = Date().addingTimeInterval(timeout)
        var value = ""
        while Date() < deadline {
            value = state.value as? String ?? ""
            if condition(value) { return value }
            RunLoop.current.run(until: Date().addingTimeInterval(0.1))
        }
        return value
    }

    /// docs/links.md: a case-only mismatch (warning, fixable), a missing file (error), a
    /// misspelled anchor in another file (error, fixable) and one web link (listed only).
    @MainActor
    func testLinkReportListsProblemsAndJumpsToThem() throws {
        _ = launch("-ProofsheetOpenFolder")
        XCTAssertTrue(waitForTitle(containing: "README"))
        app.typeKey("l", modifierFlags: [.command, .option])
        XCTAssertTrue(linkReportState { $0.hasPrefix("problems=") }.hasPrefix("problems=3 fixable=2 web=1 "))
        let row = app.tables["LinkReportTable"].staticTexts["Missing"]
        XCTAssertTrue(row.waitForExistence(timeout: 5))
        row.click()
        XCTAssertTrue(waitForTitle(containing: "links"), "selecting a problem shows its file")
    }

    /// Fix… changes only the link's destination, as one undoable edit, and saving writes it.
    @MainActor
    func testFixChangesOnlyTheDestination() throws {
        _ = launch("-ProofsheetEditFolderCopy")
        XCTAssertTrue(waitForTitle(containing: "README"))
        app.typeKey("l", modifierFlags: [.command, .option])
        XCTAssertTrue(linkReportState { $0.hasPrefix("problems=") }.hasPrefix("problems=3 fixable=2 web=1 "))
        let row = app.tables["LinkReportTable"].staticTexts["Bad anchor"]
        XCTAssertTrue(row.waitForExistence(timeout: 5))
        row.click()
        XCTAssertTrue(waitForTitle(containing: "links"))
        app.buttons["LinkReportFix"].click()
        // (The Link Report panel is in front, so look in every window.)
        let editor = app.textViews["MarkdownEditor"].firstMatch
        XCTAssertTrue(editor.waitForExistence(timeout: 5), "Fix enters Edit mode")
        XCTAssertTrue(linkReportState { $0.hasPrefix("problems=2") }.hasPrefix("problems=2 fixable=1 web=1 "))
        editor.click()
        app.typeKey("s", modifierFlags: .command)
        let state = app.descendants(matching: .any).matching(identifier: "ViewerState").firstMatch
        let deadline = Date().addingTimeInterval(5)
        var saved: Data?
        while Date() < deadline, saved == nil {
            if let token = (state.value as? String ?? "").split(separator: " ").first(where: { $0.hasPrefix("saved=") }), token != "saved=-" {
                saved = Data(base64Encoded: String(token.dropFirst("saved=".count)))
            }
            RunLoop.current.run(until: Date().addingTimeInterval(0.1))
        }
        let expected = "# Links\n\n- [Guide](Guide.md)\n- [Missing](missing.md)\n- [Bad anchor](api/index.md#endpoints)\n- [README](../README.md)\n- [Site](https://example.com)\n"
        XCTAssertEqual(saved.map { String(decoding: $0, as: UTF8.self) }, expected)
    }

    // MARK: Panes and keyboard browsing (owner request)

    /// Selecting a file keeps focus in the list, so the arrow keys keep browsing; Return moves
    /// to the document (then the arrow keys scroll it instead).
    @MainActor
    func testArrowKeysBrowseFilesAndReturnMovesToTheDocument() throws {
        _ = launch("-ProofsheetOpenFolder")
        XCTAssertTrue(waitForTitle(containing: "README"))
        // Name order ignores case: docs/, notes.md, README.md.
        row("notes.md").click()
        XCTAssertTrue(waitForTitle(containing: "notes"))
        app.typeKey(.downArrow, modifierFlags: [])
        XCTAssertTrue(waitForTitle(containing: "README"), "down arrow shows the next file")
        app.typeKey(.upArrow, modifierFlags: [])
        XCTAssertTrue(waitForTitle(containing: "notes"), "focus stayed in the list")
        app.typeKey(.return, modifierFlags: [])
        app.typeKey(.downArrow, modifierFlags: [])
        RunLoop.current.run(until: Date().addingTimeInterval(1))
        XCTAssertTrue(waitForTitle(containing: "notes"), "after Return the arrows belong to the document")
    }

    /// Files and Contents are separate panes, shown together; they can sit side by side and
    /// either can be hidden.
    @MainActor
    func testFilesAndContentsPanesCanBeArrangedAndHidden() throws {
        _ = launch("-ProofsheetOpenFolder")
        XCTAssertTrue(waitForTitle(containing: "README"))
        let contents = app.outlines["TableOfContents"]
        XCTAssertTrue(files.exists)
        XCTAssertTrue(contents.waitForExistence(timeout: 5), "Contents shows beside Files, not in a tab")
        app.menuBars.menuBarItems["View"].click()
        app.menuBars.menuItems["Files and Contents Side by Side"].click()
        XCTAssertTrue(files.waitForExistence(timeout: 5) && contents.waitForExistence(timeout: 5))
        app.menuBars.menuBarItems["View"].click()
        app.menuBars.menuItems["Hide Contents"].click()
        let gone = NSPredicate(format: "exists == false")
        expectation(for: gone, evaluatedWith: contents)
        waitForExpectations(timeout: 5)
        XCTAssertTrue(files.exists, "Files stays")
        app.menuBars.menuBarItems["View"].click()
        app.menuBars.menuItems["Show Contents"].click()
        XCTAssertTrue(contents.waitForExistence(timeout: 5))
    }

    // MARK: Link completion (spec §19.8)

    /// Typing `](` offers this document's anchors first, then files; choosing one inserts only it.
    @MainActor
    func testTypingALinkOffersAnchorsAndFiles() throws {
        let window = launch("-ProofsheetEditFolderCopy")
        XCTAssertTrue(row("docs").waitForExistence(timeout: 10))
        row("docs").doubleClick()
        XCTAssertTrue(row("guide.md").waitForExistence(timeout: 5))
        row("guide.md").click()
        XCTAssertTrue(waitForTitle(containing: "guide"))
        app.typeKey("e", modifierFlags: [.command, .shift])
        let editor = window.textViews["MarkdownEditor"]
        XCTAssertTrue(editor.waitForExistence(timeout: 5))
        editor.click()
        editor.typeKey(.downArrow, modifierFlags: .command)
        editor.typeText("[x](")
        RunLoop.current.run(until: Date().addingTimeInterval(1))
        editor.typeKey(.downArrow, modifierFlags: [])
        editor.typeKey(.return, modifierFlags: [])
        XCTAssertTrue((editor.value as? String ?? "").hasSuffix("[x](#guide"), "\(editor.value as? String ?? "")")
    }

    // MARK: Markdown lint (spec §19.9)

    /// Issues ▸ Style lists lint suggestions for the folder; Fix changes only that issue's text.
    @MainActor
    func testStyleIssuesListAndFix() throws {
        let window = launch("-ProofsheetEditFolderCopy")
        XCTAssertTrue(waitForTitle(containing: "README"))
        app.typeKey("l", modifierFlags: [.command, .option])
        XCTAssertFalse(linkReportState { $0.contains("style=") && !$0.contains("style=-") }.contains("style=-"), "lint is on in folder windows")
        let style = app.radioButtons["Style"] // a segmented control's segments are radio buttons
        XCTAssertTrue(style.waitForExistence(timeout: 5))
        style.click()
        let row = app.tables["LinkReportTable"].staticTexts["MD009 no-trailing-spaces"]
        XCTAssertTrue(row.waitForExistence(timeout: 5))
        row.click()
        XCTAssertTrue(waitForTitle(containing: "style"))
        app.buttons["LinkReportFix"].click()
        let editor = app.textViews["MarkdownEditor"].firstMatch
        XCTAssertTrue(editor.waitForExistence(timeout: 5), "Fix enters Edit mode")
        XCTAssertEqual(editor.value as? String, "# Style\n\n### Skipped level\n\nTrailing\n", "only the trailing spaces went")
        _ = window
    }
}
