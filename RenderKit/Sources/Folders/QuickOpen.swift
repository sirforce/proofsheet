import Foundation

/// What Open Quickly (spec §20.4) looks for, from the scope chip and the typed prefixes.
public struct QuickOpenQuery: Sendable, Equatable {
    public enum Kind: Int, Sendable, CaseIterable {
        case all, files, headings, text
    }

    public var kind: Kind
    /// What to match (prefixes and `in:` removed).
    public var text: String
    /// `in:docs/`: only files under this folder (relative, ending in "/").
    public var folder: String?
    /// `:42`: a line in the current file.
    public var line: Int?

    public init(kind: Kind = .all, text: String = "", folder: String? = nil, line: Int? = nil) {
        self.kind = kind
        self.text = text
        self.folder = folder
        self.line = line
    }

    /// Reads the field: `/` files, `#` headings, `>` text (each overrides the chip), `in:dir/`
    /// anywhere, and `:42` alone for a line.
    public static func parse(_ raw: String, chip: Kind) -> QuickOpenQuery {
        var query = QuickOpenQuery(kind: chip)
        var words: [Substring] = []
        for word in raw.split(separator: " ", omittingEmptySubsequences: true) {
            if word.lowercased().hasPrefix("in:") {
                var folder = String(word.dropFirst(3))
                while folder.hasPrefix("/") || folder.hasPrefix("./") { folder = String(folder.drop { $0 == "." || $0 == "/" }) }
                if !folder.isEmpty { query.folder = folder.hasSuffix("/") ? folder : folder + "/" }
            } else {
                words.append(word)
            }
        }
        var text = words.joined(separator: " ")
        if text.hasPrefix(":"), let line = Int(text.dropFirst()), line > 0 {
            query.line = line
            query.text = ""
            return query
        }
        switch text.first {
        case "/": query.kind = .files; text.removeFirst()
        case "#": query.kind = .headings; text.removeFirst()
        case ">": query.kind = .text; text.removeFirst()
        default: break
        }
        query.text = text.trimmingCharacters(in: .whitespaces)
        return query
    }

    /// The prefix that selects a chip ("" for All).
    public static func prefix(for kind: Kind) -> String {
        switch kind {
        case .all: ""
        case .files: "/"
        case .headings: "#"
        case .text: ">"
        }
    }
}

public struct QuickOpenItem: Sendable, Equatable {
    public enum Kind: Sendable, Equatable { case file, heading, text, line, place }
    public var kind: Kind
    public var path: String
    /// File name, heading text, the matching line, or "Line 42".
    public var title: String
    /// Highlighted characters of `title` (UTF-16).
    public var highlights: [NSRange]
    /// 1-based source line (headings, text, lines).
    public var line: Int?
    public var anchor: String?
    public var score: Int

    public init(kind: Kind, path: String, title: String, highlights: [NSRange], line: Int?, anchor: String?, score: Int) {
        self.kind = kind
        self.path = path
        self.title = title
        self.highlights = highlights
        self.line = line
        self.anchor = anchor
        self.score = score
    }
}

public struct QuickOpenResults: Sendable, Equatable {
    public var files: [QuickOpenItem] = []
    public var headings: [QuickOpenItem] = []
    public var text: [QuickOpenItem] = []
    public var line: QuickOpenItem?
    /// More than the limit matched in that group.
    public var moreFiles = false
    public var moreHeadings = false
    public var moreText = false
    public init() {}
    public var count: Int { files.count + headings.count + text.count + (line == nil ? 0 : 1) }
}

public enum QuickOpen {
    public static let groupLimit = 50

    /// Searches files, headings and text. `recent` is most recent first; `currentPath` is the
    /// file in front (for `:42`, and a small boost for its headings).
    public static func search(_ documents: [SearchDocument], query: QuickOpenQuery, recent: [String] = [],
                              currentPath: String? = nil, limit: Int = groupLimit) -> QuickOpenResults {
        var results = QuickOpenResults()
        if let line = query.line {
            if let currentPath {
                results.line = QuickOpenItem(kind: .line, path: currentPath, title: String(localized: "Line \(line)"), highlights: [], line: line, anchor: nil, score: 0)
            }
            return results
        }
        let pattern = Array(query.text.lowercased().filter { $0 != " " }.utf16)
        guard !pattern.isEmpty else { return results }
        let scoped = query.folder.map { folder in documents.filter { $0.path.lowercased().hasPrefix(folder.lowercased()) } } ?? documents
        var matcher = FuzzyMatch.Matcher()
        var recency: [String: Int] = [:]
        for (index, path) in recent.prefix(20).enumerated() where recency[path] == nil { recency[path] = 20 - index }

        if query.kind == .all || query.kind == .files {
            var files: [QuickOpenItem] = []
            for document in scoped {
                guard let match = matcher.match(pattern, in: document.path) else { continue }
                let units = document.path.utf16
                let nameStart = units.lastIndex(of: 47).map { units.distance(from: units.startIndex, to: $0) + 1 } ?? 0
                let inName = match.positions.filter { $0 >= nameStart }
                var score = match.score + (inName.count == pattern.count ? 40 : 0) + 3 * (recency[document.path] ?? 0)
                score -= units.count / 8
                let title = String(document.path.utf16.dropFirst(nameStart)) ?? document.path
                files.append(QuickOpenItem(kind: .file, path: document.path, title: title,
                                           highlights: ranges(inName.map { $0 - nameStart }), line: nil, anchor: nil, score: score))
            }
            (results.files, results.moreFiles) = top(files, limit)
        }
        if query.kind == .all || query.kind == .headings {
            var headings: [QuickOpenItem] = []
            for document in scoped {
                let boost = (document.path == currentPath ? 30 : 0) + 2 * (recency[document.path] ?? 0)
                for heading in document.headings {
                    guard let match = matcher.match(pattern, in: heading.text) else { continue }
                    headings.append(QuickOpenItem(kind: .heading, path: document.path, title: heading.text, highlights: ranges(match.positions),
                                                  line: heading.line, anchor: heading.anchor, score: match.score + boost - heading.level))
                }
            }
            (results.headings, results.moreHeadings) = top(headings, limit)
        }
        if query.kind == .all || query.kind == .text {
            let needle = query.text
            var text: [QuickOpenItem] = []
            search: for document in scoped {
                let haystack = document.text as NSString
                var from = 0
                while from < haystack.length {
                    let found = haystack.range(of: needle, options: [.caseInsensitive, .diacriticInsensitive], range: NSRange(location: from, length: haystack.length - from))
                    guard found.location != NSNotFound else { break }
                    let lineRange = haystack.lineRange(for: found)
                    var title = haystack.substring(with: lineRange)
                    while title.hasSuffix("\n") { title.removeLast() }
                    text.append(QuickOpenItem(kind: .text, path: document.path, title: title,
                                              highlights: [NSRange(location: found.location - lineRange.location, length: found.length)],
                                              line: document.sourceLine(ofTextOffset: found.location), anchor: nil, score: 0))
                    if text.count > limit { break search }
                    from = NSMaxRange(lineRange) // one result per line
                }
            }
            results.moreText = text.count > limit
            results.text = Array(text.prefix(limit))
        }
        return results
    }

    private static func top(_ items: [QuickOpenItem], _ limit: Int) -> ([QuickOpenItem], Bool) {
        // Score, then path (byte order: cheap and deterministic), then line.
        let sorted = items.sorted {
            if $0.score != $1.score { return $0.score > $1.score }
            if $0.path != $1.path { return $0.path < $1.path }
            return ($0.line ?? 0) < ($1.line ?? 0)
        }
        return (Array(sorted.prefix(limit)), sorted.count > limit)
    }

    /// Positions → runs.
    static func ranges(_ positions: [Int]) -> [NSRange] {
        var ranges: [NSRange] = []
        for position in positions {
            if let last = ranges.last, NSMaxRange(last) == position {
                ranges[ranges.count - 1].length += 1
            } else {
                ranges.append(NSRange(location: position, length: 1))
            }
        }
        return ranges
    }
}

/// Fuzzy matching (letters in order), scored so that matches at word starts, after a "/", in
/// runs, and with small gaps rank first. Dynamic programming over UTF-16 units.
public enum FuzzyMatch {
    public struct Match: Equatable, Sendable {
        public var score: Int
        /// Matched UTF-16 offsets in the candidate.
        public var positions: [Int]
    }

    static let matchScore = 16
    static let consecutiveBonus = 6
    static let gapOpen = 3
    static let gapExtend = 1

    /// `pattern` must be lowercased UTF-16 units without spaces.
    public static func match(_ pattern: [UInt16], in candidate: String) -> Match? {
        var matcher = Matcher()
        return matcher.match(pattern, in: candidate)
    }

    /// Reuses its buffers across candidates (one per search).
    public struct Matcher {
        private var original: [UInt16] = []
        private var lower: [UInt16] = []
        private var bonus: [Int] = []
        private var score: [Int] = []
        private var from: [Int] = []

        public init() {}

        public mutating func match(_ pattern: [UInt16], in candidate: String) -> Match? {
            let m = pattern.count
            guard m > 0 else { return nil }
            // Quick rejection before any copying: not a subsequence (ASCII case folded).
            var p = 0
            var hasNonASCII = false
            for unit in candidate.utf16 {
                if unit > 127 { hasNonASCII = true }
                let folded = unit >= 65 && unit <= 90 ? unit + 32 : unit
                if p < m, folded == pattern[p] { p += 1 }
            }
            guard p == m || hasNonASCII else { return nil }

            original.removeAll(keepingCapacity: true)
            original.append(contentsOf: candidate.utf16)
            lower.removeAll(keepingCapacity: true)
            for unit in original { lower.append(unit >= 65 && unit <= 90 ? unit + 32 : unit) }
            if hasNonASCII {
                let folded = Array(candidate.lowercased().utf16)
                if folded.count == original.count { lower = folded }
                p = 0
                for unit in lower where p < m && unit == pattern[p] { p += 1 }
                guard p == m else { return nil }
            }
            let n = lower.count
            guard m <= n else { return nil }

            let none = Int.min / 4
            bonus.removeAll(keepingCapacity: true)
            for j in 0..<n {
                let previous: UInt16? = j > 0 ? original[j - 1] : nil
                switch previous {
                case nil, 47: bonus.append(10)                                // start, after "/"
                case 32, 45, 95, 46, 40, 91, 58: bonus.append(8)              // space - _ . ( [ :
                case let unit? where unit >= 97 && unit <= 122 && original[j] >= 65 && original[j] <= 90: bonus.append(7) // camelCase
                default: bonus.append(0)
                }
            }
            // score[i*n+j]: best with pattern[i] matched at j; from: where pattern[i-1] was.
            score.removeAll(keepingCapacity: true)
            score.append(contentsOf: repeatElement(none, count: m * n))
            from.removeAll(keepingCapacity: true)
            from.append(contentsOf: repeatElement(-1, count: m * n))
            for j in 0..<n where lower[j] == pattern[0] {
                score[j] = FuzzyMatch.matchScore + bonus[j] * 2 - min(j, 12) / 3
            }
            if m > 1 {
                for i in 1..<m {
                    let row = i * n, above = row - n
                    var run = none, runFrom = -1 // best score[i-1][k] − gap cost, for k ≤ j−2
                    for j in i..<n {
                        if j >= 2, score[above + j - 2] > none {
                            let opened = score[above + j - 2] - FuzzyMatch.gapOpen
                            if opened >= run - FuzzyMatch.gapExtend { run = opened; runFrom = j - 2 } else { run -= FuzzyMatch.gapExtend }
                        } else if run > none {
                            run -= FuzzyMatch.gapExtend
                        }
                        guard lower[j] == pattern[i] else { continue }
                        var best = none, bestFrom = -1
                        if score[above + j - 1] > none {
                            best = score[above + j - 1] + FuzzyMatch.consecutiveBonus + max(bonus[j], 4)
                            bestFrom = j - 1
                        }
                        if run > none, run + bonus[j] > best {
                            best = run + bonus[j]
                            bestFrom = runFrom
                        }
                        if best > none {
                            score[row + j] = best + FuzzyMatch.matchScore
                            from[row + j] = bestFrom
                        }
                    }
                }
            }
            let last = (m - 1) * n
            var end = -1, total = none
            for j in 0..<n where score[last + j] > total { total = score[last + j]; end = j }
            guard end >= 0 else { return nil }
            var positions = [Int](repeating: 0, count: m)
            var j = end
            for i in stride(from: m - 1, through: 0, by: -1) {
                positions[i] = j
                j = from[i * n + j]
            }
            return Match(score: total, positions: positions)
        }
    }

    public static func match(_ pattern: String, in candidate: String) -> Match? {
        match(Array(pattern.lowercased().filter { $0 != " " }.utf16), in: candidate)
    }
}
