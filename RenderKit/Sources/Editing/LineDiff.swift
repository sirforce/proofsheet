import Foundation

/// Line diff for "Compare…" when a file changed on disk while it had unsaved edits (spec §18.5).
/// Myers' O(ND) algorithm on the lines between the common prefix and suffix. Lines are compared
/// including their line endings, so an ending-only change shows as a changed line.
public enum LineDiff {
    public enum Operation: Sendable, Equatable { case equal, delete, insert }

    public struct Edit: Sendable, Equatable {
        public var operation: Operation
        /// Index in the old lines (equal, delete).
        public var old: Int?
        /// Index in the new lines (equal, insert).
        public var new: Int?
    }

    /// One row of a side-by-side view. `nil` on a side is a filler line.
    public struct Row: Sendable, Equatable {
        public enum Kind: Sendable, Equatable { case same, changed, removed, added }
        public var left: Int?
        public var right: Int?
        public var kind: Kind
    }

    /// Splits text into lines that keep their endings (LF, CRLF or CR).
    public static func lines(_ text: String) -> [String] {
        var lines: [String] = []
        var current = String.UnicodeScalarView()
        var previousCR = false
        for scalar in text.unicodeScalars {
            if previousCR {
                previousCR = false
                if scalar == "\n" { current.append(scalar); lines.append(String(current)); current = .init(); continue }
                lines.append(String(current)); current = .init()
            }
            current.append(scalar)
            if scalar == "\r" { previousCR = true }
            else if scalar == "\n" { lines.append(String(current)); current = .init() }
        }
        if !current.isEmpty { lines.append(String(current)) }
        return lines
    }

    /// The edit script turning `old` into `new`.
    public static func diff(_ old: [String], _ new: [String]) -> [Edit] {
        // Compare by identity numbers (exact code points), not by String's canonical equivalence.
        var ids: [[UInt16]: Int] = [:]
        func id(_ line: String) -> Int {
            let key = Array(line.utf16)
            if let existing = ids[key] { return existing }
            ids[key] = ids.count
            return ids.count - 1
        }
        let a = old.map(id), b = new.map(id)
        var prefix = 0
        while prefix < a.count, prefix < b.count, a[prefix] == b[prefix] { prefix += 1 }
        var suffix = 0
        while suffix < a.count - prefix, suffix < b.count - prefix, a[a.count - 1 - suffix] == b[b.count - 1 - suffix] { suffix += 1 }

        var edits = (0..<prefix).map { Edit(operation: .equal, old: $0, new: $0) }
        edits += myers(Array(a[prefix..<(a.count - suffix)]), Array(b[prefix..<(b.count - suffix)]), offsetA: prefix, offsetB: prefix)
        edits += (0..<suffix).map { Edit(operation: .equal, old: a.count - suffix + $0, new: b.count - suffix + $0) }
        return edits
    }

    /// Myers' greedy diff with a trace for backtracking (memory grows with the edit distance, so
    /// it is capped). Inputs differing in more than `limit` lines fall back to "delete all,
    /// insert all", which is still a correct script.
    private static func myers(_ a: [Int], _ b: [Int], offsetA: Int, offsetB: Int, limit: Int = 1_000) -> [Edit] {
        let n = a.count, m = b.count
        if n == 0 { return (0..<m).map { Edit(operation: .insert, old: nil, new: offsetB + $0) } }
        if m == 0 { return (0..<n).map { Edit(operation: .delete, old: offsetA + $0, new: nil) } }
        let maxD = min(n + m, limit)
        let offset = maxD + 1
        var v = [Int](repeating: 0, count: 2 * maxD + 3)
        var trace: [[Int]] = []
        var found = false
        outer: for d in 0...maxD {
            trace.append(v)
            for k in stride(from: -d, through: d, by: 2) {
                var x: Int
                if k == -d || (k != d && v[offset + k - 1] < v[offset + k + 1]) { x = v[offset + k + 1] } else { x = v[offset + k - 1] + 1 }
                var y = x - k
                while x < n, y < m, a[x] == b[y] { x += 1; y += 1 }
                v[offset + k] = x
                if x >= n, y >= m { found = true; break outer }
            }
        }
        guard found else {
            return (0..<n).map { Edit(operation: .delete, old: offsetA + $0, new: nil) }
                + (0..<m).map { Edit(operation: .insert, old: nil, new: offsetB + $0) }
        }
        // Backtrack from (n, m).
        var edits: [Edit] = []
        var x = n, y = m
        for d in stride(from: trace.count - 1, through: 0, by: -1) {
            let v = trace[d]
            let k = x - y
            let previousK: Int
            if k == -d || (k != d && v[offset + k - 1] < v[offset + k + 1]) { previousK = k + 1 } else { previousK = k - 1 }
            let previousX = v[offset + previousK]
            let previousY = previousX - previousK
            while x > previousX, y > previousY {
                edits.append(Edit(operation: .equal, old: offsetA + x - 1, new: offsetB + y - 1))
                x -= 1; y -= 1
            }
            if d > 0 {
                if x == previousX { edits.append(Edit(operation: .insert, old: nil, new: offsetB + y - 1)) }
                else { edits.append(Edit(operation: .delete, old: offsetA + x - 1, new: nil)) }
            }
            x = previousX; y = previousY
        }
        return edits.reversed()
    }

    /// Side-by-side rows: equal lines pair up; a run of deletions next to insertions pairs as
    /// changed lines, and the rest get filler lines on the other side.
    public static func rows(_ old: [String], _ new: [String]) -> [Row] {
        let edits = diff(old, new)
        var rows: [Row] = []
        var index = 0
        while index < edits.count {
            if edits[index].operation == .equal {
                rows.append(Row(left: edits[index].old, right: edits[index].new, kind: .same))
                index += 1
                continue
            }
            var deletes: [Int] = [], inserts: [Int] = []
            while index < edits.count, edits[index].operation != .equal {
                if edits[index].operation == .delete, let old = edits[index].old { deletes.append(old) }
                if edits[index].operation == .insert, let new = edits[index].new { inserts.append(new) }
                index += 1
            }
            for pair in 0..<max(deletes.count, inserts.count) {
                let left = pair < deletes.count ? deletes[pair] : nil
                let right = pair < inserts.count ? inserts[pair] : nil
                rows.append(Row(left: left, right: right, kind: left != nil && right != nil ? .changed : (left != nil ? .removed : .added)))
            }
        }
        return rows
    }
}
