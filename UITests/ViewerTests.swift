import AppKit
import XCTest

/// Viewer flows (spec §14): open file, TOC navigation, zoom, find, Show Source, links.
final class ViewerTests: XCTestCase {
    static let fixtures = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
        .appending(path: "Fixtures/viewer")

    var app: XCUIApplication!

    override func setUp() {
        continueAfterFailure = false
    }

    @MainActor
    override func tearDown() async throws {
        app?.terminate()
    }

    @MainActor
    func launch(_ fixture: String) -> XCUIElement {
        app = XCUIApplication()
        app.launchArguments = ["-ProofsheetUITesting", "-ProofsheetOpen", Self.fixtures.appending(path: fixture).path]
        app.launch()
        let window = app.windows.firstMatch
        XCTAssertTrue(window.waitForExistence(timeout: 10))
        return window
    }

    @MainActor
    func state(_ window: XCUIElement) -> String {
        window.descendants(matching: .any)["ViewerState"].value as? String ?? ""
    }

    @MainActor
    func waitForState(_ window: XCUIElement, containing text: String, timeout: TimeInterval = 5) -> Bool {
        let deadline = Date().addingTimeInterval(timeout)
        while Date() < deadline {
            if state(window).contains(text) { return true }
            RunLoop.current.run(until: Date().addingTimeInterval(0.1))
        }
        return false
    }

    @MainActor
    func attachScreenshot(_ name: String) {
        let attachment = XCTAttachment(screenshot: app.windows.firstMatch.screenshot())
        attachment.name = name
        attachment.lifetime = .keepAlways
        add(attachment)
    }

    @MainActor
    func testOpensDocumentWithTitleAndContent() {
        let window = launch("navigation.md")
        XCTAssertTrue(waitForState(window, containing: "zoom=100"))
        XCTAssertEqual(window.title, "navigation.md")
        XCTAssertTrue(window.webViews.firstMatch.staticTexts["Viewer test document"].waitForExistence(timeout: 5))
        attachScreenshot("document")
    }

    /// Jumps within a file (Contents) add places; Back returns to where the page was.
    @MainActor
    func testBackReturnsAfterAJumpWithinTheFile() {
        let window = launch("long.md")
        XCTAssertTrue(waitForState(window, containing: "zoom=100"))
        app.typeKey("s", modifierFlags: [.command, .control]) // Show Sidebar
        let toc = window.outlines["TableOfContents"]
        XCTAssertTrue(toc.waitForExistence(timeout: 5))
        let row = toc.staticTexts["Section 20"]
        XCTAssertTrue(row.waitForExistence(timeout: 5))
        row.click()
        XCTAssertTrue(waitForState(window, containing: "section=section-20"), state(window))
        XCTAssertTrue(waitForState(window, containing: "history=1/0"), state(window))
        app.typeKey("[", modifierFlags: .command)
        XCTAssertTrue(waitForState(window, containing: "history=0/1"), state(window))
        let deadline = Date().addingTimeInterval(5)
        while Date() < deadline, state(window).contains("section=section-20") { RunLoop.current.run(until: Date().addingTimeInterval(0.1)) }
        XCTAssertTrue(state(window).contains("section=long-document") || state(window).contains("section=section-1 ") || state(window).contains("section=- "),
                      "back at the top: \(state(window))")
        app.typeKey("]", modifierFlags: .command)
        XCTAssertTrue(waitForState(window, containing: "section=section-20"), state(window))
    }

    /// Open Quickly in a single-file window searches the file's folder (spec §20.4).
    @MainActor
    func testOpenQuicklyInASingleFileWindow() {
        let window = launch("long.md")
        XCTAssertTrue(waitForState(window, containing: "zoom=100"))
        app.typeKey("o", modifierFlags: [.command, .shift])
        let field = app.textFields["OpenQuicklyField"]
        XCTAssertTrue(field.waitForExistence(timeout: 5))
        field.typeText("#section 20")
        let quick = app.descendants(matching: .any).matching(identifier: "OpenQuicklyState").firstMatch
        let deadline = Date().addingTimeInterval(10)
        while Date() < deadline, !((quick.value as? String ?? "").contains("selected=heading:long.md:")) { RunLoop.current.run(until: Date().addingTimeInterval(0.1)) }
        XCTAssertTrue((quick.value as? String ?? "").contains("selected=heading:long.md:"), quick.value as? String ?? "")
        field.typeKey(.return, modifierFlags: [])
        XCTAssertTrue(waitForState(window, containing: "section=section-20"), state(window))

        // Another file of the folder opens in its own window.
        app.typeKey("o", modifierFlags: [.command, .shift])
        XCTAssertTrue(field.waitForExistence(timeout: 5))
        field.typeText("sibling")
        let next = Date().addingTimeInterval(10)
        while Date() < next, !((quick.value as? String ?? "").contains("selected=file:sibling.md")) { RunLoop.current.run(until: Date().addingTimeInterval(0.1)) }
        XCTAssertTrue((quick.value as? String ?? "").contains("selected=file:sibling.md"), quick.value as? String ?? "")
        field.typeKey(.return, modifierFlags: [])
        XCTAssertTrue(app.windows.matching(NSPredicate(format: "title CONTAINS %@", "sibling")).firstMatch.waitForExistence(timeout: 10))
    }

    @MainActor
    func testTableOfContentsNavigation() {
        let window = launch("long.md")
        XCTAssertTrue(waitForState(window, containing: "zoom=100"))
        app.typeKey("s", modifierFlags: [.command, .control]) // Show Sidebar
        let toc = window.outlines["TableOfContents"]
        XCTAssertTrue(toc.waitForExistence(timeout: 5))
        let row = toc.staticTexts["Section 20"]
        XCTAssertTrue(row.waitForExistence(timeout: 5))
        row.click()
        XCTAssertTrue(waitForState(window, containing: "section=section-20"), state(window))
        attachScreenshot("toc")
    }

    @MainActor
    func testZoomCommands() {
        let window = launch("navigation.md")
        XCTAssertTrue(waitForState(window, containing: "zoom=100"))
        app.typeKey("=", modifierFlags: .command) // ⌘= is the unshifted Zoom In
        XCTAssertTrue(waitForState(window, containing: "zoom=110"), state(window))
        app.typeKey("-", modifierFlags: .command)
        app.typeKey("-", modifierFlags: .command)
        XCTAssertTrue(waitForState(window, containing: "zoom=90"), state(window))
        app.typeKey("0", modifierFlags: .command)
        XCTAssertTrue(waitForState(window, containing: "zoom=100"), state(window))
    }

    @MainActor
    func testFindCountsAndSteps() {
        let window = launch("navigation.md")
        XCTAssertTrue(waitForState(window, containing: "zoom=100"))
        app.typeKey("f", modifierFlags: .command)                // the find bar (spec §20.3)
        let search = window.searchFields["FindBarField"]
        XCTAssertTrue(search.waitForExistence(timeout: 5))
        search.typeText("zebra")
        XCTAssertTrue(waitForState(window, containing: "/3"), state(window))
        let first = state(window)
        XCTAssertTrue(first.contains("/3"), first)
        app.typeKey("g", modifierFlags: .command) // Find Next while the search field has focus
        let deadline = Date().addingTimeInterval(3)
        while state(window) == first && Date() < deadline { RunLoop.current.run(until: Date().addingTimeInterval(0.1)) }
        XCTAssertNotEqual(state(window), first)
        XCTAssertTrue((window.staticTexts["FindBarCount"].value as? String ?? "").hasSuffix("of 3"))
        search.typeKey(.escape, modifierFlags: [])
        XCTAssertFalse(window.searchFields["FindBarField"].waitForExistence(timeout: 1), "Esc closes the bar")
        attachScreenshot("find")
    }

    /// Appearance toolbar menu: Auto / Light / Dark, applied immediately and remembered.
    @MainActor
    func testAppearanceMenu() {
        let window = launch("navigation.md")
        XCTAssertTrue(waitForState(window, containing: "zoom=100"))
        func choose(_ title: String) {
            let menuButton = app.toolbars.menuButtons["Appearance"]
            XCTAssertTrue(menuButton.waitForExistence(timeout: 5))
            let item = menuButton.menuItems[title]
            for _ in 0..<3 where !item.exists {
                menuButton.click()
                _ = item.waitForExistence(timeout: 2)
            }
            XCTAssertTrue(item.exists)
            item.click()
        }
        choose("Dark")
        XCTAssertTrue(waitForState(window, containing: "appearance=dark"), state(window))
        choose("Light")
        XCTAssertTrue(waitForState(window, containing: "appearance=light"), state(window))
        attachScreenshot("appearance")
        // Remembered across launches.
        app.terminate()
        let relaunched = launchKeepingSettings("navigation.md")
        XCTAssertTrue(waitForState(relaunched, containing: "appearance=light"), state(relaunched))
    }

    @MainActor
    func launchKeepingSettings(_ fixture: String) -> XCUIElement {
        app = XCUIApplication()
        app.launchArguments = ["-ProofsheetUITesting", "-ProofsheetKeepTestSettings", "-ProofsheetOpen", Self.fixtures.appending(path: fixture).path]
        app.launch()
        let window = app.windows.firstMatch
        XCTAssertTrue(window.waitForExistence(timeout: 10))
        return window
    }

    @MainActor
    func testShowSource() {
        let window = launch("navigation.md")
        XCTAssertTrue(waitForState(window, containing: "zoom=100"))
        app.typeKey("u", modifierFlags: [.command, .option])
        XCTAssertTrue(waitForState(window, containing: "source=true"))
        let source = window.textViews["SourceText"]
        XCTAssertTrue(source.waitForExistence(timeout: 5))
        XCTAssertTrue((source.value as? String)?.hasPrefix("# Viewer test document") == true)
    }

    @MainActor
    func testRelativeMarkdownLinkOpensDocument() {
        let window = launch("navigation.md")
        XCTAssertTrue(waitForState(window, containing: "zoom=100"))
        window.webViews.firstMatch.links["Sibling document"].click()
        XCTAssertTrue(app.windows["sibling.md"].waitForExistence(timeout: 10) || app.tabs["sibling.md"].exists)
    }
}

final class ViewerLifecycleTests: XCTestCase {
    var app: XCUIApplication!

    @MainActor
    override func tearDown() async throws {
        app?.terminate()
    }

    /// Live reload (spec §7): editing the file on disk re-renders without a prompt.
    @MainActor
    func testLiveReload() throws {
        // The UI test runner is sandboxed; its temporary folder is writable for it and lies
        // under the home folder, which the app may read (read-only home exception).
        let dir = FileManager.default.temporaryDirectory.appending(path: "ui-live-reload", directoryHint: .isDirectory)
        try? FileManager.default.removeItem(at: dir)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        let file = dir.appending(path: "live.md")
        try "# Before edit\n\nOriginal text.\n".write(to: file, atomically: true, encoding: .utf8)

        app = XCUIApplication()
        app.launchArguments = ["-ProofsheetUITesting", "-ProofsheetOpen", file.path]
        app.launch()
        let web = app.windows.firstMatch.webViews.firstMatch
        XCTAssertTrue(web.staticTexts["Before edit"].waitForExistence(timeout: 10))

        try "# After edit\n\nChanged on disk.\n".write(to: file, atomically: true, encoding: .utf8)
        XCTAssertTrue(web.staticTexts["After edit"].waitForExistence(timeout: 10))
    }

    /// Settings window (spec §13) with toolbar tabs.
    @MainActor
    func testSettingsWindow() {
        app = XCUIApplication()
        app.launchArguments = ["-ProofsheetUITesting"]
        app.launch()
        app.activate()
        app.menuBars.menuBarItems.element(boundBy: 1).click()
        app.menuBars.menuItems["Settings…"].click()
        let settings = app.windows["General"]
        XCTAssertTrue(settings.waitForExistence(timeout: 5))
        for tab in ["General", "Rendering", "Editor", "Printing", "Quick Look"] {
            XCTAssertTrue(settings.toolbars.buttons[tab].exists, tab)
        }
        settings.toolbars.buttons["Rendering"].click()
        XCTAssertTrue(app.windows["Rendering"].waitForExistence(timeout: 5))
        let toggle = app.windows["Rendering"].descendants(matching: .any)["Render Mermaid diagrams"]
        XCTAssertTrue(toggle.waitForExistence(timeout: 5))
    }

    /// Owner report: Proofsheet ▸ Acknowledgements crashed (the window's document was freed).
    /// Open it, use the menus (validation touches the document), close it, open it again.
    @MainActor
    func testAcknowledgementsOpensAndReopens() {
        app = XCUIApplication()
        app.launchArguments = ["-ProofsheetUITesting"]
        app.launch()
        app.activate()
        for _ in 0..<2 {
            app.menuBars.menuBarItems.element(boundBy: 1).click()
            app.menuBars.menuItems["Acknowledgements"].click()
            let window = app.windows["Acknowledgements"]
            XCTAssertTrue(window.waitForExistence(timeout: 10))
            XCTAssertTrue(window.webViews.firstMatch.waitForExistence(timeout: 10))
            RunLoop.current.run(until: Date().addingTimeInterval(1))
            app.menuBars.menuBarItems["File"].click() // validates every item against the document
            app.typeKey(.escape, modifierFlags: [])
            app.menuBars.menuBarItems["View"].click()
            app.typeKey(.escape, modifierFlags: [])
            XCTAssertEqual(app.state, .runningForeground, "still running")
            window.typeKey("w", modifierFlags: .command)
            RunLoop.current.run(until: Date().addingTimeInterval(1))
            XCTAssertEqual(app.state, .runningForeground, "still running after closing")
        }
    }
}

final class PrintUITests: XCTestCase {
    var app: XCUIApplication!

    @MainActor
    override func tearDown() async throws {
        app?.terminate()
    }

    @MainActor
    func open(_ fixture: String) throws -> (XCUIElement, URL) {
        let dir = FileManager.default.temporaryDirectory.appending(path: "ui-print-\(UUID().uuidString)", directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        let file = dir.appending(path: fixture)
        try FileManager.default.copyItem(at: ViewerTests.fixtures.appending(path: fixture), to: file)
        app = XCUIApplication()
        app.launchArguments = ["-ProofsheetUITesting", "-ProofsheetOpen", file.path]
        app.launch()
        let window = app.windows.firstMatch
        XCTAssertTrue(window.webViews.firstMatch.waitForExistence(timeout: 10))
        return (window, dir)
    }

    /// Print sheet (spec §8): native panel with preview and Proofsheet's options incl. margins.
    @MainActor
    func testPrintSheetShowsOptionsAndMargins() throws {
        let (window, _) = try open("long.md")
        app.typeKey("p", modifierFlags: .command)
        let sheet = window.sheets.firstMatch
        XCTAssertTrue(sheet.waitForExistence(timeout: 15))
        let margins = sheet.popUpButtons["Margins"]
        if !margins.waitForExistence(timeout: 5) {
            // Older panels collapse details; expand them.
            sheet.buttons["Show Details"].firstMatch.click()
        }
        XCTAssertTrue(margins.waitForExistence(timeout: 10))
        XCTAssertTrue(sheet.checkBoxes["Use light appearance"].exists)
        XCTAssertTrue(sheet.checkBoxes["Print headers and footers"].exists)
        // Never type into the print sheet: Return would press Print. (Margin changes are covered
        // by PrintTests; the app also forces print-to-file in UI-testing mode.)
        XCTAssertTrue((margins.value as? String)?.hasPrefix("Normal") == true, "\(margins.value ?? "nil")")
        let attachment = XCTAttachment(screenshot: window.screenshot())
        attachment.name = "print-sheet"
        attachment.lifetime = .keepAlways
        add(attachment)
        sheet.buttons["Cancel"].click()
        XCTAssertFalse(sheet.waitForExistence(timeout: 2))
    }

    /// Changing margins in the print sheet updates its live preview (owner report: it didn't).
    @MainActor
    func testPrintPreviewFollowsMargins() throws {
        let (window, _) = try open("reflow.md")
        app.typeKey("p", modifierFlags: .command)
        let sheet = window.sheets.firstMatch
        XCTAssertTrue(sheet.waitForExistence(timeout: 15))
        let margins = sheet.popUpButtons["Margins"]
        if !margins.waitForExistence(timeout: 5) { sheet.buttons["Show Details"].firstMatch.click() }
        XCTAssertTrue(margins.waitForExistence(timeout: 10))
        // Measure the first preview page in a screenshot: how far the text starts from the
        // page's left edge, as a fraction of the page width (0.5 in ≈ 0.08, 1 in ≈ 0.16).
        func leftMarginFraction() -> Double {
            RunLoop.current.run(until: Date().addingTimeInterval(3))
            let shot = sheet.screenshot().image
            let attachment = XCTAttachment(image: shot)
            attachment.lifetime = .keepAlways
            add(attachment)
            let image = shot.cgImage(forProposedRect: nil, context: nil, hints: nil)!
            let rep = NSBitmapImageRep(cgImage: image)
            func luminance(_ x: Int, _ y: Int) -> Double {
                guard let c = rep.colorAt(x: x, y: y)?.usingColorSpace(.deviceRGB) else { return 0 }
                return 0.3 * c.redComponent + 0.59 * c.greenComponent + 0.11 * c.blueComponent
            }
            let width = rep.pixelsWide, height = rep.pixelsHigh
            // The preview rail is on the left: find the first page's white edges on a row near its top.
            let row = height / 12
            guard let pageLeft = (0..<width / 2).first(where: { luminance($0, row) > 0.97 }) else { return -1 }
            // The page ends where the panel's dark background starts (a run of dark pixels, not a glyph).
            let pageRight = (pageLeft..<width - 12).first(where: { x in (0..<12).allSatisfy { luminance(x + $0, row) < 0.35 } }) ?? pageLeft
            let pageWidth = Double(pageRight - pageLeft)
            guard pageWidth > 50 else { return -1 }
            // Leftmost text pixel in the page's body (below the header, above the page badge).
            var textLeft = pageRight
            for y in stride(from: height / 10, to: height / 4, by: 2) {
                if let x = (pageLeft..<pageRight).first(where: { luminance($0, y) < 0.6 }) { textLeft = min(textLeft, x) }
            }
            return Double(textLeft - pageLeft) / pageWidth
        }
        let before = leftMarginFraction()
        // Clicks only — never type into the print sheet (Return would press Print).
        margins.click()
        sheet.menuItems.matching(NSPredicate(format: "title BEGINSWITH 'Wide'")).firstMatch.click()
        XCTAssertTrue((margins.value as? String)?.hasPrefix("Wide") == true, "\(margins.value ?? "nil")")
        let after = leftMarginFraction()
        XCTAssertGreaterThan(before, 0.03, "couldn't measure the preview")
        XCTAssertGreaterThan(after, before * 1.6, "Preview left margin: \(before) of the page width with Normal, \(after) with Wide")
        sheet.buttons["Cancel"].click()
        XCTAssertFalse(sheet.waitForExistence(timeout: 2))
    }

    /// Print Section… from the table of contents (spec §8): prints one section only.
    @MainActor
    func testPrintSectionFromSidebar() throws {
        let (window, _) = try open("long.md")
        app.typeKey("s", modifierFlags: [.command, .control])
        let row = window.outlines["TableOfContents"].staticTexts["Section 3"]
        XCTAssertTrue(row.waitForExistence(timeout: 5))
        row.rightClick()
        app.menuItems["Print Section…"].click()
        let sheet = window.sheets.firstMatch
        XCTAssertTrue(sheet.waitForExistence(timeout: 15))
        // Only the section is printed: it fits on one page (the whole document is 9).
        let state = window.descendants(matching: .any)["ViewerState"].value as? String ?? ""
        XCTAssertTrue(state.contains("print=section:1"), state)
        sheet.buttons["Cancel"].click()
    }

    /// Copy as Rich Text from the preview (spec §19.11).
    @MainActor
    func testCopyAsRichTextFromThePreview() throws {
        let (window, _) = try open("long.md")
        let page = window.webViews.firstMatch
        page.click()
        page.typeKey("a", modifierFlags: .command)
        app.typeKey("c", modifierFlags: [.command, .option])
        let state = window.descendants(matching: .any)["ViewerState"]
        let deadline = Date().addingTimeInterval(15)
        while !((state.value as? String)?.contains("export=copy:") ?? false) && Date() < deadline {
            RunLoop.current.run(until: Date().addingTimeInterval(0.2))
        }
        let value = state.value as? String ?? ""
        XCTAssertTrue(value.contains("export=copy:html+rtf+utf8-plain-text+markdown:"), value)
    }

    /// The Shortcuts actions (spec §19.14), run through their App Intents perform() hooks.
    @MainActor
    func testShortcutsActionsRun() throws {
        let (window, _) = try open("long.md")
        app.menuBars.menuBarItems["View"].click()
        app.menuBars.menuItems["Run Shortcuts Actions Self-Test"].click()
        let state = window.descendants(matching: .any)["ViewerState"]
        let deadline = Date().addingTimeInterval(60)
        while !((state.value as? String)?.contains("export=intents=") ?? false) && Date() < deadline {
            RunLoop.current.run(until: Date().addingTimeInterval(0.3))
        }
        XCTAssertTrue((state.value as? String ?? "").contains("export=intents=9/9"), state.value as? String ?? "")
    }

    /// Export as Word (spec §19.12).
    @MainActor
    func testExportAsWord() throws {
        let (window, _) = try open("long.md")
        app.menuBars.menuBarItems["File"].click()
        app.menuBars.menuItems["Export As"].click()
        app.menuBars.menuItems["Word Document…"].click()
        let state = window.descendants(matching: .any)["ViewerState"]
        let deadline = Date().addingTimeInterval(20)
        while !((state.value as? String)?.contains("export=docx:") ?? false) && Date() < deadline {
            RunLoop.current.run(until: Date().addingTimeInterval(0.2))
        }
        XCTAssertTrue((state.value as? String ?? "").contains("export=docx:"), state.value as? String ?? "")
    }

    /// Export as EPUB (spec §19.12).
    @MainActor
    func testExportAsEPUB() throws {
        let (window, _) = try open("long.md")
        app.menuBars.menuBarItems["File"].click()
        app.menuBars.menuItems["Export As"].click()
        app.menuBars.menuItems["Export As"].menuItems["EPUB…"].click() // Export Folder As has one too
        let state = window.descendants(matching: .any)["ViewerState"]
        let deadline = Date().addingTimeInterval(20)
        while !((state.value as? String)?.contains("export=epub:") ?? false) && Date() < deadline {
            RunLoop.current.run(until: Date().addingTimeInterval(0.2))
        }
        XCTAssertTrue((state.value as? String ?? "").contains("export=epub:"), state.value as? String ?? "")
    }

    /// Export as HTML (spec §19.10): one static file, no script.
    @MainActor
    func testExportAsHTML() throws {
        let (window, _) = try open("long.md")
        app.menuBars.menuBarItems["File"].click()
        app.menuBars.menuItems["Export As"].click()
        app.menuBars.menuItems["HTML…"].click()
        // UI-testing mode exports without the save panel and reports the result.
        let state = window.descendants(matching: .any)["ViewerState"]
        let deadline = Date().addingTimeInterval(20)
        while !((state.value as? String)?.contains("export=html:") ?? false) && Date() < deadline {
            RunLoop.current.run(until: Date().addingTimeInterval(0.2))
        }
        let value = state.value as? String ?? ""
        XCTAssertTrue(value.contains("export=html:"), value)
        XCTAssertTrue(value.contains(":static"), "no script in the exported file: \(value)")
    }

    /// Export as PDF (spec §8): save sheet next to the source, writes a PDF.
    @MainActor
    func testExportAsPDF() throws {
        let (window, _) = try open("long.md")
        app.menuBars.menuBarItems["File"].click()
        app.menuBars.menuItems["Export As"].click()
        app.menuBars.menuItems["Export As"].menuItems["PDF…"].click() // Export Folder As has one too
        // UI-testing mode exports without the (system-hosted) save panel and reports the result.
        let state = window.descendants(matching: .any)["ViewerState"]
        let deadline = Date().addingTimeInterval(20)
        while !((state.value as? String)?.contains("export=pages:") ?? false) && Date() < deadline {
            RunLoop.current.run(until: Date().addingTimeInterval(0.2))
        }
        let value = state.value as? String ?? ""
        XCTAssertTrue(value.contains("export=pages:"), value)
        XCTAssertFalse(value.contains("outline:0"), value) // bookmarks were added
    }
}
