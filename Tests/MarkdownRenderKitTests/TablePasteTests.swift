import Foundation
import Testing
@testable import MarkdownRenderKit

@Suite struct TablePasteTests {
    @Test func spreadsheetTSVBecomesAnAlignedTable() {
        let tsv = "Name\tQty\tNote\nApple\t3\tred | green\nKiwi\t12\t\"two\nlines\"\n"
        #expect(TablePaste.markdown(from: tsv) == """
        | Name  | Qty | Note         |
        | ----- | --- | ------------ |
        | Apple | 3   | red \\| green |
        | Kiwi  | 12  | two<br>lines |
        """)
    }

    @Test func csvWithQuotesAndRaggedRows() {
        let csv = "city,country\r\n\"Paris, TX\",USA\r\n\"Say \"\"hi\"\"\"\r\nOslo,Norway,extra\r\n"
        let rows = TablePaste.rows(from: csv)
        #expect(rows == [["city", "country", ""], ["Paris, TX", "USA", ""], ["Say \"hi\"", "", ""], ["Oslo", "Norway", "extra"]])
        let table = TablePaste.markdown(from: csv) ?? ""
        #expect(table.hasPrefix("| city      | country |       |\n| --------- | ------- | ----- |"))
    }

    @Test func notATable() {
        #expect(TablePaste.rows(from: "Just a sentence.\nAnother one.") == nil)
        #expect(TablePaste.markdown(from: "") == nil)
    }

    @Test func pastedTableRendersAsATable() throws {
        let table = try #require(TablePaste.markdown(from: "a\tb\n1\t2|3\n"))
        let html = MarkdownRenderer(options: .init(profile: .fileView)).render(table).html
        #expect(html.contains("<table") && html.contains(">2|3</td>"))
    }
}
