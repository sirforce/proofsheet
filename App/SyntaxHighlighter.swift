import AppKit
import MarkdownRenderKit

/// Syntax coloring for the editor (spec §18.4). Tokens are computed off the main thread and
/// shown as TextKit 2 rendering attributes: display-only, never stored in the text, so they
/// can't change a byte. Only the visible part of the document (plus a margin) is colored at a
/// time, so even a 1 MB file never makes a keystroke wait.
@MainActor
final class SyntaxHighlighter {
    private weak var textView: NSTextView?
    private var tokens: [MarkdownSyntax.Token] = []
    private var generation = 0
    private var pending: Task<Void, Never>?
    /// The character range currently colored.
    private var colored: NSRange?
    var isEnabled = true { didSet { refresh() } }

    init(textView: NSTextView) {
        self.textView = textView
    }

    static func color(for kind: MarkdownSyntax.Kind) -> NSColor {
        switch kind {
        case .marker: .tertiaryLabelColor
        case .heading: .systemBlue
        case .code: .systemBrown
        case .linkText: .linkColor
        case .url: .secondaryLabelColor
        case .quote: .secondaryLabelColor
        case .listMarker: .systemOrange
        }
    }

    /// Recomputes tokens after the text changed (debounced slightly; typing never waits).
    func textDidChange() {
        generation += 1
        let current = generation
        pending?.cancel()
        guard isEnabled, let text = textView?.string else { clear(); return }
        let delay: Duration = (text as NSString).length > 200_000 ? .milliseconds(120) : .milliseconds(30)
        pending = Task { @MainActor [weak self] in
            try? await Task.sleep(for: delay)
            guard !Task.isCancelled else { return }
            let tokens = await Task.detached(priority: .userInitiated) { MarkdownSyntax.tokens(in: text) }.value
            guard let self, current == self.generation, !Task.isCancelled else { return }
            self.tokens = tokens
            self.colored = nil
            self.colorVisibleRange()
        }
    }

    func refresh() {
        if isEnabled { textDidChange() } else { clear() }
    }

    /// Called when the view scrolls: color newly visible text.
    func viewportDidChange() {
        guard isEnabled, let visible = visibleRange() else { return }
        if let colored, NSIntersectionRange(colored, visible).length == visible.length { return }
        colorVisibleRange()
    }

    private func clear() {
        guard let layout = textView?.textLayoutManager, let content = layout.textContentManager else { return }
        layout.removeRenderingAttribute(.foregroundColor, for: content.documentRange)
        tokens = []
        colored = nil
    }

    private func visibleRange() -> NSRange? {
        guard let layout = textView?.textLayoutManager, let content = layout.textContentManager,
              let viewport = layout.textViewportLayoutController.viewportRange else { return nil }
        let start = content.offset(from: content.documentRange.location, to: viewport.location)
        let end = content.offset(from: content.documentRange.location, to: viewport.endLocation)
        return NSRange(location: start, length: max(0, end - start))
    }

    private func colorVisibleRange() {
        guard let textView, let layout = textView.textLayoutManager, let content = layout.textContentManager else { return }
        let length = (textView.string as NSString).length
        let visible = visibleRange() ?? NSRange(location: 0, length: min(length, 20_000))
        // A generous margin so short scrolls stay colored.
        let margin = 20_000
        let start = max(0, visible.location - margin)
        let range = NSRange(location: start, length: min(length, NSMaxRange(visible) + margin) - start)
        guard let textRange = content.textRange(for: range) else { return }
        layout.removeRenderingAttribute(.foregroundColor, for: textRange)
        // Tokens are sorted by location; skip straight to the first one in range.
        var low = 0, high = tokens.count
        while low < high {
            let mid = (low + high) / 2
            if NSMaxRange(tokens[mid].range) < range.location { low = mid + 1 } else { high = mid }
        }
        var index = low
        while index < tokens.count, tokens[index].range.location < NSMaxRange(range) {
            let token = tokens[index]
            if NSMaxRange(token.range) <= length, let tokenRange = content.textRange(for: token.range) {
                layout.addRenderingAttribute(.foregroundColor, value: Self.color(for: token.kind), for: tokenRange)
            }
            index += 1
        }
        colored = range
    }
}

extension NSTextContentManager {
    /// The text range for a UTF-16 range of the document.
    func textRange(for range: NSRange) -> NSTextRange? {
        guard let start = location(documentRange.location, offsetBy: range.location),
              let end = location(start, offsetBy: range.length) else { return nil }
        return NSTextRange(location: start, end: end)
    }
}
