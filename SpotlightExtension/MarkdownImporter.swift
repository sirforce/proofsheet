import CoreSpotlight
import MarkdownRenderKit
import UniformTypeIdentifiers

/// Spotlight importer for Markdown (spec §19.13): structured metadata on top of the text Spotlight
/// already indexes. Reads only the file Spotlight hands it; no network.
final class MarkdownImporter: CSImportExtension {
    private static let logger = MarkdownRenderKit.logger(category: "spotlight")

    override func update(_ attributes: CSSearchableItemAttributeSet, forFileAt contentURL: URL) throws {
        let start = ContinuousClock.now
        let data: Data
        do {
            data = try Data(contentsOf: contentURL, options: [.mappedIfSafe])
        } catch {
            Self.logger.error("Spotlight import couldn't read the file: \(error.localizedDescription, privacy: .public)")
            throw error
        }
        guard data.count <= 20 * 1024 * 1024, let source = TextDecoding.decode(data) else { return }
        let metadata = MarkdownMetadata.extract(from: source)
        if let title = metadata.title { attributes.title = title; attributes.displayName = attributes.displayName ?? title }
        if !metadata.headings.isEmpty { attributes.headline = metadata.headings.joined(separator: " · ") }
        if !metadata.keywords.isEmpty { attributes.keywords = metadata.keywords }
        if !metadata.authors.isEmpty { attributes.authorNames = metadata.authors }
        if let description = metadata.description { attributes.contentDescription = description }
        attributes.textContent = metadata.text
        // "Words": a custom attribute (Spotlight has no standard word count for text documents).
        if let words = CSCustomAttributeKey(keyName: "com_ferree_proofsheet_words", searchable: false, searchableByDefault: false, unique: false, multiValued: false) {
            attributes.setValue(NSNumber(value: metadata.words), forCustomKey: words)
        }
        Self.logger.info("Spotlight import: title \(metadata.title != nil, privacy: .public), \(metadata.headings.count, privacy: .public) headings, \(metadata.keywords.count, privacy: .public) keywords, \(metadata.words, privacy: .public) words in \(ContinuousClock.now - start, privacy: .public)")
    }
}
