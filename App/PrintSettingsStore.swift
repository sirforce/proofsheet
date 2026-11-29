import AppKit
import MarkdownRenderKit

/// Remembers print settings per document (paper, orientation, scale, margins and options;
/// spec §8 + owner request). Stored in the app's own defaults keyed by file path — the
/// viewer only has read access to documents, so nothing is written into the files.
@MainActor
enum PrintSettingsStore {
    struct Entry: Codable {
        var paperName: String?
        var paperWidth: Double
        var paperHeight: Double
        var landscape: Bool
        var scale: Double
        var options: PrintOptions
    }

    private static let key = "PrintSettingsByDocument"
    private static let limit = 200

    private static func load() -> [String: Entry] {
        guard let data = UserDefaults.standard.data(forKey: key),
              let entries = try? JSONDecoder().decode([String: Entry].self, from: data) else { return [:] }
        return entries
    }

    /// Print info + options for a document: its remembered settings, or the defaults.
    static func settings(for url: URL?, base: NSPrintInfo) -> (NSPrintInfo, PrintOptions) {
        let info = base.copy() as! NSPrintInfo
        guard let url, let entry = load()[url.path(percentEncoded: false)] else {
            let options = PrintOptions.defaults()
            options.apply(to: info)
            return (info, options)
        }
        if let name = entry.paperName { info.paperName = NSPrinter.PaperName(name) }
        info.paperSize = NSSize(width: entry.paperWidth, height: entry.paperHeight)
        info.orientation = entry.landscape ? .landscape : .portrait
        info.scalingFactor = entry.scale
        entry.options.apply(to: info)
        return (info, entry.options)
    }

    static func save(_ info: NSPrintInfo, options: PrintOptions, for url: URL?) {
        guard let url else { return }
        var entries = load()
        entries[url.path(percentEncoded: false)] = Entry(
            paperName: info.paperName?.rawValue, paperWidth: info.paperSize.width, paperHeight: info.paperSize.height,
            landscape: info.orientation == .landscape, scale: info.scalingFactor, options: options)
        if entries.count > limit { entries.removeValue(forKey: entries.keys.sorted().first!) }
        if let data = try? JSONEncoder().encode(entries) { UserDefaults.standard.set(data, forKey: key) }
    }
}
