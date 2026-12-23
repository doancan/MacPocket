import Foundation
import zlib

/// Writes small RAR5 archives with stored (uncompressed) contents, for names and flags no fixture has.
struct RAR5Writer {
    struct Item {
        var name: String
        var contents = Data()
        var isFolder = false
        /// Redirection type (1 symbolic link, 4 hard link, 5 reference to an identical file) and target.
        var redirection: (kind: UInt64, target: String)?
        var isEncrypted = false
        var compression: UInt64 = 0
        /// The size the header claims, when it is not the real one.
        var claimedSize: UInt64?
    }

    static func archive(_ items: [Item]) -> Data {
        var data = Data([0x52, 0x61, 0x72, 0x21, 0x1A, 0x07, 0x01, 0x00])
        data += block(type: 1, fields: number(0))
        for item in items {
            var extra = Data()
            if item.isEncrypted { extra += record(type: 1, Data(repeating: 0, count: 35)) }
            if let redirection = item.redirection {
                extra += record(type: 5, number(redirection.kind) + number(0) + text(redirection.target))
            }
            let hasContents = !item.isFolder && item.redirection == nil
            var fields = number((item.isFolder ? 1 : 0) | (hasContents ? 4 : 0))
            fields += number(item.claimedSize ?? UInt64(item.contents.count))
            fields += number(item.isFolder ? 0o040755 : item.redirection?.kind == 1 ? 0o120755 : 0o100644)
            if hasContents { fields += littleEndian(checksum(item.contents)) }
            fields += number(item.compression) + number(1) + text(item.name)
            data += block(type: 2, fields: fields, extra: extra, contents: item.contents, hasData: true)
        }
        return data + block(type: 5, fields: number(0))
    }

    /// One stored file split over several parts.
    static func parts(name: String, pieces: [Data]) -> [Data] {
        let whole = pieces.reduce(Data(), +)
        return pieces.enumerated().map { index, piece in
            let isLast = index == pieces.count - 1
            var data = Data([0x52, 0x61, 0x72, 0x21, 0x1A, 0x07, 0x01, 0x00])
            data += block(type: 1, fields: index == 0 ? number(1) : number(3) + number(UInt64(index)))
            let fields = number(4) + number(UInt64(whole.count)) + number(0o100644)
                + littleEndian(checksum(isLast ? whole : piece)) + number(0) + number(1) + text(name)
            data += block(type: 2, flags: (index > 0 ? 0x8 : 0) | (isLast ? 0 : 0x10), fields: fields, contents: piece, hasData: true)
            return data + block(type: 5, fields: number(isLast ? 0 : 1))
        }
    }

    private static func block(type: UInt64, flags: UInt64 = 0, fields: Data, extra: Data = Data(), contents: Data = Data(),
                              hasData: Bool = false) -> Data {
        var header = number(type) + number(flags | (extra.isEmpty ? 0 : 1) | (hasData ? 2 : 0))
        if !extra.isEmpty { header += number(UInt64(extra.count)) }
        if hasData { header += number(UInt64(contents.count)) }
        header += fields + extra
        let sized = number(UInt64(header.count)) + header
        return littleEndian(checksum(sized)) + sized + contents
    }

    /// An archive whose only file has these bytes as its extra area, valid or not.
    static func archive(extra: Data) -> Data {
        let fields = number(4) + number(1) + number(0o100644) + littleEndian(checksum(Data("a".utf8))) + number(0) + number(1) + text("a.txt")
        return Data([0x52, 0x61, 0x72, 0x21, 0x1A, 0x07, 0x01, 0x00]) + block(type: 1, fields: number(0))
            + block(type: 2, fields: fields, extra: extra, contents: Data("a".utf8), hasData: true) + block(type: 5, fields: number(0))
    }

    private static func record(type: UInt64, _ body: Data) -> Data {
        let content = number(type) + body
        return number(UInt64(content.count)) + content
    }

    private static func text(_ value: String) -> Data { number(UInt64(value.utf8.count)) + Data(value.utf8) }

    static func number(_ value: UInt64) -> Data {
        var rest = value, bytes = Data()
        repeat {
            bytes.append(UInt8(rest & 0x7F) | (rest > 0x7F ? 0x80 : 0))
            rest >>= 7
        } while rest > 0
        return bytes
    }

    private static func littleEndian(_ value: UInt32) -> Data { withUnsafeBytes(of: value.littleEndian) { Data($0) } }

    private static func checksum(_ data: Data) -> UInt32 {
        data.withUnsafeBytes { UInt32(crc32(0, $0.bindMemory(to: UInt8.self).baseAddress, uInt($0.count))) }
    }
}
