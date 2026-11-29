import Foundation

/// Byte → text decoding for Markdown files (spec §3 step 1, §11 binary detection).
public enum TextDecoding {
    public enum Detected: Sendable, Equatable {
        case utf8(bom: Bool)
        case utf16LittleEndian(bom: Bool)
        case utf16BigEndian(bom: Bool)
        case utf32LittleEndian
        case utf32BigEndian
        case windowsLatin1
    }

    /// Returns the decoded text, or nil when the data looks binary.
    public static func decode(_ data: Data) -> String? {
        detect(data)?.text
    }

    public static func detect(_ data: Data) -> (encoding: Detected, text: String)? {
        let bytes = [UInt8](data)
        if bytes.starts(with: [0xFF, 0xFE, 0x00, 0x00]) {
            return String(data: data.dropFirst(4), encoding: .utf32LittleEndian).map { (.utf32LittleEndian, $0) }
        }
        if bytes.starts(with: [0x00, 0x00, 0xFE, 0xFF]) {
            return String(data: data.dropFirst(4), encoding: .utf32BigEndian).map { (.utf32BigEndian, $0) }
        }
        if bytes.starts(with: [0xEF, 0xBB, 0xBF]) {
            return String(data: data.dropFirst(3), encoding: .utf8).map { (.utf8(bom: true), $0) }
        }
        if bytes.starts(with: [0xFF, 0xFE]) {
            return String(data: data.dropFirst(2), encoding: .utf16LittleEndian).map { (.utf16LittleEndian(bom: true), $0) }
        }
        if bytes.starts(with: [0xFE, 0xFF]) {
            return String(data: data.dropFirst(2), encoding: .utf16BigEndian).map { (.utf16BigEndian(bom: true), $0) }
        }

        // BOM-less UTF-16: ASCII text has a zero in every other byte.
        let sample = bytes.prefix(4096)
        if sample.count >= 4 {
            let evenZeros = stride(from: 0, to: sample.count, by: 2).filter { sample[sample.startIndex + $0] == 0 }.count
            let oddZeros = stride(from: 1, to: sample.count, by: 2).filter { sample[sample.startIndex + $0] == 0 }.count
            let half = sample.count / 2
            if oddZeros > half * 3 / 4, evenZeros == 0, let text = String(data: data, encoding: .utf16LittleEndian) {
                return (.utf16LittleEndian(bom: false), text)
            }
            if evenZeros > half * 3 / 4, oddZeros == 0, let text = String(data: data, encoding: .utf16BigEndian) {
                return (.utf16BigEndian(bom: false), text)
            }
        }

        // NUL bytes in an otherwise 8-bit file: binary misnamed .md.
        if sample.contains(0) { return nil }

        if let text = String(data: data, encoding: .utf8) {
            return (.utf8(bom: false), text)
        }
        // Not valid UTF-8: treat as Windows-1252 (a superset of Latin-1 for printable text),
        // unless it is dominated by control bytes.
        let controls = sample.filter { $0 < 0x09 || (0x0E..<0x20).contains($0) }.count
        if controls > sample.count / 10 { return nil }
        return String(data: data, encoding: .windowsCP1252).map { (.windowsLatin1, $0) }
    }
}
