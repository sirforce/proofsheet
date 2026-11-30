import Foundation
import Testing
@testable import MarkdownRenderKit

/// Proofsheet's lint rules on markdownlint's own test documents (spec §19.9, §19.18).
/// Each fixture marks expected issues with `{MD022}`-style markers on the reported line and
/// may set its configuration in `<!-- markdownlint-configure-file {…} -->`. Only the rules
/// Proofsheet implements are compared; fixtures using inline enable/disable comments, and
/// rules configured with options, are skipped. Writes build/lint-parity-report.md.
@Suite struct MarkdownlintFixtureTests {
    static let root = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
    static let fixtures = root.appending(path: "Fixtures/markdownlint", directoryHint: .isDirectory)

    struct Tally { var agree = 0, missed = 0, extra = 0 }

    @Test func agreesWithMarkdownlint() throws {
        let files = try FileManager.default.contentsOfDirectory(at: Self.fixtures, includingPropertiesForKeys: nil)
            .filter { $0.pathExtension == "md" }.sorted { $0.lastPathComponent < $1.lastPathComponent }
        try #require(!files.isEmpty, "run scripts/fetch-markdownlint-fixtures.sh")
        let ours = Set(MarkdownLint.rules.map(\.id))
        var tallies: [String: Tally] = [:]
        var mismatches: [String] = []
        var skipped = 0, compared = 0

        for file in files {
            guard let data = try? Data(contentsOf: file), let text = String(data: data, encoding: .utf8) else { continue }
            if text.contains("markdownlint-disable") || text.contains("markdownlint-enable") || text.contains("markdownlint-capture") {
                skipped += 1
                continue
            }
            // Configuration: markdownlint turns every rule on by default.
            var enabled = ours
            var excluded = Set<String>()
            var siblingsOnly = false // markdownlint's default
            for match in text.matches(of: #/<!--\s*markdownlint-configure-file\s*(\{[\s\S]*?\})\s*-->/#) {
                let json = LintConfiguration.stripJSONComments(String(match.1))
                guard let object = (try? JSONSerialization.jsonObject(with: Data(json.utf8))) as? [String: Any] else { continue }
                if object["default"] as? Bool == false { enabled = [] }
                for (key, value) in object {
                    for rule in MarkdownLint.rules(named: key) {
                        if let on = value as? Bool {
                            if on { enabled.insert(rule.id) } else { enabled.remove(rule.id) }
                        } else if let options = value as? [String: Any], !options.isEmpty {
                            if rule.id == "MD024", options.keys.allSatisfy({ $0 == "siblings_only" }) {
                                siblingsOnly = options["siblings_only"] as? Bool ?? false
                            } else {
                                excluded.insert(rule.id) // options Proofsheet doesn't implement
                            }
                        }
                    }
                }
            }
            let compare = enabled.subtracting(excluded)
            guard !compare.isEmpty else { skipped += 1; continue }
            compared += 1

            var expected = Set<String>()
            for (index, line) in text.components(separatedBy: "\n").enumerated() {
                // markdownlint's own marker rules: {MD022} this line, {MD022:5} line 5,
                // {MD022:-2} two lines up, {MD022:+1} one line down.
                for match in line.matches(of: #/\{(MD\d+)(?::([-+]?)(\d+))?\}/#) where compare.contains(String(match.1)) {
                    var number = index + 1
                    if let value = match.3.flatMap({ Int($0) }) {
                        switch match.2 {
                        case "+": number += value
                        case "-": number -= value
                        default: number = value
                        }
                    }
                    expected.insert("\(match.1):\(number)")
                }
            }
            let actual = Set(MarkdownLint.lint(text, configuration: LintConfiguration(enabled: compare, duplicateHeadingsAmongSiblingsOnly: siblingsOnly))
                .filter { compare.contains($0.rule) }.map { "\($0.rule):\($0.line)" })
            for key in expected.union(actual) {
                let rule = String(key.prefix(5))
                var tally = tallies[rule, default: Tally()]
                switch (expected.contains(key), actual.contains(key)) {
                case (true, true): tally.agree += 1
                case (true, false): tally.missed += 1; mismatches.append("\(file.lastPathComponent) missed \(key)")
                case (false, true): tally.extra += 1; mismatches.append("\(file.lastPathComponent) extra \(key)")
                default: break
                }
                tallies[rule] = tally
            }
        }

        var report = "# Lint parity with markdownlint\n\n\(compared) fixtures compared, \(skipped) skipped (inline enable/disable comments, or only rules with options).\n\n"
        report += "| Rule | Agree | Missed | Extra | Agreement |\n| --- | --- | --- | --- | --- |\n"
        var totalAgree = 0, total = 0
        for rule in tallies.keys.sorted() {
            let t = tallies[rule]!
            let all = t.agree + t.missed + t.extra
            totalAgree += t.agree; total += all
            report += "| \(rule) | \(t.agree) | \(t.missed) | \(t.extra) | \(all == 0 ? 100 : t.agree * 100 / all)% |\n"
        }
        report += "\n**Overall: \(totalAgree)/\(total) (\(total == 0 ? 100 : totalAgree * 100 / total)%)**\n\n## Differences\n\n" + mismatches.map { "- \($0)" }.joined(separator: "\n") + "\n"
        let out = Self.root.appending(path: "build/lint-parity-report.md")
        try? FileManager.default.createDirectory(at: out.deletingLastPathComponent(), withIntermediateDirectories: true)
        try report.write(to: out, atomically: true, encoding: .utf8)
        print("LINT PARITY \(totalAgree)/\(total)")
        #expect(compared > 100)
        #expect(totalAgree * 100 >= total * 85, "overall agreement \(totalAgree)/\(total)")
        // The rules Proofsheet turns on by default.
        let defaults = Set(MarkdownLint.rules.filter(\.onByDefault).map(\.id))
        let onAgree = tallies.filter { defaults.contains($0.key) }.reduce(0) { $0 + $1.value.agree }
        let onTotal = tallies.filter { defaults.contains($0.key) }.reduce(0) { $0 + $1.value.agree + $1.value.missed + $1.value.extra }
        print("LINT PARITY default rules \(onAgree)/\(onTotal)")
        #expect(onAgree * 100 >= onTotal * 90, "default rules \(onAgree)/\(onTotal)")
    }
}
