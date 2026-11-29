import Foundation
import Testing
@testable import MarkdownRenderKit

/// XSS corpus (spec §14): rendered output must never be able to execute script.
@Suite struct SanitizerTests {
    static let renderer = MarkdownRenderer()
    static let commentRenderer = MarkdownRenderer(options: .init(profile: .comment))

    /// Structural check on the parsed output DOM (not string matching), so encoded tricks can't hide.
    static func assertInert(_ html: String, sourceLocation: SourceLocation = #_sourceLocation) {
        let root = HTMLParser.parseFragment(html)
        let forbiddenElements: Set<String> = ["script", "style", "iframe", "object", "embed", "form", "input", "button", "textarea",
                                              "select", "link", "meta", "base", "frame", "frameset", "applet", "template", "noscript", "math"]
        for node in root.descendants() where node.isElement {
            if node.name == "input" {
                // Only GitHub's disabled task-list checkbox is allowed.
                #expect(node.attribute("class") == "task-list-item-checkbox" && node.hasAttribute("disabled"), "unexpected input", sourceLocation: sourceLocation)
                continue
            }
            if node.name == "svg" {
                // Only our own Octicons (trusted, generated) may appear.
                #expect(node.attribute("data-component") == "Octicon", "untrusted svg", sourceLocation: sourceLocation)
                continue
            }
            #expect(!forbiddenElements.contains(node.name), "forbidden element <\(node.name)>", sourceLocation: sourceLocation)
            for attribute in node.attributes {
                let name = attribute.name
                #expect(!name.hasPrefix("on"), "event handler \(name) on <\(node.name)>", sourceLocation: sourceLocation)
                #expect(!["srcdoc", "formaction", "action", "srcset"].contains(name) || node.name == "source", "dangerous attribute \(name)", sourceLocation: sourceLocation)
                if name == "style" {
                    // Only the style values our filters generate.
                    let generated = attribute.value.hasPrefix("max-width: 100%;") || attribute.value.hasPrefix("display: ")
                    #expect(generated, "document-supplied style on <\(node.name)>: \(attribute.value)", sourceLocation: sourceLocation)
                }
                if ["href", "src", "cite", "longdesc", "poster", "data", "xlink:href"].contains(name),
                   let scheme = Sanitizer.scheme(of: attribute.value) {
                    #expect(["http", "https", "mailto", "github-mac", "github-windows", "x-github-client"].contains(scheme),
                            "disallowed URL scheme \(scheme) in \(name)", sourceLocation: sourceLocation)
                }
                if name == "id" || name == "name" {
                    let allowed = attribute.value.hasPrefix("user-content-") || ["footnote-label", ""].contains(attribute.value)
                    #expect(allowed, "unprefixed \(name)=\(attribute.value)", sourceLocation: sourceLocation)
                }
            }
        }
    }

    @Test(arguments: ["xss-basic.md", "xss-elements.md", "xss-attributes.md", "malformed.md"])
    func securityFixturesAreInert(_ name: String) throws {
        let url = FixtureCorpus.root.appending(path: "security").appending(path: name)
        let text = try #require(FixtureCorpus.text(of: url))
        Self.assertInert(Self.renderer.render(text).html)
        Self.assertInert(Self.commentRenderer.render(text).html)
    }

    @Test func entireCorpusIsInert() {
        for url in FixtureCorpus.allMarkdown() {
            guard let text = FixtureCorpus.text(of: url) else { continue }
            Self.assertInert(Self.renderer.render(text).html)
        }
    }

    @Test(arguments: [
        "<a href=\"javascript:alert(1)\">x</a>",
        "<a href=\"JAVASCRIPT:alert(1)\">x</a>",
        "<a href=\"&#x6A;avascript:alert(1)\">x</a>",
        "<a href=\"java\tscript:alert(1)\">x</a>",
        "<a href=\"\u{0001}javascript:alert(1)\">x</a>",
        "[x](javascript:alert(1))",
        "[x](JaVaScRiPt:alert(1))",
        "![x](javascript:alert(1))",
        "<img src=x onerror=alert(1)>",
        "<svg><script>alert(1)</script></svg>",
        "<svg/onload=alert(1)>",
        "<math><mi xlink:href=\"javascript:alert(1)\">x</mi></math>",
        "<iframe srcdoc=\"<script>alert(1)</script>\"></iframe>",
        "<form><button formaction=javascript:alert(1)>x</button></form>",
        "<div style=\"background:url(javascript:alert(1))\">x</div>",
        "<a href=\"data:text/html,<script>alert(1)</script>\">x</a>",
        "<img src=\"data:image/svg+xml,<svg onload=alert(1)>\">",
        "<details open ontoggle=alert(1)>x</details>",
        "<video><source onerror=alert(1)></video>",
        "<object data=\"javascript:alert(1)\"></object>",
        "<embed src=\"javascript:alert(1)\">",
        "<meta http-equiv=refresh content=\"0;url=javascript:alert(1)\">",
        "<base href=\"javascript:/\">",
        "<isindex action=javascript:alert(1)>",
        "<scr<script>ipt>alert(1)</scr</script>ipt>",
        "<<script>script>alert(1)<</script>/script>",
        "<!--<script>alert(1)//--><script>alert(1)</script>",
        "<style>@import 'javascript:alert(1)';</style>",
        "<a href=\"vbscript:msgbox(1)\">x</a>",
        "<a href=\"livescript:alert(1)\">x</a>",
        "<table background=\"javascript:alert(1)\"><tr><td>x</td></tr></table>",
        "<input type=\"image\" src=\"javascript:alert(1)\">",
    ])
    func payloadIsNeutralized(_ payload: String) {
        Self.assertInert(Self.renderer.render(payload).html)
        Self.assertInert(Self.renderer.render("Paragraph \(payload) inline").html)
        Self.assertInert(Self.renderer.render("- item \(payload)").html)
    }

    @Test func idsArePrefixedAndLowercased() {
        let html = Self.renderer.render("<div id=\"Toolbar\" name=\"Main\">x</div>").html
        #expect(html.contains("id=\"user-content-toolbar\""))
        #expect(html.contains("name=\"user-content-main\""))
    }

    @Test func schemeDetection() {
        #expect(Sanitizer.scheme(of: "https://x") == "https")
        #expect(Sanitizer.scheme(of: " \u{1}JaVa\tScript:x") == "javascript")
        #expect(Sanitizer.scheme(of: "/path:with/colon") == nil)
        #expect(Sanitizer.scheme(of: "relative/a:b") == nil)
        #expect(Sanitizer.scheme(of: "#frag:x") == nil)
        #expect(Sanitizer.scheme(of: "?q=a:b") == nil)
    }
}
