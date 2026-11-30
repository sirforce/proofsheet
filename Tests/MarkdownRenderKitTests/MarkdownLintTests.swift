import Foundation
import Testing
@testable import MarkdownRenderKit

/// Markdown lint (spec §19.9): each rule, its fix, and configuration files.
@Suite struct MarkdownLintTests {
    func rules(_ text: String, _ configuration: LintConfiguration = .standard) -> [String] {
        MarkdownLint.lint(text, configuration: configuration).map { "\($0.rule):\($0.line)" }
    }

    func fixed(_ text: String, rule: String) throws -> String {
        let issue = try #require(MarkdownLint.lint(text).first { $0.rule == rule }, "\(rule)")
        let fix = try #require(issue.fix, "\(rule) fix")
        return (text as NSString).replacingCharacters(in: fix.range, with: fix.replacement)
    }

    @Test func cleanDocumentsHaveNoIssues() {
        let clean = "---\ntags: [a]\n---\n# Title\n\nText with a hard break  \nnext line.\n\n- one\n- two\n\n```swift\nlet x = 1   \n```\n\n## Part\n\nMore.\n"
        #expect(rules(clean) == [])
    }

    @Test func headingRules() throws {
        #expect(rules("# A\n\n### C\n") == ["MD001:3"])
        #expect(try fixed("# A\n\n### C\n", rule: "MD001") == "# A\n\n## C\n", "only the marker changes")
        #expect(rules("# A\n\nB\n---\n") == ["MD003:3"])
        #expect(rules("# A\n\n## Same\n\n## Same\n\n### Sub\n\n## Other\n\n### Sub\n") == ["MD024:5"], "siblings only")
        #expect(rules("# A\n\n# B\n") == ["MD025:3"])
        #expect(rules("---\ntitle: T\n---\n# A\n") == ["MD025:4"], "a front matter title is the first H1")
        #expect(rules("# A\nText\n") == ["MD022:1"])
        #expect(try fixed("# A\nText\n", rule: "MD022") == "# A\n\nText\n")
    }

    @Test func whitespaceRules() throws {
        #expect(rules("# A\n\nText   \n") == ["MD009:3"])
        #expect(try fixed("# A\n\nText   \n", rule: "MD009") == "# A\n\nText\n")
        #expect(rules("# A\n\nHard break  \nok\n") == [], "two spaces are a line break")
        #expect(rules("# A\n\n\n\nText\n") == ["MD012:3", "MD012:4"], "each extra blank line")
        #expect(try fixed("# A\n\n\n\nText\n", rule: "MD012") == "# A\n\n\nText\n", "one extra blank line removed per fix")
        #expect(rules("# A\n\n\tTabbed text\n") == [], "MD010 is off by default")
        #expect(rules("# A\n\nNo final newline") == [], "MD047 is off by default")
    }

    @Test func blockRules() throws {
        #expect(rules("# A\n\nText\n```swift\nx\n```\n") == ["MD031:4"])
        #expect(try fixed("# A\n\nText\n```swift\nx\n```\n", rule: "MD031") == "# A\n\nText\n\n```swift\nx\n```\n")
        #expect(rules("# A\n\n```\nx\n```\n") == ["MD040:3"])
        #expect(rules("# A\n\nText\n- item\n") == ["MD032:4"], "a list can interrupt a paragraph")
        #expect(rules("# A\n\n- one\n* two\n") == ["MD032:3", "MD004:4", "MD032:4"], "a different marker starts another list")
        #expect(try fixed("# A\n\n- one\n\n* two\n", rule: "MD004") == "# A\n\n- one\n\n- two\n")
        #expect(rules("# A\n\n[empty]() and ![](pic.png)\n") == ["MD042:3", "MD045:3"])
    }

    @Test func configurationFiles() {
        let json = LintConfiguration.parse("""
            // comments are fine (.jsonc)
            { "MD001": false, "no-trailing-spaces": false, "MD010": true, "MD013": { "line_length": 100 }, "MD024": { "siblings_only": true } }
            """, yaml: false)
        #expect(!json.enabled.contains("MD001") && !json.enabled.contains("MD009") && json.enabled.contains("MD010") && json.enabled.contains("MD024"))
        #expect(json.ignored == ["MD013"], "unknown rules are listed; siblings_only is supported")
        let yaml = LintConfiguration.parse("default: false\nMD040: true # code languages\n", yaml: true)
        #expect(yaml.enabled == ["MD040"])
        #expect(rules("# A\n\n### C\n", json) == [])
    }
}
