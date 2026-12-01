import Foundation
import Testing
@testable import MarkdownRenderKit

/// Rendered comparison (spec §19.15): which blocks to tint, and linked scrolling.
@Suite struct BlockDiffTests {
    @Test func tintsFollowTheLineDiff() {
        let old = "# Title\n\nSame paragraph.\n\nOld paragraph.\n\nRemoved paragraph.\n"
        let new = "# Title\n\nSame paragraph.\n\nNew paragraph.\n\nAdded paragraph.\n"
        let rows = LineDiff.rows(LineDiff.lines(old), LineDiff.lines(new))
        let renderer = MarkdownRenderer(options: .init(profile: .fileView))
        let left = BlockDiff.tints(rows: rows, blockLines: renderer.render(old).blockLines, lines: LineDiff.lines(old), side: .left)
        let right = BlockDiff.tints(rows: rows, blockLines: renderer.render(new).blockLines, lines: LineDiff.lines(new), side: .right)
        #expect(left[0] == nil && left[1] == nil, "unchanged blocks aren't tinted")
        #expect(left[2] == .changed && right[2] == .changed)
        #expect(left[3] != nil && right[3] != nil)
    }

    @Test func onlyOneSideIsAddedOrRemoved() {
        let old = LineDiff.lines("a\n\nb\n"), new = LineDiff.lines("a\n\nb\n\nc\n")
        let rows = LineDiff.rows(old, new)
        let right = BlockDiff.tints(rows: rows, blockLines: [1, 3, 5], lines: new, side: .right)
        #expect(right == [2: .added], "the new blank line doesn't tint b")
        let left = BlockDiff.tints(rows: rows, blockLines: [1, 3], lines: old, side: .left)
        #expect(left.isEmpty)
    }

    @Test func matchingLinesForLinkedScrolling() {
        let rows = LineDiff.rows(LineDiff.lines("a\nb\nc\nd\n"), LineDiff.lines("x\na\nb\nc\nd\n"))
        #expect(BlockDiff.matchingLine(3, rows: rows, from: .left) == 4, "line 3 on the left is line 4 on the right")
        #expect(BlockDiff.matchingLine(4.5, rows: rows, from: .right) == 3.5)
    }
}
