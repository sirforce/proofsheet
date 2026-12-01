import Foundation

/// What Spotlight indexes for a Markdown file (spec §19.13): title, headings, keywords, authors,
/// description, the text without markup and a word count. Fast: front matter and one cmark
/// parse, no rendering (no Mermaid, no math).
public struct MarkdownMetadata: Sendable, Equatable {
    public var title: String?
    public var headings: [String]
    public var keywords: [String]
    public var authors: [String]
    public var description: String?
    public var text: String
    public var words: Int

    public static func extract(from source: String) -> MarkdownMetadata {
        var scalars: [String: String] = [:]
        var lists: [String: [String]] = [:]
        if let matter = FrontMatterProperties.read(source) {
            for property in matter.properties {
                let key = property.key.lowercased()
                switch property.value {
                case .scalar(let scalar): scalars[key] = scalar.value.trimmingCharacters(in: .whitespaces)
                case .flowList(let items, _), .blockList(let items, _, _): lists[key] = items.map(\.value).filter { !$0.isEmpty }
                default: break
                }
            }
        }
        func list(_ keys: [String]) -> [String] {
            for key in keys {
                if let values = lists[key], !values.isEmpty { return values }
                if let value = scalars[key], !value.isEmpty {
                    return value.split(separator: ",").map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty }
                }
            }
            return []
        }
        let lines = RenderedText.lines(of: source)
        let headings = lines.filter { $0.headingLevel > 0 }.map(\.text)
        let firstH1 = lines.first { $0.headingLevel == 1 }?.text
        let text = lines.map(\.text).joined(separator: "\n")
        let title = scalars["title"].flatMap { $0.isEmpty ? nil : $0 } ?? firstH1
        return MarkdownMetadata(title: title, headings: headings, keywords: list(["tags", "keywords"]),
                                authors: list(["author", "authors"]), description: scalars["description"].flatMap { $0.isEmpty ? nil : $0 },
                                text: text, words: WordCount.count(markdown: source).words)
    }
}
