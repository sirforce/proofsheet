import Foundation

/// Pasting and dropping images into the editor (spec §19.3): where they go, what they're
/// called, and the Markdown that points at them. The file system part never overwrites.
public enum ImageInsertion {
    public static let imageExtensions: Set<String> = ["png", "jpg", "jpeg", "gif", "svg", "webp", "heic", "heif", "tif", "tiff", "bmp", "avif"]

    public static func isImage(_ url: URL) -> Bool { imageExtensions.contains(url.pathExtension.lowercased()) }

    /// The folder (relative to the document's folder) new images go in: the one most of this
    /// document's local images already use, else `fallback` (Settings, default "images").
    public static func imageFolder(for source: String, fallback: String) -> String {
        var counts: [String: Int] = [:]
        for link in LinkExtractor.extract(source).links where link.kind == .image || link.kind == .htmlImage {
            let destination = link.destination
            let lower = destination.lowercased()
            guard !lower.hasPrefix("http://"), !lower.hasPrefix("https://"), !lower.hasPrefix("//"), !lower.hasPrefix("data:"),
                  !destination.hasPrefix("/") else { continue }
            let path = (destination.removingPercentEncoding ?? destination).split(separator: "#").first.map(String.init) ?? destination
            let folder = (path as NSString).deletingLastPathComponent
            guard !folder.isEmpty, !folder.hasPrefix("..") else { continue }
            counts[folder.hasPrefix("./") ? String(folder.dropFirst(2)) : folder, default: 0] += 1
        }
        let best = counts.max { a, b in a.value != b.value ? a.value < b.value : a.key > b.key }
        let cleaned = fallback.trimmingCharacters(in: CharacterSet(charactersIn: "/ "))
        return best?.key ?? (cleaned.isEmpty ? "images" : cleaned)
    }

    /// A file name safe everywhere: spaces become "-", anything outside [A-Za-z0-9._-] is
    /// removed. Never empty.
    public static func sanitize(_ name: String) -> String {
        func clean(_ part: String) -> String {
            var result = ""
            for scalar in part.replacingOccurrences(of: " ", with: "-").unicodeScalars
            where scalar.isASCII && (CharacterSet.alphanumerics.contains(scalar) || "._-".unicodeScalars.contains(scalar)) {
                result.unicodeScalars.append(scalar)
            }
            return result
        }
        let ns = name as NSString
        let ext = clean(ns.pathExtension)
        var base = clean(ns.deletingPathExtension)
        while base.hasPrefix(".") { base.removeFirst() } // no hidden files
        if base.isEmpty { base = "image" }
        return ext.isEmpty ? base : base + "." + ext
    }

    /// The name of a pasted bitmap: image-YYYYMMDD-HHMMSS.ext (the user's clock at paste time).
    public static func pastedName(at date: Date, extension ext: String, timeZone: TimeZone = .current) -> String {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = timeZone
        let c = calendar.dateComponents([.year, .month, .day, .hour, .minute, .second], from: date)
        return String(format: "image-%04d%02d%02d-%02d%02d%02d.%@", c.year ?? 0, c.month ?? 0, c.day ?? 0, c.hour ?? 0, c.minute ?? 0, c.second ?? 0, ext)
    }

    /// Alt text from a file name: no extension, dashes and underscores as spaces.
    public static func altText(fromFileName name: String) -> String {
        (name as NSString).deletingPathExtension
            .replacingOccurrences(of: "-", with: " ").replacingOccurrences(of: "_", with: " ")
            .trimmingCharacters(in: .whitespaces)
    }

    public enum Placement: Equatable {
        /// Write the bytes here (a new file).
        case write(URL)
        /// A file with exactly these bytes already exists under this name: reuse it.
        case reuse(URL)
    }

    /// Where a file named `name` with `data` goes in `folder`: never over an existing file.
    /// Identical bytes under the same name are reused; otherwise -2, -3, … are added.
    public static func placement(name: String, data: Data, in folder: URL) -> Placement {
        let base = (name as NSString).deletingPathExtension
        let ext = (name as NSString).pathExtension
        var candidate = folder.appending(path: name)
        var counter = 2
        while FileManager.default.fileExists(atPath: candidate.path(percentEncoded: false)) {
            if let existing = try? Data(contentsOf: candidate), existing == data { return .reuse(candidate) }
            candidate = folder.appending(path: base + "-\(counter)" + (ext.isEmpty ? "" : "." + ext))
            counter += 1
        }
        return .write(candidate)
    }

    /// A path from the document's folder to a file, with "/" separators and percent-encoding
    /// where Markdown needs it (spaces as %20, parentheses).
    public static func relativeLink(from documentDirectory: URL, to file: URL) -> String {
        let from = documentDirectory.standardizedFileURL.pathComponents
        let to = file.standardizedFileURL.pathComponents
        var common = 0
        while common < from.count, common < to.count - 1, from[common] == to[common] { common += 1 }
        let parts = Array(repeating: "..", count: from.count - common) + to[common...]
        var allowed = CharacterSet.urlPathAllowed
        allowed.remove(charactersIn: "()")
        return parts.map { $0 == ".." ? $0 : ($0.addingPercentEncoding(withAllowedCharacters: allowed) ?? $0) }.joined(separator: "/")
    }

    /// `![alt](path)` for images, `[name](path)` for other files.
    public static func markdown(for link: String, fileName: String, isImage: Bool) -> String {
        let alt = altText(fromFileName: fileName)
            .replacingOccurrences(of: "[", with: "").replacingOccurrences(of: "]", with: "")
        return isImage ? "![\(alt)](\(link))" : "[\((fileName as NSString).deletingPathExtension)](\(link))"
    }
}
