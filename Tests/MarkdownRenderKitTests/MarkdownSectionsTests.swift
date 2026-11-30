import Foundation
import Testing
@testable import MarkdownRenderKit

/// Outline in the editor (spec §19.5): sections and moving them byte for byte.
@Suite struct MarkdownSectionsTests {
    func apply(_ edit: TextSearch.Edit?, to text: String) -> String? {
        guard let edit else { return nil }
        return (text as NSString).replacingCharacters(in: edit.range, with: edit.replacement)
    }

    let doc = """
        ---
        title: x
        ---
        Intro

        # One
        one

        ## One A
        a
        ```
        # not a heading
        ```
        ## One B
        - # in a list
        b

        # Two
        two
        """

    @Test func findsTopLevelSectionsOnly() {
        let sections = MarkdownSections.sections(in: doc)
        #expect(sections.map(\.line) == [6, 9, 14, 18], "front matter, code and list headings don't count")
        #expect(sections.map(\.level) == [1, 2, 2, 1])
        let ns = doc as NSString
        #expect(ns.substring(with: sections[1].range).hasPrefix("## One A\n") && ns.substring(with: sections[1].range).hasSuffix("```\n"))
        #expect(ns.substring(with: sections[0].range).hasSuffix("b\n\n"), "# One runs to # Two")
        #expect(MarkdownSections.section(containing: ns.range(of: "two").location, in: doc)?.line == 18)
        #expect(MarkdownSections.section(containing: 2, in: doc) == nil, "before the first heading")
    }

    @Test func movesSiblingsWithTheirChildren() throws {
        let moved = try #require(apply(MarkdownSections.move(sectionAt: 18, by: -1, in: doc), to: doc))
        #expect(moved.contains("Intro\n\n# Two\ntwo\n\n# One\none\n"), "the blank line between sections stays between them")
        #expect(!moved.hasSuffix("\n"), "the file still ends without a newline")
        #expect(moved.hasSuffix("## One A\na\n```\n# not a heading\n```\n## One B\n- # in a list\nb"), "children move with their heading")
        #expect(Array(moved.utf16).sorted() == Array(doc.utf16).sorted(), "the same characters, only rearranged")
        // And back down again restores the original exactly.
        let back = try #require(apply(MarkdownSections.move(sectionAt: 6, by: 1, in: moved), to: moved))
        #expect(back == doc)

        let b = try #require(apply(MarkdownSections.move(sectionAt: 14, by: -1, in: doc), to: doc))
        #expect(b.contains("## One B\n- # in a list\nb\n## One A\na\n```\n# not a heading\n```\n\n# Two"), "the blank line before # Two stays there")
        #expect(MarkdownSections.move(sectionAt: 9, by: -1, in: doc) == nil, "can't move above its parent's first child")
        #expect(MarkdownSections.move(sectionAt: 14, by: 1, in: doc) == nil, "can't leave its parent")
        #expect(MarkdownSections.move(sectionAt: 6, by: -1, in: doc) == nil)
    }

    @Test func keepsLineEndingsAndMovesSeveralSteps() throws {
        let crlf = "# A\r\na\r\n# B\r\nb\r\n# C\r\nc\r\n"
        #expect(apply(MarkdownSections.move(sectionAt: 5, by: -2, in: crlf), to: crlf) == "# C\r\nc\r\n# A\r\na\r\n# B\r\nb\r\n")
        #expect(apply(MarkdownSections.move(sectionAt: 1, by: 2, in: crlf), to: crlf) == "# B\r\nb\r\n# C\r\nc\r\n# A\r\na\r\n")
        #expect(MarkdownSections.moved(sectionAt: 1, by: 2, in: crlf)?.line == 5, "the heading's new line")
        #expect(MarkdownSections.steps(moving: 1, before: nil, in: crlf) == 2)
        #expect(MarkdownSections.steps(moving: 5, before: 1, in: crlf) == -2)
        #expect(MarkdownSections.steps(moving: 3, before: 5, in: crlf) == nil, "already there")
        let edit = try #require(MarkdownSections.move(sectionAt: 3, by: 1, in: crlf))
        #expect(edit.range.location >= 8, "the edit covers only the two sections")
    }
}
