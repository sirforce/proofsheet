import AppKit
import MarkdownRenderKit
import UniformTypeIdentifiers

/// Window ▸ Link Report (spec §19.2): links that may not work on github.com, for the current
/// file or the whole folder. Select a row to jump to it; Fix… is offered only when there is
/// exactly one likely target.
final class LinkReportController: NSWindowController, NSTableViewDataSource, NSTableViewDelegate {
    var onReveal: ((LinkProblem) -> Void)?
    var onFix: ((LinkProblem) -> Void)?
    var onRefresh: (() -> Void)?

    private var problems: [LinkProblem] = []
    private var webLinks: [WebLink] = []
    private let table = NSTableView()
    private let summary = NSTextField(labelWithString: "")
    private let showWeb = NSButton(checkboxWithTitle: String(localized: "Show web links (not checked)"), target: nil, action: nil)
    private let fixButton = NSButton(title: String(localized: "Fix…"), target: nil, action: nil)
    private let testingState = NSView(frame: NSRect(x: 0, y: 0, width: 1, height: 1))

    private enum Column: String, CaseIterable {
        case severity, file, line, text, destination, problem
        var title: String {
            switch self {
            case .severity: ""
            case .file: String(localized: "File")
            case .line: String(localized: "Line")
            case .text: String(localized: "Link")
            case .destination: String(localized: "Destination")
            case .problem: String(localized: "Problem")
            }
        }
        var width: CGFloat {
            switch self {
            case .severity: 22
            case .file: 160
            case .line: 44
            case .text: 140
            case .destination: 180
            case .problem: 320
            }
        }
    }

    init(title: String) {
        let panel = NSPanel(contentRect: NSRect(x: 0, y: 0, width: 900, height: 380),
                            styleMask: [.titled, .closable, .resizable, .utilityWindow], backing: .buffered, defer: true)
        panel.title = title
        panel.isReleasedWhenClosed = false
        panel.hidesOnDeactivate = false
        panel.setFrameAutosaveName("LinkReport")
        super.init(window: panel)
        build()
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("init(coder:) is not supported") }

    private func build() {
        guard let content = window?.contentView else { return }
        for column in Column.allCases {
            let tableColumn = NSTableColumn(identifier: .init(column.rawValue))
            tableColumn.title = column.title
            tableColumn.width = column.width
            table.addTableColumn(tableColumn)
        }
        table.dataSource = self
        table.delegate = self
        table.usesAlternatingRowBackgroundColors = true
        table.target = self
        table.doubleAction = #selector(reveal(_:))
        table.setAccessibilityIdentifier("LinkReportTable")
        let scroll = NSScrollView()
        scroll.documentView = table
        scroll.hasVerticalScroller = true
        scroll.borderType = .noBorder

        showWeb.target = self
        showWeb.action = #selector(toggleWeb(_:))
        fixButton.target = self
        fixButton.action = #selector(fix(_:))
        fixButton.isEnabled = false
        fixButton.setAccessibilityIdentifier("LinkReportFix")
        let refresh = NSButton(title: String(localized: "Check Again"), target: self, action: #selector(refresh(_:)))
        let export = NSButton(title: String(localized: "Export…"), target: self, action: #selector(export(_:)))
        summary.textColor = .secondaryLabelColor
        summary.setAccessibilityIdentifier("LinkReportSummary")
        let bar = NSStackView(views: [summary, NSView(), showWeb, refresh, export, fixButton])
        bar.spacing = 8
        testingState.setAccessibilityElement(true)
        testingState.setAccessibilityRole(.staticText)
        testingState.setAccessibilityIdentifier("LinkReportState")
        for view in [scroll, bar, testingState] as [NSView] {
            view.translatesAutoresizingMaskIntoConstraints = false
            content.addSubview(view)
        }
        NSLayoutConstraint.activate([
            scroll.topAnchor.constraint(equalTo: content.topAnchor),
            scroll.leadingAnchor.constraint(equalTo: content.leadingAnchor),
            scroll.trailingAnchor.constraint(equalTo: content.trailingAnchor),
            bar.topAnchor.constraint(equalTo: scroll.bottomAnchor, constant: 8),
            bar.leadingAnchor.constraint(equalTo: content.leadingAnchor, constant: 12),
            bar.trailingAnchor.constraint(equalTo: content.trailingAnchor, constant: -12),
            bar.bottomAnchor.constraint(equalTo: content.bottomAnchor, constant: -10),
            testingState.widthAnchor.constraint(equalToConstant: 1),
            testingState.heightAnchor.constraint(equalToConstant: 1),
            testingState.leadingAnchor.constraint(equalTo: content.leadingAnchor),
            testingState.bottomAnchor.constraint(equalTo: content.bottomAnchor),
        ])
    }

    func showChecking() {
        summary.stringValue = String(localized: "Checking links…")
    }

    func show(_ results: [LinkCheckResult]) {
        problems = results.flatMap(\.problems).sorted { ($0.severity, $0.path, $0.line) < ($1.severity, $1.path, $1.line) }
        webLinks = results.flatMap(\.webLinks)
        table.reloadData()
        let files = Set(problems.map(\.path)).count
        let errors = problems.filter { $0.severity == .error }.count
        let warnings = problems.filter { $0.severity == .warning }.count
        summary.stringValue = problems.isEmpty
            ? String(localized: "No link problems. \(webLinks.count) web links (not checked).")
            : String(localized: "\(errors) errors, \(warnings) warnings in \(files) files. \(webLinks.count) web links (not checked).")
        updateFixButton()
        testingState.setAccessibilityValue("problems=\(problems.count) fixable=\(problems.filter { $0.fix != nil && $0.range != nil }.count) web=\(webLinks.count)")
    }

    // MARK: Rows

    private var rowCount: Int { problems.count + (showWeb.state == .on ? webLinks.count : 0) }

    func numberOfRows(in tableView: NSTableView) -> Int { rowCount }

    func tableView(_ tableView: NSTableView, viewFor tableColumn: NSTableColumn?, row: Int) -> NSView? {
        guard let id = tableColumn?.identifier.rawValue, let column = Column(rawValue: id) else { return nil }
        let cell = NSTableCellView()
        if column == .severity {
            let image = NSImageView()
            image.translatesAutoresizingMaskIntoConstraints = false
            cell.addSubview(image)
            NSLayoutConstraint.activate([image.centerXAnchor.constraint(equalTo: cell.centerXAnchor), image.centerYAnchor.constraint(equalTo: cell.centerYAnchor)])
            if row < problems.count {
                let (symbol, color, label): (String, NSColor, String) = switch problems[row].severity {
                case .error: ("xmark.octagon.fill", .systemRed, String(localized: "Error"))
                case .warning: ("exclamationmark.triangle.fill", .systemOrange, String(localized: "Warning"))
                case .note: ("info.circle", .secondaryLabelColor, String(localized: "Note"))
                }
                image.image = NSImage(systemSymbolName: symbol, accessibilityDescription: label)
                image.contentTintColor = color
            } else {
                image.image = NSImage(systemSymbolName: "globe", accessibilityDescription: String(localized: "Web link"))
                image.contentTintColor = .secondaryLabelColor
            }
            return cell
        }
        let label = NSTextField(labelWithString: text(for: column, row: row))
        label.lineBreakMode = column == .file || column == .destination ? .byTruncatingMiddle : .byTruncatingTail
        label.translatesAutoresizingMaskIntoConstraints = false
        cell.addSubview(label)
        cell.textField = label
        NSLayoutConstraint.activate([
            label.leadingAnchor.constraint(equalTo: cell.leadingAnchor, constant: 2),
            label.trailingAnchor.constraint(equalTo: cell.trailingAnchor, constant: -2),
            label.centerYAnchor.constraint(equalTo: cell.centerYAnchor),
        ])
        label.toolTip = label.stringValue
        return cell
    }

    private func text(for column: Column, row: Int) -> String {
        if row < problems.count {
            let problem = problems[row]
            switch column {
            case .severity: return ""
            case .file: return problem.path
            case .line: return problem.line > 0 ? "\(problem.line)" : "—"
            case .text: return problem.text
            case .destination: return problem.destination
            case .problem: return problem.message + (problem.fix.map { " " + String(localized: "Fix: \($0)") } ?? "")
            }
        }
        let web = webLinks[row - problems.count]
        switch column {
        case .file: return web.path
        case .line: return "\(web.line)"
        case .destination: return web.url
        case .problem: return String(localized: "Web link (not checked)")
        default: return ""
        }
    }

    func tableViewSelectionDidChange(_ notification: Notification) {
        updateFixButton()
        reveal(nil)
    }

    private var selectedProblem: LinkProblem? {
        let row = table.selectedRow
        return row >= 0 && row < problems.count ? problems[row] : nil
    }

    private func updateFixButton() {
        fixButton.isEnabled = selectedProblem.map { $0.fix != nil && $0.range != nil } ?? false
    }

    // MARK: Actions

    @objc private func reveal(_ sender: Any?) {
        if let problem = selectedProblem { onReveal?(problem) }
    }

    @objc private func fix(_ sender: Any?) {
        if let problem = selectedProblem { onFix?(problem) }
    }

    @objc private func refresh(_ sender: Any?) { onRefresh?() }

    @objc private func toggleWeb(_ sender: Any?) { table.reloadData() }

    /// Markdown (a table) or CSV, by the chosen extension.
    @objc private func export(_ sender: Any?) {
        guard let window else { return }
        let panel = NSSavePanel()
        panel.nameFieldStringValue = String(localized: "Link Report.md")
        panel.allowedContentTypes = [UTType(filenameExtension: "md") ?? .plainText, .commaSeparatedText]
        panel.allowsOtherFileTypes = false
        panel.beginSheetModal(for: window) { [weak self] response in
            guard response == .OK, let url = panel.url, let self else { return }
            let text = url.pathExtension.lowercased() == "csv" ? csv() : markdown()
            do { try Data(text.utf8).write(to: url, options: .atomic) } catch { self.presentError(error) }
        }
    }

    private func rows() -> [[String]] {
        problems.map { ["\($0.severity)", $0.path, "\($0.line)", $0.text, $0.destination, $0.message, $0.fix ?? ""] }
            + webLinks.map { ["web", $0.path, "\($0.line)", "", $0.url, String(localized: "Web link (not checked)"), ""] }
    }

    private static let headers = ["Severity", "File", "Line", "Link", "Destination", "Problem", "Suggested fix"]

    func csv() -> String {
        func field(_ value: String) -> String {
            value.contains(where: { ",\"\n\r".contains($0) }) ? "\"" + value.replacingOccurrences(of: "\"", with: "\"\"") + "\"" : value
        }
        return ([Self.headers] + rows()).map { $0.map(field).joined(separator: ",") }.joined(separator: "\n") + "\n"
    }

    func markdown() -> String {
        func cell(_ value: String) -> String { value.replacingOccurrences(of: "|", with: "\\|").replacingOccurrences(of: "\n", with: " ") }
        var lines = ["# Link Report", "", "| " + Self.headers.joined(separator: " | ") + " |",
                     "|" + String(repeating: " --- |", count: Self.headers.count)]
        lines += rows().map { "| " + $0.map(cell).joined(separator: " | ") + " |" }
        return lines.joined(separator: "\n") + "\n"
    }
}
