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

    /// From a document the folder index already prepared (no second parse).
    public static func extract(from document: SearchDocument) -> MarkdownMetadata {
        var metadata = frontMatter(of: document.source)
        metadata.headings = document.headings.map(\.text)
        metadata.title = metadata.title ?? document.headings.first { $0.level == 1 }?.text
        metadata.text = document.text
        metadata.words = WordCount.count(markdown: document.source).words
        return metadata
    }

    public static func extract(from source: String) -> MarkdownMetadata {
        var metadata = frontMatter(of: source)
        let lines = RenderedText.lines(of: source)
        metadata.headings = lines.filter { $0.headingLevel > 0 }.map(\.text)
        metadata.title = metadata.title ?? lines.first { $0.headingLevel == 1 }?.text
        metadata.text = lines.map(\.text).joined(separator: "\n")
        metadata.words = WordCount.count(markdown: source).words
        return metadata
    }

    /// Title, keywords, authors and description from front matter (the rest left empty).
    static func frontMatter(of source: String) -> MarkdownMetadata {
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
        return MarkdownMetadata(title: scalars["title"].flatMap { $0.isEmpty ? nil : $0 }, headings: [], keywords: list(["tags", "keywords"]),
                                authors: list(["author", "authors"]), description: scalars["description"].flatMap { $0.isEmpty ? nil : $0 },
                                text: "", words: 0)
    }
}
