import Foundation

/// Paste as Table (spec §21.7): tab-separated text (Numbers, Excel, Google Sheets) or CSV with
/// two or more columns becomes a GFM table. The first row is the header; pipes and line breaks
/// in cells are escaped; columns are padded as Align Columns does (19.4).
public enum TablePaste {
    /// Rows of cells from delimited text, with quoted fields ("a, b", "say ""hi""", line breaks
    /// inside quotes). nil unless at least two columns.
    public static func rows(from text: String) -> [[String]]? {
        let normalized = text.replacingOccurrences(of: "\r\n", with: "\n").replacingOccurrences(of: "\r", with: "\n")
        guard let firstLine = normalized.split(separator: "\n", omittingEmptySubsequences: true).first else { return nil }
        let delimiter: Character = firstLine.contains("\t") ? "\t" : ","
        var rows: [[String]] = []
        var row: [String] = []
        var field = ""
        var quoted = false
        var atFieldStart = true
        var iterator = Array(normalized).makeIterator()
        var pending: Character? = nil
        func next() -> Character? {
            if let character = pending { pending = nil; return character }
            return iterator.next()
        }
        while let character = next() {
            if quoted {
                if character == "\"" {
                    if let following = next() {
                        if following == "\"" { field.append("\"") } else { quoted = false; pending = following }
                    } else {
                        quoted = false
                    }
                } else {
                    field.append(character)
                }
                continue
            }
            switch character {
            case "\"" where atFieldStart:
                quoted = true
                atFieldStart = false
            case delimiter:
                row.append(field)
                field = ""
                atFieldStart = true
            case "\n":
                row.append(field)
                rows.append(row)
                row = []
                field = ""
                atFieldStart = true
            default:
                field.append(character)
                atFieldStart = false
            }
        }
        if !field.isEmpty || !row.isEmpty { row.append(field); rows.append(row) }
        rows = rows.filter { !($0.count == 1 && $0[0].trimmingCharacters(in: .whitespaces).isEmpty) }
        guard let columns = rows.map(\.count).max(), columns >= 2, !rows.isEmpty else { return nil }
        return rows.map { $0 + Array(repeating: "", count: columns - $0.count) }
    }

    /// The table as Markdown (lines joined with `\n`, no trailing newline), or nil when the text
    /// isn't a table.
    public static func markdown(from text: String) -> String? {
        guard let rows = rows(from: text) else { return nil }
        let cells = rows.map { $0.map(escape) }
        let columns = cells[0].count
        var widths = Array(repeating: 3, count: columns)
        for row in cells { for (column, cell) in row.enumerated() { widths[column] = max(widths[column], DisplayWidth.of(cell)) } }
        func line(_ row: [String]) -> String {
            "| " + row.enumerated().map { column, cell in cell + String(repeating: " ", count: max(0, widths[column] - DisplayWidth.of(cell))) }
                .joined(separator: " | ") + " |"
        }
        var lines = [line(cells[0]), "| " + widths.map { String(repeating: "-", count: $0) }.joined(separator: " | ") + " |"]
        lines += cells.dropFirst().map(line)
        return lines.joined(separator: "\n")
    }

    static func escape(_ cell: String) -> String {
        cell.trimmingCharacters(in: .whitespaces)
            .replacingOccurrences(of: "\\", with: "\\\\")
            .replacingOccurrences(of: "|", with: "\\|")
            .replacingOccurrences(of: "\r\n", with: "<br>")
            .replacingOccurrences(of: "\n", with: "<br>")
    }
}
