import CoreSpotlight
import UniformTypeIdentifiers

/// Spotlight items for Markdown files (spec §19.13, owner decision: Core Spotlight from the app).
/// The file's path is the identifier, its folder the domain (so a folder's items can be removed
/// together); results open the file in Proofsheet.
public enum SpotlightItems {
    public static func item(for fileURL: URL, metadata: MarkdownMetadata, domain: String) -> CSSearchableItem {
        let attributes = CSSearchableItemAttributeSet(contentType: UTType(filenameExtension: fileURL.pathExtension) ?? .plainText)
        attributes.title = metadata.title ?? fileURL.deletingPathExtension().lastPathComponent
        attributes.displayName = attributes.title
        attributes.contentURL = fileURL
        attributes.path = fileURL.path(percentEncoded: false)
        attributes.textContent = String(metadata.text.prefix(200_000))
        if !metadata.headings.isEmpty { attributes.headline = metadata.headings.prefix(50).joined(separator: " · ") }
        if !metadata.keywords.isEmpty { attributes.keywords = metadata.keywords }
        if !metadata.authors.isEmpty { attributes.authorNames = metadata.authors }
        attributes.contentDescription = metadata.description ?? (metadata.headings.isEmpty ? nil : metadata.headings.prefix(8).joined(separator: " · "))
        let item = CSSearchableItem(uniqueIdentifier: identifier(for: fileURL), domainIdentifier: domain, attributeSet: attributes)
        item.expirationDate = .distantFuture
        return item
    }

    public static func identifier(for fileURL: URL) -> String { fileURL.standardizedFileURL.path(percentEncoded: false) }

    public static func domain(for folder: URL) -> String { "folder:" + folder.standardizedFileURL.path(percentEncoded: false) }
}
