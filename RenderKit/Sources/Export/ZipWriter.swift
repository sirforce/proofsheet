import Foundation

/// A small ZIP writer for EPUB and DOCX (spec §19.12): stored (uncompressed) entries, written in
/// the order given (EPUB needs `mimetype` first), with a fixed timestamp (1980-01-01 00:00), so
/// the same entries always give the same bytes.
public struct ZipWriter: Sendable {
    public struct Entry: Sendable, Equatable {
        public var path: String
        public var data: Data
        public init(path: String, data: Data) {
            self.path = path
            self.data = data
        }
    }

    public enum ZipError: Error, Equatable { case tooLarge, duplicatePath(String) }

    public static func archive(_ entries: [Entry]) throws -> Data {
        var seen = Set<String>()
        var output = Data()
        var central = Data()
        for entry in entries {
            guard seen.insert(entry.path).inserted else { throw ZipError.duplicatePath(entry.path) }
            let name = Data(entry.path.utf8)
            guard entry.data.count < Int(UInt32.max), output.count < Int(UInt32.max), name.count < Int(UInt16.max) else { throw ZipError.tooLarge }
            let crc = CRC32.checksum(entry.data)
            let offset = UInt32(output.count)
            // Local file header
            output.append(le32: 0x0403_4B50)
            output.append(le16: 10)          // version needed: 1.0 (stored)
            output.append(le16: 0x0800)      // UTF-8 names
            output.append(le16: 0)           // stored
            output.append(le16: 0)           // time 00:00
            output.append(le16: 0x0021)      // date 1980-01-01
            output.append(le32: crc)
            output.append(le32: UInt32(entry.data.count))
            output.append(le32: UInt32(entry.data.count))
            output.append(le16: UInt16(name.count))
            output.append(le16: 0)           // no extra field
            output.append(name)
            output.append(entry.data)
            // Central directory record
            central.append(le32: 0x0201_4B50)
            central.append(le16: 0x031E)     // made by: Unix, 3.0
            central.append(le16: 10)
            central.append(le16: 0x0800)
            central.append(le16: 0)
            central.append(le16: 0)
            central.append(le16: 0x0021)
            central.append(le32: crc)
            central.append(le32: UInt32(entry.data.count))
            central.append(le32: UInt32(entry.data.count))
            central.append(le16: UInt16(name.count))
            central.append(le16: 0)          // extra
            central.append(le16: 0)          // comment
            central.append(le16: 0)          // disk
            central.append(le16: 0)          // internal attributes
            central.append(le32: 0o100644 << 16) // external: regular file, rw-r--r--
            central.append(le32: offset)
            central.append(name)
        }
        guard entries.count < Int(UInt16.max) else { throw ZipError.tooLarge }
        let centralOffset = UInt32(output.count)
        output.append(central)
        // End of central directory
        output.append(le32: 0x0605_4B50)
        output.append(le16: 0)
        output.append(le16: 0)
        output.append(le16: UInt16(entries.count))
        output.append(le16: UInt16(entries.count))
        output.append(le32: UInt32(central.count))
        output.append(le32: centralOffset)
        output.append(le16: 0)
        return output
    }
}

enum CRC32 {
    static let table: [UInt32] = (0..<256).map { value in
        var crc = UInt32(value)
        for _ in 0..<8 { crc = crc & 1 != 0 ? 0xEDB8_8320 ^ (crc >> 1) : crc >> 1 }
        return crc
    }

    static func checksum(_ data: Data) -> UInt32 {
        var crc: UInt32 = 0xFFFF_FFFF
        data.withUnsafeBytes { buffer in
            for byte in buffer { crc = table[Int((crc ^ UInt32(byte)) & 0xFF)] ^ (crc >> 8) }
        }
        return crc ^ 0xFFFF_FFFF
    }
}

extension Data {
    mutating func append(le16 value: UInt16) { Swift.withUnsafeBytes(of: value.littleEndian) { append(contentsOf: $0) } }
    mutating func append(le32 value: UInt32) { Swift.withUnsafeBytes(of: value.littleEndian) { append(contentsOf: $0) } }
}
