import Foundation

/// Front matter as editable properties (spec §19.6). Reads the top level of YAML front matter
/// with the source range of every value, so editing a property replaces only that value's
/// characters and keeps its quoting and list style. Anything beyond flat scalars and flat
/// lists is shown read-only. Ranges are UTF-16.
public struct FrontMatterProperties: Sendable, Equatable {
    public enum Quoting: Sendable, Equatable { case plain, single, double }

    public struct Scalar: Sendable, Equatable {
        public var value: String
        /// The characters of the value as written, quotes included (not a trailing comment).
        public var range: NSRange
        public var quoting: Quoting
    }

    public enum Value: Sendable, Equatable {
        case scalar(Scalar)
        /// `[a, b]` on the key's line (`range` covers the brackets).
        case flowList([Scalar], range: NSRange)
        /// `- a` lines under the key (`range` covers those lines with their endings).
        case blockList([Scalar], range: NSRange, indent: String)
        /// Shown, not edited here (nested maps, multi-line strings, anchors, tags, TOML).
        case readOnly(String)
    }

    public struct Property: Sendable, Equatable {
        public var key: String
        public var value: Value
        /// 1-based line of the key.
        public var line: Int
    }

    public enum Format: Sendable, Equatable { case yaml, toml }

    public var format: Format
    public var properties: [Property]
    /// Where a new `key: value` line goes (the start of the closing `---`).
    public var insertionPoint: Int
    public var lineEnding: String

    // MARK: Reading

    public static func read(_ text: String) -> FrontMatterProperties? {
        let ns = text as NSString
        let lines = MarkdownTable.lines(of: ns)
        guard let first = lines.first else { return nil }
        let opener = ns.substring(with: first.range).trimmingCharacters(in: .whitespaces)
        guard opener == "---" || opener == "+++" else { return nil }
        let format: Format = opener == "+++" ? .toml : .yaml
        guard let closeIndex = lines.indices.dropFirst().first(where: { index in
            let line = ns.substring(with: lines[index].range).trimmingCharacters(in: .whitespaces)
            return format == .toml ? line == "+++" : (line == "---" || line == "...")
        }) else { return nil }
        let body = Array(lines[1..<closeIndex])
        let ending = first.ending.isEmpty ? "\n" : first.ending
        var result = FrontMatterProperties(format: format, properties: [], insertionPoint: lines[closeIndex].range.location, lineEnding: ending)

        var index = 0
        while index < body.count {
            let line = body[index]
            let text = ns.substring(with: line.range)
            let lineNumber = index + 2
            index += 1
            guard let first = text.first, first != " ", first != "\t", first != "#", !text.trimmingCharacters(in: .whitespaces).isEmpty else { continue }
            if format == .toml {
                if let equals = text.firstIndex(of: "=") {
                    let key = text[..<equals].trimmingCharacters(in: .whitespaces)
                    result.properties.append(Property(key: key, value: .readOnly(text[text.index(after: equals)...].trimmingCharacters(in: .whitespaces)), line: lineNumber))
                }
                continue
            }
            guard let colon = keyColon(in: text) else { continue }
            let key = String(text[..<colon])
            let afterColon = text.index(after: colon)
            let restOffset = (String(text[..<afterColon]) as NSString).length
            var restStart = restOffset
            let lineNS = text as NSString
            while restStart < lineNS.length, lineNS.character(at: restStart) == 0x20 || lineNS.character(at: restStart) == 0x09 { restStart += 1 }
            let rest = lineNS.substring(from: restStart)
            let restRange = NSRange(location: line.range.location + restStart, length: lineNS.length - restStart)

            // Indented lines that belong to this key.
            var children: [MarkdownTable.Line] = []
            while index < body.count {
                let next = ns.substring(with: body[index].range)
                if next.trimmingCharacters(in: .whitespaces).isEmpty || next.hasPrefix(" ") || next.hasPrefix("\t") || next.hasPrefix("- ") {
                    if next.hasPrefix("- ") && !rest.isEmpty { break }
                    children.append(body[index])
                    index += 1
                } else {
                    break
                }
            }
            while let last = children.last, ns.substring(with: last.range).trimmingCharacters(in: .whitespaces).isEmpty { children.removeLast() }

            let value: Value
            if rest.isEmpty || rest.hasPrefix("#") {
                value = blockList(children, ns: ns) ?? .readOnly(children.map { ns.substring(with: $0.range) }.joined(separator: "\n"))
            } else if !children.isEmpty || "|>&*!{".contains(rest.first!) {
                value = .readOnly(([rest] + children.map { ns.substring(with: $0.range) }).joined(separator: "\n"))
            } else if rest.hasPrefix("[") {
                value = flowList(rest, at: restRange.location) ?? .readOnly(rest)
            } else if let scalar = scalar(rest, at: restRange.location) {
                value = .scalar(scalar)
            } else {
                value = .readOnly(rest)
            }
            result.properties.append(Property(key: key, value: value, line: lineNumber))
        }
        return result
    }

    /// The colon ending a plain top-level key (`key:` followed by a space or the line end).
    static func keyColon(in line: String) -> String.Index? {
        guard let first = line.first, first != "\"", first != "'", first != "-", first != "?" else { return nil }
        var index = line.startIndex
        while index < line.endIndex {
            if line[index] == ":" {
                let next = line.index(after: index)
                if next == line.endIndex || line[next] == " " || line[next] == "\t" { return index }
            }
            if line[index] == "#" { return nil }
            index = line.index(after: index)
        }
        return nil
    }

    /// A single-line scalar: plain (until a ` #` comment), 'single' or "double" quoted.
    static func scalar(_ text: String, at location: Int) -> Scalar? {
        let ns = text as NSString
        guard ns.length > 0 else { return nil }
        let first = ns.character(at: 0)
        if first == 0x22 || first == 0x27 { // " or '
            var index = 1
            while index < ns.length {
                let c = ns.character(at: index)
                if first == 0x22, c == 0x5C { index += 2; continue } // \ escape
                if c == first {
                    if first == 0x27, index + 1 < ns.length, ns.character(at: index + 1) == 0x27 { index += 2; continue } // ''
                    break
                }
                index += 1
            }
            guard index < ns.length else { return nil }
            let after = ns.substring(from: index + 1).trimmingCharacters(in: .whitespaces)
            guard after.isEmpty || after.hasPrefix("#") else { return nil }
            let inner = ns.substring(with: NSRange(location: 1, length: index - 1))
            let value = first == 0x22 ? unescapeDouble(inner) : inner.replacingOccurrences(of: "''", with: "'")
            return Scalar(value: value, range: NSRange(location: location, length: index + 1), quoting: first == 0x22 ? .double : .single)
        }
        var end = ns.length
        let comment = ns.range(of: " #")
        if comment.location != NSNotFound { end = comment.location }
        while end > 0, ns.character(at: end - 1) == 0x20 || ns.character(at: end - 1) == 0x09 { end -= 1 }
        return Scalar(value: ns.substring(to: end), range: NSRange(location: location, length: end), quoting: .plain)
    }

    static func flowList(_ text: String, at location: Int) -> Value? {
        let ns = text as NSString
        let close = ns.range(of: "]", options: .backwards)
        guard close.location != NSNotFound else { return nil }
        let after = ns.substring(from: NSMaxRange(close)).trimmingCharacters(in: .whitespaces)
        guard after.isEmpty || after.hasPrefix("#") else { return nil }
        let inner = ns.substring(with: NSRange(location: 1, length: close.location - 1))
        guard !inner.contains("["), !inner.contains("{") else { return nil }
        var items: [Scalar] = []
        var offset = 1
        for part in inner.components(separatedBy: ",") {
            let partNS = part as NSString
            var start = 0
            while start < partNS.length, partNS.character(at: start) == 0x20 { start += 1 }
            let trimmed = partNS.substring(from: start).trimmingCharacters(in: .whitespaces)
            if !trimmed.isEmpty {
                guard let item = scalar(trimmed, at: location + offset + start) else { return nil }
                items.append(item)
            }
            offset += partNS.length + 1
        }
        return .flowList(items, range: NSRange(location: location, length: NSMaxRange(close)))
    }

    static func blockList(_ lines: [MarkdownTable.Line], ns: NSString) -> Value? {
        guard !lines.isEmpty else { return nil }
        var items: [Scalar] = []
        var indent: String?
        for line in lines {
            let text = ns.substring(with: line.range)
            let leading = String(text.prefix(while: { $0 == " " }))
            guard text.dropFirst(leading.count).hasPrefix("- "), indent == nil || indent == leading else { return nil }
            indent = leading
            let itemStart = leading.count + 2
            let itemText = (text as NSString).substring(from: itemStart)
            guard keyColon(in: itemText) == nil, !itemText.hasPrefix("- "), !"|>&*!{[".contains(itemText.first ?? " "),
                  let item = scalar(itemText, at: line.range.location + itemStart) else { return nil }
            items.append(item)
        }
        guard let first = lines.first, let last = lines.last else { return nil }
        let end = NSMaxRange(last.range) + (last.ending as NSString).length
        return .blockList(items, range: NSRange(location: first.range.location, length: end - first.range.location), indent: indent ?? "")
    }

    static func unescapeDouble(_ text: String) -> String {
        var result = ""
        var escaped = false
        for c in text {
            if escaped {
                switch c {
                case "n": result.append("\n")
                case "t": result.append("\t")
                default: result.append(c)
                }
                escaped = false
            } else if c == "\\" {
                escaped = true
            } else {
                result.append(c)
            }
        }
        return result
    }

    // MARK: Editing (one edit each)

    /// A value written in the same quoting style, quoted only when plain text would change meaning.
    public static func encode(_ value: String, like quoting: Quoting) -> String {
        switch quoting {
        case .double: return "\"" + value.replacingOccurrences(of: "\\", with: "\\\\").replacingOccurrences(of: "\"", with: "\\\"") + "\""
        case .single: return "'" + value.replacingOccurrences(of: "'", with: "''") + "'"
        case .plain: return needsQuotes(value) ? encode(value, like: .double) : value
        }
    }

    /// Plain YAML that would read differently: empty, edge spaces, `: ` or ` #`, a leading
    /// indicator character, or a list separator inside a flow list.
    static func needsQuotes(_ value: String, inFlowList: Bool = false) -> Bool {
        if value.isEmpty || value != value.trimmingCharacters(in: .whitespaces) { return true }
        if value.contains(": ") || value.contains(" #") || value.hasSuffix(":") || value.contains("\n") { return true }
        if let first = value.first, "-?:,[]{}#&*!|>'\"%@`".contains(first) { return true }
        if inFlowList, value.contains(where: { ",[]{}".contains($0) }) { return true }
        return false
    }

    public func setScalar(_ property: Property, to newValue: String) -> TextSearch.Edit? {
        guard case .scalar(let scalar) = property.value else { return nil }
        return TextSearch.Edit(range: scalar.range, replacement: Self.encode(newValue, like: scalar.quoting))
    }

    /// Rewrites a list's items, keeping its style (flow or block, indentation, line ending) and
    /// each existing item's quoting (new items are plain unless they need quotes).
    public func setList(_ property: Property, to values: [String]) -> TextSearch.Edit? {
        func item(_ value: String, at index: Int, in items: [Scalar], flow: Bool) -> String {
            let quoting = index < items.count ? items[index].quoting : .plain
            if quoting == .plain, Self.needsQuotes(value, inFlowList: flow) { return Self.encode(value, like: .double) }
            return Self.encode(value, like: quoting)
        }
        switch property.value {
        case .flowList(let items, let range):
            let body = values.enumerated().map { item($1, at: $0, in: items, flow: true) }.joined(separator: ", ")
            return TextSearch.Edit(range: range, replacement: "[" + body + "]")
        case .blockList(let items, let range, let indent):
            let lines = values.enumerated().map { indent + "- " + item($1, at: $0, in: items, flow: false) + lineEnding }
            return TextSearch.Edit(range: range, replacement: lines.joined())
        default:
            return nil
        }
    }

    /// A new `key: value` line at the end of the front matter.
    public func add(key: String, value: String) -> TextSearch.Edit? {
        guard format == .yaml, !key.isEmpty, keyColon(in: key + ": x") != nil else { return nil }
        return TextSearch.Edit(range: NSRange(location: insertionPoint, length: 0), replacement: key + ": " + Self.encode(value, like: .plain) + lineEnding)
    }

    private func keyColon(in line: String) -> String.Index? { Self.keyColon(in: line) }
}
