import Foundation

/// Rendered comparison (spec §19.15): which top-level blocks of each side to tint, from the line
/// diff and the renderer's block source lines (`blockLines`, 1-based, -1 when unknown).
public enum BlockDiff {
    public enum Tint: String, Sendable, Equatable { case added, removed, changed }
    public enum Side: Sendable { case left, right }

    /// Block index → tint for one side. Lines only on the left are "removed", only on the right
    /// "added", on both but different "changed"; a block with more than one kind is "changed".
    /// Blank lines are skipped: they separate blocks and don't change the rendered page.
    public static func tints(rows: [LineDiff.Row], blockLines: [Int], lines: [String], side: Side) -> [Int: Tint] {
        var tints: [Int: Tint] = [:]
        for row in rows where row.kind != .same {
            guard let line = side == .left ? row.left : row.right, line < lines.count,
                  !lines[line].allSatisfy(\.isWhitespace),
                  let block = block(containing: line + 1, in: blockLines) else { continue }
            let tint: Tint = switch row.kind {
            case .removed: .removed
            case .added: .added
            default: .changed
            }
            if let existing = tints[block], existing != tint { tints[block] = .changed } else { tints[block] = tint }
        }
        return tints
    }

    /// The last block starting at or before `line`.
    static func block(containing line: Int, in blockLines: [Int]) -> Int? {
        var found: Int?
        for (index, start) in blockLines.enumerated() where start > 0 {
            if start <= line { found = index } else { break }
        }
        return found
    }

    /// The line on the other side matching `line` (1-based), for linked scrolling.
    public static func matchingLine(_ line: Double, rows: [LineDiff.Row], from side: Side) -> Double {
        let target = Int(line.rounded(.down)) - 1
        var best: Int?
        for row in rows {
            guard let here = side == .left ? row.left : row.right else { continue }
            if here > target { break }
            if let there = side == .left ? row.right : row.left { best = there }
        }
        return Double((best ?? 0) + 1) + (line - line.rounded(.down))
    }
}
