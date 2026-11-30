import Testing
@testable import MarkdownRenderKit

/// Typing rules for Edit mode (spec §18.2, §18.3).
@Suite struct EditorAssistTests {
    func newline(_ line: String, _ ending: String = "\n", lists: Bool = true) -> EditorAssist.NewlineAction {
        EditorAssist.newline(lineBeforeCursor: line, lineEnding: ending, continueLists: lists)
    }

    @Test func returnContinuesListMarkersOnTheNewLineOnly() {
        #expect(newline("- item") == .insert("\n- "))
        #expect(newline("  * nested") == .insert("\n  * "))
        #expect(newline("+ plus") == .insert("\n+ "))
        #expect(newline("- [x] done") == .insert("\n- [ ] "))
        #expect(newline("- [ ] todo") == .insert("\n- [ ] "))
        #expect(newline("1. first") == .insert("\n2. "))
        #expect(newline("9) ninth") == .insert("\n10) "))
        #expect(newline("   12. [X] task") == .insert("\n   13. [ ] "))
        #expect(newline("> quoted") == .insert("\n> "))
        #expect(newline("> - quoted item") == .insert("\n> - "))
        #expect(newline(">> deep") == .insert("\n>> "))
    }

    @Test func returnUsesTheFilesLineEnding() {
        #expect(newline("plain text", "\r\n") == .insert("\r\n"))
        #expect(newline("- item", "\r\n") == .insert("\r\n- "))
        #expect(newline("- item", "\r") == .insert("\r- "))
    }

    @Test func returnOnAnEmptyItemEndsTheList() {
        #expect(newline("- ") == .endList(markerLength: 2))
        #expect(newline("  - [ ] ") == .endList(markerLength: 8))
        #expect(newline("3. ") == .endList(markerLength: 3))
        #expect(newline("> ") == .endList(markerLength: 2))
    }

    @Test func nonListLinesAndTheOffSwitchInsertOnlyTheLineEnding() {
        #expect(newline("Just a paragraph") == .insert("\n"))
        #expect(newline("-no space") == .insert("\n"))
        #expect(newline("* * *") == .insert("\n"), "thematic break")
        #expect(newline("2026.") == .insert("\n"))
        #expect(newline("1234567890. too long") == .insert("\n"))
        #expect(newline("- item", lists: false) == .insert("\n"))
        #expect(newline("") == .insert("\n"))
    }

    @Test func tabFollowsTheFilesIndentation() {
        #expect(EditorAssist.indentation(of: "# Title\n\ntext\n") == .tabs)
        #expect(EditorAssist.indentation(of: "- a\n\t- b\n\t\t- c\n") == .tabs)
        #expect(EditorAssist.indentation(of: "- a\n  - b\n    - c\n") == .spaces(2))
        #expect(EditorAssist.indentation(of: "code:\n    let x = 1\n        nested\n") == .spaces(4))
        #expect(EditorAssist.indentation(of: "- a\r\n  - b\r\n") == .spaces(2))
        #expect(EditorAssist.Indentation.spaces(4).text == "    ")
    }

    @Test func invisibleMarksShowTabsTrailingSpacesAndLineEndings() {
        func marks(_ text: String) -> [String] { EditorAssist.invisibleMarks(in: text).map { "\($0.0)\($0.1)" } }
        #expect(marks("a\tb  \n") == ["1→", "3·", "4·", "5␊"])
        #expect(marks("two  spaces inside\r\n") == ["18␍␊"], "only trailing spaces are marked")
        #expect(marks("\tindent\r") == ["0→", "7␍"])
        #expect(marks("no ending") == [])
        #expect(marks("emoji 😀 \n") == ["8·", "9␊"], "UTF-16 offsets")
    }
}
