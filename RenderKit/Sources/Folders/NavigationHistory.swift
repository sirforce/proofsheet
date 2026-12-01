import Foundation

/// A place to go back to (spec §20.5): a file, a position in it, and whether it was being edited.
public struct NavigationPlace: Sendable, Equatable {
    /// The file (absolute, standardized path).
    public var path: String
    /// Source line at the top of the view (fractional), restoring the scroll position.
    public var topLine: Double
    /// Edit mode: the cursor (UTF-16 offset) and its line.
    public var cursor: Int?
    public var cursorLine: Int?
    public var isEditing: Bool
    /// For the Back and Forward menus: the file name and the section it was in.
    public var title: String

    public init(path: String, topLine: Double, cursor: Int? = nil, cursorLine: Int? = nil, isEditing: Bool = false, title: String = "") {
        self.path = path
        self.topLine = topLine
        self.cursor = cursor
        self.cursorLine = cursorLine
        self.isEditing = isEditing
        self.title = title
    }

    /// The same place for history purposes: same file and mode, same cursor line (editing) or
    /// the same line at the top (reading).
    public func isSamePlace(as other: NavigationPlace) -> Bool {
        guard path == other.path, isEditing == other.isEditing else { return false }
        if isEditing, let line = cursorLine, let otherLine = other.cursorLine { return line == otherLine }
        return Int(topLine.rounded(.down)) == Int(other.topLine.rounded(.down))
    }
}

/// A window's Back and Forward lists, like a browser's. Where the window is now isn't stored:
/// the caller passes it in (`here`) when it leaves, so it's always current.
public struct NavigationHistory: Sendable, Equatable {
    public static let limit = 100

    /// Oldest first; the last is where Back goes.
    public private(set) var back: [NavigationPlace] = []
    /// Nearest first; the first is where Forward goes.
    public private(set) var forward: [NavigationPlace] = []

    public init() {}

    public var canGoBack: Bool { !back.isEmpty }
    public var canGoForward: Bool { !forward.isEmpty }

    /// Leaving `here` for somewhere else (a jump): `here` goes on the Back list and Forward clears.
    /// A place identical to the last one isn't added twice.
    public mutating func leave(_ here: NavigationPlace) {
        forward.removeAll()
        if let last = back.last, last.isSamePlace(as: here) {
            back[back.count - 1] = here
        } else {
            back.append(here)
        }
        if back.count > Self.limit { back.removeFirst(back.count - Self.limit) }
    }

    /// Back `steps` places (1 = the previous one) from `here`. Returns where to go, or nil.
    public mutating func goBack(from here: NavigationPlace?, steps: Int = 1) -> NavigationPlace? {
        guard steps >= 1, steps <= back.count else { return nil }
        if let here { forward.insert(here, at: 0) }
        for _ in 1..<steps { forward.insert(back.removeLast(), at: 0) }
        let target = back.removeLast()
        if forward.count > Self.limit { forward.removeLast(forward.count - Self.limit) }
        return target
    }

    /// Forward `steps` places from `here`.
    public mutating func goForward(from here: NavigationPlace?, steps: Int = 1) -> NavigationPlace? {
        guard steps >= 1, steps <= forward.count else { return nil }
        if let here { back.append(here) }
        for _ in 1..<steps { back.append(forward.removeFirst()) }
        let target = forward.removeFirst()
        if back.count > Self.limit { back.removeFirst(back.count - Self.limit) }
        return target
    }

    /// Drops places in a file (deleted, or skipped when it couldn't be opened).
    public mutating func remove(path: String) {
        back.removeAll { $0.path == path }
        forward.removeAll { $0.path == path }
    }

    /// Recent places, newest first, for Open Quickly (one per file and line).
    public var recentPlaces: [NavigationPlace] {
        var seen: [NavigationPlace] = []
        for place in back.reversed() where !seen.contains(where: { $0.isSamePlace(as: place) }) { seen.append(place) }
        return seen
    }
}
