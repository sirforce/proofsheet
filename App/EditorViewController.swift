import AppKit
import MarkdownRenderKit

/// The editor's text view (spec §18.3): plain text only, every automatic substitution off,
/// Return and Tab follow the file's own conventions. Every change is an ordinary undoable
/// text edit, so the buffer only ever differs from the file where the user typed.
final class EditorTextView: NSTextView, @MainActor NSAccessibilityCustomRotorItemSearchDelegate {
    /// Links that may not work on github.com (spec §19.2): tooltips and a VoiceOver rotor.
    var linkProblems: [LinkProblem] = []
    /// Markdown lint suggestions (spec §19.9).
    var lintIssues: [LintIssue] = []
    private var problemToolTip: NSView.ToolTipTag?
    private lazy var toolTipOwner = ToolTipOwner { [weak self] point in self?.problemMessage(at: point) ?? "" }

    override func setFrameSize(_ newSize: NSSize) {
        super.setFrameSize(newSize)
        if let problemToolTip { removeToolTip(problemToolTip) }
        problemToolTip = addToolTip(bounds, owner: toolTipOwner, userData: nil)
    }

    private func problemMessage(at point: NSPoint) -> String {
        guard !linkProblems.isEmpty || !lintIssues.isEmpty else { return "" }
        let index = characterIndexForInsertion(at: point)
        func contains(_ range: NSRange?) -> Bool { range.map { index >= $0.location && index <= NSMaxRange($0) } ?? false }
        if let problem = linkProblems.first(where: { contains($0.range) }) { return problem.message }
        if let issue = lintIssues.first(where: { contains($0.range) }) { return "\(issue.message) (\(issue.rule) \(issue.alias))" }
        return ""
    }

    override func accessibilityCustomRotors() -> [NSAccessibilityCustomRotor] {
        var rotors = super.accessibilityCustomRotors()
        if linkProblems.contains(where: { $0.range != nil }) {
            rotors.append(NSAccessibilityCustomRotor(label: String(localized: "Link Problems"), itemSearchDelegate: self))
        }
        if lintIssues.contains(where: { $0.range != nil }) {
            rotors.append(NSAccessibilityCustomRotor(label: String(localized: "Style Issues"), itemSearchDelegate: self))
        }
        return rotors
    }

    func rotor(_ rotor: NSAccessibilityCustomRotor, resultFor searchParameters: NSAccessibilityCustomRotor.SearchParameters) -> NSAccessibilityCustomRotor.ItemResult? {
        let items: [(range: NSRange?, message: String)] = rotor.label == String(localized: "Style Issues")
            ? lintIssues.map { ($0.range, $0.message) } .filter { $0.range != nil }
            : linkProblems.map { ($0.range, $0.message) }.filter { $0.range != nil }
        guard !items.isEmpty else { return nil }
        let forward = searchParameters.searchDirection == .next
        var index = forward ? 0 : items.count - 1
        if let current = searchParameters.currentItem?.targetRange, let position = items.firstIndex(where: { $0.range == current }) {
            index = forward ? position + 1 : position - 1
        }
        guard items.indices.contains(index), let range = items[index].range else { return nil }
        let result = NSAccessibilityCustomRotor.ItemResult(targetElement: self)
        result.targetRange = range
        result.customLabel = items[index].message
        return result
    }

    /// The ending new lines get (the file's dominant one).
    var lineEnding = EditableText.LineEnding.lf
    var indentation = EditorAssist.Indentation.tabs
    var continueLists = true

    /// Turns off everything that could change characters the user didn't type.
    func configureForPlainTextEditing() {
        isRichText = false
        importsGraphics = false
        allowsImageEditing = false
        usesFontPanel = false
        usesRuler = false
        allowsUndo = true
        isAutomaticQuoteSubstitutionEnabled = false
        isAutomaticDashSubstitutionEnabled = false
        isAutomaticTextReplacementEnabled = false
        isAutomaticSpellingCorrectionEnabled = false
        isAutomaticTextCompletionEnabled = false
        isAutomaticLinkDetectionEnabled = false
        isAutomaticDataDetectionEnabled = false
        smartInsertDeleteEnabled = false
        isGrammarCheckingEnabled = false
        isContinuousSpellCheckingEnabled = true // underline only; corrections are the user's choice
        displaysLinkToolTips = false
        // Find is Proofsheet's find bar (spec §20.3); find commands go to the document.
        usesFindBar = false
        isIncrementalSearchingEnabled = false
        writingToolsBehavior = .limited
        allowedWritingToolsResultOptions = [.plainText]
        textContainerInset = NSSize(width: 12, height: 14)
        isVerticallyResizable = true
        isHorizontallyResizable = false
        autoresizingMask = [.width]
        textContainer?.widthTracksTextView = true
        setAccessibilityIdentifier("MarkdownEditor")
        setAccessibilityLabel(String(localized: "Markdown source"))
    }

    // MARK: Keystroke latency (spec §18.7: keystroke-to-screen ≤ 16 ms; measured in UI-testing mode)

    /// Milliseconds from each key press until its frame was committed (newest last).
    private(set) var keystrokeTimes: [Double] = []
    var onKeystrokeMeasured: (() -> Void)?

    override func keyDown(with event: NSEvent) {
        guard AppDelegate.isUITesting else { return super.keyDown(with: event) }
        let start = CACurrentMediaTime()
        CATransaction.begin()
        CATransaction.setCompletionBlock { [weak self] in
            MainActor.assumeIsolated {
                guard let self else { return }
                self.keystrokeTimes.append((CACurrentMediaTime() - start) * 1000)
                if self.keystrokeTimes.count > 2000 { self.keystrokeTimes.removeFirst(1000) }
                self.onKeystrokeMeasured?()
            }
        }
        super.keyDown(with: event)
        CATransaction.commit()
    }

    // MARK: Typing rules

    override func insertNewline(_ sender: Any?) {
        guard isEditable else { return }
        if returnInTable() { return }
        let text = string as NSString
        let selection = selectedRange()
        let lineStart = text.lineRange(for: NSRange(location: selection.location, length: 0)).location
        let before = text.substring(with: NSRange(location: lineStart, length: selection.location - lineStart))
        switch EditorAssist.newline(lineBeforeCursor: before, lineEnding: lineEnding.rawValue, continueLists: continueLists) {
        case .insert(let insertion):
            insertText(insertion, replacementRange: selection)
        case .endList(let markerLength):
            // Remove only the marker; the line becomes empty and the list ends.
            let range = NSRange(location: selection.location - markerLength, length: markerLength + selection.length)
            insertText("", replacementRange: range)
        }
    }

    /// ⌥Return: a line break inside a table cell, else an ordinary Return.
    override func insertNewlineIgnoringFieldEditor(_ sender: Any?) {
        if isEditable, MarkdownTable.table(in: string, at: selectedRange().location) != nil {
            insertText("<br>", replacementRange: selectedRange())
            return
        }
        insertNewline(sender)
    }

    override func insertTab(_ sender: Any?) {
        guard isEditable else { return }
        if moveInTable(forward: true) { return }
        insertText(indentation.text, replacementRange: selectedRange())
    }

    override func insertBacktab(_ sender: Any?) {
        guard isEditable else { return }
        if moveInTable(forward: false) { return }
        super.insertBacktab(sender)
    }

    // MARK: Tables (spec §19.4): Tab, ⇧Tab and Return move between cells

    private var currentTable: MarkdownTable? { MarkdownTable.table(in: string, at: selectedRange().location) }

    private func select(_ range: NSRange) {
        setSelectedRange(range)
        scrollRangeToVisible(range)
        announceTablePosition(at: range.location)
    }

    /// VoiceOver hears where the cursor went: "Row 3, column 2" (spec §19.17). The header row
    /// is row 1; the delimiter row isn't counted.
    private func announceTablePosition(at location: Int) {
        guard NSWorkspace.shared.isVoiceOverEnabled, let table = MarkdownTable.table(in: string, at: location),
              let cell = table.cell(at: location) else { return }
        let row = cell.row == 0 ? 1 : cell.row
        let message = cell.row == 0 ? String(localized: "Header, column \(cell.column + 1)")
            : String(localized: "Row \(row), column \(cell.column + 1)")
        NSAccessibility.post(element: self, notification: .announcementRequested,
                             userInfo: [.announcement: message, .priority: NSAccessibilityPriorityLevel.high.rawValue])
    }

    /// Tab / ⇧Tab inside a table; false when the cursor isn't in one.
    private func moveInTable(forward: Bool) -> Bool {
        guard let table = currentTable else { return false }
        switch table.move(from: selectedRange().location, forward: forward) {
        case .select(let range)?: select(range)
        case .addRow?: addRow(to: table, below: table.rows.count - 1, column: 0, actionName: String(localized: "Add Row"))
        case nil: NSSound.beep()
        }
        return true
    }

    /// Return in a table: the same column one row down, or a new row at the end. Return on an
    /// empty last row removes it and leaves the table, like ending a list.
    private func returnInTable() -> Bool {
        guard let table = currentTable, let here = table.cell(at: selectedRange().location) else { return false }
        switch table.moveDown(from: selectedRange().location) {
        case .select(let range)?:
            select(range)
        case .addRow?:
            let row = table.rows[here.row]
            if here.row >= 2, row.segments.allSatisfy({ $0.trimmingCharacters(in: .whitespaces).isEmpty }), let edit = table.deleteRow(here.row) {
                replace(edit.range, with: "", select: NSRange(location: edit.range.location, length: 0), actionName: String(localized: "End Table"))
                if row.ending.isEmpty { insertText(lineEnding.rawValue, replacementRange: selectedRange()) }
            } else {
                addRow(to: table, below: here.row, column: here.column, actionName: String(localized: "Add Row"))
            }
        case nil:
            NSSound.beep()
        }
        return true
    }

    private func addRow(to table: MarkdownTable, below row: Int, column: Int, actionName: String) {
        let (edit, _) = table.insertRow(below: row)
        replace(edit.range, with: edit.replacement, select: NSRange(location: edit.range.location, length: 0), actionName: actionName)
        let newRow = max(1, min(row, table.rows.count - 1)) + 1
        if let updated = MarkdownTable.table(in: string, at: table.range.location), updated.rows.indices.contains(newRow),
           let range = updated.rows[newRow].contentRange(min(column, updated.rows[newRow].segments.count - 1)) {
            select(range)
        }
    }

    // MARK: Link completion (spec §19.8)

    private var isCompletingEmoji = false

    /// Candidates for the link destination being typed.
    var linkCompletions: ((LinkCompletion.Context) -> [String])?

    private var linkContext: LinkCompletion.Context? {
        guard selectedRange().length == 0 else { return nil }
        return LinkCompletion.context(in: string, at: selectedRange().location)
    }

    /// The emoji shortcode being typed (spec §21.7).
    private var emojiContext: EmojiCompletion.Context? {
        guard selectedRange().length == 0, linkCompletions != nil else { return nil }
        return EmojiCompletion.context(in: string, at: selectedRange().location)
    }

    override var rangeForUserCompletion: NSRange {
        linkContext?.range ?? emojiContext?.range ?? super.rangeForUserCompletion
    }

    override func completions(forPartialWordRange charRange: NSRange, indexOfSelectedItem index: UnsafeMutablePointer<Int>) -> [String]? {
        if linkContext == nil, let emoji = emojiContext, emoji.range == charRange {
            index.pointee = -1 // nothing is inserted until a completion is chosen
            let candidates = EmojiCompletion.candidates(for: emoji.partial).map(\.display)
            return candidates.isEmpty ? nil : candidates
        }
        guard let context = linkContext, context.range == charRange, let linkCompletions else {
            return super.completions(forPartialWordRange: charRange, indexOfSelectedItem: index)
        }
        index.pointee = -1 // nothing is inserted until a completion is chosen
        let candidates = linkCompletions(context)
        return candidates.isEmpty ? nil : candidates
    }

    /// The list shows "😄  :smile:"; the text gets ":smile:".
    override func insertCompletion(_ word: String, forPartialWordRange charRange: NSRange, movement: Int, isFinal flag: Bool) {
        let text = word.contains("  :") ? EmojiCompletion.shortcode(fromDisplay: word) : word
        super.insertCompletion(text, forPartialWordRange: charRange, movement: movement, isFinal: flag)
    }

    /// Typing `](` opens the completion list; so does `:` and a second letter (emoji).
    override func didChangeText() {
        super.didChangeText()
        // Each keystroke ends NSTextView's completion session; open it again with the longer
        // shortcode (nothing is inserted until one is chosen).
        if !isCompletingEmoji, emojiContext != nil {
            isCompletingEmoji = true
            DispatchQueue.main.async { [weak self] in
                guard let self else { return }
                if self.emojiContext != nil { self.complete(nil) }
                self.isCompletingEmoji = false
            }
            return
        }
        let caret = selectedRange().location
        guard linkCompletions != nil, caret >= 2, selectedRange().length == 0,
              (string as NSString).substring(with: NSRange(location: caret - 2, length: 2)) == "](" else { return }
        DispatchQueue.main.async { [weak self] in
            guard let self, self.linkContext != nil else { return }
            self.complete(nil)
        }
    }

    // MARK: Format ▸ Section (spec §19.5)

    weak var folder: SectionFolder?

    /// Find commands (⌘F, ⌘G, ⌘E…) go to the document's find bar.
    var findHandler: ((Any?) -> Void)?
    override func performTextFinderAction(_ sender: Any?) {
        if let findHandler { findHandler(sender) } else { super.performTextFinderAction(sender) }
    }

    /// ⌥⌘← / ⌥⌘→: fold or unfold the section under the cursor (display only).
    @objc func foldSection(_ sender: Any?) {
        if folder?.fold(containing: selectedRange().location) != true { NSSound.beep() }
    }
    @objc func unfoldSection(_ sender: Any?) {
        if folder?.unfold(containing: selectedRange().location) != true { NSSound.beep() }
    }
    @objc func unfoldAllSections(_ sender: Any?) { folder?.unfoldAll() }

    @objc func moveSectionUp(_ sender: Any?) { moveSection(by: -1) }
    @objc func moveSectionDown(_ sender: Any?) { moveSection(by: 1) }

    /// Moves the section under the cursor among its siblings, as one Undo; the cursor stays at
    /// the same place inside the section.
    func moveSection(by steps: Int, line: Int? = nil) {
        guard isEditable else { NSSound.beep(); return }
        let caret = selectedRange().location
        let section = line.flatMap { line in MarkdownSections.sections(in: string).first { $0.line == line } }
            ?? MarkdownSections.section(containing: caret, in: string)
        guard let section, let move = MarkdownSections.moved(sectionAt: section.line, by: steps, in: string) else { NSSound.beep(); return }
        let inside = NSLocationInRange(caret, section.range) ? caret - section.range.location : 0
        replace(move.edit.range, with: move.edit.replacement, select: NSRange(location: move.edit.range.location, length: 0),
                actionName: String(localized: "Move Section"))
        if let moved = MarkdownSections.sections(in: string).first(where: { $0.line == move.line }) {
            let location = moved.range.location + min(inside, moved.range.length)
            setSelectedRange(NSRange(location: location, length: 0))
            scrollRangeToVisible(NSRange(location: moved.range.location, length: 0))
        }
    }

    // MARK: Format ▸ Table

    private func tableCommand(_ name: String, _ edits: (MarkdownTable, (row: Int, column: Int)) -> [TextSearch.Edit]) {
        guard isEditable, let table = currentTable, let here = table.cell(at: selectedRange().location) else { NSSound.beep(); return }
        let changes = edits(table, here)
        guard !changes.isEmpty else { NSSound.beep(); return }
        let caret = selectedRange().location
        applyAll(changes, actionName: name)
        // Back to the same cell where possible.
        if let updated = MarkdownTable.table(in: string, at: min(table.range.location, (string as NSString).length)),
           updated.rows.indices.contains(min(here.row, updated.rows.count - 1)) {
            let row = updated.rows[min(here.row, updated.rows.count - 1)]
            if let range = row.contentRange(min(here.column, max(0, row.segments.count - 1))) { select(range) }
        } else {
            setSelectedRange(NSRange(location: min(caret, (string as NSString).length), length: 0))
        }
    }

    @objc func insertTableRowAbove(_ sender: Any?) {
        tableCommand(String(localized: "Insert Row")) { table, here in table.insertRow(above: here.row).map { [$0] } ?? [] }
    }
    @objc func insertTableRowBelow(_ sender: Any?) {
        tableCommand(String(localized: "Insert Row")) { table, here in [table.insertRow(below: here.row).edit] }
    }
    @objc func insertTableColumnLeft(_ sender: Any?) {
        tableCommand(String(localized: "Insert Column")) { table, here in table.insertColumn(at: here.column) }
    }
    @objc func insertTableColumnRight(_ sender: Any?) {
        tableCommand(String(localized: "Insert Column")) { table, here in table.insertColumn(at: here.column + 1) }
    }
    @objc func deleteTableRow(_ sender: Any?) {
        tableCommand(String(localized: "Delete Row")) { table, here in table.deleteRow(here.row).map { [$0] } ?? [] }
    }
    @objc func deleteTableColumn(_ sender: Any?) {
        tableCommand(String(localized: "Delete Column")) { table, here in table.deleteColumn(here.column) }
    }
    /// Tag 0 none, 1 left, 2 center, 3 right: only the delimiter row changes.
    @objc func alignTableColumn(_ sender: NSMenuItem) {
        let alignment: MarkdownTable.Alignment = [.none, .left, .center, .right][max(0, min(3, sender.tag))]
        tableCommand(String(localized: "Align Column")) { table, here in table.align(column: here.column, alignment).map { [$0] } ?? [] }
    }
    @objc func alignTableColumns(_ sender: Any?) {
        tableCommand(String(localized: "Align Columns")) { table, _ in table.alignColumns() }
    }

    /// Format ▸ Table ▸ Insert Table…: columns and rows, on its own lines at the cursor.
    @objc func insertTable(_ sender: Any?) {
        guard isEditable, let window else { NSSound.beep(); return }
        let alert = NSAlert()
        alert.messageText = String(localized: "Insert Table")
        let columns = NSTextField(string: "3"), rows = NSTextField(string: "2")
        columns.setAccessibilityIdentifier("TableColumns")
        rows.setAccessibilityIdentifier("TableRows")
        let grid = NSGridView(views: [[NSTextField(labelWithString: String(localized: "Columns:")), columns],
                                      [NSTextField(labelWithString: String(localized: "Rows:")), rows]])
        grid.frame = NSRect(x: 0, y: 0, width: 200, height: 56)
        columns.widthAnchor.constraint(equalToConstant: 60).isActive = true
        alert.accessoryView = grid
        alert.addButton(withTitle: String(localized: "Insert"))
        alert.addButton(withTitle: String(localized: "Cancel"))
        alert.window.initialFirstResponder = columns
        alert.beginSheetModal(for: window) { [weak self] response in
            guard response == .alertFirstButtonReturn, let self else { return }
            let columnCount = max(1, min(30, columns.integerValue)), rowCount = max(0, min(200, rows.integerValue))
            let ending = lineEnding.rawValue
            let text = string as NSString
            let selection = selectedRange()
            let lineStart = text.lineRange(for: NSRange(location: selection.location, length: 0)).location
            let previousLine = lineStart > 0 ? text.lineRange(for: NSRange(location: lineStart - 1, length: 0)) : nil
            // A blank line before and after, so it doesn't join a paragraph.
            var prefix = ""
            if selection.location > lineStart { prefix = ending + ending }
            else if let previousLine, !text.substring(with: previousLine).trimmingCharacters(in: .whitespacesAndNewlines).isEmpty { prefix = ending }
            let table = MarkdownTable.newTable(columns: columnCount, rows: rowCount, lineEnding: ending)
            let insertion = prefix + table + ending + (NSMaxRange(selection) < text.length ? ending : "")
            replace(selection, with: insertion, select: NSRange(location: selection.location + (prefix as NSString).length + 2, length: 8),
                    actionName: String(localized: "Insert Table"))
        }
    }

    // MARK: Format menu (spec §18.4): markers only, one undoable edit each

    func applyFormat(_ command: MarkdownFormat.Command, actionName: String) {
        guard isEditable else { NSSound.beep(); return }
        let edit = MarkdownFormat.apply(command, to: string, selection: selectedRange(), lineEnding: lineEnding.rawValue)
        replace(edit.range, with: edit.replacement, select: edit.selection, actionName: actionName)
    }

    /// Replaces text as a single undoable change with its own Undo menu name.
    func replace(_ range: NSRange, with replacement: String, select selection: NSRange, actionName: String) {
        breakUndoCoalescing()
        guard shouldChangeText(in: range, replacementString: replacement) else { return }
        textStorage?.replaceCharacters(in: range, with: replacement)
        didChangeText()
        setSelectedRange(selection)
        scrollRangeToVisible(selection)
        undoManager?.setActionName(actionName)
    }

    @objc func formatBold(_ sender: Any?) { applyFormat(.bold, actionName: String(localized: "Bold")) }
    @objc func formatItalic(_ sender: Any?) { applyFormat(.italic, actionName: String(localized: "Italic")) }
    @objc func formatStrikethrough(_ sender: Any?) { applyFormat(.strikethrough, actionName: String(localized: "Strikethrough")) }
    @objc func formatInlineCode(_ sender: Any?) { applyFormat(.inlineCode, actionName: String(localized: "Inline Code")) }
    @objc func formatLink(_ sender: Any?) {
        applyFormat(.link, actionName: String(localized: "Link"))
        // An empty destination: offer completions right away (spec §19.8).
        if linkCompletions != nil, let context = linkContext, context.partial.isEmpty { complete(nil) }
    }
    @objc func formatHeading(_ sender: NSMenuItem) {
        applyFormat(.heading(sender.tag), actionName: sender.tag == 0 ? String(localized: "Body") : String(localized: "Heading \(sender.tag)"))
    }
    @objc func formatBulletedList(_ sender: Any?) { applyFormat(.bulletedList, actionName: String(localized: "Bulleted List")) }
    @objc func formatNumberedList(_ sender: Any?) { applyFormat(.numberedList, actionName: String(localized: "Numbered List")) }
    @objc func formatTaskList(_ sender: Any?) { applyFormat(.taskList, actionName: String(localized: "Task List")) }
    @objc func formatQuote(_ sender: Any?) { applyFormat(.quote, actionName: String(localized: "Quote")) }
    @objc func formatCodeBlock(_ sender: Any?) { applyFormat(.codeBlock, actionName: String(localized: "Code Block")) }

    /// Format ▸ Convert Line Endings: the only way line endings change (spec §18.2).
    @objc func convertLineEndings(_ sender: NSMenuItem) {
        let endings = EditableText.LineEnding.allCases
        guard isEditable, endings.indices.contains(sender.tag) else { NSSound.beep(); return }
        let ending = endings[sender.tag]
        let converted = EditableText.convertLineEndings(string, to: ending)
        lineEnding = ending
        guard Array(converted.utf16) != Array(string.utf16) else { return }
        let caret = selectedRange().location
        replace(NSRange(location: 0, length: (string as NSString).length), with: converted,
                select: NSRange(location: min(caret, (converted as NSString).length), length: 0),
                actionName: String(localized: "Convert Line Endings"))
    }

    override func validateMenuItem(_ item: NSMenuItem) -> Bool {
        // The find bar handles Find (NSTextView disables it when its own bar is off).
        if item.action == #selector(performTextFinderAction(_:)), findHandler != nil { return true }
        switch item.action {
        case #selector(formatBold(_:)), #selector(formatItalic(_:)), #selector(formatStrikethrough(_:)), #selector(formatInlineCode(_:)),
             #selector(formatLink(_:)), #selector(formatHeading(_:)), #selector(formatBulletedList(_:)), #selector(formatNumberedList(_:)),
             #selector(formatTaskList(_:)), #selector(formatQuote(_:)), #selector(formatCodeBlock(_:)):
            return isEditable
        case #selector(paste(_:)):
            // The text view enables Paste only for text; images and files paste too (spec §19.3).
            if isEditable, onInsert != nil, insertion(from: .general, copy: false) != nil { return true }
            return super.validateMenuItem(item)
        case #selector(insertTable(_:)):
            return isEditable
        case #selector(pasteAsTable(_:)):
            return isEditable && pasteboardTable != nil
        case #selector(pasteAsPlainText(_:)):
            // A plain-text view: AppKit would disable Paste and Match Style; here it pastes the text as is.
            return isEditable && NSPasteboard.general.string(forType: .string) != nil
        case #selector(moveSectionUp(_:)), #selector(moveSectionDown(_:)):
            return isEditable && MarkdownSections.section(containing: selectedRange().location, in: string) != nil
        case #selector(insertTableRowAbove(_:)), #selector(insertTableRowBelow(_:)), #selector(insertTableColumnLeft(_:)),
             #selector(insertTableColumnRight(_:)), #selector(deleteTableRow(_:)), #selector(deleteTableColumn(_:)),
             #selector(alignTableColumn(_:)), #selector(alignTableColumns(_:)):
            return isEditable && currentTable != nil
        case #selector(pasteAsMarkdown(_:)):
            let types = NSPasteboard.general.types ?? []
            return isEditable && (types.contains(.html) || types.contains(.rtf) || types.contains(.rtfd) || types.contains(.string))
        case #selector(convertLineEndings(_:)):
            // A check mark when every line ending is this one; a dash when the file is mixed.
            let counts = EditableText.lineEndingCounts(in: string)
            let endings = EditableText.LineEnding.allCases
            guard endings.indices.contains(item.tag) else { return false }
            let count = [EditableText.LineEnding.lf: counts.lf, .crlf: counts.crlf, .cr: counts.cr][endings[item.tag]] ?? 0
            item.state = count > 0 && count == counts.total ? .on : (count > 0 ? .mixed : .off)
            return isEditable
        default:
            return super.validateMenuItem(item)
        }
    }

    /// Applies several replacements as one undoable edit (Replace All). Edits are in document
    /// order; they are applied from last to first so earlier ranges stay valid.
    func applyAll(_ edits: [TextSearch.Edit], actionName: String) {
        guard isEditable, !edits.isEmpty, let undoManager else { return }
        breakUndoCoalescing()
        undoManager.beginUndoGrouping()
        for edit in edits.reversed() {
            guard shouldChangeText(in: edit.range, replacementString: edit.replacement) else { continue }
            textStorage?.replaceCharacters(in: edit.range, with: edit.replacement)
            didChangeText()
        }
        undoManager.endUndoGrouping()
        undoManager.setActionName(actionName)
        setSelectedRange(NSRange(location: edits[0].range.location, length: 0))
        scrollRangeToVisible(selectedRange())
    }

    // MARK: Paste as Markdown (spec §18.4): rich text converted locally, inserted at the cursor

    @objc func pasteAsMarkdown(_ sender: Any?) {
        guard isEditable else { NSSound.beep(); return }
        let pasteboard = NSPasteboard.general
        var markdown: String?
        if let html = pasteboard.string(forType: .html) {
            markdown = PasteAsMarkdown.markdown(fromHTML: html)
        } else if let data = pasteboard.data(forType: .rtf) ?? pasteboard.data(forType: .rtfd),
                  let rich = NSAttributedString(rtf: data, documentAttributes: nil) ?? NSAttributedString(rtfd: data, documentAttributes: nil) {
            markdown = AttributedMarkdown.markdown(from: rich)
        } else {
            markdown = pasteboard.string(forType: .string)
        }
        guard var text = markdown, !text.isEmpty else { NSSound.beep(); return }
        if lineEnding != .lf { text = text.replacingOccurrences(of: "\n", with: lineEnding.rawValue) }
        let selection = selectedRange()
        replace(selection, with: text, select: NSRange(location: selection.location + (text as NSString).length, length: 0),
                actionName: String(localized: "Paste as Markdown"))
    }

    // MARK: Paste: plain text only (spec §18.4)

    override var readablePasteboardTypes: [NSPasteboard.PasteboardType] { [.string] }

    override func paste(_ sender: Any?) {
        // Images and files become a file next to the document and a link (spec §19.3).
        if isEditable, let insertion = insertion(from: .general, copy: false), onInsert?(insertion, selectedRange()) == true { return }
        // Spreadsheets (TSV on the pasteboard) paste as a table (spec §21.7).
        if isEditable, NSPasteboard.general.availableType(from: [Self.tabSeparatedType]) != nil, pasteTable() { return }
        pastePlainText()
    }

    // MARK: Paste as Table (spec §21.7)

    static let tabSeparatedType = NSPasteboard.PasteboardType("public.utf8-tab-separated-values-text")

    /// Edit ▸ Paste as Table: tab-separated or CSV text with two or more columns.
    @objc func pasteAsTable(_ sender: Any?) {
        if !pasteTable() { NSSound.beep() }
    }

    private var pasteboardTable: String? {
        let pasteboard = NSPasteboard.general
        guard let text = pasteboard.string(forType: Self.tabSeparatedType) ?? pasteboard.string(forType: .string) else { return nil }
        return TablePaste.markdown(from: text)
    }

    /// Inserts the pasteboard's table as one Undo, on lines of its own (with a blank line before
    /// and after when text is next to it).
    private func pasteTable() -> Bool {
        guard isEditable, var table = pasteboardTable else { return false }
        let ns = string as NSString
        let selection = selectedRange()
        let lineStart = ns.lineRange(for: NSRange(location: selection.location, length: 0)).location
        let before = ns.substring(with: NSRange(location: lineStart, length: selection.location - lineStart))
        if !before.trimmingCharacters(in: .whitespaces).isEmpty { table = "\n\n" + table }
        else if lineStart > 0, ns.lineRange(for: NSRange(location: lineStart - 1, length: 0)).length > 1 { table = "\n" + table }
        // After: the rest of the line moves below; a table runs on into following text, so a
        // blank line must separate them.
        let end = NSMaxRange(selection)
        let endLine = ns.lineRange(for: NSRange(location: end, length: 0))
        let after = ns.substring(with: NSRange(location: end, length: NSMaxRange(endLine) - end))
        if !after.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            table += "\n\n"
        } else if NSMaxRange(endLine) >= ns.length {
            table += "\n"
        } else if ns.lineRange(for: NSRange(location: NSMaxRange(endLine), length: 0)).length > 1,
                  !ns.substring(with: ns.lineRange(for: NSRange(location: NSMaxRange(endLine), length: 0))).trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            table += "\n" // the line's own ending closes the table row; this makes the blank line
        }
        if lineEnding != .lf { table = table.replacingOccurrences(of: "\n", with: lineEnding.rawValue) }
        replace(selection, with: table, select: NSRange(location: selection.location + (table as NSString).length, length: 0),
                actionName: String(localized: "Paste as Table"))
        return true
    }

    // MARK: Pasting and dropping images and files (spec §19.3)

    enum Insertion {
        /// Files from Finder. `copy`: ⌥ was held (copy even files inside the folder).
        case files([URL], copy: Bool)
        /// Image data without a file (a screenshot, an image copied or dragged from an app).
        case bitmap(Data, NSPasteboard.PasteboardType)
    }

    /// Handles an insertion at a range; returns false to fall back to plain text.
    var onInsert: ((Insertion, NSRange) -> Bool)?

    static let bitmapTypes: [NSPasteboard.PasteboardType] = [.png, .tiff, NSPasteboard.PasteboardType("public.jpeg"), NSPasteboard.PasteboardType("public.heic")]

    private func insertion(from pasteboard: NSPasteboard, copy: Bool) -> Insertion? {
        if let urls = pasteboard.readObjects(forClasses: [NSURL.self], options: [.urlReadingFileURLsOnly: true]) as? [URL], !urls.isEmpty {
            return .files(urls, copy: copy)
        }
        // Image data wins only when there's no real text with it (a lone web address is fine:
        // browsers add the image's URL). Rich text with pictures stays text.
        let text = pasteboard.string(forType: .string)?.trimmingCharacters(in: .whitespacesAndNewlines)
        let isOnlyAURL = text.map { $0.hasPrefix("http://") || $0.hasPrefix("https://") } ?? true
        if isOnlyAURL, let type = pasteboard.availableType(from: Self.bitmapTypes), let data = pasteboard.data(forType: type) {
            return .bitmap(data, type)
        }
        return nil
    }

    override var acceptableDragTypes: [NSPasteboard.PasteboardType] {
        super.acceptableDragTypes + [.fileURL] + Self.bitmapTypes
    }

    override func draggingEntered(_ sender: NSDraggingInfo) -> NSDragOperation {
        let operation = super.draggingEntered(sender)
        return isEditable && insertion(from: sender.draggingPasteboard, copy: false) != nil ? .copy : operation
    }

    override func draggingUpdated(_ sender: NSDraggingInfo) -> NSDragOperation {
        let operation = super.draggingUpdated(sender)
        return isEditable && insertion(from: sender.draggingPasteboard, copy: false) != nil ? .copy : operation
    }

    override func performDragOperation(_ sender: NSDraggingInfo) -> Bool {
        if isEditable, let insertion = insertion(from: sender.draggingPasteboard, copy: NSEvent.modifierFlags.contains(.option)) {
            let index = characterIndexForInsertion(at: convert(sender.draggingLocation, from: nil))
            if onInsert?(insertion, NSRange(location: index, length: 0)) == true { return true }
        }
        return super.performDragOperation(sender)
    }
    override func pasteAsPlainText(_ sender: Any?) { pastePlainText() }
    override func pasteAsRichText(_ sender: Any?) { pastePlainText() }

    private func pastePlainText() {
        guard isEditable, let pasted = NSPasteboard.general.string(forType: .string) else { return }
        let selection = selectedRange()
        // Pasting a URL over a selection makes a link.
        if selection.length > 0, let url = URL(string: pasted.trimmingCharacters(in: .whitespacesAndNewlines)),
           let scheme = url.scheme?.lowercased(), ["http", "https", "mailto"].contains(scheme) {
            let label = (string as NSString).substring(with: selection)
            insertText("[\(label)](\(pasted.trimmingCharacters(in: .whitespacesAndNewlines)))", replacementRange: selection)
            return
        }
        insertText(pasted, replacementRange: selection)
    }
}

/// The source pane of Edit mode (spec §18.4).
final class EditorViewController: NSViewController, NSTextViewDelegate, NSTextLayoutManagerDelegate, NSTextStorageDelegate {
    let textView = EditorTextView(usingTextLayoutManager: true)
    /// Fold Section (spec §19.5): display only.
    private(set) lazy var folder = SectionFolder(textView: textView)
    private var gutter: FoldGutter?
    /// View ▸ Show Properties (spec §19.6): front matter above the source.
    let properties = PropertiesViewController()
    /// File name, unsaved dot, Autosave switch, status and Close Editor (spec §20.1).
    let header = EditorHeaderView()
    private var scrollTopToRoot: NSLayoutConstraint!
    private var scrollTopToProperties: NSLayoutConstraint!
    private lazy var highlighter = SyntaxHighlighter(textView: textView)
    private let banner = NSTextField(wrappingLabelWithString: "")
    private let bannerBox = NSVisualEffectView()
    /// Called after every change to the text (for the live preview and the document).
    var onTextChange: (() -> Void)?
    /// The user scrolled the source: the line now at the top (1-based, fractional).
    var onScroll: ((Double) -> Void)?
    /// UTF-16 offset of each line's start (recomputed after edits, on demand).
    private var lineStarts: [Int]?
    /// Scrolls Proofsheet makes itself (following the preview) aren't reported back.
    private var ignoreScrollUntil = Date.distantPast
    /// Read by TextKit when it lays out paragraphs (possibly off the main thread).
    nonisolated(unsafe) private var drawsInvisibles = false

    override func loadView() {
        let scroll = NSScrollView()
        scroll.hasVerticalScroller = true
        scroll.autohidesScrollers = true
        scroll.borderType = .noBorder
        scroll.drawsBackground = true
        textView.configureForPlainTextEditing()
        textView.delegate = self
        textView.textLayoutManager?.delegate = self
        textView.font = Self.editorFont()
        textView.textColor = .textColor
        textView.backgroundColor = .textBackgroundColor
        textView.minSize = NSSize(width: 0, height: 0)
        textView.maxSize = NSSize(width: CGFloat.greatestFiniteMagnitude, height: CGFloat.greatestFiniteMagnitude)
        scroll.documentView = textView
        textView.folder = folder
        textView.textStorage?.delegate = self
        let gutter = FoldGutter(scrollView: scroll, folder: folder)
        scroll.verticalRulerView = gutter
        scroll.hasVerticalRuler = true
        scroll.rulersVisible = true
        self.gutter = gutter
        folder.onChange = { [weak self] in
            self?.gutter?.needsDisplay = true
            self?.onFoldsChange?()
        }
        scroll.contentView.postsBoundsChangedNotifications = true
        NotificationCenter.default.addObserver(self, selector: #selector(viewportChanged), name: NSView.boundsDidChangeNotification, object: scroll.contentView)

        // Read-only explanation (spec §18.1 "fail safe").
        banner.font = .systemFont(ofSize: NSFont.smallSystemFontSize)
        banner.textColor = .secondaryLabelColor
        banner.translatesAutoresizingMaskIntoConstraints = false
        bannerBox.material = .headerView
        bannerBox.translatesAutoresizingMaskIntoConstraints = false
        bannerBox.addSubview(banner)
        bannerBox.isHidden = true

        let root = NSView()
        scroll.translatesAutoresizingMaskIntoConstraints = false
        root.addSubview(scroll)
        root.addSubview(bannerBox)
        addChild(properties)
        properties.view.translatesAutoresizingMaskIntoConstraints = false
        properties.view.isHidden = true
        root.addSubview(properties.view)
        header.translatesAutoresizingMaskIntoConstraints = false
        root.addSubview(header)
        scrollTopToRoot = scroll.topAnchor.constraint(equalTo: header.bottomAnchor)
        scrollTopToProperties = scroll.topAnchor.constraint(equalTo: properties.view.bottomAnchor)
        NSLayoutConstraint.activate([
            header.topAnchor.constraint(equalTo: root.safeAreaLayoutGuide.topAnchor),
            header.leadingAnchor.constraint(equalTo: root.leadingAnchor),
            header.trailingAnchor.constraint(equalTo: root.trailingAnchor),
            properties.view.topAnchor.constraint(equalTo: header.bottomAnchor),
            properties.view.leadingAnchor.constraint(equalTo: root.leadingAnchor),
            properties.view.trailingAnchor.constraint(equalTo: root.trailingAnchor),
        ])
        NSLayoutConstraint.activate([
            bannerBox.topAnchor.constraint(equalTo: header.bottomAnchor),
            bannerBox.leadingAnchor.constraint(equalTo: root.leadingAnchor),
            bannerBox.trailingAnchor.constraint(equalTo: root.trailingAnchor),
            banner.topAnchor.constraint(equalTo: bannerBox.topAnchor, constant: 8),
            banner.bottomAnchor.constraint(equalTo: bannerBox.bottomAnchor, constant: -8),
            banner.leadingAnchor.constraint(equalTo: bannerBox.leadingAnchor, constant: 14),
            banner.trailingAnchor.constraint(equalTo: bannerBox.trailingAnchor, constant: -14),
            scrollTopToRoot,
            scroll.bottomAnchor.constraint(equalTo: root.bottomAnchor),
            scroll.leadingAnchor.constraint(equalTo: root.leadingAnchor),
            scroll.trailingAnchor.constraint(equalTo: root.trailingAnchor),
        ])
        view = root
    }

    var showsProperties: Bool {
        get { !properties.view.isHidden }
        set {
            loadViewIfNeeded()
            properties.view.isHidden = !newValue
            scrollTopToRoot.isActive = !newValue
            scrollTopToProperties.isActive = newValue
        }
    }

    /// The editor font from Settings: SF Mono at the system's text size by default.
    static func editorFont(_ settings: ProofsheetSettings = .load()) -> NSFont {
        let size = settings.editorFontSize > 0 ? settings.editorFontSize : NSFont.systemFontSize
        if !settings.editorFontName.isEmpty, let font = NSFont(name: settings.editorFontName, size: size) { return font }
        return .monospacedSystemFont(ofSize: size, weight: .regular)
    }

    /// Applies Settings ▸ Editor (font, list continuation, coloring, invisibles).
    func apply(_ settings: ProofsheetSettings) {
        _ = view
        let font = Self.editorFont(settings)
        if textView.font != font {
            textView.font = font
            textView.typingAttributes[.font] = font
            if let storage = textView.textStorage, storage.length > 0 {
                // Display attribute only; the characters are untouched.
                storage.addAttribute(.font, value: font, range: NSRange(location: 0, length: storage.length))
            }
        }
        textView.continueLists = settings.editorContinueLists
        highlighter.isEnabled = settings.editorSyntaxColoring
        showInvisibles = settings.editorShowInvisibles
    }

    var showInvisibles: Bool {
        get { drawsInvisibles }
        set {
            guard newValue != drawsInvisibles else { return }
            drawsInvisibles = newValue
            if let layout = textView.textLayoutManager, let content = layout.textContentManager {
                layout.invalidateLayout(for: content.documentRange)
            }
            textView.needsDisplay = true
        }
    }

    nonisolated func textLayoutManager(_ textLayoutManager: NSTextLayoutManager, textLayoutFragmentFor location: any NSTextLocation,
                                       in textElement: NSTextElement) -> NSTextLayoutFragment {
        let range = textElement.elementRange
        return drawsInvisibles ? InvisiblesLayoutFragment(textElement: textElement, range: range) : NSTextLayoutFragment(textElement: textElement, range: range)
    }

    /// Loads the file's text. Editable only when the file can be saved byte for byte.
    func load(text: String, readOnlyReason: String?) {
        _ = view
        folder.unfoldAll()
        textView.string = text
        lineStarts = nil
        gutter?.textDidChange()
        textView.lineEnding = EditableText.dominantLineEnding(in: text)
        textView.indentation = EditorAssist.indentation(of: text)
        textView.isEditable = readOnlyReason == nil
        textView.undoManager?.removeAllActions()
        banner.stringValue = readOnlyReason.map { String(localized: "Read only: \($0)") } ?? ""
        bannerBox.isHidden = readOnlyReason == nil
        textView.setSelectedRange(NSRange(location: 0, length: 0))
        textView.scrollRangeToVisible(NSRange(location: 0, length: 0))
        highlighter.textDidChange()
    }

    // MARK: Find matches (spec §20.3)

    /// Highlights every match (display only); the current one is stronger.
    func showFindMatches(_ matches: [NSRange], current: Int) {
        clearFindMatches()
        guard let layout = textView.textLayoutManager, let content = layout.textContentManager else { return }
        let length = (textView.string as NSString).length
        for (index, range) in matches.prefix(5000).enumerated() where NSMaxRange(range) <= length {
            guard let textRange = content.textRange(for: range) else { continue }
            let color = NSColor.findHighlightColor.withAlphaComponent(index == current ? 0.9 : 0.35)
            layout.addRenderingAttribute(.backgroundColor, value: color, for: textRange)
        }
        hasFindMatches = true
    }

    private var hasFindMatches = false
    func clearFindMatches() {
        guard hasFindMatches, let layout = textView.textLayoutManager, let content = layout.textContentManager else { return }
        layout.removeRenderingAttribute(.backgroundColor, for: content.documentRange)
        hasFindMatches = false
    }

    // MARK: Link problems (spec §19.2)

    /// Underlines link destinations that may not work on github.com: dotted for errors, dashed
    /// for warnings, dash-dot for notes (patterns, not only color). Display only.
    func showLinkProblems(_ problems: [LinkProblem]) {
        showProblems(links: problems, lint: textView.lintIssues)
    }

    /// Link problems and lint suggestions together (both are drawn in one pass).
    func showProblems(links problems: [LinkProblem], lint: [LintIssue]) {
        clearLinkProblems()
        guard let layout = textView.textLayoutManager, let content = layout.textContentManager else { return }
        let length = (textView.string as NSString).length
        let shownLint = lint.filter { $0.range.map { NSMaxRange($0) <= length && $0.length > 0 } ?? false }
        for issue in shownLint {
            // Suggestions: a quiet dotted underline under links' (which are drawn after, on top).
            guard let range = issue.range, let textRange = content.textRange(for: range) else { continue }
            layout.addRenderingAttribute(.underlineStyle, value: NSUnderlineStyle([.single, .patternDot]).rawValue, for: textRange)
            layout.addRenderingAttribute(.underlineColor, value: NSColor.tertiaryLabelColor, for: textRange)
        }
        textView.lintIssues = shownLint
        let shown = problems.filter { $0.range.map { NSMaxRange($0) <= length && $0.length > 0 } ?? false }
        for problem in shown {
            guard let range = problem.range, let textRange = content.textRange(for: range) else { continue }
            let (pattern, color): (NSUnderlineStyle, NSColor) = switch problem.severity {
            case .error: (.patternDot, .systemRed)
            case .warning: (.patternDash, .systemOrange)
            case .note: (.patternDashDot, .secondaryLabelColor)
            }
            layout.addRenderingAttribute(.underlineStyle, value: NSUnderlineStyle([.single, pattern]).rawValue, for: textRange)
            layout.addRenderingAttribute(.underlineColor, value: color, for: textRange)
        }
        textView.linkProblems = shown
    }

    func clearLinkProblems() {
        guard !textView.linkProblems.isEmpty || !textView.lintIssues.isEmpty,
              let layout = textView.textLayoutManager, let content = layout.textContentManager else { return }
        layout.removeRenderingAttribute(.underlineStyle, for: content.documentRange)
        layout.removeRenderingAttribute(.underlineColor, for: content.documentRange)
        textView.linkProblems = []
        textView.lintIssues = []
    }

    @objc private func viewportChanged() {
        highlighter.viewportDidChange()
        guard Date() > ignoreScrollUntil, let line = topVisibleLine() else { return }
        onScroll?(line)
    }

    // MARK: Linked scrolling (spec §18.4: positions linked through cmark source positions)

    private func starts() -> [Int] {
        if let lineStarts { return lineStarts }
        let units = Array(textView.string.utf16)
        var starts = [0]
        var index = 0
        while index < units.count {
            let unit = units[index]
            if unit == 0x0D, index + 1 < units.count, units[index + 1] == 0x0A { index += 2; starts.append(index); continue }
            index += 1
            if unit == 0x0A || unit == 0x0D { starts.append(index) }
        }
        lineStarts = starts
        return starts
    }

    var lineCount: Int { starts().count }

    /// The 1-based line of a location (from the cached line starts).
    func line(at location: Int) -> Int {
        let starts = starts()
        var low = 0, high = starts.count - 1
        while low < high {
            let mid = (low + high + 1) / 2
            if starts[mid] <= location { low = mid } else { high = mid - 1 }
        }
        return low + 1
    }

    /// The cursor moved (for the Contents pane, spec §19.5).
    var onSelectionChange: (() -> Void)?

    func textViewDidChangeSelection(_ notification: Notification) {
        folder.selectionDidChange(textView.selectedRange())
        onSelectionChange?()
    }

    /// Folds follow every edit (typing, commands, Undo), and an edit inside a fold opens it.
    nonisolated func textStorage(_ textStorage: NSTextStorage, didProcessEditing editedMask: NSTextStorageEditActions,
                                 range editedRange: NSRange, changeInLength delta: Int) {
        guard editedMask.contains(.editedCharacters) else { return }
        MainActor.assumeIsolated { folder.textDidChange(in: editedRange, changeInLength: delta) }
    }

    /// The number of folds changed (testing hook).
    var onFoldsChange: (() -> Void)?

    /// The source line at the top of the editor: 1-based, with the fraction scrolled past.
    func topVisibleLine() -> Double? {
        guard let layout = textView.textLayoutManager, let content = layout.textContentManager,
              let clip = textView.enclosingScrollView?.contentView else { return nil }
        let y = clip.bounds.minY - textView.textContainerInset.height
        if y <= 0 { return 1 }
        guard let fragment = layout.textLayoutFragment(for: CGPoint(x: 0, y: y)) else { return nil }
        let offset = content.offset(from: content.documentRange.location, to: fragment.rangeInElement.location)
        let starts = starts()
        var low = 0, high = starts.count - 1
        while low < high {
            let mid = (low + high + 1) / 2
            if starts[mid] <= offset { low = mid } else { high = mid - 1 }
        }
        let frame = fragment.layoutFragmentFrame
        let fraction = frame.height > 0 ? min(1, max(0, (y - frame.minY) / frame.height)) : 0
        return Double(low + 1) + fraction
    }

    /// Click to type: puts the cursor where a click in the preview belongs and focuses the editor.
    func placeCursor(for click: WebRenderer.SourceClick) {
        let offset = EditorAssist.sourceOffset(in: textView.string, line: click.line, endLine: click.endLine,
                                               before: click.before, after: click.after)
        let location = min(offset, (textView.string as NSString).length)
        ignoreScrollUntil = Date().addingTimeInterval(0.4) // keep the preview where the user clicked
        textView.setSelectedRange(NSRange(location: location, length: 0))
        textView.scrollRangeToVisible(NSRange(location: location, length: 0))
        view.window?.makeFirstResponder(textView)
    }

    /// Scrolls so this source line is at the top (following the preview).
    func scrollToLine(_ line: Double) {
        guard let layout = textView.textLayoutManager, let content = layout.textContentManager,
              let clip = textView.enclosingScrollView?.contentView else { return }
        let starts = starts()
        let index = min(max(0, Int(line.rounded(.down)) - 1), starts.count - 1)
        guard let location = content.location(content.documentRange.location, offsetBy: starts[index]) else { return }
        layout.ensureLayout(for: NSTextRange(location: location))
        guard let fragment = layout.textLayoutFragment(for: location) else { return }
        let frame = fragment.layoutFragmentFrame
        let y = frame.minY + (line - line.rounded(.down)) * frame.height + textView.textContainerInset.height
        ignoreScrollUntil = Date().addingTimeInterval(0.3)
        clip.scroll(to: NSPoint(x: clip.bounds.minX, y: max(0, y)))
        textView.enclosingScrollView?.reflectScrolledClipView(clip)
    }

    /// Replaces the text after an external change, keeping the cursor and scroll position.
    func replaceTextKeepingPosition(_ text: String) {
        let selection = textView.selectedRange()
        let visible = textView.enclosingScrollView?.contentView.bounds.origin ?? .zero
        textView.string = text
        lineStarts = nil
        textView.lineEnding = EditableText.dominantLineEnding(in: text)
        textView.indentation = EditorAssist.indentation(of: text)
        let length = (text as NSString).length
        textView.setSelectedRange(NSRange(location: min(selection.location, length), length: 0))
        textView.enclosingScrollView?.contentView.scroll(to: visible)
        highlighter.textDidChange()
    }

    var text: String { textView.string }

    /// Replaces the whole text with the version from disk as one undoable edit, keeping the
    /// cursor and scroll position (so ⌘Z brings back what was there).
    func replaceTextUndoably(_ text: String, actionName: String) {
        let caret = textView.selectedRange().location
        let visible = textView.enclosingScrollView?.contentView.bounds.origin ?? .zero
        let length = (text as NSString).length
        textView.replace(NSRange(location: 0, length: (textView.string as NSString).length), with: text,
                         select: NSRange(location: min(caret, length), length: 0), actionName: actionName)
        textView.lineEnding = EditableText.dominantLineEnding(in: text)
        textView.indentation = EditorAssist.indentation(of: text)
        ignoreScrollUntil = Date().addingTimeInterval(0.3)
        textView.enclosingScrollView?.contentView.scroll(to: visible)
    }

    func textDidChange(_ notification: Notification) {
        lineStarts = nil
        gutter?.textDidChange()
        clearLinkProblems() // ranges moved; the next check puts them back
        highlighter.textDidChange()
        onTextChange?()
    }

    // Spec §18.3: Writing Tools and other tools may only change the selection, through Undo.
    func textView(_ textView: NSTextView, shouldChangeTextIn affectedCharRange: NSRange, replacementString: String?) -> Bool {
        textView.isEditable
    }
}

/// Supplies a tooltip for any point of a view (the link problem under the pointer).
final class ToolTipOwner: NSObject, NSViewToolTipOwner {
    private let text: (NSPoint) -> String
    init(_ text: @escaping (NSPoint) -> String) { self.text = text }
    func view(_ view: NSView, stringForToolTip tag: NSView.ToolTipTag, point: NSPoint, userData data: UnsafeMutableRawPointer?) -> String {
        text(point)
    }
}
