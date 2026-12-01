import Foundation

/// The document as Word sees it (spec §19.12): blocks and styled runs, read from the rendered page.
public indirect enum DOCXBlock: Sendable, Equatable {
    case heading(level: Int, bookmark: String?, runs: [DOCXRun])
    case paragraph([DOCXRun])
    case code(String)
    case list(ordered: Bool, start: Int, items: [[DOCXBlock]])
    case quote([DOCXBlock])
    case alert(kind: String, title: String, blocks: [DOCXBlock])
    case table(rows: [DOCXRow])
    case image(DOCXImage)
    case rule
}

public struct DOCXRow: Sendable, Equatable {
    public var header: Bool
    public var cells: [(runs: [DOCXRun], align: String?)]
    public static func == (a: DOCXRow, b: DOCXRow) -> Bool {
        a.header == b.header && a.cells.count == b.cells.count && zip(a.cells, b.cells).allSatisfy { $0.runs == $1.runs && $0.align == $1.align }
    }
}

public struct DOCXImage: Sendable, Equatable {
    /// PNG/JPEG/GIF bytes and their type.
    public var data: Data
    public var mime: String
    /// Layout size in points (CSS pixels).
    public var width: Double
    public var height: Double
    public var alt: String
}

public struct DOCXRun: Sendable, Equatable {
    public var text: String = ""
    public var bold = false
    public var italic = false
    public var strike = false
    public var code = false
    public var superscript = false
    public var `subscript` = false
    public var link: String?
    public var lineBreak = false
    public var image: DOCXImage?
}

enum DOCXModelReader {
    /// Builds the model from the page script's JSON; images by snapshot id or data: URI.
    static func blocks(_ json: [[String: Any]], snapshots: [String: DOCXImage]) -> [DOCXBlock] {
        json.compactMap { block(from: $0, snapshots: snapshots) }
    }

    static func block(from item: [String: Any], snapshots: [String: DOCXImage]) -> DOCXBlock? {
        switch item["t"] as? String {
        case "h":
            return .heading(level: min(6, max(1, (item["level"] as? NSNumber)?.intValue ?? 1)), bookmark: item["id"] as? String,
                             runs: runs(item["runs"], snapshots: snapshots))
        case "p":
            let r = runs(item["runs"], snapshots: snapshots)
            return r.isEmpty ? nil : .paragraph(r)
        case "code": return .code(item["text"] as? String ?? "")
        case "list":
            let items = (item["items"] as? [[[String: Any]]] ?? []).map { blocks($0, snapshots: snapshots) }
            return .list(ordered: item["ordered"] as? Bool ?? false, start: (item["start"] as? NSNumber)?.intValue ?? 1, items: items)
        case "quote": return .quote(blocks(item["blocks"] as? [[String: Any]] ?? [], snapshots: snapshots))
        case "alert":
            return .alert(kind: item["kind"] as? String ?? "note", title: item["title"] as? String ?? "",
                          blocks: blocks(item["blocks"] as? [[String: Any]] ?? [], snapshots: snapshots))
        case "table":
            let rows = (item["rows"] as? [[String: Any]] ?? []).map { row in
                DOCXRow(header: row["header"] as? Bool ?? false,
                        cells: (row["cells"] as? [[String: Any]] ?? []).map { (runs($0["runs"], snapshots: snapshots), $0["align"] as? String) })
            }
            return rows.isEmpty ? nil : .table(rows: rows)
        case "img": return image(item, snapshots: snapshots).map(DOCXBlock.image)
        case "hr": return .rule
        default: return nil
        }
    }

    static func runs(_ value: Any?, snapshots: [String: DOCXImage]) -> [DOCXRun] {
        (value as? [[String: Any]] ?? []).compactMap { item in
            var run = DOCXRun()
            if let img = item["img"] as? [String: Any] {
                guard let image = image(img, snapshots: snapshots) else {
                    run.text = img["alt"] as? String ?? ""
                    return run.text.isEmpty ? nil : run
                }
                run.image = image
                return run
            }
            run.text = item["text"] as? String ?? ""
            run.bold = item["b"] as? Bool ?? false
            run.italic = item["i"] as? Bool ?? false
            run.strike = item["s"] as? Bool ?? false
            run.code = item["code"] as? Bool ?? false
            run.superscript = item["sup"] as? Bool ?? false
            run.`subscript` = item["sub"] as? Bool ?? false
            run.link = item["href"] as? String
            run.lineBreak = item["br"] as? Bool ?? false
            return run.text.isEmpty && !run.lineBreak ? nil : run
        }
    }

    static func image(_ item: [String: Any], snapshots: [String: DOCXImage]) -> DOCXImage? {
        let alt = item["alt"] as? String ?? ""
        if let ref = item["ref"] as? String, var snapshot = snapshots[ref] {
            snapshot.alt = alt.isEmpty ? snapshot.alt : alt
            return snapshot
        }
        guard let src = item["src"] as? String, src.hasPrefix("data:"), let comma = src.firstIndex(of: ",") else { return nil }
        let header = src[src.index(src.startIndex, offsetBy: 5)..<comma]
        let mime = header.split(separator: ";").first.map(String.init) ?? ""
        guard ["image/png", "image/jpeg", "image/gif"].contains(mime), header.hasSuffix(";base64"),
              let data = Data(base64Encoded: String(src[src.index(after: comma)...])) else { return nil }
        var width = (item["w"] as? NSNumber)?.doubleValue ?? 0
        var height = (item["h"] as? NSNumber)?.doubleValue ?? 0
        if width <= 0 || height <= 0, let size = DOCXWriter.pixelSize(of: data) { (width, height) = (size.width, size.height) }
        guard width > 0, height > 0 else { return nil }
        return DOCXImage(data: data, mime: mime, width: width, height: height, alt: alt)
    }
}
