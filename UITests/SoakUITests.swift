import AppKit
import XCTest

/// Overnight soak (spec §18.7: 8 hours of scripted editing, no corrupted saves; leaks are
/// sampled by scripts/soak-ui.sh). Runs only when PROOFSHEET_UI_SOAK_MINUTES is set
/// (pass TEST_RUNNER_PROOFSHEET_UI_SOAK_MINUTES). After every save, the saved bytes must equal
/// the editor's text exactly. Since 1.3 it also ticks task boxes in the preview, pastes
/// spreadsheet cells as tables and types emoji shortcodes (spec §21.10).
final class SoakUITests: XCTestCase {
    @MainActor
    func testScriptedEditing() throws {
        guard let minutes = ProcessInfo.processInfo.environment["PROOFSHEET_UI_SOAK_MINUTES"].flatMap(Double.init) else {
            throw XCTSkip("set PROOFSHEET_UI_SOAK_MINUTES to run the soak")
        }
        continueAfterFailure = false
        let fixtures = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent().appending(path: "Fixtures")
        let directory = FileManager.default.temporaryDirectory.appending(path: "ui-soak-\(UUID().uuidString)", directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: directory) }
        let file = directory.appending(path: "soak.md")
        try Data(contentsOf: fixtures.appending(path: "showcase/README.md")).write(to: file)
        let app = XCUIApplication()
        app.launchArguments = ["-ProofsheetUITesting", "-ProofsheetEditCopy", file.path]
        app.launch()
        XCTAssertTrue(app.windows["soak.md"].waitForExistence(timeout: 15))
        app.typeKey("e", modifierFlags: [.command, .shift])
        let editor = app.textViews["MarkdownEditor"].firstMatch
        XCTAssertTrue(editor.waitForExistence(timeout: 10))
        editor.click()
        let state = app.descendants(matching: .any).matching(identifier: "ViewerState").firstMatch
        func savedToken() -> String? { (state.value as? String ?? "").split(separator: " ").first { $0.hasPrefix("saved=") }.map(String.init) }

        var generator = SystemRandomNumberGenerator()
        let words = ["Lorem ", "ipsum ", "**bold** ", "`code` ", "- item\n", "> quote\n", "| a | b |\n", "émoji 😀 ", "\t", "\n\n"]
        let deadline = Date().addingTimeInterval(minutes * 60)
        var saves = 0, rounds = 0
        let pasteboard = NSPasteboard.general
        defer { pasteboard.clearContents() }
        while Date() < deadline {
            switch Int.random(in: 0..<13, using: &generator) {
            case 0...5: editor.typeText(words.randomElement(using: &generator)!)
            case 6: editor.typeKey(.delete, modifierFlags: [])
            case 7: app.typeKey(["b", "i", "k"].randomElement(using: &generator)!, modifierFlags: .command) // Format commands
            case 8: app.typeKey("z", modifierFlags: .command)
            case 10: // tick a task box in the preview, then back to the editor
                let boxes = app.windows.firstMatch.webViews.firstMatch.checkBoxes
                if boxes.count > 0 {
                    let box = boxes.element(boundBy: Int.random(in: 0..<boxes.count, using: &generator))
                    if box.isHittable { box.click() }
                }
                editor.click()
            case 11: // spreadsheet cells paste as a table
                pasteboard.clearContents()
                let tsv = "Name\tQty\nApple\t\(Int.random(in: 1...99, using: &generator))\n"
                pasteboard.setString(tsv, forType: NSPasteboard.PasteboardType("public.utf8-tab-separated-values-text"))
                pasteboard.setString(tsv, forType: .string)
                app.typeKey("v", modifierFlags: .command)
            case 12: // an emoji shortcode: the list opens; a space closes it without inserting
                editor.typeText([":sm", ":ta", ":ro"].randomElement(using: &generator)!)
                editor.typeText(" ")
            default: editor.typeKey([.upArrow, .downArrow, .leftArrow, .rightArrow].randomElement(using: &generator)!, modifierFlags: [])
            }
            rounds += 1
            if rounds.isMultiple(of: 25) {
                let before = savedToken()
                app.typeKey("s", modifierFlags: .command)
                let wait = Date().addingTimeInterval(5)
                var token = savedToken()
                while Date() < wait, token == before { RunLoop.current.run(until: Date().addingTimeInterval(0.1)); token = savedToken() }
                if let token, token != before, let bytes = Data(base64Encoded: String(token.dropFirst(6))) {
                    let text = try XCTUnwrap(editor.value as? String)
                    XCTAssertEqual(bytes, Data(text.utf8), "save \(saves) differs from the editor's text")
                    saves += 1
                }
            }
        }
        print("UI SOAK \(minutes) min: \(rounds) actions, \(saves) verified saves")
        XCTAssertGreaterThan(saves, 0)
    }
}
