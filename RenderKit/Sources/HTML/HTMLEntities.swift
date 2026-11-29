import Foundation

/// HTML character reference decoding (named + numeric), per the HTML spec.
enum HTMLEntities {
    /// Named references from cmark-gfm's table (vendor/entities/entities.json).
    static let named: [String: String] = {
        guard let url = MarkdownRenderKit.resourceBundle.url(forResource: "entities", withExtension: "json", subdirectory: "vendor/entities"),
              let data = try? Data(contentsOf: url),
              let table = try? JSONDecoder().decode([String: String].self, from: data)
        else { return ["amp": "&", "lt": "<", "gt": ">", "quot": "\"", "apos": "'", "nbsp": "\u{A0}"] }
        return table
    }()

    /// Windows-1252 remapping for numeric references 0x80–0x9F (HTML spec).
    private static let c1Replacements: [UInt32: UInt32] = [
        0x80: 0x20AC, 0x82: 0x201A, 0x83: 0x0192, 0x84: 0x201E, 0x85: 0x2026, 0x86: 0x2020,
        0x87: 0x2021, 0x88: 0x02C6, 0x89: 0x2030, 0x8A: 0x0160, 0x8B: 0x2039, 0x8C: 0x0152,
        0x8E: 0x017D, 0x91: 0x2018, 0x92: 0x2019, 0x93: 0x201C, 0x94: 0x201D, 0x95: 0x2022,
        0x96: 0x2013, 0x97: 0x2014, 0x98: 0x02DC, 0x99: 0x2122, 0x9A: 0x0161, 0x9B: 0x203A,
        0x9C: 0x0153, 0x9E: 0x017E, 0x9F: 0x0178,
    ]

    /// Attempts to decode a character reference starting at `index` (which points at `&`).
    /// Returns the decoded string and the index just past the reference, or nil.
    static func decodeReference(in scalars: [Unicode.Scalar], at index: Int) -> (String, Int)? {
        var i = index + 1
        guard i < scalars.count else { return nil }
        if scalars[i] == "#" {
            i += 1
            var hex = false
            if i < scalars.count, scalars[i] == "x" || scalars[i] == "X" { hex = true; i += 1 }
            let start = i
            var value: UInt32 = 0
            while i < scalars.count, scalars[i].isASCII,
                  let digit = UInt32(String(scalars[i]), radix: hex ? 16 : 10) {
                if value <= 0x10FFFF { value = value * (hex ? 16 : 10) + digit }
                i += 1
            }
            guard i > start else { return nil }
            if i < scalars.count, scalars[i] == ";" { i += 1 }
            if let mapped = c1Replacements[value] { value = mapped }
            if value == 0 || value > 0x10FFFF || (0xD800...0xDFFF).contains(value) {
                return ("\u{FFFD}", i)
            }
            return (String(Unicode.Scalar(value).map(Character.init) ?? "\u{FFFD}"), i)
        }
        // Named reference: letters/digits followed by ';'
        let start = i
        while i < scalars.count, i - start <= 32, scalars[i].isASCII,
              scalars[i].properties.isAlphabetic || ("0"..."9").contains(scalars[i]) {
            i += 1
        }
        guard i > start, i < scalars.count, scalars[i] == ";" else { return nil }
        let name = String(String.UnicodeScalarView(scalars[start..<i]))
        guard let value = named[name] else { return nil }
        return (value, i + 1)
    }

    static func decode(_ string: String) -> String {
        guard string.contains("&") else { return string }
        let scalars = Array(string.unicodeScalars)
        var output = String.UnicodeScalarView()
        var i = 0
        while i < scalars.count {
            if scalars[i] == "&", let (decoded, next) = decodeReference(in: scalars, at: i) {
                output.append(contentsOf: decoded.unicodeScalars)
                i = next
            } else {
                output.append(scalars[i])
                i += 1
            }
        }
        return String(output)
    }
}
