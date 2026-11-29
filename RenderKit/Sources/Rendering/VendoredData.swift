import Foundation

/// Lazily loaded, immutable data files vendored under Resources/vendor.
enum VendoredData {
    private static func json<T: Decodable>(_ type: T.Type, _ name: String, in subdirectory: String) -> T? {
        guard let url = MarkdownRenderKit.resourceBundle.url(forResource: name, withExtension: "json", subdirectory: subdirectory),
              let data = try? Data(contentsOf: url) else { return nil }
        return try? JSONDecoder().decode(T.self, from: data)
    }

    /// gemoji alias → Unicode emoji.
    static let emoji: [String: String] = json([String: String].self, "emoji", in: "vendor/gemoji") ?? [:]

    /// GitHub-only emoji names (rendered by GitHub as images, no Unicode equivalent).
    static let customEmoji: Set<String> = Set(json([String].self, "custom", in: "vendor/gemoji") ?? [])

    struct Linguist: Decodable {
        /// Lowercased language name or alias → TextMate scope (e.g. "js" → "source.js").
        let lookup: [String: String]
        /// TextMate scope → Shiki language id.
        let shiki: [String: String]
    }

    static let linguist: Linguist = json(Linguist.self, "languages", in: "vendor/linguist") ?? Linguist(lookup: [:], shiki: [:])

    struct Octicon: Decodable {
        let width: Int
        let path: String
    }

    static let octicons: [String: Octicon] = json([String: Octicon].self, "octicons", in: "vendor/octicons") ?? [:]

    static func css(_ name: String) -> String {
        guard let url = MarkdownRenderKit.resourceBundle.url(forResource: name, withExtension: "css", subdirectory: "vendor/github-markdown-css"),
              let text = try? String(contentsOf: url, encoding: .utf8) else { return "" }
        return text
    }
}
