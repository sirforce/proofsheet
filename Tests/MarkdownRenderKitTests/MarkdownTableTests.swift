import Foundation
import Testing
@testable import MarkdownRenderKit

/// Table editing (spec §19.4, §19.18).
@Suite struct MarkdownTableTests {
    func apply(_ edits: [TextSearch.Edit], to text: String) -> String {
        let result = NSMutableString(string: text)
        for edit in edits.sorted(by: { $0.range.location > $1.range.location }) { result.replaceCharacters(in: edit.range, with: edit.replacement) }
        return result as String
    }

    func location(of marker: String, in text: String) -> Int { (text as NSString).range(of: marker).location }

    let doc = "Intro\n\n| Name | Value |\n| --- | :---: |\n| a | 1 |\n| b | 2 |\n\nAfter\n"

    @Test func findsTablesTheWayTheRendererDoes() throws {
        let table = try #require(MarkdownTable.table(in: doc, at: location(of: "| a", in: doc) + 2))
        #expect(table.rows.count == 4 && table.columnCount == 2)
        #expect(table.alignments == [.none, .center])
        #expect((doc as NSString).substring(with: table.range) == "| Name | Value |\n| --- | :---: |\n| a | 1 |\n| b | 2 |\n")
        #expect(MarkdownTable.table(in: doc, at: 2) == nil, "a paragraph isn't a table")
        #expect(MarkdownTable.table(in: "a | b\nc | d\n", at: 1) == nil, "no delimiter row: not a table")
        let fenced = "```\n| a | b |\n| - | - |\n```\n"
        #expect(MarkdownTable.table(in: fenced, at: 6) == nil, "a table in a code block isn't one")
    }

    @Test func rowsRebuildToTheirExactBytes() throws {
        for text in ["| a | b |\n|---|---|\n| 1 | 2 |", "a | b\n--|--\n1 | 2\n", "  | x \\| y | `c|d` |\r\n  |:-|-:|-|\r\n  | 1 | 2 | 3 |\r\n",
                     "| 日本 | 😀 |\n| --- | --- |\n| é | x |   \n"] {
            let table = try #require(MarkdownTable.table(in: text, at: 1), "\(text)")
            for row in table.rows {
                #expect(row.text(segments: row.segments) == (text as NSString).substring(with: row.range))
            }
        }
        // An escaped pipe is cell content; a pipe in a code span splits, as in GFM.
        let escaped = try #require(MarkdownTable.table(in: "| x \\| y | z |\n| - | - |\n", at: 1))
        #expect(escaped.columnCount == 2)
        let code = try #require(MarkdownTable.table(in: "| `c|d` |\n| - | - |\n", at: 1))
        #expect(code.columnCount == 2)
    }

    @Test func tabAndReturnMoveBetweenCells() throws {
        let table = try #require(MarkdownTable.table(in: doc, at: location(of: "Name", in: doc)))
        let ns = doc as NSString
        guard case .select(let value)? = table.move(from: location(of: "Name", in: doc), forward: true) else { Issue.record("no move"); return }
        #expect(ns.substring(with: value) == "Value")
        guard case .select(let a)? = table.move(from: location(of: "Value", in: doc), forward: true) else { Issue.record("no move"); return }
        #expect(ns.substring(with: a) == "a", "the delimiter row is skipped")
        #expect(table.move(from: location(of: "| 2", in: doc) + 2, forward: true) == .addRow)
        #expect(table.move(from: location(of: "Name", in: doc), forward: false) == nil)
        guard case .select(let back)? = table.move(from: location(of: "| a", in: doc) + 2, forward: false) else { Issue.record("no move"); return }
        #expect(ns.substring(with: back) == "Value")
        guard case .select(let down)? = table.moveDown(from: location(of: "Value", in: doc)) else { Issue.record("no move"); return }
        #expect(ns.substring(with: down) == "1")
        #expect(table.moveDown(from: location(of: "| b", in: doc) + 2) == .addRow)
    }

    @Test func rowCommandsKeepTheFinalNewlineState() throws {
        let text = "| A | B |\n| - | - |\n| 1 | 2 |"
        let table = try #require(MarkdownTable.table(in: text, at: 1))
        #expect(apply([table.insertRow(below: 2).edit], to: text) == "| A | B |\n| - | - |\n| 1 | 2 |\n|     |     |")
        #expect(apply([table.insertRow(above: 2)!], to: text) == "| A | B |\n| - | - |\n|     |     |\n| 1 | 2 |")
        #expect(apply([table.deleteRow(2)!], to: text) == "| A | B |\n| - | - |", "no final newline before or after")
        #expect(table.deleteRow(0) == nil && table.deleteRow(1) == nil, "the header and delimiter rows stay")
        let crlf = "| A |\r\n| - |\r\n| 1 |\r\n| 2 |\r\n"
        let crlfTable = try #require(MarkdownTable.table(in: crlf, at: 1))
        #expect(apply([crlfTable.deleteRow(2)!], to: crlf) == "| A |\r\n| - |\r\n| 2 |\r\n")
        #expect(apply([crlfTable.insertRow(below: 3).edit], to: crlf) == "| A |\r\n| - |\r\n| 1 |\r\n| 2 |\r\n|     |\r\n", "new rows use the file's line ending")
    }

    @Test func columnCommandsAndAlignment() throws {
        let text = "| A | B |\n| - | - |\n| 1 | 2 |\n"
        let table = try #require(MarkdownTable.table(in: text, at: 1))
        #expect(apply(table.insertColumn(at: 1), to: text) == "| A |     | B |\n| - | --- | - |\n| 1 |     | 2 |\n")
        #expect(apply(table.insertColumn(at: 2), to: text) == "| A | B |     |\n| - | - | --- |\n| 1 | 2 |     |\n")
        #expect(apply(table.deleteColumn(0), to: text) == "| B |\n| - |\n| 2 |\n")
        #expect(apply([table.align(column: 1, .right)!], to: text) == "| A | B |\n| - | --: |\n| 1 | 2 |\n".replacingOccurrences(of: "--:", with: "--:"))
        let wide = "| A | B |\n| ----- | ----- |\n| 1 | 2 |\n"
        let wideTable = try #require(MarkdownTable.table(in: wide, at: 1))
        #expect(apply([wideTable.align(column: 0, .center)!], to: wide) == "| A | B |\n| :---: | ----- |\n| 1 | 2 |\n", "only that delimiter cell changes, same width")
        #expect(apply([wideTable.align(column: 1, .left)!], to: wide) == "| A | B |\n| ----- | :---- |\n| 1 | 2 |\n")
    }

    @Test func alignColumnsUsesDisplayWidthAndKeepsEverythingElse() throws {
        let text = "| Name | Note |\r\n|:--|--:|\r\n| 日本 | a \\| b |\r\n| 😀 | x |\r\n| e\u{301} | longer text |\r\n"
        let table = try #require(MarkdownTable.table(in: text, at: 1))
        let aligned = apply(table.alignColumns(), to: text)
        #expect(aligned == "| Name | Note        |\r\n| :--- | ----------: |\r\n| 日本 | a \\| b      |\r\n| 😀   | x           |\r\n| e\u{301}    | longer text |\r\n")
        // Every row now has the same display width.
        let widths = aligned.components(separatedBy: "\r\n").filter { !$0.isEmpty }.map(DisplayWidth.of)
        #expect(Set(widths).count == 1, "\(widths)")
        // Aligning an aligned table changes nothing.
        let again = try #require(MarkdownTable.table(in: aligned, at: 1))
        #expect(again.alignColumns().isEmpty)
        // A row without a trailing pipe gets no trailing spaces.
        let open = "Name | Note\n--|--\nlong name | x\n"
        let openTable = try #require(MarkdownTable.table(in: open, at: 1))
        #expect(apply(openTable.alignColumns(), to: open) == "Name      | Note\n--------- | ----\nlong name | x\n")
    }

    @Test func displayWidths() {
        #expect(DisplayWidth.of("abc") == 3)
        #expect(DisplayWidth.of("日本語") == 6)
        #expect(DisplayWidth.of("😀") == 2)
        #expect(DisplayWidth.of("e\u{301}") == 1, "a combining accent adds nothing")
        #expect(DisplayWidth.of("a\u{200B}b") == 2, "zero-width space")
        #expect(DisplayWidth.of("❤️") == 2, "emoji presentation selector")
    }

    @Test func newTables() {
        #expect(MarkdownTable.newTable(columns: 2, rows: 1, lineEnding: "\n") == "| Column 1 | Column 2 |\n| -------- | -------- |\n|          |          |")
    }
}
