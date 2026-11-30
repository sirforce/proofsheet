import Testing
@testable import MarkdownRenderKit

/// Compare… (spec §18.5): side-by-side line diff.
@Suite struct LineDiffTests {
    /// Applies an edit script to `old` and returns the result (must equal `new`).
    func apply(_ edits: [LineDiff.Edit], _ old: [String], _ new: [String]) -> [String] {
        edits.compactMap { edit in
            switch edit.operation {
            case .equal: return old[edit.old!]
            case .insert: return new[edit.new!]
            case .delete: return nil
            }
        }
    }

    @Test func splitsLinesKeepingTheirEndings() {
        #expect(LineDiff.lines("a\nb\r\nc\rd") == ["a\n", "b\r\n", "c\r", "d"])
        #expect(LineDiff.lines("") == [])
        #expect(LineDiff.lines("\r\n\r\n") == ["\r\n", "\r\n"])
    }

    @Test func rowsPairChangesAndPadAdditionsAndRemovals() {
        let old = LineDiff.lines("one\ntwo\nthree\nfour\n")
        let new = LineDiff.lines("one\nTWO\nthree\nfour\nfive\n")
        let rows = LineDiff.rows(old, new)
        #expect(rows.map(\.kind) == [.same, .changed, .same, .same, .added])
        #expect(rows[4].left == nil && rows[4].right == 4)
        let removed = LineDiff.rows(LineDiff.lines("a\nb\nc\n"), LineDiff.lines("a\nc\n"))
        #expect(removed.map(\.kind) == [.same, .removed, .same])
    }

    @Test func lineEndingOnlyChangesShow() {
        #expect(LineDiff.rows(["a\n"], ["a\r\n"]).map(\.kind) == [.changed])
    }

    @Test func randomScriptsAreCorrect() {
        var generator = SeededGenerator(seed: 42)
        let vocabulary = ["a\n", "b\n", "c\n", "d\n", "e\r\n", "# h\n", "\n"]
        for _ in 0..<500 {
            let old = (0..<Int.random(in: 0...30, using: &generator)).map { _ in vocabulary.randomElement(using: &generator)! }
            let new = (0..<Int.random(in: 0...30, using: &generator)).map { _ in vocabulary.randomElement(using: &generator)! }
            let edits = LineDiff.diff(old, new)
            #expect(apply(edits, old, new) == new)
            #expect(edits.filter { $0.operation != .insert }.map { $0.old! } == Array(old.indices), "every old line once, in order")
        }
    }

    @Test func largeFilesWithFewChangesAreFast() {
        let old = (0..<50_000).map { "line \($0)\n" }
        var new = old
        new[10] = "changed\n"
        new.insert("inserted\n", at: 30_000)
        new.remove(at: 45_000)
        let clock = ContinuousClock()
        var rows: [LineDiff.Row] = []
        let elapsed = clock.measure { rows = LineDiff.rows(old, new) }
        #expect(rows.filter { $0.kind != .same }.count == 3)
        #expect(elapsed < .milliseconds(500), "\(elapsed)")
    }
}
