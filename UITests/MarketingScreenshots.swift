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
        app.typeKey("f", modifierFlags: .command) // the find bar (1.2)
        window.searchFields["FindBarField"].typeText("render")
        Thread.sleep(forTimeInterval: 1.0)
        shot(window, "07-find")
        window.searchFields["FindBarField"].typeKey(.escape, modifierFlags: [])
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
        // Find and Replace with Regular Expressions: the find bar with Replace and .* on (1.2).
        app.typeKey("f", modifierFlags: [.command, .option, .shift])
        let find = window.searchFields["FindBarField"]
        if find.waitForExistence(timeout: 5) {
            find.typeText("(\\w+) diagrams")
            let replace = window.textFields["FindBarReplaceField"]
            replace.click()
            replace.typeText("$1 charts")
            Thread.sleep(forTimeInterval: 0.8)
            shot(window, "20-find-replace")
            replace.typeKey(.escape, modifierFlags: [])
        }
        app.typeKey("i", modifierFlags: [.command, .shift])
        let info = app.windows.matching(NSPredicate(format: "title BEGINSWITH 'Info'")).firstMatch
        if info.waitForExistence(timeout: 5) {
            Thread.sleep(forTimeInterval: 0.5)
            shot(info, "21-document-info")
        }
    }

    /// 1.2: folder window, Search pane, Open Quickly, Issues, cursor marker, Properties.
    /// A copy of the demo folder in the app's container (never a repository file).
    @MainActor
    func testFolderScreenshots() {
        app = XCUIApplication()
        app.launchArguments = ["-ProofsheetUITesting", "-ProofsheetWindowSize=1600x1000", "-ProofsheetEditFolderCopy",
                               Self.fixtures.appending(path: "marketing-folder/atlas").path]
        app.launch()
        let window = app.windows.firstMatch
        guard window.waitForExistence(timeout: 10), window.webViews.firstMatch.waitForExistence(timeout: 10) else { return XCTFail("no folder window") }
        Thread.sleep(forTimeInterval: 2.0)
        setAppearance("Light")
        let files = app.outlines["FilesSidebar"]
        func open(_ name: String) {
            let row = files.descendants(matching: .any).matching(NSPredicate(format: "label == %@ OR value == %@", name, name)).firstMatch
            if row.waitForExistence(timeout: 5) { row.click() }
            Thread.sleep(forTimeInterval: 1.5)
        }
        // Expand docs/ and its folders so the tree shows.
        for folder in ["docs", "guide", "api"] {
            let row = files.descendants(matching: .any).matching(NSPredicate(format: "label == %@ OR value == %@", folder, folder)).firstMatch
            if row.waitForExistence(timeout: 3) { row.click(); app.typeKey(.rightArrow, modifierFlags: []) }
        }
        open("README.md")
        shot(window, "24-folder-window")

        // Dark, with a diagram.
        open("deployment.md")
        setAppearance("Dark")
        shot(window, "25-folder-dark")
        setAppearance("Light")

        // Search pane with a replacement previewed inline.
        app.typeKey("f", modifierFlags: [.command, .shift])
        let field = app.searchFields["FolderSearchField"]
        if field.waitForExistence(timeout: 5) {
            field.typeText("API key")
            app.descendants(matching: .any)["FolderReplaceToggle"].click()
            let replacement = app.textFields["FolderReplaceField"]
            if replacement.waitForExistence(timeout: 3) {
                replacement.click()
                replacement.typeText("access token")
            }
            Thread.sleep(forTimeInterval: 1.5)
            shot(window, "26-search-pane")
            app.descendants(matching: .any)["FolderSearchClose"].click()
        }

        // Open Quickly.
        open("README.md")
        app.typeKey("o", modifierFlags: [.command, .shift])
        let quick = app.textFields["OpenQuicklyField"]
        if quick.waitForExistence(timeout: 5) {
            quick.typeText("conf")
            Thread.sleep(forTimeInterval: 1.0)
            shot(window, "27-open-quickly")
            quick.typeKey(.escape, modifierFlags: [])
        }

        // Issues: links and style for the whole folder.
        app.typeKey("l", modifierFlags: [.command, .option])
        let issues = app.windows.matching(NSPredicate(format: "title BEGINSWITH 'Issues'")).firstMatch
        if issues.waitForExistence(timeout: 5) {
            Thread.sleep(forTimeInterval: 2.0)
            shot(issues, "28-issues")
            issues.typeKey("w", modifierFlags: .command)
        }

        // Edit mode: the cursor marker and Properties.
        open("configuration.md")
        app.typeKey("e", modifierFlags: [.command, .shift])
        let editor = window.textViews["MarkdownEditor"]
        if editor.waitForExistence(timeout: 5) {
            editor.click()
            app.typeKey("l", modifierFlags: .command) // Go to Line: the cache_size row
            let line = app.textFields["GoToLineField"]
            if line.waitForExistence(timeout: 3) { line.typeText("17\r") }
            editor.typeKey(.rightArrow, modifierFlags: .command)
            Thread.sleep(forTimeInterval: 1.5)
            shot(window, "29-cursor-marker")
            app.typeKey("p", modifierFlags: [.command, .option])
            Thread.sleep(forTimeInterval: 1.0)
            shot(window, "30-properties")
        }
    }

    /// 1.3 workspace: git marks and Linked From, a code block's Copy button, the rendered
    /// comparison with the last commit, and the link-update preview after a rename. Uses a git
    /// copy of the marketing folder made by the test (the app reads it in place).
    @MainActor
    func testWorkspaceScreenshots() throws {
        let base = FileManager.default.homeDirectoryForCurrentUser.appending(path: "Library/Caches/ProofsheetShots-\(UUID().uuidString)", directoryHint: .isDirectory)
        let repo = base.appending(path: "atlas", directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: base, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: base) }
        try FileManager.default.copyItem(at: Self.fixtures.appending(path: "marketing-folder/atlas"), to: repo)
        func git(_ arguments: String...) throws {
            let process = Process()
            // The real binary: /usr/bin/git runs xcrun, which refuses to run in the (sandboxed) test runner.
            let candidates = ["/Applications/Xcode.app/Contents/Developer/usr/bin/git", "/Library/Developer/CommandLineTools/usr/bin/git", "/opt/homebrew/bin/git"]
            process.executableURL = URL(fileURLWithPath: try XCTUnwrap(candidates.first { FileManager.default.isExecutableFile(atPath: $0) }))
            process.arguments = arguments
            process.currentDirectoryURL = repo
            process.environment = ["GIT_AUTHOR_NAME": "Atlas", "GIT_AUTHOR_EMAIL": "docs@example.invalid", "GIT_COMMITTER_NAME": "Atlas",
                                   "GIT_COMMITTER_EMAIL": "docs@example.invalid", "HOME": base.path, "PATH": "/usr/bin:/bin"]
            try process.run()
            process.waitUntilExit()
        }
        try git("init", "-q", "-b", "main")
        try git("add", "-A")
        try git("commit", "-q", "-m", "Docs")
        // Work in progress: an edited guide, a new page.
        let guide = repo.appending(path: "docs/getting-started.md")
        var text = try String(contentsOf: guide, encoding: .utf8)
        text = text.replacingOccurrences(of: "## Get an API key\n\nCreate an API key in the dashboard and keep it out of source control:",
                                         with: "## Get an API key\n\nCreate an API key in **Settings ▸ Keys**. Keys are secrets: keep them out of source control and rotate them every 90 days:")
        text += "\n> [!TIP]\n> Set `ATLAS_REGION=eu` to keep requests in the EU.\n"
        try Data(text.utf8).write(to: guide)
        try Data("# Scaling\n\nRun one Atlas worker per CPU core. See [Deployment](deployment.md).\n".utf8).write(to: repo.appending(path: "docs/guide/scaling.md"))

        app = XCUIApplication()
        app.launchArguments = ["-ProofsheetUITesting", "-ProofsheetWindowSize=1600x1000", "-ProofsheetOpenFolder", repo.path]
        app.launch()
        let window = app.windows.firstMatch
        guard window.waitForExistence(timeout: 10), window.webViews.firstMatch.waitForExistence(timeout: 10) else { return XCTFail("no folder window") }
        _ = app.toolbars.menuButtons["Appearance"].waitForExistence(timeout: 15)
        Thread.sleep(forTimeInterval: 2.0)
        setAppearance("Light")
        let files = app.outlines["FilesSidebar"]
        func row(_ name: String) -> XCUIElement {
            files.descendants(matching: .any).matching(NSPredicate(format: "label BEGINSWITH %@ OR value == %@", name, name)).firstMatch
        }
        for folder in ["docs", "guide", "api"] {
            if row(folder).waitForExistence(timeout: 3) { row(folder).click(); app.typeKey(.rightArrow, modifierFlags: []) }
        }
        if row("getting-started.md").waitForExistence(timeout: 5) { row("getting-started.md").click() }
        Thread.sleep(forTimeInterval: 2.5) // git status, backlinks, rendering
        shot(window, "31-git-backlinks")

        // A code block's Copy button, on hover.
        let code = window.webViews.firstMatch.staticTexts.matching(NSPredicate(format: "value CONTAINS %@ OR label CONTAINS %@", "brew install", "brew install")).firstMatch
        if code.waitForExistence(timeout: 3) {
            code.hover()
            Thread.sleep(forTimeInterval: 0.6)
            shot(window, "33-copy-button")
        }

        // Compare With the last commit, rendered.
        app.menuBars.menuBarItems["File"].click()
        app.menuBars.menuItems["Compare With…"].click()
        if app.staticTexts["CompareSummary"].firstMatch.waitForExistence(timeout: 10) {
            app.radioButtons["Rendered"].click()
            Thread.sleep(forTimeInterval: 2.5)
            let compare = app.windows.matching(NSPredicate(format: "title BEGINSWITH 'Compare'")).firstMatch
            shot(compare.exists ? compare : window, "32-compare-rendered")
            compare.typeKey("w", modifierFlags: .command)
        }

    }

    /// Rename with the link-update preview (an editable copy: renaming writes in the folder).
    @MainActor
    func testLinkUpdateScreenshot() {
        app = XCUIApplication()
        app.launchArguments = ["-ProofsheetUITesting", "-ProofsheetWindowSize=1600x1000", "-ProofsheetEditFolderCopy",
                               Self.fixtures.appending(path: "marketing-folder/atlas").path]
        app.launch()
        let window = app.windows.firstMatch
        guard window.waitForExistence(timeout: 10), window.webViews.firstMatch.waitForExistence(timeout: 10) else { return XCTFail("no folder window") }
        _ = app.toolbars.menuButtons["Appearance"].waitForExistence(timeout: 15)
        Thread.sleep(forTimeInterval: 2.0)
        setAppearance("Light")
        let files = app.outlines["FilesSidebar"]
        func row(_ name: String) -> XCUIElement {
            files.descendants(matching: .any).matching(NSPredicate(format: "label BEGINSWITH %@ OR value == %@", name, name)).firstMatch
        }
        for folder in ["docs", "guide"] {
            if row(folder).waitForExistence(timeout: 3) { row(folder).click(); app.typeKey(.rightArrow, modifierFlags: []) }
        }
        guard row("configuration.md").waitForExistence(timeout: 5) else { return XCTFail("no configuration.md row") }
        row("configuration.md").rightClick()
        app.menuItems["Rename"].click()
        let field = files.textFields["RenameField"]
        guard field.waitForExistence(timeout: 3) else { return XCTFail("no rename field") }
        field.typeText("settings\r")
        guard app.buttons["ConfirmReplace"].waitForExistence(timeout: 8) else { return XCTFail("no link-update preview") }
        Thread.sleep(forTimeInterval: 0.8)
        shot(window, "34-link-updates")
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
