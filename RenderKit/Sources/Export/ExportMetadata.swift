import Foundation

/// Title and book metadata for exports (spec §19.10, §19.12): front matter first, then the
/// document. Never time-based: a `date` is used only when the front matter supplies one.
public struct ExportMetadata: Sendable, Equatable {
    public var title: String
    public var author: String?
    public var language: String
    public var date: String?

    public init(title: String, author: String? = nil, language: String = "en", date: String? = nil) {
        self.title = title
        self.author = author
        self.language = language
        self.date = date
    }

    /// `title` from front matter, else the first H1, else the file name (without extension).
    public static func make(source: String, firstHeading: String?, fileURL: URL?) -> ExportMetadata {
        var scalars: [String: String] = [:]
        if let properties = FrontMatterProperties.read(source) {
            for property in properties.properties {
                switch property.value {
                case .scalar(let scalar): scalars[property.key.lowercased()] = scalar.value
                case .flowList(let items, _), .blockList(let items, _, _):
                    scalars[property.key.lowercased()] = items.map(\.value).joined(separator: ", ")
                default: break
                }
            }
        }
        func value(_ key: String) -> String? {
            scalars[key].map { $0.trimmingCharacters(in: .whitespaces) }.flatMap { $0.isEmpty ? nil : $0 }
        }
        let fileName = fileURL?.deletingPathExtension().lastPathComponent
        let title = value("title") ?? firstHeading.flatMap { $0.isEmpty ? nil : $0 } ?? fileName ?? "Untitled"
        let language = value("lang") ?? value("language") ?? "en"
        return ExportMetadata(title: title, author: value("author"), language: language, date: value("date"))
    }
}
