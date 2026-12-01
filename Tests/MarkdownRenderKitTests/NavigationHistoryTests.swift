import Foundation
import Testing
@testable import MarkdownRenderKit

/// Back and forward (spec §20.5).
@Suite struct NavigationHistoryTests {
    func place(_ path: String, _ line: Double = 1, cursor: Int? = nil) -> NavigationPlace {
        NavigationPlace(path: path, topLine: line, cursor: cursor, cursorLine: cursor.map { $0 / 10 + 1 }, isEditing: cursor != nil, title: path)
    }

    @Test func backAndForwardLikeABrowser() {
        var history = NavigationHistory()
        #expect(!history.canGoBack && !history.canGoForward)
        history.leave(place("a"))          // a → b
        history.leave(place("b"))          // b → c
        #expect(history.back.map(\.path) == ["a", "b"])
        #expect(history.goBack(from: place("c"))?.path == "b")
        #expect(history.goBack(from: place("b"))?.path == "a")
        #expect(history.forward.map(\.path) == ["b", "c"])
        #expect(history.goBack(from: place("a")) == nil, "nothing further back")
        #expect(history.goForward(from: place("a"))?.path == "b")
        #expect(history.back.map(\.path) == ["a"] && history.forward.map(\.path) == ["c"])
        // A new jump clears Forward.
        history.leave(place("b", 40))
        #expect(!history.canGoForward)
        #expect(history.back.map(\.path) == ["a", "b"])
    }

    @Test func positionsAndMerging() {
        var history = NavigationHistory()
        history.leave(place("a", 1))
        history.leave(place("a", 1.6))        // same line at the top: merged (kept current)
        #expect(history.back.count == 1 && history.back[0].topLine == 1.6)
        history.leave(place("a", 30))         // a jump within the file
        #expect(history.back.map(\.topLine) == [1.6, 30])
        // Editing: the cursor's line decides.
        history.leave(place("a", 30, cursor: 55))
        history.leave(place("a", 2, cursor: 51))
        #expect(history.back.count == 3, "same cursor line merges")
        #expect(history.back.last?.cursor == 51)
    }

    @Test func multipleStepsLimitsAndRemoval() {
        var history = NavigationHistory()
        for index in 0..<5 { history.leave(place("f\(index)")) }
        #expect(history.goBack(from: place("f5"), steps: 3)?.path == "f2")
        #expect(history.back.map(\.path) == ["f0", "f1"])
        #expect(history.forward.map(\.path) == ["f3", "f4", "f5"])
        #expect(history.goForward(from: place("f2"), steps: 2)?.path == "f4")
        #expect(history.back.map(\.path) == ["f0", "f1", "f2", "f3"] && history.forward.map(\.path) == ["f5"])
        #expect(history.goBack(from: nil, steps: 9) == nil)

        history.remove(path: "f1")
        #expect(history.back.map(\.path) == ["f0", "f2", "f3"])

        var long = NavigationHistory()
        for index in 0..<150 { long.leave(place("p\(index)")) }
        #expect(long.back.count == NavigationHistory.limit)
        #expect(long.back.first?.path == "p50")
        #expect(long.recentPlaces.first?.path == "p149")
    }
}
