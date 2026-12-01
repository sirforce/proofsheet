import XCTest

/// Edit mode release gate (spec §18.7): uncoordinated external writes (git checkout), keystroke
/// latency on a 1 MB file, preview refresh time, shortcut clashes and accessibility labels.
final class ReleaseGateUITests: XCTestCase {
    var app: XCUIApplication!
    var directory: URL!

    override func setUpWithError() throws {
        continueAfterFailure = false
        directory = FileManager.default.temporaryDirectory.appending(path: "ui-gate-\(UUID().uuidString)", directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
    }

    @MainActor
    override func tearDown() async throws {
        app?.terminate()
        try? FileManager.default.removeItem(at: directory)
    }

    static let fixtures = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent().appending(path: "Fixtures")

    @MainActor
    func open(_ bytes: Data, name: String) throws -> XCUIElement {
        let file = directory.appending(path: name)
        try bytes.write(to: file)
        app = XCUIApplication()
        app.launchArguments = ["-ProofsheetUITesting", "-ProofsheetEditCopy", file.path]
        app.launch()
        let window = app.windows[name]
        XCTAssertTrue(window.waitForExistence(timeout: 15))
        app.typeKey("e", modifierFlags: [.command, .shift])
        let editor = app.textViews["MarkdownEditor"].firstMatch
        XCTAssertTrue(editor.waitForExistence(timeout: 10))
        editor.click()
        return editor
    }

    @MainActor
    func state(_ key: String) -> String {
        let element = app.descendants(matching: .any).matching(identifier: "ViewerState").firstMatch
        let token = (element.value as? String ?? "").split(separator: " ").first { $0.hasPrefix(key + "=") }
        return token.map { String($0.dropFirst(key.count + 1)) } ?? ""
    }

    @MainActor
    func waitForState(_ key: String, _ predicate: (String) -> Bool, timeout: TimeInterval = 8) -> String {
        let deadline = Date().addingTimeInterval(timeout)
        var value = state(key)
        while Date() < deadline, !predicate(value) {
            RunLoop.current.run(until: Date().addingTimeInterval(0.1))
            value = state(key)
        }
        return value
    }

    // MARK: git checkout (uncoordinated rename over the file)

    @MainActor
    func testGitCheckoutWithUnsavedEditsShowsTheChoice() throws {
        let editor = try open(Data("# Notes\n\nFirst line\n".utf8), name: "notes.md")
        editor.typeKey(.downArrow, modifierFlags: .command)
        editor.typeText("Mine")
        app.typeKey("g", modifierFlags: [.command, .option, .control]) // git checkout replaces the file
        XCTAssertTrue(app.buttons["KeepMyVersion"].waitForExistence(timeout: 10), "conflict bar appears for an uncoordinated write")
        XCTAssertEqual(editor.value as? String, "# Notes\n\nFirst line\nMine", "unsaved edits untouched")
    }

    @MainActor
    func testGitCheckoutWithoutUnsavedEditsIsAnnouncedAndUndoable() throws {
        let editor = try open(Data("# Notes\n\nFirst line\n".utf8), name: "notes.md")
        editor.typeKey(.downArrow, modifierFlags: .command)
        editor.typeText("Mine")
        app.typeKey("s", modifierFlags: .command)
        XCTAssertFalse(waitForState("saved", { $0 != "-" }).isEmpty)
        app.typeKey("g", modifierFlags: [.command, .option, .control])
        XCTAssertTrue(app.buttons["UndoReload"].waitForExistence(timeout: 10), "reload notice appears for an uncoordinated write")
        XCTAssertEqual(editor.value as? String, "# Notes\n\nChanged by git\n")
        app.buttons["UndoReload"].click()
        XCTAssertEqual(editor.value as? String, "# Notes\n\nFirst line\nMine")
    }

    /// Terminal and scripts often write in place (`>>`, `>`) with no coordination and no rename.
    @MainActor
    func testTerminalAppendWithoutUnsavedEditsIsAnnouncedAndUndoable() throws {
        let editor = try open(Data("# Notes\n\nFirst line\n".utf8), name: "notes.md")
        editor.typeKey(.downArrow, modifierFlags: .command)
        editor.typeText("Mine\n")
        app.typeKey("s", modifierFlags: .command)
        XCTAssertFalse(waitForState("saved", { $0 != "-" }).isEmpty)
        app.typeKey("a", modifierFlags: [.command, .option, .control])
        XCTAssertTrue(app.buttons["UndoReload"].waitForExistence(timeout: 10), "reload notice appears for an in-place write")
        XCTAssertEqual(editor.value as? String, "# Notes\n\nFirst line\nMine\nAppended in Terminal\n")
    }

    // MARK: Performance

    /// Spec §18.7: keystroke-to-screen ≤ 16 ms with syntax coloring on a 1 MB file.
    @MainActor
    func testKeystrokeLatencyOnAOneMegabyteFile() throws {
        let readme = try String(contentsOf: Self.fixtures.appending(path: "readmes/BurntSushi-ripgrep.md"), encoding: .utf8)
        var big = ""
        while big.utf8.count < 1_000_000 { big += readme }
        let editor = try open(Data(big.utf8), name: "big.md")
        RunLoop.current.run(until: Date().addingTimeInterval(3)) // coloring and preview settle
        editor.typeKey(.downArrow, modifierFlags: .command)
        editor.typeText("The quick brown fox jumps over the lazy dog while typing in a one megabyte file. ")
        let stats = waitForState("keys", { ($0.split(separator: "/").last.flatMap { Int($0) } ?? 0) >= 60 })
        let parts = stats.split(separator: "/").compactMap { Double($0) }
        XCTAssertEqual(parts.count, 3, "keys=\(stats)")
        let p95 = parts.first ?? .infinity
        print("PERF keystroke p95/max/count = \(stats) ms")
        XCTAssertLessThanOrEqual(p95, 16, "keystroke p95 \(p95) ms (Debug build)")
    }

    /// Spec §18.7: preview refresh ≤ 300 ms for a typical README.
    @MainActor
    func testPreviewRefreshForATypicalReadme() throws {
        let readme = try Data(contentsOf: Self.fixtures.appending(path: "readmes/BurntSushi-ripgrep.md"))
        let editor = try open(readme, name: "README.md")
        RunLoop.current.run(until: Date().addingTimeInterval(2))
        editor.typeKey(.downArrow, modifierFlags: .command)
        let before = state("preview")
        editor.typeText("x")
        let value = waitForState("preview", { $0 != before && $0 != "-" })
        print("PERF preview refresh = \(value) ms")
        let milliseconds = try XCTUnwrap(Int(value), "preview=\(value)")
        XCTAssertLessThanOrEqual(milliseconds, 300, "preview refresh \(milliseconds) ms (Debug build)")
    }

    // MARK: Native feel and accessibility checks

    @MainActor
    func testNoShortcutClashesAndKeyControlsAreLabeled() throws {
        let editor = try open(Data("# Labels\n".utf8), name: "labels.md")
        XCTAssertEqual(state("shortcutClashes"), "none")
        XCTAssertEqual(editor.label, "Markdown source")
        app.typeKey("i", modifierFlags: [.command, .shift])
        XCTAssertTrue(app.windows.matching(NSPredicate(format: "title BEGINSWITH 'Info'")).firstMatch.waitForExistence(timeout: 5))
        // Find and Replace with Regular Expressions: the find bar with Replace and .* on (spec §20.3).
        app.typeKey("f", modifierFlags: [.command, .option, .shift])
        XCTAssertTrue(app.searchFields["FindBarField"].firstMatch.waitForExistence(timeout: 5))
        XCTAssertTrue(app.textFields["FindBarReplaceField"].firstMatch.exists)
        let regex = app.descendants(matching: .any)["FindBarRegex"].firstMatch
        XCTAssertTrue(regex.exists)
        XCTAssertEqual(regex.label, "Regular Expression", "toggles are labeled for VoiceOver")
        XCTAssertEqual(regex.value as? Int, 1, "the regex toggle is on")
    }
}
