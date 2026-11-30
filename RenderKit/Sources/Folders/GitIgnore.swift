import Foundation

/// `.gitignore` matching for the Files sidebar (spec §19.1.1): blank lines and `#` comments,
/// `!` negation, trailing `/` (directories only), leading or inner `/` (anchored), `*`, `**`,
/// `?`, character classes, and nested `.gitignore` files. Lines with syntax this matcher
/// doesn't understand are inert: they never hide extra files.
public struct GitIgnore: Sendable {
    struct Rule: Sendable {
        /// Directory of the `.gitignore` that holds the rule, relative to the root ("" or "docs/").
        let base: String
        let pattern: [UInt8]
        let negated: Bool
        let directoryOnly: Bool
        /// Contains a slash: matched against the path relative to `base`, not just the name.
        let anchored: Bool
    }

    private(set) var rules: [Rule] = []

    public init() {}

    public var isEmpty: Bool { rules.isEmpty }

    /// Adds the rules of one `.gitignore` file. `directory` is relative to the root, with no
    /// leading or trailing slash ("" for the root). Add parents before their subfolders.
    public mutating func add(_ contents: String, directory: String) {
        let base = directory.isEmpty ? "" : directory + "/"
        for rawLine in contents.split(omittingEmptySubsequences: false, whereSeparator: { $0 == "\n" || $0 == "\r\n" }) {
            if let rule = Self.parse(String(rawLine), base: base) { rules.append(rule) }
        }
    }

    static func parse(_ rawLine: String, base: String) -> Rule? {
        var line = Array(rawLine.utf8)
        if line.last == UInt8(ascii: "\r") { line.removeLast() }
        // Trailing spaces are ignored unless escaped with a backslash.
        while line.last == UInt8(ascii: " ") {
            if line.count >= 2, line[line.count - 2] == UInt8(ascii: "\\") { break }
            line.removeLast()
        }
        guard !line.isEmpty, line.first != UInt8(ascii: "#") else { return nil }
        var negated = false
        if line.first == UInt8(ascii: "!") { negated = true; line.removeFirst() }
        else if line.starts(with: [UInt8(ascii: "\\"), UInt8(ascii: "!")]) || line.starts(with: [UInt8(ascii: "\\"), UInt8(ascii: "#")]) {
            line.removeFirst()
        }
        var directoryOnly = false
        if line.last == UInt8(ascii: "/") { directoryOnly = true; line.removeLast() }
        guard !line.isEmpty else { return nil }
        let anchored = line.contains(UInt8(ascii: "/"))
        if line.first == UInt8(ascii: "/") { line.removeFirst() }
        guard !line.isEmpty, isWellFormed(line) else { return nil }
        return Rule(base: base, pattern: line, negated: negated, directoryOnly: directoryOnly, anchored: anchored)
    }

    /// Unclosed character classes or a dangling escape make a line inert.
    private static func isWellFormed(_ pattern: [UInt8]) -> Bool {
        var index = 0
        while index < pattern.count {
            switch pattern[index] {
            case UInt8(ascii: "\\"):
                guard index + 1 < pattern.count else { return false }
                index += 2
            case UInt8(ascii: "["):
                guard let end = classEnd(pattern, from: index) else { return false }
                index = end + 1
            default:
                index += 1
            }
        }
        return true
    }

    /// Index of the `]` closing the class opened at `start`, or nil.
    static func classEnd(_ pattern: [UInt8], from start: Int) -> Int? {
        var index = start + 1
        if index < pattern.count, pattern[index] == UInt8(ascii: "!") || pattern[index] == UInt8(ascii: "^") { index += 1 }
        if index < pattern.count, pattern[index] == UInt8(ascii: "]") { index += 1 } // literal ] first
        while index < pattern.count {
            if pattern[index] == UInt8(ascii: "\\") { index += 2; continue }
            // A POSIX class like [:digit:] inside the brackets has its own "]".
            if pattern[index] == UInt8(ascii: "["), index + 1 < pattern.count, pattern[index + 1] == UInt8(ascii: ":"),
               let close = pattern[(index + 2)...].firstRange(of: Array(":]".utf8)) {
                index = close.upperBound
                continue
            }
            if pattern[index] == UInt8(ascii: "]") { return index }
            index += 1
        }
        return nil
    }

    /// True when the path (relative to the root, `/`-separated) is ignored: it matches, or one
    /// of its parent folders does (git never looks inside an ignored folder).
    public func isIgnored(_ path: String, isDirectory: Bool) -> Bool {
        guard !rules.isEmpty else { return false }
        let components = path.split(separator: "/")
        var prefix = ""
        for (index, component) in components.enumerated() {
            prefix += (index == 0 ? "" : "/") + component
            let last = index == components.count - 1
            if matches(prefix, isDirectory: last ? isDirectory : true) { return true }
        }
        return false
    }

    /// The last rule that matches this exact path decides (later and deeper rules win).
    func matches(_ path: String, isDirectory: Bool) -> Bool {
        var result = false
        for rule in rules where path.hasPrefix(rule.base) {
            if rule.directoryOnly && !isDirectory { continue }
            let relative = Array(path.utf8.dropFirst(rule.base.utf8.count))
            let subject: ArraySlice<UInt8>
            if rule.anchored {
                subject = relative[...]
            } else {
                let slash = relative.lastIndex(of: UInt8(ascii: "/"))
                subject = relative[(slash.map { $0 + 1 } ?? 0)...]
            }
            if Self.wildmatch(rule.pattern[...], Array(subject)[...]) { result = !rule.negated }
        }
        return result
    }

    // MARK: Pattern matching (git's wildmatch with WM_PATHNAME)

    static func wildmatch(_ pattern: ArraySlice<UInt8>, _ text: ArraySlice<UInt8>) -> Bool {
        let slash = UInt8(ascii: "/")
        var p = pattern.startIndex
        var t = text.startIndex
        while p < pattern.endIndex {
            let c = pattern[p]
            switch c {
            case UInt8(ascii: "?"):
                guard t < text.endIndex, text[t] != slash else { return false }
                p += 1; t += 1
            case UInt8(ascii: "*"):
                let starStart = p
                while p < pattern.endIndex, pattern[p] == UInt8(ascii: "*") { p += 1 }
                let isDoubleStar = p - starStart >= 2
                    && (starStart == pattern.startIndex || pattern[starStart - 1] == slash)
                    && (p == pattern.endIndex || pattern[p] == slash)
                if isDoubleStar {
                    if p == pattern.endIndex { return true } // trailing "**": everything inside
                    // "**/": zero or more whole folders. Try each folder boundary in the text.
                    let rest = pattern[(p + 1)...]
                    var k = t
                    while true {
                        if wildmatch(rest, text[k...]) { return true }
                        guard let next = text[k...].firstIndex(of: slash) else { return false }
                        k = next + 1
                    }
                }
                if p == pattern.endIndex { return !text[t...].contains(slash) }
                var k = t
                while true {
                    if wildmatch(pattern[p...], text[k...]) { return true }
                    guard k < text.endIndex, text[k] != slash else { return false }
                    k += 1
                }
            case UInt8(ascii: "["):
                guard t < text.endIndex, text[t] != slash, let end = classEnd(Array(pattern), from: p - pattern.startIndex).map({ $0 + pattern.startIndex }) else { return false }
                guard classMatches(pattern[(p + 1)..<end], text[t]) else { return false }
                p = end + 1; t += 1
            case UInt8(ascii: "\\"):
                p += 1
                guard p < pattern.endIndex, t < text.endIndex, pattern[p] == text[t] else { return false }
                p += 1; t += 1
            default:
                guard t < text.endIndex, text[t] == c else { return false }
                p += 1; t += 1
            }
        }
        return t == text.endIndex
    }

    private static func classMatches(_ body: ArraySlice<UInt8>, _ character: UInt8) -> Bool {
        var index = body.startIndex
        var negated = false
        if index < body.endIndex, body[index] == UInt8(ascii: "!") || body[index] == UInt8(ascii: "^") { negated = true; index += 1 }
        var matched = false
        while index < body.endIndex {
            var low = body[index]
            if low == UInt8(ascii: "\\"), index + 1 < body.endIndex { index += 1; low = body[index] }
            else if low == UInt8(ascii: "["), body[index...].starts(with: Array("[:".utf8)),
                    let close = body[index...].firstRange(of: Array(":]".utf8)) {
                let name = String(decoding: body[(index + 2)..<close.lowerBound], as: UTF8.self)
                if posixClass(name, character) { matched = true }
                index = close.upperBound
                continue
            }
            if index + 2 < body.endIndex, body[index + 1] == UInt8(ascii: "-") {
                var high = body[index + 2]
                var skip = 3
                if high == UInt8(ascii: "\\"), index + 3 < body.endIndex { high = body[index + 3]; skip = 4 }
                if low <= character && character <= high { matched = true }
                index += skip
            } else {
                if character == low { matched = true }
                index += 1
            }
        }
        return matched != negated
    }

    private static func posixClass(_ name: String, _ c: UInt8) -> Bool {
        let scalar = Unicode.Scalar(c)
        switch name {
        case "alnum": return (48...57).contains(c) || (65...90).contains(c) || (97...122).contains(c)
        case "alpha": return (65...90).contains(c) || (97...122).contains(c)
        case "digit": return (48...57).contains(c)
        case "lower": return (97...122).contains(c)
        case "upper": return (65...90).contains(c)
        case "space": return scalar.properties.isWhitespace
        case "punct": return (33...47).contains(c) || (58...64).contains(c) || (91...96).contains(c) || (123...126).contains(c)
        case "xdigit": return (48...57).contains(c) || (65...70).contains(c) || (97...102).contains(c)
        case "blank": return c == 32 || c == 9
        case "cntrl": return c < 32 || c == 127
        case "graph": return (33...126).contains(c)
        case "print": return (32...126).contains(c)
        default: return false
        }
    }
}
