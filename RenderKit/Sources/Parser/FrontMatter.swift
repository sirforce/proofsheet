import Foundation

/// YAML front matter, rendered the way github.com's file view does: a table
/// whose header row holds the top-level keys and whose body row holds values
/// (lists and nested maps become nested tables). Only a conservative YAML
/// subset is parsed; anything else is shown verbatim as text.
struct FrontMatter {
    indirect enum Value {
        case scalar(String)
        case list([Value])
        case map([(String, Value)])
    }

    let entries: [(String, Value)]

    /// Splits `---\n…\n---` (or `...`) front matter from the body.
    static func split(_ text: String) -> (FrontMatter, String)? {
        var lines = text.split(separator: "\n", omittingEmptySubsequences: false)
        guard let first = lines.first, first.trimmingCharacters(in: .whitespaces) == "---" || first == "---\r" else { return nil }
        lines.removeFirst()
        guard let end = lines.firstIndex(where: { let t = $0.trimmingCharacters(in: .whitespacesAndNewlines); return t == "---" || t == "..." }) else { return nil }
        let yamlLines = lines[..<end].map { String($0).replacingOccurrences(of: "\r", with: "") }
        let body = lines[(end + 1)...].joined(separator: "\n")
        guard let matter = parse(yamlLines), !matter.entries.isEmpty else { return nil }
        return (matter, body)
    }

    private static func parse(_ lines: [String]) -> FrontMatter? {
        var index = 0
        let entries = parseMap(lines, &index, indent: 0)
        guard let entries else { return nil }
        return FrontMatter(entries: entries)
    }

    private static func indentation(_ line: String) -> Int { line.prefix(while: { $0 == " " }).count }

    private static func parseMap(_ lines: [String], _ index: inout Int, indent: Int) -> [(String, Value)]? {
        var result: [(String, Value)] = []
        while index < lines.count {
            let line = lines[index]
            if line.trimmingCharacters(in: .whitespaces).isEmpty || line.trimmingCharacters(in: .whitespaces).hasPrefix("#") { index += 1; continue }
            let level = indentation(line)
            if level < indent { break }
            guard level == indent, let colon = line.firstIndex(of: ":") else { return result.isEmpty ? nil : result }
            let key = line[..<colon].trimmingCharacters(in: .whitespaces)
            let rest = line[line.index(after: colon)...].trimmingCharacters(in: .whitespaces)
            index += 1
            if rest.isEmpty {
                // Nested block: list or map.
                if index < lines.count, lines[index].trimmingCharacters(in: .whitespaces).hasPrefix("- ") || lines[index].trimmingCharacters(in: .whitespaces) == "-" {
                    var items: [Value] = []
                    let listIndent = indentation(lines[index])
                    while index < lines.count, indentation(lines[index]) == listIndent, lines[index].trimmingCharacters(in: .whitespaces).hasPrefix("-") {
                        let item = lines[index].trimmingCharacters(in: .whitespaces).dropFirst().trimmingCharacters(in: .whitespaces)
                        items.append(.scalar(unquote(item)))
                        index += 1
                    }
                    result.append((key, .list(items)))
                } else if index < lines.count, indentation(lines[index]) > indent, let nested = parseMap(lines, &index, indent: indentation(lines[index])) {
                    result.append((key, .map(nested)))
                } else {
                    result.append((key, .scalar("")))
                }
            } else if rest.hasPrefix("["), rest.hasSuffix("]") {
                let items = rest.dropFirst().dropLast().split(separator: ",").map { Value.scalar(unquote($0.trimmingCharacters(in: .whitespaces))) }
                result.append((key, .list(items)))
            } else {
                result.append((key, .scalar(unquote(rest))))
            }
        }
        return result
    }

    private static func unquote(_ value: String) -> String {
        if value.count >= 2, (value.hasPrefix("\"") && value.hasSuffix("\"")) || (value.hasPrefix("'") && value.hasSuffix("'")) {
            return String(value.dropFirst().dropLast())
        }
        return value
    }

    // MARK: Rendering

    func tableNode() -> HTMLNode {
        Self.table(entries)
    }

    private static func table(_ entries: [(String, Value)]) -> HTMLNode {
        let headRow = HTMLNode.element("tr", children: entries.map { .element("th", children: [.text($0.0)]) })
        let bodyRow = HTMLNode.element("tr", children: entries.map { .element("td", children: [cell($0.1)]) })
        let table = HTMLNode.element("table", [("class", "front-matter")], children: [
            .element("thead", children: [headRow]),
            .element("tbody", children: [bodyRow]),
        ])
        return table
    }

    private static func cell(_ value: Value) -> HTMLNode {
        switch value {
        case .scalar(let text):
            return .element("div", children: [.text(text)])
        case .list(let items):
            let row = HTMLNode.element("tr", children: items.map { .element("td", children: [cell($0)]) })
            return .element("div", children: [.element("table", children: [.element("tbody", children: [row])])])
        case .map(let entries):
            return .element("div", children: [table(entries)])
        }
    }
}
