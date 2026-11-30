import XCTest

/// Generates README / portfolio screenshots from the real app. Skipped unless the runner
/// environment has PROOFSHEET_SCREENSHOTS=1 (pass TEST_RUNNER_PROOFSHEET_SCREENSHOTS=1 to xcodebuild).
/// Never types into print panels; UI-testing mode also forces print-to-file.
final class MarketingScreenshots: XCTestCase {
    var app: XCUIApplication!

    override func setUpWithError() throws {
        try XCTSkipUnless(ProcessInfo.processInfo.environment["PROOFSHEET_SCREENSHOTS"] == "1", "screenshots run on demand")
        continueAfterFailure = true
    }

    @MainActor
    override func tearDown() async throws {
        app?.terminate()
    }

    static let fixtures = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent().appending(path: "Fixtures")

    @MainActor
    func launch(_ fixture: String, size: String = "1440x960") -> XCUIElement {
        app = XCUIApplication()
        // A copy in the app's container (with its images): opened like a user's own file, not "Locked".
        app.launchArguments = ["-ProofsheetUITesting", "-ProofsheetWindowSize=\(size)", "-ProofsheetEditCopy", Self.fixtures.appending(path: fixture).path]
        app.launch()
        let window = app.windows.firstMatch
        XCTAssertTrue(window.webViews.firstMatch.waitForExistence(timeout: 10))
        Thread.sleep(forTimeInterval: 1.5) // diagrams, math, highlighting
        return window
    }

    @MainActor
    func shot(_ element: XCUIElement, _ name: String) {
        let attachment = XCTAttachment(screenshot: element.screenshot())
        attachment.name = name
        attachment.lifetime = .keepAlways
        add(attachment)
    }

    @MainActor
    func setAppearance(_ title: String) {
        let button = app.toolbars.menuButtons["Appearance"]
        let item = button.menuItems[title]
        for _ in 0..<3 where !item.exists {
            button.click()
            _ = item.waitForExistence(timeout: 2)
        }
        item.click()
        Thread.sleep(forTimeInterval: 1.5)
    }

    @MainActor
    func goTo(_ section: String, in window: XCUIElement) {
        let row = window.outlines["TableOfContents"].staticTexts[section]
        if row.waitForExistence(timeout: 5) { row.click() }
        Thread.sleep(forTimeInterval: 1.0)
    }

    @MainActor
    func testViewerScreenshots() {
        let window = launch("showcase/README.md")
        app.typeKey("s", modifierFlags: [.command, .control]) // sidebar
        setAppearance("Light")
        shot(window, "01-viewer-light")
        goTo("How it works", in: window)
        shot(window, "03-diagrams-light")
        goTo("Code", in: window)
        shot(window, "05-code-math-light")
        setAppearance("Dark")
        goTo("Proofsheet for Markdown", in: window)
        shot(window, "02-viewer-dark")
        goTo("How it works", in: window)
        shot(window, "04-diagrams-dark")
        goTo("Code", in: window)
        shot(window, "06-code-math-dark")

        // Find with all matches highlighted.
        setAppearance("Light")
        goTo("Proofsheet for Markdown", in: window)
        app.typeKey("f", modifierFlags: .command)
        window.searchFields["SearchField"].typeText("render\r")
        Thread.sleep(forTimeInterval: 0.8)
        shot(window, "07-find")
        window.searchFields["SearchField"].typeKey(.escape, modifierFlags: [])
    }

    @MainActor
    func testPrintAndSettingsScreenshots() {
        let window = launch("showcase/README.md", size: "1280x960")
        setAppearance("Light")
        app.typeKey("p", modifierFlags: .command)
        let sheet = window.sheets.firstMatch
        if sheet.waitForExistence(timeout: 20) {
            Thread.sleep(forTimeInterval: 2.0)
            shot(window, "08-print-sheet")
            sheet.buttons["Cancel"].click()
        }
        app.menuBars.menuBarItems.element(boundBy: 1).click()
        app.menuBars.menuItems["Settings…"].click()
        let settings = app.windows["General"]
        if settings.waitForExistence(timeout: 5) {
            shot(settings, "09-settings-general")
            settings.toolbars.buttons["Rendering"].click()
            Thread.sleep(forTimeInterval: 0.5)
            shot(app.windows["Rendering"], "10-settings-rendering")
            app.windows["Rendering"].toolbars.buttons["Printing"].click()
            Thread.sleep(forTimeInterval: 0.5)
            shot(app.windows["Printing"], "11-settings-printing")
        }
    }

    /// Edit mode (1.1). Window shots only; the change bar and Compare use a copy in the app's
    /// container (the simulated other app writes to it), never a repository file.
    @MainActor
    func testEditorScreenshots() {
        // A copy in the app's container (with its images), so the document is editable, not "Locked".
        app = XCUIApplication()
        app.launchArguments = ["-ProofsheetUITesting", "-ProofsheetWindowSize=1600x1000", "-ProofsheetEditCopy",
                               Self.fixtures.appending(path: "showcase/README.md").path]
        app.launch()
        let window = app.windows.firstMatch
        XCTAssertTrue(window.webViews.firstMatch.waitForExistence(timeout: 10))
        Thread.sleep(forTimeInterval: 1.5)
        setAppearance("Light")
        app.typeKey("e", modifierFlags: [.command, .shift])
        Thread.sleep(forTimeInterval: 2.5) // coloring and preview
        shot(window, "18-editor-light")
        setAppearance("Dark")
        Thread.sleep(forTimeInterval: 1.5)
        shot(window, "19-editor-dark")
        setAppearance("Light")
        app.typeKey("f", modifierFlags: [.command, .option, .shift])
        let find = app.windows["Find and Replace"]
        if find.waitForExistence(timeout: 5) {
            find.checkBoxes["Regular Expression"].click()
            find.textFields["RegexFindField"].click()
            find.textFields["RegexFindField"].typeText("(\\w+)\\.md")
            find.textFields["RegexReplaceField"].click()
            find.textFields["RegexReplaceField"].typeText("$1.markdown")
            Thread.sleep(forTimeInterval: 0.5)
            shot(find, "20-find-replace")
            find.buttons["Previous"].firstMatch.typeKey(.escape, modifierFlags: [])
        }
        app.typeKey("i", modifierFlags: [.command, .shift])
        let info = app.windows.matching(NSPredicate(format: "title BEGINSWITH 'Info'")).firstMatch
        if info.waitForExistence(timeout: 5) {
            Thread.sleep(forTimeInterval: 0.5)
            shot(info, "21-document-info")
        }
    }

    @MainActor
    func testChangeBarAndCompareScreenshots() {
        app = XCUIApplication()
        app.launchArguments = ["-ProofsheetUITesting", "-ProofsheetWindowSize=1400x900", "-ProofsheetEditCopy",
                               Self.fixtures.appending(path: "viewer/notes-demo.md").path]
        app.launch()
        let window = app.windows["notes-demo.md"]
        guard window.waitForExistence(timeout: 10), window.webViews.firstMatch.waitForExistence(timeout: 10) else { return XCTFail("no window") }
        Thread.sleep(forTimeInterval: 1.0)
        setAppearance("Light")
        app.typeKey("e", modifierFlags: [.command, .shift])
        let editor = app.textViews["MarkdownEditor"].firstMatch
        XCTAssertTrue(editor.waitForExistence(timeout: 5))
        editor.click()
        editor.typeKey(.downArrow, modifierFlags: .command)
        editor.typeText("A line I added while someone else edited the file.")
        app.typeKey("x", modifierFlags: [.command, .option, .control]) // another app saves the file
        if app.buttons["KeepMyVersion"].waitForExistence(timeout: 8) {
            Thread.sleep(forTimeInterval: 1.0)
            shot(window, "22-change-bar")
            app.buttons["CompareVersions"].click()
            let compare = app.windows["Compare: notes-demo.md"]
            if compare.waitForExistence(timeout: 5) {
                Thread.sleep(forTimeInterval: 0.5)
                shot(compare, "23-compare")
            }
        }
    }

    @MainActor
    func testAlertsAndDiagramGallery() {
        let window = launch("features/alerts.md", size: "1100x900")
        setAppearance("Light")
        shot(window, "12-alerts-light")
        setAppearance("Dark")
        shot(window, "13-alerts-dark")
    }
}
