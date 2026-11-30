import AppKit
import MarkdownRenderKit
import SwiftUI

/// Find and Replace with regular expressions, case and whole-word options (spec §18.4). The
/// standard find bar (⌘F) covers plain searches; this panel adds regular expressions and
/// `$1` replacement templates. Replace All is one undoable edit.
@MainActor
final class FindReplaceModel: ObservableObject {
    @Published var find = "" { didSet { refresh() } }
    @Published var replace = ""
    @Published var regex = false { didSet { refresh() } }
    @Published var matchCase = false { didSet { refresh() } }
    @Published var wholeWords = false { didSet { refresh() } }
    @Published var status = ""
    @Published var isError = false
    weak var textView: EditorTextView?

    var search: TextSearch {
        TextSearch(pattern: find, replacement: replace, isRegularExpression: regex, matchesCase: matchCase, wholeWords: wholeWords)
    }

    /// Updates the match count (and reports an invalid pattern).
    func refresh() {
        guard let textView, !find.isEmpty else { status = ""; isError = false; return }
        do {
            let count = try search.matches(in: textView.string).count
            status = count == 1 ? String(localized: "1 match") : String(localized: "\(count) matches")
            isError = false
        } catch {
            status = (error as? TextSearch.InvalidPattern)?.message ?? error.localizedDescription
            isError = true
        }
    }

    func findNext(backwards: Bool = false) {
        guard let textView else { return }
        let selection = textView.selectedRange()
        let from = backwards ? selection.location : NSMaxRange(selection)
        guard let match = try? search.next(in: textView.string, from: from, backwards: backwards) else { NSSound.beep(); return }
        textView.setSelectedRange(match)
        textView.scrollRangeToVisible(match)
        textView.showFindIndicator(for: match)
    }

    /// Replaces the selected match (if the selection is one), then moves to the next.
    func replaceOne() {
        guard let textView, textView.isEditable else { NSSound.beep(); return }
        let text = textView.string
        let selection = textView.selectedRange()
        if let matches = try? search.matches(in: text), matches.contains(selection),
           let replacement = try? search.replacement(for: selection, in: text) {
            textView.replace(selection, with: replacement, select: NSRange(location: selection.location, length: (replacement as NSString).length),
                             actionName: String(localized: "Replace"))
        }
        findNext()
        refresh()
    }

    func replaceAll() {
        guard let textView, textView.isEditable, let edits = try? search.replaceAll(in: textView.string), !edits.isEmpty else { NSSound.beep(); return }
        textView.applyAll(edits, actionName: String(localized: "Replace All"))
        status = edits.count == 1 ? String(localized: "Replaced 1 match") : String(localized: "Replaced \(edits.count) matches")
    }
}

struct FindReplaceView: View {
    @ObservedObject var model: FindReplaceModel
    @FocusState private var findFocused: Bool

    var body: some View {
        Form {
            TextField("Find:", text: $model.find)
                .focused($findFocused)
                .onSubmit { model.findNext() }
                .accessibilityIdentifier("RegexFindField")
            TextField("Replace:", text: $model.replace)
                .accessibilityIdentifier("RegexReplaceField")
            HStack(spacing: 16) {
                Toggle("Regular Expression", isOn: $model.regex).accessibilityIdentifier("RegexToggle")
                Toggle("Match Case", isOn: $model.matchCase)
                Toggle("Whole Words", isOn: $model.wholeWords)
            }
            .toggleStyle(.checkbox)
            HStack {
                Text(model.status)
                    .foregroundStyle(model.isError ? Color.red : Color.secondary)
                    .accessibilityIdentifier("RegexStatus")
                Spacer()
                Button("Previous") { model.findNext(backwards: true) }
                Button("Next") { model.findNext() }.keyboardShortcut(.defaultAction)
                Button("Replace") { model.replaceOne() }
                Button("Replace All") { model.replaceAll() }.accessibilityIdentifier("RegexReplaceAll")
            }
            .disabled(model.find.isEmpty || model.isError)
        }
        .padding(16)
        .frame(width: 520)
        .onAppear { findFocused = true }
    }
}

@MainActor
final class FindReplacePanelController: NSWindowController {
    let model = FindReplaceModel()

    convenience init() {
        let panel = NSPanel(contentRect: NSRect(x: 0, y: 0, width: 520, height: 160),
                            styleMask: [.titled, .closable, .utilityWindow], backing: .buffered, defer: true)
        panel.title = String(localized: "Find and Replace")
        panel.isReleasedWhenClosed = false
        panel.hidesOnDeactivate = true
        panel.becomesKeyOnlyIfNeeded = false
        self.init(window: panel)
        let hosting = NSHostingController(rootView: FindReplaceView(model: model))
        hosting.sizingOptions = [.preferredContentSize]
        panel.contentViewController = hosting
    }
}
