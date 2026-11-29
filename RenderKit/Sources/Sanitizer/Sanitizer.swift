import Foundation

/// Mirrors GitHub's HTML sanitization (html-pipeline `SanitizationFilter`), as
/// observed through GitHub's Markdown API (see docs/DECISIONS.md):
///
/// - Elements outside the allowlist are unwrapped (children kept); `script`
///   and `style` are removed with their contents.
/// - Attributes outside the allowlist are dropped; `href`/`src`/`cite`/`longdesc`
///   must use an allowed protocol or be relative.
/// - `id`/`name` values (and ARIA id references) are lowercased and prefixed with
///   `user-content-` so document HTML can never collide with page chrome.
/// - `<a>` elements left without any attribute are unwrapped.
///
/// The output can never contain script, event handlers, inline styles, forms,
/// frames or `javascript:` URLs.
enum Sanitizer {
    static let allowedElements: Set<String> = [
        "h1", "h2", "h3", "h4", "h5", "h6", "br", "b", "i", "strong", "em", "a", "pre", "code", "img", "tt", "div",
        "ins", "del", "sup", "sub", "p", "ol", "ul", "table", "thead", "tbody", "tfoot", "tr", "td", "th", "blockquote",
        "dl", "dt", "dd", "kbd", "q", "samp", "var", "hr", "ruby", "rt", "rp", "li", "s", "strike", "summary",
        "details", "mark", "span", "picture", "source", "video", "section",
    ]

    static let removeWithContents: Set<String> = ["script", "style"]

    static let globalAttributes: Set<String> = [
        "abbr", "accept", "accept-charset", "accesskey", "action", "align", "alt", "axis", "cellpadding", "cellspacing",
        "char", "charoff", "charset", "checked", "clear", "cols", "colspan", "color", "compact", "coords", "datetime",
        "dir", "disabled", "enctype", "for", "frame", "headers", "height", "hreflang", "hspace", "ismap", "itemprop",
        "label", "lang", "maxlength", "media", "method", "multiple", "name", "nohref", "noshade", "nowrap", "open",
        "prompt", "readonly", "rev", "rows", "rowspan", "rules", "scope", "selected", "shape", "size", "span", "start",
        "summary", "tabindex", "title", "type", "usemap", "valign", "value", "width", "id",
    ]

    static let ariaAttributes: Set<String> = ["aria-label", "aria-describedby", "aria-labelledby"]
    static let ariaElements: Set<String> = ["a", "img", "ol", "ul", "table", "video", "summary"]

    static let elementAttributes: [String: Set<String>] = [
        "a": ["href"],
        "img": ["src", "longdesc"],
        "div": ["itemscope", "itemtype"],
        "blockquote": ["cite"],
        "del": ["cite"],
        "ins": ["cite"],
        "q": ["cite"],
        "source": ["srcset"],
        "video": ["src", "controls", "muted"],
        "pre": ["data-meta"],
    ]

    /// Allowed URL schemes per attribute; relative URLs are always allowed.
    static let protocols: [String: Set<String>] = [
        "href": ["http", "https", "mailto", "github-windows", "github-mac", "x-github-client"],
        "src": ["http", "https"],
        "cite": ["http", "https"],
        "longdesc": ["http", "https"],
    ]

    static let idPrefix = "user-content-"

    static func sanitize(_ root: HTMLNode) {
        for child in root.children { sanitizeNode(child) }
    }

    private static func sanitizeNode(_ node: HTMLNode) {
        guard node.isElement else { return }
        // Depth-first so unwrapping doesn't skip descendants.
        for child in node.children { sanitizeNode(child) }

        if removeWithContents.contains(node.name) {
            node.detach()
            return
        }
        guard allowedElements.contains(node.name) else {
            node.unwrap()
            return
        }

        let allowedHere = elementAttributes[node.name] ?? []
        node.attributes = node.attributes.compactMap { attribute in
            let name = attribute.name
            let isAria = ariaAttributes.contains(name) && ariaElements.contains(node.name)
            guard globalAttributes.contains(name) || allowedHere.contains(name) || isAria else { return nil }

            if let allowed = protocols[name] {
                guard isAllowedURL(attribute.value, schemes: allowed) else { return nil }
            }
            switch name {
            case "id", "name":
                return (name, prefixed(attribute.value))
            case "aria-describedby", "aria-labelledby":
                let ids = attribute.value.split(whereSeparator: \.isWhitespace).map { prefixed(String($0)) }
                return (name, ids.joined(separator: " "))
            default:
                return attribute
            }
        }

        if node.name == "a", node.attributes.isEmpty {
            node.unwrap()
        }
    }

    static func prefixed(_ value: String) -> String {
        let lower = value.lowercased()
        return lower.hasPrefix(idPrefix) ? lower : idPrefix + lower
    }

    /// The scheme of a URL as browsers would see it, or nil when relative.
    static func scheme(of url: String) -> String? {
        // Browsers strip leading/trailing C0 controls and spaces, and ignore tab/newline anywhere.
        let cleaned = url.unicodeScalars.filter { $0 != "\t" && $0 != "\n" && $0 != "\r" }
        let trimmed = String(String.UnicodeScalarView(cleaned)).trimmingCharacters(in: CharacterSet(charactersIn: "\u{0}"..."\u{20}"))
        guard let colon = trimmed.firstIndex(of: ":") else { return nil }
        let prefix = trimmed[..<colon]
        if prefix.contains(where: { $0 == "/" || $0 == "?" || $0 == "#" }) { return nil }
        return prefix.lowercased()
    }

    static func isAllowedURL(_ url: String, schemes: Set<String>) -> Bool {
        guard let scheme = scheme(of: url) else { return true }
        return schemes.contains(scheme)
    }
}
