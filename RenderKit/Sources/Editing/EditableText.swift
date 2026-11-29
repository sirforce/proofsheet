import Foundation

/// A Markdown file's text for editing, with everything needed to write it back byte for byte
/// (spec §18.2). Only files whose bytes survive a decode → encode round trip are editable;
/// anything else opens read-only with a reason (spec §18.1 "fail safe").
public struct EditableText: Sendable, Equatable {
    public enum Encoding: Sendable, Equatable {
        case utf8(bom: Bool)
        /// UTF-16 is editable only with a byte-order mark (spec §18.2).
        case utf16LittleEndian
        case utf16BigEndian

        public var displayName: String {
            switch self {
            case .utf8(let bom): bom ? "UTF-8 with BOM" : "UTF-8"
            case .utf16LittleEndian: "UTF-16 Little Endian (BOM)"
            case .utf16BigEndian: "UTF-16 Big Endian (BOM)"
            }
        }
    }

    public enum ReadOnlyReason: Error, Sendable, Equatable {
        case tooLarge(bytes: Int, limit: Int)
        case unsupportedEncoding(String)
        case invalidBytes
        case binary

        public var explanation: String {
            switch self {
            case .tooLarge(let bytes, let limit):
                let size = ByteCountFormatter.string(fromByteCount: Int64(bytes), countStyle: .file)
                let max = ByteCountFormatter.string(fromByteCount: Int64(limit), countStyle: .file)
                return String(localized: "This file is \(size). Files up to \(max) can be edited.")
            case .unsupportedEncoding(let name):
                return String(localized: "This file uses \(name), which can't be saved without changing it. Only UTF-8 and UTF-16 with a byte-order mark can be edited.")
            case .invalidBytes:
                return String(localized: "This file contains bytes that aren't valid text, so saving could change it.")
            case .binary:
                return String(localized: "This file doesn't contain readable text.")
            }
        }
    }

    public enum LineEnding: String, Sendable, CaseIterable {
        case lf = "\n", crlf = "\r\n", cr = "\r"
        public var displayName: String {
            switch self {
            case .lf: "LF (macOS, Unix)"
            case .crlf: "CRLF (Windows)"
            case .cr: "CR (classic Mac)"
            }
        }
    }

    /// Default editable size limit (spec §18.5).
    public static let sizeLimit = 20 * 1024 * 1024

    public let encoding: Encoding
    public var text: String

    public init(text: String, encoding: Encoding) {
        self.text = text
        self.encoding = encoding
    }

    /// Opens file bytes for editing, or explains why the file must stay read-only.
    public static func open(_ data: Data, sizeLimit: Int = sizeLimit) -> Result<EditableText, ReadOnlyReason> {
        guard data.count <= sizeLimit else { return .failure(.tooLarge(bytes: data.count, limit: sizeLimit)) }
        let candidate: EditableText
        if data.starts(with: [0xEF, 0xBB, 0xBF]) {
            guard let text = String(data: data.dropFirst(3), encoding: .utf8) else { return .failure(.invalidBytes) }
            candidate = EditableText(text: text, encoding: .utf8(bom: true))
        } else if data.starts(with: [0xFF, 0xFE, 0x00, 0x00]) || data.starts(with: [0x00, 0x00, 0xFE, 0xFF]) {
            return .failure(.unsupportedEncoding("UTF-32"))
        } else if data.starts(with: [0xFF, 0xFE]) {
            guard let text = decodeUTF16(data.dropFirst(2), littleEndian: true) else { return .failure(.invalidBytes) }
            candidate = EditableText(text: text, encoding: .utf16LittleEndian)
        } else if data.starts(with: [0xFE, 0xFF]) {
            guard let text = decodeUTF16(data.dropFirst(2), littleEndian: false) else { return .failure(.invalidBytes) }
            candidate = EditableText(text: text, encoding: .utf16BigEndian)
        } else {
            switch TextDecoding.detect(data)?.encoding {
            case nil: return .failure(.binary)
            case .utf16LittleEndian?, .utf16BigEndian?: return .failure(.unsupportedEncoding("UTF-16 without a byte-order mark"))
            case .windowsLatin1?: return .failure(.invalidBytes)
            case .utf32LittleEndian?, .utf32BigEndian?: return .failure(.unsupportedEncoding("UTF-32"))
            case .utf8?:
                guard let text = String(data: data, encoding: .utf8) else { return .failure(.invalidBytes) }
                candidate = EditableText(text: text, encoding: .utf8(bom: false))
            }
        }
        // The guarantee: an unchanged buffer writes back exactly the bytes that were read.
        guard candidate.encoded() == data else { return .failure(.invalidBytes) }
        return .success(candidate)
    }

    /// Strict UTF-16 decoding: lone surrogates or an odd byte count fail instead of being replaced.
    private static func decodeUTF16(_ bytes: Data, littleEndian: Bool) -> String? {
        guard bytes.count.isMultiple(of: 2) else { return nil }
        var units: [UInt16] = []
        units.reserveCapacity(bytes.count / 2)
        var index = bytes.startIndex
        while index < bytes.endIndex {
            let a = UInt16(bytes[index]), b = UInt16(bytes[bytes.index(after: index)])
            units.append(littleEndian ? (b << 8 | a) : (a << 8 | b))
            index = bytes.index(index, offsetBy: 2)
        }
        var scalars = String.UnicodeScalarView()
        var iterator = units.makeIterator()
        var decoder = UTF16()
        while true {
            switch decoder.decode(&iterator) {
            case .scalarValue(let scalar): scalars.append(scalar)
            case .emptyInput: return String(scalars)
            case .error: return nil
            }
        }
    }

    /// The bytes to write: same encoding, same byte-order mark, every code point as stored.
    public func encoded() -> Data {
        switch encoding {
        case .utf8(let bom):
            var data = bom ? Data([0xEF, 0xBB, 0xBF]) : Data()
            data.append(contentsOf: text.utf8)
            return data
        case .utf16LittleEndian, .utf16BigEndian:
            let little = encoding == .utf16LittleEndian
            var data = Data(little ? [0xFF, 0xFE] : [0xFE, 0xFF])
            data.reserveCapacity(2 + text.utf16.count * 2)
            for unit in text.utf16 {
                if little { data.append(UInt8(unit & 0xFF)); data.append(UInt8(unit >> 8)) }
                else { data.append(UInt8(unit >> 8)); data.append(UInt8(unit & 0xFF)) }
            }
            return data
        }
    }

    // MARK: Line endings and document info (spec §18.2, §18.4)

    public struct LineEndingCounts: Sendable, Equatable {
        public var lf = 0, crlf = 0, cr = 0
        public var total: Int { lf + crlf + cr }
        public var isMixed: Bool { [lf, crlf, cr].filter { $0 > 0 }.count > 1 }
    }

    public static func lineEndingCounts(in text: String) -> LineEndingCounts {
        var counts = LineEndingCounts()
        var previousCR = false
        for unit in text.utf16 {
            if previousCR {
                if unit == 0x0A { counts.crlf += 1; previousCR = false; continue }
                counts.cr += 1
                previousCR = false
            }
            if unit == 0x0D { previousCR = true } else if unit == 0x0A { counts.lf += 1 }
        }
        if previousCR { counts.cr += 1 }
        return counts
    }

    /// The ending new lines get: the file's most common one (LF for a file without line breaks).
    public static func dominantLineEnding(in text: String) -> LineEnding {
        let counts = lineEndingCounts(in: text)
        if counts.crlf > counts.lf && counts.crlf >= counts.cr { return .crlf }
        if counts.cr > counts.lf && counts.cr > counts.crlf { return .cr }
        return .lf
    }

    public var lineEndingCounts: LineEndingCounts { Self.lineEndingCounts(in: text) }
    public var dominantLineEnding: LineEnding { Self.dominantLineEnding(in: text) }
    public var endsWithNewline: Bool { text.utf16.last.map { $0 == 0x0A || $0 == 0x0D } ?? false }
    /// Lines as an editor counts them (a final line without a newline counts; an empty file has 1).
    public var lineCount: Int { lineEndingCounts.total + (endsWithNewline || text.isEmpty ? (text.isEmpty ? 1 : 0) : 1) }

    /// Rewrites every line ending (only on the explicit Format ▸ Convert Line Endings… command).
    public static func convertLineEndings(_ text: String, to ending: LineEnding) -> String {
        var result = String.UnicodeScalarView()
        var previousCR = false
        for scalar in text.unicodeScalars {
            if previousCR {
                previousCR = false
                if scalar == "\n" { continue } // CRLF already emitted
            }
            switch scalar {
            case "\r": result.append(contentsOf: ending.rawValue.unicodeScalars); previousCR = true
            case "\n": result.append(contentsOf: ending.rawValue.unicodeScalars)
            default: result.append(scalar)
            }
        }
        return String(result)
    }
}
