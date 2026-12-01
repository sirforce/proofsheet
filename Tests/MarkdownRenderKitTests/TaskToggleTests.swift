import Foundation
import Testing
@testable import MarkdownRenderKit

@Suite struct TaskToggleTests {
    func toggled(_ text: String, line: Int, wasChecked: Bool) -> String? {
        guard let edit = TaskToggle.edit(in: text, line: line, wasChecked: wasChecked) else { return nil }
        return (text as NSString).replacingCharacters(in: edit.range, with: edit.replacement)
    }

    @Test func togglesOneCharacter() {
        let text = "# Tasks\n\n- [ ] one\n- [x] two\n* [X] three\n1. [ ] four\n2) [ ]\n> - [ ] quoted\n  - [ ] nested\n"
        #expect(toggled(text, line: 3, wasChecked: false) == text.replacingOccurrences(of: "- [ ] one", with: "- [x] one"))
        #expect(toggled(text, line: 4, wasChecked: true) == text.replacingOccurrences(of: "- [x] two", with: "- [ ] two"))
        #expect(toggled(text, line: 5, wasChecked: true) == text.replacingOccurrences(of: "* [X] three", with: "* [ ] three"))
        #expect(toggled(text, line: 6, wasChecked: false) == text.replacingOccurrences(of: "1. [ ] four", with: "1. [x] four"))
        #expect(toggled(text, line: 7, wasChecked: false) == text.replacingOccurrences(of: "2) [ ]", with: "2) [x]"))
        #expect(toggled(text, line: 8, wasChecked: false) == text.replacingOccurrences(of: "> - [ ] quoted", with: "> - [x] quoted"))
        #expect(toggled(text, line: 9, wasChecked: false) == text.replacingOccurrences(of: "  - [ ] nested", with: "  - [x] nested"))
    }

    @Test func refusesWhenTheSourceChangedUnderIt() {
        let text = "- [x] done\n- plain item\n-[ ] no space\n- [ ]tight\nParagraph [ ] text\n"
        #expect(TaskToggle.edit(in: text, line: 1, wasChecked: false) == nil, "the preview showed it unchecked")
        #expect(TaskToggle.edit(in: text, line: 2, wasChecked: false) == nil)
        #expect(TaskToggle.edit(in: text, line: 3, wasChecked: false) == nil)
        #expect(TaskToggle.edit(in: text, line: 4, wasChecked: false) == nil)
        #expect(TaskToggle.edit(in: text, line: 5, wasChecked: false) == nil)
        #expect(TaskToggle.edit(in: text, line: 99, wasChecked: false) == nil)
    }

    @Test func utf16Offsets() {
        let text = "Ünïcødé 🎉\n- [ ] après\n"
        #expect(toggled(text, line: 2, wasChecked: false) == "Ünïcødé 🎉\n- [x] après\n")
    }
}
