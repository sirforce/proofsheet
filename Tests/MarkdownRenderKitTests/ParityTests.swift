import Foundation
import Testing
@testable import MarkdownRenderKit

/// GitHub parity (spec §14): every fixture rendered by GitHub's API vs. ours.
///
/// Writes a report to build/parity-report.md and enforces the phase threshold.
@Suite struct ParityTests {
    static let threshold = 0.90

    struct Outcome {
        let path: String
        let passed: Bool
        let expected: String
        let actual: String
    }

    static func compare(mode: String, profile: RenderOptions.Profile, extract: (String) -> String = { $0 }) -> [Outcome] {
        let renderer = MarkdownRenderer(options: .init(profile: profile))
        return FixtureCorpus.allMarkdown().compactMap { url in
            guard let reference = FixtureCorpus.reference(for: url, mode: mode),
                  let text = FixtureCorpus.text(of: url) else { return nil }
            let expected = extract(ParityNormalizer.normalize(reference))
            let actual = extract(ParityNormalizer.normalize(renderer.render(text).html))
            return Outcome(path: FixtureCorpus.relativePath(url), passed: expected == actual, expected: expected, actual: actual)
        }
    }

    /// Full-document parity against `gfm` mode (comment profile).
    @Test func gfmParity() throws {
        let outcomes = Self.compare(mode: "gfm", profile: .comment)
        try #require(!outcomes.isEmpty, "No fixtures/references found — run scripts/fetch-github-reference.sh")
        let ratio = Self.writeReport(outcomes, name: "parity-report.md", title: "GitHub parity (gfm mode, comment profile)")
        #expect(ratio >= Self.threshold, "Parity \(ratio) below \(Self.threshold); see build/parity-report.md")
    }

    /// File-view headings (anchors, slugs, de-duplication) against `markdown` mode.
    @Test func headingParity() throws {
        let headingsOnly: (String) -> String = { html in
            let root = HTMLParser.parseFragment(html)
            return root.elements(named: "div")
                .filter { $0.attribute("class") == "markdown-heading" }
                .map { HTMLSerializer.serialize($0) }
                .joined(separator: "\n")
        }
        let outcomes = Self.compare(mode: "markdown", profile: .fileView, extract: headingsOnly)
            .filter { !$0.expected.isEmpty || !$0.actual.isEmpty }
        let ratio = Self.writeReport(outcomes, name: "heading-parity-report.md", title: "Heading anchors (markdown mode, file-view profile)")
        #expect(ratio >= Self.threshold, "Heading parity \(ratio) below \(Self.threshold); see build/heading-parity-report.md")
    }

    @discardableResult
    static func writeReport(_ outcomes: [Outcome], name: String, title: String) -> Double {
        let passed = outcomes.filter(\.passed).count
        let ratio = outcomes.isEmpty ? 0 : Double(passed) / Double(outcomes.count)
        var groups: [String: (Int, Int)] = [:]
        for outcome in outcomes {
            let group = outcome.path.split(separator: "/").first.map(String.init) ?? "."
            var entry = groups[group] ?? (0, 0)
            entry.1 += 1
            if outcome.passed { entry.0 += 1 }
            groups[group] = entry
        }
        var report = "# \(title)\n\n**\(passed)/\(outcomes.count) (\(String(format: "%.1f", ratio * 100))%)**\n\n| Group | Passed |\n| --- | --- |\n"
        for (group, counts) in groups.sorted(by: { $0.key < $1.key }) {
            report += "| \(group) | \(counts.0)/\(counts.1) |\n"
        }
        report += "\n## Failures\n"
        for outcome in outcomes where !outcome.passed {
            report += "\n### \(outcome.path)\n\n```diff\n\(lineDiff(outcome.expected, outcome.actual))\n```\n"
        }
        let dir = FixtureCorpus.root.deletingLastPathComponent().appending(path: "build", directoryHint: .isDirectory)
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        let failures = dir.appending(path: name.replacingOccurrences(of: ".md", with: ""), directoryHint: .isDirectory)
        try? FileManager.default.removeItem(at: failures)
        for outcome in outcomes where !outcome.passed {
            let base = failures.appending(path: outcome.path)
            try? FileManager.default.createDirectory(at: base.deletingLastPathComponent(), withIntermediateDirectories: true)
            let pretty: (String) -> String = { $0.replacingOccurrences(of: "><", with: ">\n<") + "\n" }
            try? pretty(outcome.expected).write(to: base.appendingPathExtension("expected.html"), atomically: true, encoding: .utf8)
            try? pretty(outcome.actual).write(to: base.appendingPathExtension("actual.html"), atomically: true, encoding: .utf8)
        }
        try? report.write(to: dir.appending(path: name), atomically: true, encoding: .utf8)
        return ratio
    }

    static func lineDiff(_ expected: String, _ actual: String) -> String {
        let a = expected.replacingOccurrences(of: "><", with: ">\n<").split(separator: "\n", omittingEmptySubsequences: false)
        let b = actual.replacingOccurrences(of: "><", with: ">\n<").split(separator: "\n", omittingEmptySubsequences: false)
        let diff = b.difference(from: a)
        var lines: [String] = []
        for change in diff {
            switch change {
            case .remove(_, let line, _): lines.append("- \(line)")
            case .insert(_, let line, _): lines.append("+ \(line)")
            }
        }
        return lines.prefix(40).joined(separator: "\n")
    }
}
