import Foundation

/// Defense in depth for HTML taken back out of the viewer's own page (print selection,
/// print section). That DOM was already sanitized and only Proofsheet's runtime runs on
/// the page, so it legitimately contains rendered output the document sanitizer would
/// strip (Mermaid SVG with its <style>, MathJax output, Shiki-colored spans, alert icons).
/// This pass keeps that markup but removes anything able to run code, embed content or
/// navigate: script-like elements, event handlers, and non-image URLs with unsafe schemes.
/// The page's content security policy remains the primary control.
public enum FragmentSanitizer {
    static let removedElements: Set<String> = [
        "script", "iframe", "frame", "frameset", "object", "embed", "applet", "form", "button", "textarea",
        "select", "link", "meta", "base", "noscript", "template", "portal", "audio", "video",
    ]
    static let urlAttributes: Set<String> = ["href", "src", "xlink:href", "action", "formaction", "poster", "data", "cite", "longdesc", "srcset"]

    public static func sanitize(_ html: String) -> String {
        let root = HTMLParser.parseFragment(html)
        for node in root.descendants() where node.isElement {
            if removedElements.contains(node.name) {
                node.detach()
                continue
            }
            if node.name == "input", !(node.attribute("type") == "checkbox" && node.hasAttribute("disabled")) {
                node.detach()
                continue
            }
            node.attributes.removeAll { attribute in
                let name = attribute.name
                if name.hasPrefix("on") || name == "srcdoc" || name == "formaction" { return true }
                if urlAttributes.contains(name), let scheme = Sanitizer.scheme(of: attribute.value) {
                    let lower = attribute.value.trimmingCharacters(in: .whitespaces).lowercased()
                    if scheme == "data" { return !(node.name == "img" && lower.hasPrefix("data:image/") && !lower.hasPrefix("data:image/svg")) }
                    return !["http", "https", "mailto", PageTemplate.scheme].contains(scheme)
                }
                return false
            }
        }
        return HTMLSerializer.serialize(root)
    }
}
