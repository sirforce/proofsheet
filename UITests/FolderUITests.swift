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
        while Date() < deadline {
            if app.windows.firstMatch.title.contains(text) { return true }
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
}
