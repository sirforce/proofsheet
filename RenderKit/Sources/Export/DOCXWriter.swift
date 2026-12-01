import CoreGraphics
import Foundation
import ImageIO

/// Writes WordprocessingML in-house (spec §19.12, owner decision after the AppKit spike): Word
/// heading styles with outline levels (the navigation pane works), real numbering for lists,
/// native tables with header rows, embedded images, monospaced code, links and bookmarks.
/// Deterministic: stored ZIP with fixed timestamps and no dates in the document properties.
public enum DOCXWriter {
    public static func make(blocks: [DOCXBlock], metadata: ExportMetadata) throws -> Data {
        var state = State()
        let body = blocks.map { state.block($0, depth: 0) }.joined()
        let document = """
        <?xml version="1.0" encoding="UTF-8" standalone="yes"?>
        <w:document xmlns:w="\(ns.w)" xmlns:r="\(ns.r)" xmlns:wp="\(ns.wp)" xmlns:a="\(ns.a)" xmlns:pic="\(ns.pic)">
        <w:body>
        \(body)<w:sectPr><w:pgSz w:w="12240" w:h="15840"/><w:pgMar w:top="1440" w:right="1440" w:bottom="1440" w:left="1440" w:header="720" w:footer="720" w:gutter="0"/></w:sectPr>
        </w:body>
        </w:document>
        """
        var relationships = [
            #"<Relationship Id="rIdStyles" Type="http://schemas.openxmlformats.org/officeDocument/2006/relationships/styles" Target="styles.xml"/>"#,
            #"<Relationship Id="rIdNumbering" Type="http://schemas.openxmlformats.org/officeDocument/2006/relationships/numbering" Target="numbering.xml"/>"#,
        ]
        for (index, link) in state.links.enumerated() {
            relationships.append(#"<Relationship Id="rIdLink\#(index + 1)" Type="http://schemas.openxmlformats.org/officeDocument/2006/relationships/hyperlink" Target="\#(escape(link))" TargetMode="External"/>"#)
        }
        var entries = [ZipWriter.Entry]()
        for (index, image) in state.images.enumerated() {
            relationships.append(#"<Relationship Id="rIdImage\#(index + 1)" Type="http://schemas.openxmlformats.org/officeDocument/2006/relationships/image" Target="media/image\#(index + 1).\#(fileExtension(image.mime))"/>"#)
            entries.append(.init(path: "word/media/image\(index + 1).\(fileExtension(image.mime))", data: image.data))
        }
        let parts: [ZipWriter.Entry] = [
            .init(path: "[Content_Types].xml", data: Data(contentTypes.utf8)),
            .init(path: "_rels/.rels", data: Data(packageRelationships.utf8)),
            .init(path: "docProps/core.xml", data: Data(coreProperties(metadata).utf8)),
            .init(path: "docProps/app.xml", data: Data(appProperties.utf8)),
            .init(path: "word/document.xml", data: Data(document.utf8)),
            .init(path: "word/styles.xml", data: Data(styles.utf8)),
            .init(path: "word/numbering.xml", data: Data(numbering(lists: state.lists).utf8)),
            .init(path: "word/_rels/document.xml.rels", data: Data(("""
            <?xml version="1.0" encoding="UTF-8" standalone="yes"?>
            <Relationships xmlns="http://schemas.openxmlformats.org/package/2006/relationships">
            \(relationships.joined(separator: "\n"))
            </Relationships>
            """).utf8)),
        ]
        return try ZipWriter.archive(parts + entries)
    }

    // MARK: Body

    struct State {
        var links: [String] = []
        var images: [DOCXImage] = []
        /// Each list instance: ordered and its start number.
        var lists: [(ordered: Bool, start: Int)] = []
        var drawingID = 0
        var bookmarkID = 0

        mutating func block(_ item: DOCXBlock, depth: Int, listContext: (numID: Int, level: Int)? = nil, first: Bool = true, style: String? = nil) -> String {
            switch item {
            case .heading(let level, let bookmark, let runs):
                var content = self.runs(runs)
                if let name = bookmark.map(DOCXWriter.bookmarkName), !name.isEmpty {
                    bookmarkID += 1
                    content = #"<w:bookmarkStart w:id="\#(bookmarkID)" w:name="\#(name)"/>"# + content + #"<w:bookmarkEnd w:id="\#(bookmarkID)"/>"#
                }
                return paragraph(content, style: "Heading\(level)")
            case .paragraph(let runs):
                return paragraph(self.runs(runs), style: style, list: first ? listContext : nil, indentLevel: listContext?.level)
            case .code(let text):
                let lines = text.hasSuffix("\n") ? String(text.dropLast()) : text
                let runs = lines.split(separator: "\n", omittingEmptySubsequences: false).enumerated().map { index, line in
                    (index > 0 ? "<w:r><w:br/></w:r>" : "") + DOCXWriter.textRun(String(line), properties: "")
                }.joined()
                return paragraph(runs, style: "Code", indentLevel: listContext?.level)
            case .list(let ordered, let start, let items):
                lists.append((ordered, start))
                let numID = lists.count
                let level = min(depth, 8)
                return items.map { item in
                    item.enumerated().map { index, inner in
                        if case .list = inner { return block(inner, depth: depth + 1) }
                        return block(inner, depth: depth, listContext: (numID, level), first: index == 0)
                    }.joined()
                }.joined()
            case .quote(let blocks):
                return blocks.map { block($0, depth: depth, style: "Quote") }.joined()
            case .alert(let kind, let title, let blocks):
                let heading = paragraph(DOCXWriter.textRun(title.isEmpty ? kind.capitalized : title, properties: "<w:b/>"), style: "Alert")
                return heading + blocks.map { block($0, depth: depth, style: "Alert") }.joined()
            case .table(let rows):
                return table(rows)
            case .image(let image):
                return paragraph(drawing(image), style: style)
            case .rule:
                return #"<w:p><w:pPr><w:pStyle w:val="Rule"/></w:pPr></w:p>"#
            }
        }

        func paragraph(_ content: String, style: String?, list: (numID: Int, level: Int)? = nil, indentLevel: Int? = nil) -> String {
            var properties = ""
            if let style { properties += #"<w:pStyle w:val="\#(style)"/>"# }
            if let list {
                properties += #"<w:numPr><w:ilvl w:val="\#(list.level)"/><w:numId w:val="\#(list.numID)"/></w:numPr>"#
            } else if let indentLevel {
                properties += #"<w:ind w:left="\#(720 * (indentLevel + 1))"/>"#
            }
            return "<w:p>" + (properties.isEmpty ? "" : "<w:pPr>\(properties)</w:pPr>") + content + "</w:p>"
        }

        mutating func runs(_ runs: [DOCXRun]) -> String {
            var out = ""
            var index = 0
            while index < runs.count {
                let run = runs[index]
                if let link = run.link {
                    // Consecutive runs with the same link form one hyperlink.
                    var group: [DOCXRun] = []
                    while index < runs.count, runs[index].link == link { group.append(runs[index]); index += 1 }
                    let inner = group.map { single($0, linked: true) }.joined()
                    if link.hasPrefix("#") {
                        out += #"<w:hyperlink w:anchor="\#(DOCXWriter.bookmarkName(String(link.dropFirst())))">\#(inner)</w:hyperlink>"#
                    } else if link.range(of: #"^(https?:|mailto:)"#, options: [.regularExpression, .caseInsensitive]) != nil {
                        links.append(link)
                        out += #"<w:hyperlink r:id="rIdLink\#(links.count)">\#(inner)</w:hyperlink>"#
                    } else {
                        out += group.map { single($0, linked: false) }.joined()
                    }
                    continue
                }
                out += single(run, linked: false)
                index += 1
            }
            return out
        }

        mutating func single(_ run: DOCXRun, linked: Bool) -> String {
            if let image = run.image { return drawing(image) }
            if run.lineBreak { return "<w:r><w:br/></w:r>" }
            var properties = ""
            if linked { properties += #"<w:rStyle w:val="Hyperlink"/>"# } else if run.code { properties += #"<w:rStyle w:val="CodeChar"/>"# }
            if run.code && linked { properties += #"<w:rFonts w:ascii="Menlo" w:hAnsi="Menlo" w:cs="Menlo"/>"# }
            if run.bold { properties += "<w:b/>" }
            if run.italic { properties += "<w:i/>" }
            if run.strike { properties += "<w:strike/>" }
            if run.superscript { properties += #"<w:vertAlign w:val="superscript"/>"# }
            if run.`subscript` { properties += #"<w:vertAlign w:val="subscript"/>"# }
            return DOCXWriter.textRun(run.text, properties: properties)
        }

        mutating func table(_ rows: [DOCXRow]) -> String {
            let columns = rows.map(\.cells.count).max() ?? 0
            guard columns > 0 else { return "" }
            let width = 9360 / columns // 6.5 in, split evenly
            var xml = #"<w:tbl><w:tblPr><w:tblStyle w:val="Table"/><w:tblW w:w="5000" w:type="pct"/>\#(DOCXWriter.tableBorders)<w:tblLook w:val="04A0" w:firstRow="1" w:lastRow="0" w:firstColumn="0" w:lastColumn="0" w:noHBand="0" w:noVBand="1"/></w:tblPr><w:tblGrid>"#
            xml += String(repeating: #"<w:gridCol w:w="\#(width)"/>"#, count: columns) + "</w:tblGrid>"
            for row in rows {
                xml += "<w:tr>" + (row.header ? "<w:trPr><w:tblHeader/></w:trPr>" : "")
                for column in 0..<columns {
                    let cell: (runs: [DOCXRun], align: String?) = column < row.cells.count ? row.cells[column] : ([], nil)
                    var runs = cell.runs
                    if row.header { runs = runs.map { var run = $0; run.bold = true; return run } }
                    var properties = ""
                    if let align = cell.align, ["left", "center", "right"].contains(align) {
                        properties = #"<w:jc w:val="\#(align == "left" ? "left" : align == "right" ? "right" : "center")"/>"#
                    }
                    xml += #"<w:tc><w:tcPr><w:tcW w:w="\#(width)" w:type="dxa"/></w:tcPr><w:p><w:pPr><w:pStyle w:val="TableText"/>\#(properties)</w:pPr>\#(self.runs(runs))</w:p></w:tc>"#
                }
                xml += "</w:tr>"
            }
            return xml + "</w:tbl><w:p/>"
        }

        mutating func drawing(_ image: DOCXImage) -> String {
            images.append(image)
            drawingID += 1
            // Points → EMU (12700 per pt), at most 6.5 inches wide.
            var width = image.width, height = image.height
            if width > 468 { height = height * 468 / width; width = 468 }
            let cx = Int((width * 12700).rounded()), cy = Int((height * 12700).rounded())
            let alt = DOCXWriter.escape(image.alt)
            let name = "image\(images.count)"
            return """
            <w:r><w:drawing><wp:inline distT="0" distB="0" distL="0" distR="0"><wp:extent cx="\(cx)" cy="\(cy)"/><wp:docPr id="\(drawingID)" name="\(name)" descr="\(alt)"/><a:graphic><a:graphicData uri="http://schemas.openxmlformats.org/drawingml/2006/picture"><pic:pic><pic:nvPicPr><pic:cNvPr id="\(drawingID)" name="\(name)" descr="\(alt)"/><pic:cNvPicPr/></pic:nvPicPr><pic:blipFill><a:blip r:embed="rIdImage\(images.count)"/><a:stretch><a:fillRect/></a:stretch></pic:blipFill><pic:spPr><a:xfrm><a:off x="0" y="0"/><a:ext cx="\(cx)" cy="\(cy)"/></a:xfrm><a:prstGeom prst="rect"><a:avLst/></a:prstGeom></pic:spPr></pic:pic></a:graphicData></a:graphic></wp:inline></w:drawing></w:r>
            """
        }
    }

    /// On each table as well as in its style: some readers (Quick Look) skip table styles.
    static let tableBorders = #"<w:tblBorders><w:top w:val="single" w:sz="4" w:color="D1D9E0"/><w:left w:val="single" w:sz="4" w:color="D1D9E0"/><w:bottom w:val="single" w:sz="4" w:color="D1D9E0"/><w:right w:val="single" w:sz="4" w:color="D1D9E0"/><w:insideH w:val="single" w:sz="4" w:color="D1D9E0"/><w:insideV w:val="single" w:sz="4" w:color="D1D9E0"/></w:tblBorders>"#

    static func textRun(_ text: String, properties: String) -> String {
        // Tabs become <w:tab/>; text keeps its spaces.
        let pieces = text.split(separator: "\t", omittingEmptySubsequences: false)
        let content = pieces.enumerated().map { index, piece in
            (index > 0 ? "<w:tab/>" : "") + (piece.isEmpty ? "" : #"<w:t xml:space="preserve">\#(escape(String(piece)))</w:t>"#)
        }.joined()
        return "<w:r>" + (properties.isEmpty ? "" : "<w:rPr>\(properties)</w:rPr>") + content + "</w:r>"
    }

    /// Word bookmark names: letters, digits and underscores, starting with a letter, ≤ 40 characters.
    static func bookmarkName(_ id: String) -> String {
        let cleaned = id.replacingOccurrences(of: "user-content-", with: "").map { $0.isLetter || $0.isNumber ? String($0) : "_" }.joined()
        return String(("h_" + cleaned).prefix(40))
    }

    static func escape(_ text: String) -> String {
        var out = ""
        for scalar in text.unicodeScalars {
            switch scalar {
            case "&": out += "&amp;"
            case "<": out += "&lt;"
            case ">": out += "&gt;"
            case "\"": out += "&quot;"
            // XML 1.0 forbids most control characters.
            case "\t", "\n", "\r": out.unicodeScalars.append(scalar)
            default: if scalar.value >= 0x20 && scalar.value != 0xFFFE && scalar.value != 0xFFFF { out.unicodeScalars.append(scalar) }
            }
        }
        return out
    }

    static func fileExtension(_ mime: String) -> String {
        switch mime { case "image/jpeg": "jpeg"; case "image/gif": "gif"; default: "png" }
    }

    static func pixelSize(of data: Data) -> (width: Double, height: Double)? {
        guard let source = CGImageSourceCreateWithData(data as CFData, nil),
              let properties = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any],
              let width = properties[kCGImagePropertyPixelWidth] as? Double, let height = properties[kCGImagePropertyPixelHeight] as? Double else { return nil }
        return (width, height)
    }

    // MARK: Package parts

    enum ns {
        static let w = "http://schemas.openxmlformats.org/wordprocessingml/2006/main"
        static let r = "http://schemas.openxmlformats.org/officeDocument/2006/relationships"
        static let wp = "http://schemas.openxmlformats.org/drawingml/2006/wordprocessingDrawing"
        static let a = "http://schemas.openxmlformats.org/drawingml/2006/main"
        static let pic = "http://schemas.openxmlformats.org/drawingml/2006/picture"
    }

    static let contentTypes = """
    <?xml version="1.0" encoding="UTF-8" standalone="yes"?>
    <Types xmlns="http://schemas.openxmlformats.org/package/2006/content-types">
    <Default Extension="rels" ContentType="application/vnd.openxmlformats-package.relationships+xml"/>
    <Default Extension="xml" ContentType="application/xml"/>
    <Default Extension="png" ContentType="image/png"/>
    <Default Extension="jpeg" ContentType="image/jpeg"/>
    <Default Extension="gif" ContentType="image/gif"/>
    <Override PartName="/word/document.xml" ContentType="application/vnd.openxmlformats-officedocument.wordprocessingml.document.main+xml"/>
    <Override PartName="/word/styles.xml" ContentType="application/vnd.openxmlformats-officedocument.wordprocessingml.styles+xml"/>
    <Override PartName="/word/numbering.xml" ContentType="application/vnd.openxmlformats-officedocument.wordprocessingml.numbering+xml"/>
    <Override PartName="/docProps/core.xml" ContentType="application/vnd.openxmlformats-package.core-properties+xml"/>
    <Override PartName="/docProps/app.xml" ContentType="application/vnd.openxmlformats-officedocument.extended-properties+xml"/>
    </Types>
    """

    static let packageRelationships = """
    <?xml version="1.0" encoding="UTF-8" standalone="yes"?>
    <Relationships xmlns="http://schemas.openxmlformats.org/package/2006/relationships">
    <Relationship Id="rId1" Type="http://schemas.openxmlformats.org/officeDocument/2006/relationships/officeDocument" Target="word/document.xml"/>
    <Relationship Id="rId2" Type="http://schemas.openxmlformats.org/package/2006/relationships/metadata/core-properties" Target="docProps/core.xml"/>
    <Relationship Id="rId3" Type="http://schemas.openxmlformats.org/officeDocument/2006/relationships/extended-properties" Target="docProps/app.xml"/>
    </Relationships>
    """

    static func coreProperties(_ metadata: ExportMetadata) -> String {
        """
        <?xml version="1.0" encoding="UTF-8" standalone="yes"?>
        <cp:coreProperties xmlns:cp="http://schemas.openxmlformats.org/package/2006/metadata/core-properties" xmlns:dc="http://purl.org/dc/elements/1.1/" xmlns:dcterms="http://purl.org/dc/terms/" xmlns:xsi="http://www.w3.org/2001/XMLSchema-instance">
        <dc:title>\(escape(metadata.title))</dc:title>
        \(metadata.author.map { "<dc:creator>\(escape($0))</dc:creator>" } ?? "")
        <dc:language>\(escape(metadata.language))</dc:language>
        </cp:coreProperties>
        """
    }

    static let appProperties = """
    <?xml version="1.0" encoding="UTF-8" standalone="yes"?>
    <Properties xmlns="http://schemas.openxmlformats.org/officeDocument/2006/extended-properties"><Application>Proofsheet</Application></Properties>
    """

    static func numbering(lists: [(ordered: Bool, start: Int)]) -> String {
        func levels(ordered: Bool) -> String {
            (0..<9).map { level in
                let indent = 720 * (level + 1)
                let format = ordered ? ["decimal", "lowerLetter", "lowerRoman"][level % 3] : "bullet"
                let text = ordered ? "%\(level + 1)." : ["•", "◦", "▪"][level % 3]
                return #"<w:lvl w:ilvl="\#(level)"><w:start w:val="1"/><w:numFmt w:val="\#(format)"/><w:lvlText w:val="\#(text)"/><w:lvlJc w:val="left"/><w:pPr><w:ind w:left="\#(indent)" w:hanging="360"/></w:pPr></w:lvl>"#
            }.joined()
        }
        var xml = #"<?xml version="1.0" encoding="UTF-8" standalone="yes"?><w:numbering xmlns:w="\#(ns.w)">"#
        xml += #"<w:abstractNum w:abstractNumId="0"><w:multiLevelType w:val="hybridMultilevel"/>\#(levels(ordered: false))</w:abstractNum>"#
        xml += #"<w:abstractNum w:abstractNumId="1"><w:multiLevelType w:val="hybridMultilevel"/>\#(levels(ordered: true))</w:abstractNum>"#
        for (index, list) in lists.enumerated() {
            xml += #"<w:num w:numId="\#(index + 1)"><w:abstractNumId w:val="\#(list.ordered ? 1 : 0)"/>"#
            if list.ordered { xml += #"<w:lvlOverride w:ilvl="0"><w:startOverride w:val="\#(max(0, list.start))"/></w:lvlOverride>"# }
            xml += "</w:num>"
        }
        return xml + "</w:numbering>"
    }

    static let styles: String = {
        let font = #"<w:rFonts w:ascii="Helvetica Neue" w:hAnsi="Helvetica Neue" w:eastAsia="Helvetica Neue" w:cs="Helvetica Neue"/>"#
        let mono = #"<w:rFonts w:ascii="Menlo" w:hAnsi="Menlo" w:eastAsia="Menlo" w:cs="Menlo"/>"#
        let sizes = [32, 26, 22, 20, 18, 18] // half-points: 16, 13, 11, 10, 9, 9 pt (GitHub's scale at 11 pt body)
        let headings = (1...6).map { level in
            let border = level <= 2 ? #"<w:pBdr><w:bottom w:val="single" w:sz="4" w:space="4" w:color="D1D9E0"/></w:pBdr>"# : ""
            return """
            <w:style w:type="paragraph" w:styleId="Heading\(level)"><w:name w:val="heading \(level)"/><w:basedOn w:val="Normal"/><w:next w:val="Normal"/><w:uiPriority w:val="9"/><w:qFormat/><w:pPr><w:keepNext/><w:keepLines/>\(border)<w:spacing w:before="360" w:after="120"/><w:outlineLvl w:val="\(level - 1)"/></w:pPr><w:rPr><w:b/><w:sz w:val="\(sizes[level - 1])"/><w:szCs w:val="\(sizes[level - 1])"/>\(level == 6 ? #"<w:color w:val="59636E"/>"# : "")</w:rPr></w:style>
            """
        }.joined()
        return """
        <?xml version="1.0" encoding="UTF-8" standalone="yes"?>
        <w:styles xmlns:w="\(ns.w)">
        <w:docDefaults><w:rPrDefault><w:rPr>\(font)<w:sz w:val="22"/><w:szCs w:val="22"/><w:color w:val="1F2328"/></w:rPr></w:rPrDefault><w:pPrDefault><w:pPr><w:spacing w:after="160" w:line="276" w:lineRule="auto"/></w:pPr></w:pPrDefault></w:docDefaults>
        <w:style w:type="paragraph" w:default="1" w:styleId="Normal"><w:name w:val="Normal"/><w:qFormat/><w:rPr>\(font)</w:rPr></w:style>
        \(headings)
        <w:style w:type="paragraph" w:styleId="Code"><w:name w:val="Code"/><w:basedOn w:val="Normal"/><w:qFormat/><w:pPr><w:shd w:val="clear" w:color="auto" w:fill="F6F8FA"/><w:spacing w:after="160" w:line="240" w:lineRule="auto"/><w:ind w:left="144" w:right="144"/></w:pPr><w:rPr>\(mono)<w:sz w:val="19"/><w:szCs w:val="19"/></w:rPr></w:style>
        <w:style w:type="character" w:styleId="CodeChar"><w:name w:val="Inline Code"/><w:rPr>\(mono)<w:sz w:val="19"/><w:shd w:val="clear" w:color="auto" w:fill="EFF1F3"/></w:rPr></w:style>
        <w:style w:type="paragraph" w:styleId="Quote"><w:name w:val="Quote"/><w:basedOn w:val="Normal"/><w:qFormat/><w:pPr><w:pBdr><w:left w:val="single" w:sz="18" w:space="8" w:color="D1D9E0"/></w:pBdr><w:ind w:left="360"/></w:pPr><w:rPr><w:color w:val="59636E"/></w:rPr></w:style>
        <w:style w:type="paragraph" w:styleId="Alert"><w:name w:val="Alert"/><w:basedOn w:val="Normal"/><w:pPr><w:pBdr><w:left w:val="single" w:sz="18" w:space="8" w:color="0969DA"/></w:pBdr><w:ind w:left="360"/></w:pPr></w:style>
        <w:style w:type="paragraph" w:styleId="TableText"><w:name w:val="Table Text"/><w:basedOn w:val="Normal"/><w:pPr><w:spacing w:before="40" w:after="40"/></w:pPr></w:style>
        <w:style w:type="paragraph" w:styleId="Rule"><w:name w:val="Horizontal Rule"/><w:basedOn w:val="Normal"/><w:pPr><w:pBdr><w:bottom w:val="single" w:sz="12" w:space="1" w:color="D1D9E0"/></w:pBdr></w:pPr></w:style>
        <w:style w:type="character" w:styleId="Hyperlink"><w:name w:val="Hyperlink"/><w:rPr><w:color w:val="0969DA"/><w:u w:val="single"/></w:rPr></w:style>
        <w:style w:type="table" w:styleId="Table"><w:name w:val="Proofsheet Table"/><w:tblPr><w:tblBorders><w:top w:val="single" w:sz="4" w:color="D1D9E0"/><w:left w:val="single" w:sz="4" w:color="D1D9E0"/><w:bottom w:val="single" w:sz="4" w:color="D1D9E0"/><w:right w:val="single" w:sz="4" w:color="D1D9E0"/><w:insideH w:val="single" w:sz="4" w:color="D1D9E0"/><w:insideV w:val="single" w:sz="4" w:color="D1D9E0"/></w:tblBorders><w:tblCellMar><w:left w:w="100" w:type="dxa"/><w:right w:w="100" w:type="dxa"/></w:tblCellMar></w:tblPr></w:style>
        </w:styles>
        """
    }()
}
