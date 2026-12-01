import Foundation
import cmark_gfm
import cmark_gfm_extensions

// MARK: Results

/// A link that may not work on github.com (spec §19.2).
public struct LinkProblem: Sendable, Equatable, Identifiable {
    public enum Kind: Sendable, Equatable {
        case missingFile
        case missingImage
        /// The file exists, but its name differs in case: fine on macOS, broken on github.com.
        case caseMismatch(actual: String)
        case missingAnchor
        case undefinedReference
        case unusedDefinition
        /// Outside the opened folder and not readable.
        case notChecked
        /// An image in the folder that no Markdown file uses (`path` is the image).
        case unusedImage
    }

    public enum Severity: Int, Sendable, Comparable {
        case error, warning, note
        public static func < (a: Severity, b: Severity) -> Bool { a.rawValue < b.rawValue }
    }

    /// The document, relative to the checked root.
    public var path: String
    /// 1-based source line.
    public var line: Int
    /// The destination's characters in the source, when found (underline, Fix).
    public var range: NSRange?
    public var text: String
    public var destination: String
    public var kind: Kind
    /// What Fix… would put in place of `range`, when exactly one target is likely.
    public var fix: String?

    public var id: String { "\(path):\(line):\(range?.location ?? -1):\(destination)" }

    public var severity: Severity {
        switch kind {
        case .missingFile, .missingImage, .missingAnchor, .undefinedReference: .error
        case .caseMismatch: .warning
        case .unusedDefinition, .notChecked, .unusedImage: .note
        }
    }

    public var message: String {
        switch kind {
        case .missingFile: String(localized: "No file at “\(destination)”.")
        case .missingImage: String(localized: "No image at “\(destination)”.")
        case .caseMismatch(let actual): String(localized: "The file is named “\(actual)”. This works on a Mac but not on github.com or Linux.")
        case .missingAnchor: String(localized: "No heading or anchor matches “\(destination)”.")
        case .undefinedReference: String(localized: "No definition for the reference “\(destination)”.")
        case .unusedDefinition: String(localized: "The link definition “\(destination)” isn't used.")
        case .notChecked: String(localized: "Not checked: “\(destination)” is outside the folder.")
        case .unusedImage: String(localized: "No Markdown file in the folder uses this image.")
        }
    }
}

public struct WebLink: Sendable, Equatable {
    public var path: String
    public var line: Int
    public var url: String
}

public struct LinkCheckResult: Sendable, Equatable {
    public var problems: [LinkProblem] = []
    /// Web links are listed, never fetched (spec §19.2: offline).
    public var webLinks: [WebLink] = []

    public init(problems: [LinkProblem] = [], webLinks: [WebLink] = []) {
        self.problems = problems
        self.webLinks = webLinks
    }
}

// MARK: Checking

/// Checks the links of Markdown documents against the files on disk (spec §19.2). Relative
/// paths resolve against the document; paths starting with "/" against `root` (the folder,
/// like a repository root on github.com). Thread-safe; caches directory listings and anchors
/// for the checker's lifetime.
public final class LinkChecker: @unchecked Sendable {
    public let root: URL
    private let lock = NSLock()
    private var listings: [String: [String]?] = [:]
    private var anchorCache: [String: (Date, Set<String>)] = [:]
    /// One lock per file, so parallel checks render each target file once.
    private var anchorLocks: [String: NSLock] = [:]
    private var allFilesCache: [String]?

    public init(root: URL) {
        self.root = root.standardizedFileURL
    }

    /// Checks one document. `source` is the text to check (the editor's text while editing);
    /// `path` is relative to `root`.
    public func check(path: String, source: String) -> LinkCheckResult {
        let extracted = LinkExtractor.extract(source)
        let directory = (path as NSString).deletingLastPathComponent
        var result = LinkCheckResult()
        var ownAnchors: Set<String>?

        for link in extracted.links {
            let destination = link.destination.trimmingCharacters(in: .whitespaces)
            guard !destination.isEmpty else { continue }
            let lower = destination.lowercased()
            if lower.hasPrefix("http://") || lower.hasPrefix("https://") || lower.hasPrefix("//") {
                result.webLinks.append(WebLink(path: path, line: link.line, url: destination))
                continue
            }
            if Self.hasScheme(lower) { continue } // mailto:, tel:, …

            // Split off ?query and #fragment.
            var target = destination
            var fragment: String?
            if let hash = target.firstIndex(of: "#") {
                fragment = String(target[target.index(after: hash)...])
                target = String(target[..<hash])
            }
            if let query = target.firstIndex(of: "?") { target = String(target[..<query]) }
            let decodedTarget = target.removingPercentEncoding ?? target
            let decodedFragment = fragment.map { $0.removingPercentEncoding ?? $0 }

            func problem(_ kind: LinkProblem.Kind, fix: String? = nil) {
                result.problems.append(LinkProblem(path: path, line: link.line, range: link.range, text: link.text,
                                                   destination: destination, kind: kind, fix: fix))
            }

            if decodedTarget.isEmpty {
                // Same document: #fragment
                guard let decodedFragment, !decodedFragment.isEmpty, !Self.isLineAnchor(decodedFragment) else { continue }
                if ownAnchors == nil { ownAnchors = Anchors.collect(in: source) }
                if !ownAnchors!.contains(decodedFragment.lowercased()) {
                    problem(.missingAnchor, fix: Self.closest(decodedFragment.lowercased(), in: ownAnchors!).map { "#" + $0 })
                }
                continue
            }

            let relative = decodedTarget.hasPrefix("/")
                ? Self.normalize(String(decodedTarget.dropFirst()))
                : Self.normalize(directory.isEmpty ? decodedTarget : directory + "/" + decodedTarget)
            guard let relative else {
                // Outside the root: check if readable, else note it.
                let url = root.appending(path: directory).appending(path: decodedTarget).standardizedFileURL
                if !FileManager.default.isReadableFile(atPath: url.path(percentEncoded: false)) { problem(.notChecked) }
                continue
            }
            let isImage = link.kind == .image || link.kind == .htmlImage
            switch lookup(relative) {
            case .exact:
                guard let decodedFragment, !decodedFragment.isEmpty, !Self.isLineAnchor(decodedFragment),
                      MarkdownFiles.isMarkdown(name: (relative as NSString).lastPathComponent),
                      let anchors = anchors(of: relative) else { continue }
                if !anchors.contains(decodedFragment.lowercased()) {
                    let fix = Self.closest(decodedFragment.lowercased(), in: anchors).map { target + "#" + $0 }
                    problem(.missingAnchor, fix: fix)
                }
            case .caseMismatch(let actual):
                let fixed = Self.replacingPath(in: target, actualRelative: actual, linkRelative: relative)
                problem(.caseMismatch(actual: (actual as NSString).lastPathComponent),
                        fix: fixed.map { $0 + (fragment.map { "#" + $0 } ?? "") })
            case .missing:
                let fix = movedFile(named: (relative as NSString).lastPathComponent, from: directory)
                    .map { $0 + (fragment.map { "#" + $0 } ?? "") }
                problem(isImage ? .missingImage : .missingFile, fix: fix)
            }
        }

        for reference in extracted.undefinedReferences {
            result.problems.append(LinkProblem(path: path, line: reference.line, range: reference.range, text: reference.label,
                                               destination: reference.label, kind: .undefinedReference, fix: nil))
        }
        for definition in extracted.definitions where !definition.isUsed {
            result.problems.append(LinkProblem(path: path, line: definition.line, range: definition.range, text: definition.label,
                                               destination: definition.label, kind: .unusedDefinition, fix: nil))
        }
        result.problems.sort { ($0.line, $0.range?.location ?? 0) < ($1.line, $1.range?.location ?? 0) }
        return result
    }

    /// GitHub's line anchors: L10, L10-L20, L1C2-L3C4.
    // MARK: Unused images (spec §19.3)

    /// Images under the root (outside hidden and dependency folders) that none of these
    /// documents link to. Case is ignored here; case mismatches are reported on the link.
    public func unusedImages(in documents: [(path: String, source: String)]) -> [LinkProblem] {
        var referenced: Set<String> = []
        for (path, source) in documents {
            let directory = (path as NSString).deletingLastPathComponent
            for link in LinkExtractor.extract(source).links {
                var target = link.destination
                if let cut = target.firstIndex(where: { $0 == "#" || $0 == "?" }) { target = String(target[..<cut]) }
                target = target.removingPercentEncoding ?? target
                guard !target.isEmpty, !Self.hasScheme(target.lowercased()), !target.hasPrefix("//") else { continue }
                let relative = target.hasPrefix("/") ? Self.normalize(String(target.dropFirst()))
                    : Self.normalize(directory.isEmpty ? target : directory + "/" + target)
                if let relative { referenced.insert(relative.lowercased()) }
            }
        }
        var unused: [LinkProblem] = []
        let rootPath = root.path(percentEncoded: false)
        let enumerator = FileManager.default.enumerator(at: root, includingPropertiesForKeys: [.isDirectoryKey],
                                                        options: [.skipsHiddenFiles, .skipsPackageDescendants])
        var visited = 0
        while let url = enumerator?.nextObject() as? URL, visited < 50_000 {
            visited += 1
            if FolderScanner.skippedFolderNames.contains(url.lastPathComponent) { enumerator?.skipDescendants(); continue }
            guard ImageInsertion.isImage(url) else { continue }
            let path = String(url.standardizedFileURL.path(percentEncoded: false).dropFirst(rootPath.hasSuffix("/") ? rootPath.count : rootPath.count + 1))
            if !referenced.contains(path.lowercased()) {
                unused.append(LinkProblem(path: path, line: 0, range: nil, text: "", destination: url.lastPathComponent, kind: .unusedImage, fix: nil))
            }
        }
        return unused.sorted { $0.path < $1.path }
    }

    static func isLineAnchor(_ fragment: String) -> Bool {
        func position(_ part: Substring) -> Bool {
            guard part.first == "L" else { return false }
            let rest = part.dropFirst().split(separator: "C", omittingEmptySubsequences: false)
            return (1...2).contains(rest.count) && rest.allSatisfy { !$0.isEmpty && $0.allSatisfy(\.isASCII) && $0.allSatisfy(\.isNumber) }
        }
        let parts = fragment.split(separator: "-", omittingEmptySubsequences: false)
        return (1...2).contains(parts.count) && parts.allSatisfy(position)
    }

    /// "scheme:" at the start (RFC 3986), without a regex.
    static func hasScheme(_ lower: String) -> Bool {
        guard let colon = lower.firstIndex(of: ":"), colon != lower.startIndex else { return false }
        let scheme = lower[..<colon]
        guard let first = scheme.first, first.isASCII, first.isLetter else { return false }
        return scheme.allSatisfy { $0.isASCII && ($0.isLetter || $0.isNumber || "+.-".contains($0)) }
    }

    /// Resolves "." and ".." in a root-relative path; nil when it leaves the root.
    static func normalize(_ path: String) -> String? {
        var parts: [Substring] = []
        for component in path.split(separator: "/", omittingEmptySubsequences: true) {
            if component == "." { continue }
            if component == ".." {
                guard !parts.isEmpty else { return nil }
                parts.removeLast()
            } else {
                parts.append(component)
            }
        }
        return parts.joined(separator: "/")
    }

    // MARK: File lookup with exact case

    enum Lookup: Equatable {
        case exact
        case caseMismatch(actual: String)
        case missing
    }

    /// Looks a root-relative path up component by component, comparing names exactly.
    func lookup(_ relative: String) -> Lookup {
        guard !relative.isEmpty else { return .exact }
        var actual: [String] = []
        var mismatch = false
        for component in relative.split(separator: "/").map(String.init) {
            guard let names = listing(actual.joined(separator: "/")) else { return .missing }
            if names.contains(component) {
                actual.append(component)
            } else if let match = names.first(where: { $0.lowercased() == component.lowercased() }) {
                actual.append(match)
                mismatch = true
            } else {
                return .missing
            }
        }
        return mismatch ? .caseMismatch(actual: actual.joined(separator: "/")) : .exact
    }

    private func listing(_ directory: String) -> [String]? {
        if let cached = lock.withLock({ listings[directory] }) { return cached }
        let url = directory.isEmpty ? root : root.appending(path: directory, directoryHint: .isDirectory)
        let names = try? FileManager.default.contentsOfDirectory(atPath: url.path(percentEncoded: false))
        lock.withLock { listings[directory] = .some(names) }
        return names
    }

    /// The link with its path components corrected to the actual case (keeping "./", "../").
    static func replacingPath(in target: String, actualRelative: String, linkRelative: String) -> String? {
        let actualParts = actualRelative.split(separator: "/").map(String.init)
        let linkParts = linkRelative.split(separator: "/").map(String.init)
        guard actualParts.count == linkParts.count else { return nil }
        var result = target
        for (written, actual) in zip(linkParts, actualParts) where written != actual {
            let encodedWritten = written.addingPercentEncoding(withAllowedCharacters: .urlPathAllowed) ?? written
            if let range = result.range(of: written, options: .backwards) {
                result.replaceSubrange(range, with: actual)
            } else if let range = result.range(of: encodedWritten, options: .backwards) {
                result.replaceSubrange(range, with: actual.addingPercentEncoding(withAllowedCharacters: .urlPathAllowed) ?? actual)
            } else {
                return nil
            }
        }
        return result
    }

    // MARK: Anchors

    private func anchors(of relative: String) -> Set<String>? {
        let fileLock = lock.withLock { () -> NSLock in
            if let existing = anchorLocks[relative] { return existing }
            let created = NSLock()
            anchorLocks[relative] = created
            return created
        }
        return fileLock.withLock { anchorsLocked(of: relative) }
    }

    private func anchorsLocked(of relative: String) -> Set<String>? {
        let url = root.appending(path: relative)
        let modified = (try? url.resourceValues(forKeys: [.contentModificationDateKey]))?.contentModificationDate ?? .distantPast
        if let (date, anchors) = lock.withLock({ anchorCache[relative] }), date == modified { return anchors }
        guard let data = try? Data(contentsOf: url), let text = TextDecoding.decode(data) else { return nil }
        let anchors = Anchors.collect(in: text)
        lock.withLock { anchorCache[relative] = (modified, anchors) }
        return anchors
    }

    /// The anchor closest to a missing one, when exactly one is close.
    static func closest(_ fragment: String, in anchors: Set<String>) -> String? {
        let limit = max(2, fragment.count / 3)
        let scored = anchors.map { ($0, Levenshtein.distance(fragment, $0)) }.filter { $0.1 <= limit }
        guard let best = scored.min(by: { $0.1 < $1.1 }) else { return nil }
        return scored.filter { $0.1 == best.1 }.count == 1 ? best.0 : nil
    }

    // MARK: Moved files

    /// A missing file whose name exists exactly once elsewhere in the folder: the relative
    /// path from the document to it.
    private func movedFile(named name: String, from directory: String) -> String? {
        let files: [String] = lock.withLock { allFilesCache } ?? {
            var found: [String] = []
            let enumerator = FileManager.default.enumerator(at: root, includingPropertiesForKeys: [.isDirectoryKey],
                                                            options: [.skipsHiddenFiles, .skipsPackageDescendants])
            while let url = enumerator?.nextObject() as? URL, found.count < 50_000 {
                if FolderScanner.skippedFolderNames.contains(url.lastPathComponent) { enumerator?.skipDescendants(); continue }
                if (try? url.resourceValues(forKeys: [.isDirectoryKey]))?.isDirectory == true { continue }
                let path = url.standardizedFileURL.path(percentEncoded: false)
                let rootPath = root.path(percentEncoded: false)
                found.append(String(path.dropFirst(rootPath.hasSuffix("/") ? rootPath.count : rootPath.count + 1)))
            }
            lock.withLock { allFilesCache = found }
            return found
        }()
        let matches = files.filter { ($0 as NSString).lastPathComponent == name }
        guard matches.count == 1 else { return nil }
        return Self.relativePath(from: directory, to: matches[0])
    }

    static func relativePath(from directory: String, to file: String) -> String {
        let from = directory.split(separator: "/")
        let to = file.split(separator: "/")
        var common = 0
        while common < from.count, common < to.count - 1, from[common] == to[common] { common += 1 }
        let ups = Array(repeating: "..", count: from.count - common)
        let rest = to[common...].map { String($0).addingPercentEncoding(withAllowedCharacters: .urlPathAllowed) ?? String($0) }
        return (ups + rest).joined(separator: "/")
    }
}

/// The anchors a document defines, as the renderer makes them: heading slugs (with -1, -2
/// for duplicates), footnotes and `id`/`name` in raw HTML, lowercased like GitHub's.
enum Anchors {
    static func collect(in source: String) -> Set<String> {
        let html = MarkdownRenderer(options: .init(profile: .fileView)).render(source).html
        var anchors: Set<String> = []
        for match in html.matches(of: #/(?:id|name)="user-content-([^"]+)"/#) {
            anchors.insert(HTMLEntities.decode(String(match.1)).lowercased())
        }
        return anchors
    }
}

enum Levenshtein {
    static func distance(_ a: String, _ b: String) -> Int {
        let a = Array(a), b = Array(b)
        guard !a.isEmpty else { return b.count }
        guard !b.isEmpty else { return a.count }
        var previous = Array(0...b.count)
        var current = Array(repeating: 0, count: b.count + 1)
        for i in 1...a.count {
            current[0] = i
            for j in 1...b.count {
                current[j] = min(previous[j] + 1, current[j - 1] + 1, previous[j - 1] + (a[i - 1] == b[j - 1] ? 0 : 1))
            }
            swap(&previous, &current)
        }
        return previous[b.count]
    }
}

// MARK: Extraction

/// The links of a Markdown document with their source lines, from cmark's tree (code never
/// counts), plus raw-HTML links and images and reference definitions.
enum LinkExtractor {
    struct Link: Equatable {
        enum Kind: Equatable { case link, image, htmlLink, htmlImage }
        var kind: Kind
        var text: String
        var destination: String
        var line: Int
        var range: NSRange?
    }

    struct Definition: Equatable {
        var label: String
        var line: Int
        var range: NSRange?
        var isUsed: Bool
    }

    struct UndefinedReference: Equatable {
        var label: String
        var line: Int
        var range: NSRange?
    }

    struct Extracted {
        var links: [Link] = []
        var definitions: [Definition] = []
        var undefinedReferences: [UndefinedReference] = []
    }

    private static let registerExtensions: Void = { cmark_gfm_core_extensions_ensure_registered() }()

    static func extract(_ source: String) -> Extracted {
        let markdown = RenderedText.blankingFrontMatter(source)
        let lines = SourceLines(markdown)
        var result = Extracted()
        _ = registerExtensions
        guard let parser = cmark_parser_new(CMARK_OPT_FOOTNOTES | CMARK_OPT_VALIDATE_UTF8 | CMARK_OPT_UNSAFE) else { return result }
        defer { cmark_parser_free(parser) }
        for name in ["table", "strikethrough", "autolink"] {
            if let ext = cmark_find_syntax_extension(name) { cmark_parser_attach_syntax_extension(parser, ext) }
        }
        var utf8 = Array(markdown.utf8)
        utf8.withUnsafeMutableBufferPointer { buffer in
            buffer.baseAddress.map { base in
                base.withMemoryRebound(to: CChar.self, capacity: buffer.count) { cmark_parser_feed(parser, $0, buffer.count) }
            }
        }
        guard let document = cmark_parser_finish(parser) else { return result }
        defer { cmark_node_free(document) }
        guard let iterator = cmark_iter_new(document) else { return result }
        defer { cmark_iter_free(iterator) }

        var blockLine = 0
        var lineInBlock = 0
        // Text of each paragraph-like block, to find unresolved [text][label] references.
        var blockText = ""
        var blockStart = 0
        var openLinks: [(node: UnsafeMutablePointer<cmark_node>, kind: Link.Kind, line: Int, text: String)] = []

        func finishBlock() {
            guard blockText.contains("][") else { blockText = ""; return }
            for match in blockText.matches(of: #/\]\[([^\]\n]+)\]/#) {
                let line = blockStart + blockText[..<match.range.lowerBound].filter { $0 == "\n" }.count
                result.undefinedReferences.append(UndefinedReference(label: String(match.1), line: line, range: nil))
            }
            blockText = ""
        }

        while true {
            let event = cmark_iter_next(iterator)
            if event == CMARK_EVENT_DONE { break }
            guard let node = cmark_iter_get_node(iterator) else { continue }
            let type = cmark_node_get_type(node)
            let typeName = cmark_node_get_type_string(node).map { String(cString: $0) } ?? ""
            let isTextBlock = type == CMARK_NODE_PARAGRAPH || type == CMARK_NODE_HEADING || typeName == "table_row"

            if event == CMARK_EVENT_ENTER {
                if isTextBlock {
                    blockLine = Int(cmark_node_get_start_line(node))
                    lineInBlock = 0
                    blockStart = blockLine
                    blockText = ""
                    continue
                }
                switch type {
                case CMARK_NODE_LINK, CMARK_NODE_IMAGE:
                    openLinks.append((node, type == CMARK_NODE_IMAGE ? .image : .link, blockLine + lineInBlock, ""))
                    blockText += "\u{1}" // a resolved link isn't an unresolved reference
                case CMARK_NODE_TEXT:
                    let literal = cmark_node_get_literal(node).map { String(cString: $0) } ?? ""
                    blockText += literal
                    if !openLinks.isEmpty { openLinks[openLinks.count - 1].text += literal }
                case CMARK_NODE_CODE:
                    let literal = cmark_node_get_literal(node).map { String(cString: $0) } ?? ""
                    blockText += "\u{1}"
                    if !openLinks.isEmpty { openLinks[openLinks.count - 1].text += literal }
                case CMARK_NODE_SOFTBREAK, CMARK_NODE_LINEBREAK:
                    lineInBlock += 1
                    blockText += "\n"
                case CMARK_NODE_HTML_INLINE, CMARK_NODE_HTML_BLOCK:
                    let literal = cmark_node_get_literal(node).map { String(cString: $0) } ?? ""
                    let line = type == CMARK_NODE_HTML_BLOCK ? Int(cmark_node_get_start_line(node)) : blockLine + lineInBlock
                    result.links += htmlLinks(literal, firstLine: line, lines: lines)
                default:
                    break
                }
            } else if event == CMARK_EVENT_EXIT {
                if isTextBlock { finishBlock(); continue }
                if type == CMARK_NODE_LINK || type == CMARK_NODE_IMAGE, let open = openLinks.popLast() {
                    let url = cmark_node_get_url(node).map { String(cString: $0) } ?? ""
                    result.links.append(Link(kind: open.kind, text: open.text, destination: url, line: open.line,
                                             range: lines.find(destination: url, near: open.line)))
                    if !openLinks.isEmpty { openLinks[openLinks.count - 1].text += open.text }
                }
            }
        }

        // Reference definitions: cmark consumes them, so find them in the source (outside code).
        let candidates = lines.lines.indices.filter { lines.lines[$0].text.trimmingCharacters(in: .whitespaces).hasPrefix("[") && lines.lines[$0].text.contains("]:") }
        let codeLines = candidates.isEmpty ? [] : Self.codeLines(document: markdown)
        for index in candidates where !codeLines.contains(index + 1) {
            let line = lines.lines[index]
            guard let match = line.text.firstMatch(of: #/^ {0,3}\[([^\]]+)\]:\s*(\S+)/#) else { continue }
            let label = String(match.1)
            guard !label.hasPrefix("^") else { continue } // footnote definition
            let normalized = normalizeLabel(label)
            let used = lines.lines.enumerated().contains { other in
                other.offset != index && other.element.text.contains("[") && !codeLines.contains(other.offset + 1)
                    && Self.uses(other.element.text, label: normalized)
            }
            let labelStart = (line.text as NSString).range(of: "[" + label + "]")
            let range = labelStart.location == NSNotFound ? nil
                : NSRange(location: line.start + labelStart.location + 1, length: (label as NSString).length)
            result.definitions.append(Definition(label: label, line: index + 1, range: range, isUsed: used))
        }
        // Unresolved full references whose label is defined are cmark's business; keep only
        // labels without a definition.
        let defined = Set(result.definitions.map { normalizeLabel($0.label) })
        result.undefinedReferences = result.undefinedReferences
            .filter { !defined.contains(normalizeLabel($0.label)) }
            .map { reference in
                var reference = reference
                reference.range = lines.find(text: "[" + reference.label + "]", near: reference.line).map {
                    NSRange(location: $0.location + 1, length: $0.length - 2)
                }
                return reference
            }
        return result
    }

    static func normalizeLabel(_ label: String) -> String {
        label.lowercased().split(whereSeparator: \.isWhitespace).joined(separator: " ")
    }

    /// Whether a line uses a reference label: [text][label], [label][] or [label].
    static func uses(_ line: String, label: String) -> Bool {
        for match in line.matches(of: #/\[([^\]]*)\](?:\[([^\]]*)\])?(?!:)/#) {
            let full = match.2.map(String.init)
            let candidate = (full == nil || full == "") ? String(match.1) : full!
            if normalizeLabel(candidate) == label { return true }
        }
        return false
    }

    /// Lines inside fenced or indented code blocks (1-based).
    static func codeLines(document markdown: String) -> Set<Int> {
        var result: Set<Int> = []
        guard let parser = cmark_parser_new(CMARK_OPT_DEFAULT) else { return result }
        defer { cmark_parser_free(parser) }
        cmark_parser_feed(parser, markdown, markdown.utf8.count)
        guard let document = cmark_parser_finish(parser) else { return result }
        defer { cmark_node_free(document) }
        guard let iterator = cmark_iter_new(document) else { return result }
        defer { cmark_iter_free(iterator) }
        while cmark_iter_next(iterator) != CMARK_EVENT_DONE {
            guard let node = cmark_iter_get_node(iterator), cmark_node_get_type(node) == CMARK_NODE_CODE_BLOCK else { continue }
            let start = Int(cmark_node_get_start_line(node)), end = Int(cmark_node_get_end_line(node))
            if end >= start { result.formUnion(start...end) }
        }
        return result
    }

    static func htmlLinks(_ html: String, firstLine: Int, lines: SourceLines) -> [Link] {
        var result: [Link] = []
        // (Regex isn't Sendable, so patterns stay local.)
        for match in html.matches(of: #/<(a|img)\b[^>]*?\s(href|src)\s*=\s*["']([^"']*)["']/#.ignoresCase()) {
            let isImage = match.1.lowercased() == "img"
            let lineOffset = html[..<match.range.lowerBound].filter { $0 == "\n" }.count
            let destination = HTMLEntities.decode(String(match.3))
            result.append(Link(kind: isImage ? .htmlImage : .htmlLink, text: "", destination: destination,
                               line: firstLine + lineOffset, range: lines.find(text: String(match.3), near: firstLine + lineOffset)))
        }
        return result
    }
}

/// Source lines with their UTF-16 offsets, to turn a line number back into a range.
struct SourceLines {
    struct Line { let text: String; let start: Int }
    let lines: [Line]

    init(_ source: String) {
        let ns = source as NSString
        var lines: [Line] = []
        ns.enumerateSubstrings(in: NSRange(location: 0, length: ns.length), options: [.byLines]) { text, range, _, _ in
            lines.append(Line(text: text ?? "", start: range.location))
        }
        self.lines = lines
    }

    /// The first occurrence of `text` on the given line or the next few (a paragraph can wrap).
    func find(text: String, near line: Int) -> NSRange? {
        guard !text.isEmpty, line >= 1 else { return nil }
        for index in (line - 1)..<min(lines.count, line + 4) where index >= 0 {
            let found = (lines[index].text as NSString).range(of: text)
            if found.location != NSNotFound { return NSRange(location: lines[index].start + found.location, length: found.length) }
        }
        return nil
    }

    /// A link destination as written: cmark's URL, its percent-decoded form, or in a reference
    /// definition elsewhere in the document.
    func find(destination: String, near line: Int) -> NSRange? {
        let candidates = [destination, destination.removingPercentEncoding].compactMap { $0 }
        // The whole destination first ("(docs/" must not match inside "(docs/a.md").
        for candidate in candidates {
            for (open, close) in [("(", ")"), ("(", " "), ("(", "\t"), ("(<", ">")] {
                if let range = find(text: open + candidate + close, near: line) {
                    let start = (open as NSString).length
                    return NSRange(location: range.location + start, length: (candidate as NSString).length)
                }
            }
        }
        for candidate in candidates {
            if let range = find(text: "(" + candidate, near: line) {
                return NSRange(location: range.location + 1, length: range.length - 1)
            }
            if let range = find(text: "(<" + candidate, near: line) {
                return NSRange(location: range.location + 2, length: range.length - 2)
            }
        }
        for candidate in candidates {
            for (index, text) in lines.enumerated() where text.text.range(of: #"^ {0,3}\[[^\]]+\]:\s*<?"#, options: .regularExpression) != nil {
                let found = (text.text as NSString).range(of: candidate)
                if found.location != NSNotFound { _ = index; return NSRange(location: text.start + found.location, length: found.length) }
            }
        }
        return nil
    }
}
