import AppKit
import MarkdownRenderKit

/// Fold Section (spec §19.5): display only. A folded section's body is skipped when TextKit
/// lays out the text (`NSTextContentManagerDelegate`), so the text itself, Undo and saving are
/// untouched. Folds follow edits by shifting their ranges; an edit or a selection (Find, click
/// to type, Go to line) inside a fold opens it.
@MainActor
final class SectionFolder: NSObject, NSTextContentStorageDelegate {
    struct Fold: Equatable {
        /// Where the heading starts (UTF-16).
        var heading: Int
        /// The hidden text: after the heading line, up to the end of the section.
        var hidden: NSRange
    }

    private weak var textView: NSTextView?
    private(set) var folds: [Fold] = [] {
        didSet {
            // Read by TextKit while laying out (possibly off the main thread).
            hiddenSnapshot.set(folds.map(\.hidden).sorted { $0.location < $1.location })
            onChange?()
        }
    }
    private let hiddenSnapshot = HiddenRanges()
    var onChange: (() -> Void)?

    init(textView: NSTextView) {
        self.textView = textView
        super.init()
        textView.textContentStorage?.delegate = self
    }

    var text: String { textView?.string ?? "" }

    /// Folds the section that contains `location` (nothing when it's already folded or empty).
    @discardableResult
    func fold(containing location: Int) -> Bool {
        guard let section = MarkdownSections.section(containing: location, in: text), !folds.contains(where: { $0.heading == section.range.location }),
              let hidden = Self.hiddenRange(of: section, in: text) else { return false }
        folds.append(Fold(heading: section.range.location, hidden: hidden))
        // The cursor moves to the heading when it was in the part that hides.
        if let textView, NSLocationInRange(textView.selectedRange().location, hidden) || textView.selectedRange().location == NSMaxRange(hidden) {
            textView.setSelectedRange(NSRange(location: section.range.location, length: 0))
        }
        relayout()
        return true
    }

    @discardableResult
    func unfold(containing location: Int) -> Bool {
        guard let index = folds.firstIndex(where: { $0.heading == location || NSLocationInRange(location, $0.hidden) || isOnHeadingLine(location, $0) }) else { return false }
        folds.remove(at: index)
        relayout()
        return true
    }

    func toggle(headingAt location: Int) {
        if folds.contains(where: { $0.heading == location }) { unfold(containing: location) } else { fold(containing: location) }
    }

    func unfoldAll() {
        guard !folds.isEmpty else { return }
        folds = []
        relayout()
    }

    func isFolded(headingAt location: Int) -> Bool { folds.contains { $0.heading == location } }

    private func isOnHeadingLine(_ location: Int, _ fold: Fold) -> Bool {
        location >= fold.heading && location <= fold.hidden.location
    }

    /// From the end of the heading's line(s) (its line ending stays visible) to the section's end.
    /// Hidden text is skipped a paragraph at a time, so the next heading keeps its own line.
    static func hiddenRange(of section: MarkdownSections.Section, in text: String) -> NSRange? {
        let ns = text as NSString
        let headingLine = ns.lineRange(for: NSRange(location: section.range.location, length: 0))
        var start = NSMaxRange(headingLine)
        // Underlined headings: the underline line is part of the heading.
        if start < NSMaxRange(section.range) {
            let next = ns.lineRange(for: NSRange(location: start, length: 0))
            let underline = ns.substring(with: next).trimmingCharacters(in: .whitespacesAndNewlines)
            if !underline.isEmpty, underline.allSatisfy({ $0 == "=" || $0 == "-" }) { start = NSMaxRange(next) }
        }
        let end = NSMaxRange(section.range)
        guard end > start else { return nil }
        return NSRange(location: start, length: end - start)
    }

    // MARK: Following edits and selections

    /// Shifts folds after an edit; an edit that touches a fold opens it.
    func textDidChange(in edited: NSRange, changeInLength delta: Int) {
        guard !folds.isEmpty else { return }
        let before = NSRange(location: edited.location, length: edited.length - delta) // the range as it was
        var changed = folds.filter { fold in
            let touches = NSIntersectionRange(fold.hidden, before).length > 0
                || (before.length == 0 && fold.hidden.location < before.location && before.location < NSMaxRange(fold.hidden))
                || (before.location >= fold.heading && before.location < fold.hidden.location && before.length > 0 && NSMaxRange(before) > fold.hidden.location)
            return !touches
        }
        for index in changed.indices {
            if changed[index].heading >= NSMaxRange(before) { changed[index].heading += delta }
            if changed[index].hidden.location >= NSMaxRange(before) { changed[index].hidden.location += delta }
        }
        if changed != folds {
            folds = changed
            relayout()
        }
    }

    /// A selection inside a fold (Find, Go to line) opens it.
    func selectionDidChange(_ selection: NSRange) {
        let opened = folds.filter { fold in
            NSIntersectionRange(fold.hidden, selection).length > 0
                || (selection.length == 0 && selection.location > fold.hidden.location && selection.location < NSMaxRange(fold.hidden))
        }
        guard !opened.isEmpty else { return }
        folds.removeAll { opened.contains($0) }
        relayout()
    }

    private func relayout() {
        guard let textView, let layout = textView.textLayoutManager, let content = layout.textContentManager else { return }
        layout.invalidateLayout(for: content.documentRange)
        layout.textViewportLayoutController.layoutViewport()
        textView.needsDisplay = true
    }

    // MARK: NSTextContentManagerDelegate

    nonisolated func textContentManager(_ textContentManager: NSTextContentManager, shouldEnumerate textElement: NSTextElement,
                                        options: NSTextContentManager.EnumerationOptions = []) -> Bool {
        let hidden = hiddenSnapshot.get()
        guard !hidden.isEmpty, let range = textElement.elementRange else { return true }
        let start = textContentManager.offset(from: textContentManager.documentRange.location, to: range.location)
        // Hidden when the paragraph starts inside a folded body.
        return !hidden.contains { start >= $0.location && start < NSMaxRange($0) }
    }
}

/// The hidden ranges, readable from TextKit's layout thread.
private final class HiddenRanges: @unchecked Sendable {
    private let lock = NSLock()
    private var ranges: [NSRange] = []
    func set(_ new: [NSRange]) { lock.withLock { ranges = new } }
    func get() -> [NSRange] { lock.withLock { ranges } }
}

/// The editor's gutter (spec §19.5): a disclosure triangle beside each top-level heading;
/// click to fold or unfold its section.
@MainActor
final class FoldGutter: NSRulerView {
    weak var folder: SectionFolder?
    private var sections: [MarkdownSections.Section] = []
    private var sectionsTask: Task<Void, Never>?

    init(scrollView: NSScrollView, folder: SectionFolder) {
        self.folder = folder
        super.init(scrollView: scrollView, orientation: .verticalRuler)
        ruleThickness = 16
        clientView = scrollView.documentView
        setAccessibilityLabel(String(localized: "Section folding"))
    }

    @available(*, unavailable)
    required init(coder: NSCoder) { fatalError("init(coder:) is not supported") }

    private var textView: NSTextView? { clientView as? NSTextView }

    /// Recomputes heading positions after a pause (typing never waits).
    func textDidChange() {
        sectionsTask?.cancel()
        let text = textView?.string ?? ""
        sectionsTask = Task { @MainActor [weak self] in
            try? await Task.sleep(for: .milliseconds(250))
            guard !Task.isCancelled else { return }
            let sections = await Task.detached(priority: .utility) { MarkdownSections.sections(in: text).filter { $0.level <= 6 } }.value
            guard let self, !Task.isCancelled, self.textView?.string.utf16.count == text.utf16.count else { return }
            self.sections = sections
            self.needsDisplay = true
        }
    }

    /// The heading line's rectangle in this ruler's coordinates.
    private func rect(forHeadingAt offset: Int) -> NSRect? {
        guard let textView, let layout = textView.textLayoutManager, let content = layout.textContentManager,
              let location = content.location(content.documentRange.location, offsetBy: offset),
              let fragment = layout.textLayoutFragment(for: location) else { return nil }
        var frame = fragment.layoutFragmentFrame
        if let line = fragment.textLineFragments.first { frame.size.height = line.typographicBounds.height }
        frame.origin.y += textView.textContainerOrigin.y
        let converted = convert(frame, from: textView)
        return NSRect(x: 0, y: converted.minY, width: ruleThickness, height: frame.height)
    }

    /// The character range on screen (only those headings are looked up: asking TextKit for a
    /// position far off screen can force layout of a large file).
    private var visibleRange: NSRange? {
        guard let textView, let layout = textView.textLayoutManager, let content = layout.textContentManager,
              let viewport = layout.textViewportLayoutController.viewportRange else { return nil }
        let start = content.offset(from: content.documentRange.location, to: viewport.location)
        let end = content.offset(from: content.documentRange.location, to: viewport.endLocation)
        return NSRange(location: start, length: max(0, end - start))
    }

    private var visibleSections: ArraySlice<MarkdownSections.Section> {
        guard let range = visibleRange else { return [] }
        // Sections are in order: binary search the first one that can be visible.
        var low = 0, high = sections.count
        while low < high {
            let mid = (low + high) / 2
            if sections[mid].range.location < range.location { low = mid + 1 } else { high = mid }
        }
        var end = low
        while end < sections.count, sections[end].range.location <= NSMaxRange(range) { end += 1 }
        return sections[low..<end]
    }

    override func drawHashMarksAndLabels(in rect: NSRect) {
        guard let folder else { return }
        let configuration = NSImage.SymbolConfiguration(pointSize: 8, weight: .semibold)
        for section in visibleSections {
            guard let line = self.rect(forHeadingAt: section.range.location), line.intersects(rect) else { continue }
            let folded = folder.isFolded(headingAt: section.range.location)
            let name = folded ? "chevron.right" : "chevron.down"
            guard let image = NSImage(systemSymbolName: name, accessibilityDescription: nil)?.withSymbolConfiguration(configuration) else { continue }
            let tinted = image.tinted(folded ? .secondaryLabelColor : .tertiaryLabelColor)
            let size = tinted.size
            tinted.draw(in: NSRect(x: (ruleThickness - size.width) / 2, y: line.midY - size.height / 2, width: size.width, height: size.height))
        }
    }

    override func mouseDown(with event: NSEvent) {
        let point = convert(event.locationInWindow, from: nil)
        for section in visibleSections {
            if let line = rect(forHeadingAt: section.range.location), point.y >= line.minY - 2, point.y <= line.maxY + 2 {
                folder?.toggle(headingAt: section.range.location)
                needsDisplay = true
                return
            }
        }
    }
}

private extension NSImage {
    func tinted(_ color: NSColor) -> NSImage {
        let image = NSImage(size: size, flipped: false) { rect in
            self.draw(in: rect)
            color.set()
            rect.fill(using: .sourceAtop)
            return true
        }
        return image
    }
}
