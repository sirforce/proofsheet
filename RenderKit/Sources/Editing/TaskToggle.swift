import Foundation

/// Clickable task boxes (spec §21.6): the one character to change in the source when the
/// preview's box for the list item starting at `line` is clicked.
public enum TaskToggle {
    /// The range of the box's mark (the space or `x` inside `[ ]`) and its new value, or nil
    /// when the line no longer holds a task box in the state the preview showed.
    public static func edit(in text: String, line: Int, wasChecked: Bool) -> (range: NSRange, replacement: String)? {
        let lines = SourceLines(text)
        guard line >= 1, line <= lines.lines.count else { return nil }
        let entry = lines.lines[line - 1]
        let characters = Array(entry.text.utf16)
        var index = 0
        func skipSpaces() { while index < characters.count, characters[index] == 0x20 || characters[index] == 0x09 { index += 1 } }
        skipSpaces()
        // Block quote markers before the list item.
        while index < characters.count, characters[index] == 0x3E { index += 1; skipSpaces() } // ">"
        guard index < characters.count else { return nil }
        // The list marker: -, * or +, or a number and . or ).
        if [0x2D, 0x2A, 0x2B].contains(characters[index]) {
            index += 1
        } else {
            let start = index
            while index < characters.count, (0x30...0x39).contains(characters[index]), index - start < 9 { index += 1 }
            guard index > start, index < characters.count, characters[index] == 0x2E || characters[index] == 0x29 else { return nil }
            index += 1
        }
        let afterMarker = index
        skipSpaces()
        guard index > afterMarker, index + 3 <= characters.count, characters[index] == 0x5B, characters[index + 2] == 0x5D else { return nil } // "[", "]"
        // The box must be followed by whitespace or end the line (as GitHub requires).
        guard index + 3 == characters.count || characters[index + 3] == 0x20 || characters[index + 3] == 0x09 else { return nil }
        let mark = characters[index + 1]
        let checked: Bool
        switch mark {
        case 0x20: checked = false
        case 0x78, 0x58: checked = true // x, X
        default: return nil
        }
        guard checked == wasChecked else { return nil }
        return (NSRange(location: entry.start + index + 1, length: 1), checked ? " " : "x")
    }
}
