import AppKit
import MarkdownRenderKit
import SwiftUI

/// File ▸ Show Document Info (spec §18.4): a Get Info–style panel with the file's encoding,
/// byte-order mark, line endings, line count and size, kept current while editing.
struct DocumentInfoSnapshot: Equatable {
    var name = ""
    var location = ""
    var encoding = ""
    var lineEndings = ""
    var finalNewline = ""
    var lines = 0
    var characters = 0
    /// Rendered prose (spec §19.7).
    var words = 0
    var charactersWithoutSpaces = 0
    var readingTime = ""
    var codeLines = 0
    var sizeOnDisk = ""
    var sizeIfSaved: String?
    var status = ""

    @MainActor
    static func make(for document: MarkdownDocument) -> DocumentInfoSnapshot {
        var info = DocumentInfoSnapshot()
        let url = document.fileURL
        info.name = url?.lastPathComponent ?? document.displayName
        info.location = url.map { ($0.deletingLastPathComponent().path as NSString).abbreviatingWithTildeInPath } ?? ""
        let diskData = document.data
        info.sizeOnDisk = ByteCountFormatter.string(fromByteCount: Int64(diskData.count), countStyle: .file) + " (\(diskData.count.formatted()) bytes)"

        let text: String
        switch EditableText.open(diskData) {
        case .success(let editable):
            info.encoding = editable.encoding.displayName
            text = document.currentText ?? editable.text
            info.status = document.isEditing ? String(localized: "Editing") : String(localized: "Can be edited (View ▸ Edit)")
        case .failure(let reason):
            info.encoding = Self.detectedEncodingName(diskData)
            text = document.sourceText ?? ""
            info.status = String(localized: "Read only: \(reason.explanation)")
        }
        let editable = EditableText(text: text, encoding: .utf8(bom: false))
        let counts = editable.lineEndingCounts
        info.lineEndings = Self.describe(counts)
        info.finalNewline = editable.endsWithNewline ? String(localized: "Yes") : String(localized: "No")
        info.lines = editable.lineCount
        info.characters = text.count
        let words = WordCount.count(markdown: text)
        info.words = words.words
        info.charactersWithoutSpaces = words.charactersWithoutSpaces
        info.codeLines = words.codeLines
        info.readingTime = WordCountText.readingTime(words, wordsPerMinute: ProofsheetSettings.load().readingWordsPerMinute)
        if document.isEditing, document.isDocumentEdited {
            let bytes = document.currentData.count
            info.sizeIfSaved = ByteCountFormatter.string(fromByteCount: Int64(bytes), countStyle: .file) + " (\(bytes.formatted()) bytes)"
        }
        return info
    }

    static func describe(_ counts: EditableText.LineEndingCounts) -> String {
        guard counts.total > 0 else { return String(localized: "None (single line)") }
        let parts = [("LF", counts.lf), ("CRLF", counts.crlf), ("CR", counts.cr)].filter { $0.1 > 0 }
        if parts.count == 1, let only = parts.first {
            let name = EditableText.LineEnding.allCases.first { $0.displayName.hasPrefix(only.0 + " ") }?.displayName ?? only.0
            return name
        }
        return String(localized: "Mixed: ") + parts.map { "\($0.0) \($0.1.formatted())" }.joined(separator: ", ")
    }

    static func detectedEncodingName(_ data: Data) -> String {
        switch TextDecoding.detect(data)?.encoding {
        case .utf8(let bom)?: return bom ? "UTF-8 with BOM" : "UTF-8"
        case .utf16LittleEndian(let bom)?: return "UTF-16 Little Endian" + (bom ? " (BOM)" : " (no BOM)")
        case .utf16BigEndian(let bom)?: return "UTF-16 Big Endian" + (bom ? " (BOM)" : " (no BOM)")
        case .utf32LittleEndian?: return "UTF-32 Little Endian"
        case .utf32BigEndian?: return "UTF-32 Big Endian"
        case .windowsLatin1?: return "Windows Latin 1 (guessed)"
        case nil: return String(localized: "Not text")
        }
    }
}

@MainActor
final class DocumentInfoModel: ObservableObject {
    @Published var info = DocumentInfoSnapshot()
}

struct DocumentInfoView: View {
    @ObservedObject var model: DocumentInfoModel

    var body: some View {
        Form {
            LabeledContent("Name:", value: model.info.name)
            if !model.info.location.isEmpty { LabeledContent("Where:", value: model.info.location) }
            Divider()
            LabeledContent("Encoding:", value: model.info.encoding)
            LabeledContent("Line endings:", value: model.info.lineEndings)
            LabeledContent("Final newline:", value: model.info.finalNewline)
            LabeledContent("Lines:", value: model.info.lines.formatted())
            LabeledContent("Characters:", value: model.info.characters.formatted())
            Divider()
            LabeledContent("Words:", value: model.info.words.formatted())
            LabeledContent("Characters (prose, no spaces):", value: model.info.charactersWithoutSpaces.formatted())
            if model.info.codeLines > 0 {
                LabeledContent("Code:", value: model.info.codeLines == 1 ? String(localized: "1 line") : String(localized: "\(model.info.codeLines.formatted()) lines"))
            }
            LabeledContent("Reading time:", value: model.info.readingTime)
            Divider()
            LabeledContent("Size on disk:", value: model.info.sizeOnDisk)
            if let saved = model.info.sizeIfSaved { LabeledContent("Size if saved:", value: saved) }
            Divider()
            Text(model.info.status).font(.callout).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
        }
        .textSelection(.enabled)
        .padding(16)
        .frame(width: 340)
    }
}

@MainActor
final class DocumentInfoPanelController: NSWindowController {
    let model = DocumentInfoModel()

    convenience init(title: String) {
        let panel = NSPanel(contentRect: NSRect(x: 0, y: 0, width: 340, height: 300),
                            styleMask: [.titled, .closable, .utilityWindow], backing: .buffered, defer: true)
        panel.isFloatingPanel = false
        panel.hidesOnDeactivate = true
        panel.isReleasedWhenClosed = false
        self.init(window: panel)
        let hosting = NSHostingController(rootView: DocumentInfoView(model: model))
        hosting.sizingOptions = [.preferredContentSize]
        panel.contentViewController = hosting
        panel.title = title
    }

    /// Beside the document window, on the right if it fits there, else on the left, else over
    /// the window's edge, and always on screen. (Always to the right put it off screen next to
    /// a wide window.)
    static func topLeft(for size: NSSize, beside window: NSRect, visible: NSRect, gap: CGFloat = 8) -> NSPoint {
        var x = window.maxX + gap
        if x + size.width > visible.maxX {
            x = window.minX - gap - size.width
            if x < visible.minX { x = visible.maxX - size.width - gap }
        }
        x = min(max(x, visible.minX), visible.maxX - size.width)
        let top = min(max(window.maxY, visible.minY + size.height), visible.maxY)
        return NSPoint(x: x, y: top)
    }
}

/// How word counts read in the badge and Document Info.
enum WordCountText {
    static func readingTime(_ count: WordCount, wordsPerMinute: Int) -> String {
        let minutes = count.readingMinutes(wordsPerMinute: wordsPerMinute)
        return minutes == 0 ? String(localized: "None") : String(localized: "\(minutes) min read")
    }

    static func badge(_ count: WordCount, wordsPerMinute: Int, selection: Bool) -> String {
        var parts = [String(localized: "\(count.words.formatted()) words")]
        if count.words > 0 { parts.append(readingTime(count, wordsPerMinute: wordsPerMinute)) }
        if count.codeLines == 1 { parts.append(String(localized: "+ 1 line of code")) }
        if count.codeLines > 1 { parts.append(String(localized: "+ \(count.codeLines.formatted()) lines of code")) }
        return (selection ? String(localized: "Selection: ") : "") + parts.joined(separator: " · ")
    }
}
