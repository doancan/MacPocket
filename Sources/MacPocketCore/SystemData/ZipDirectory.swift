import Darwin
import Foundation

/// One entry of a zip archive as its central directory lists it.
struct ZipDirectoryEntry: Equatable, Sendable {
    enum Kind: Equatable, Sendable { case file, directory, symlink, other }
    /// The stored path without a trailing slash.
    let path: String
    let kind: Kind
    /// Uncompressed size; for a symlink, the length of its target.
    let size: Int64
}

/// Reads the central directory of a zip file: what an archive holds, by path, kind and size. Read from the bytes
/// directly because `unzip -Z` prints names outside Latin-1 (such as "ğ" or "ş") as replacement characters.
/// Handles Zip64, which ditto writes for archives with more than 65,535 entries or 4 GB.
enum ZipDirectory {
    enum ReadError: Error, Equatable { case unreadable, notAZip, malformed }

    private static let endSignature: UInt32 = 0x0605_4b50
    private static let zip64LocatorSignature: UInt32 = 0x0706_4b50
    private static let zip64EndSignature: UInt32 = 0x0606_4b50
    private static let entrySignature: UInt32 = 0x0201_4b50
    private static let zip64ExtraID: UInt16 = 0x0001
    private static let unixHost: UInt8 = 3
    /// End record (22 bytes) plus the longest possible comment.
    private static let endSearchBytes = 22 + 65_535

    static func entries(of url: URL) throws -> [ZipDirectoryEntry] {
        guard let handle = try? FileHandle(forReadingFrom: url) else { throw ReadError.unreadable }
        defer { try? handle.close() }
        func read(at offset: UInt64, count: Int) throws -> [UInt8] {
            do {
                try handle.seek(toOffset: offset)
                let data = try handle.read(upToCount: count) ?? Data()
                guard data.count == count else { throw ReadError.malformed }
                return [UInt8](data)
            } catch let error as ReadError { throw error } catch { throw ReadError.unreadable }
        }
        guard let fileSize = try? handle.seekToEnd() else { throw ReadError.unreadable }
        let tailLength = Int(min(fileSize, UInt64(endSearchBytes)))
        let tailStart = fileSize - UInt64(tailLength)
        let tail = try read(at: tailStart, count: tailLength)
        guard let endIndex = lastIndex(of: endSignature, in: tail, minimumRemaining: 22) else { throw ReadError.notAZip }

        var count = UInt64(tail.uint16(at: endIndex + 10))
        var directorySize = UInt64(tail.uint32(at: endIndex + 12))
        var directoryOffset = UInt64(tail.uint32(at: endIndex + 16))
        if count == 0xFFFF || directorySize == 0xFFFF_FFFF || directoryOffset == 0xFFFF_FFFF {
            let locatorIndex = endIndex - 20
            guard locatorIndex >= 0, tail.uint32(at: locatorIndex) == zip64LocatorSignature else { throw ReadError.malformed }
            let end64Offset = tail.uint64(at: locatorIndex + 8)
            guard end64Offset < fileSize else { throw ReadError.malformed }
            let end64 = try read(at: end64Offset, count: 56)
            guard end64.uint32(at: 0) == zip64EndSignature else { throw ReadError.malformed }
            count = end64.uint64(at: 32)
            directorySize = end64.uint64(at: 40)
            directoryOffset = end64.uint64(at: 48)
        }
        guard directoryOffset <= fileSize, directorySize <= fileSize - directoryOffset, directorySize <= UInt64(Int.max) else {
            throw ReadError.malformed
        }
        let directory = try read(at: directoryOffset, count: Int(directorySize))
        return try parseDirectory(directory, expectedCount: count)
    }

    static func parseDirectory(_ bytes: [UInt8], expectedCount: UInt64) throws -> [ZipDirectoryEntry] {
        var entries: [ZipDirectoryEntry] = []
        var index = 0
        while index < bytes.count {
            guard bytes.count - index >= 46, bytes.uint32(at: index) == entrySignature else { throw ReadError.malformed }
            let host = UInt8(bytes.uint16(at: index + 4) >> 8)
            var size = UInt64(bytes.uint32(at: index + 24))
            let nameLength = Int(bytes.uint16(at: index + 28))
            let extraLength = Int(bytes.uint16(at: index + 30))
            let commentLength = Int(bytes.uint16(at: index + 32))
            let externalAttributes = bytes.uint32(at: index + 38)
            let nameStart = index + 46
            let extraStart = nameStart + nameLength
            let next = extraStart + extraLength + commentLength
            guard next <= bytes.count else { throw ReadError.malformed }
            guard var name = String(validating: bytes[nameStart..<extraStart], as: UTF8.self) else { throw ReadError.malformed }
            if size == 0xFFFF_FFFF {
                guard let wide = zip64Size(bytes[extraStart..<(extraStart + extraLength)]) else { throw ReadError.malformed }
                size = wide
            }
            let kind: ZipDirectoryEntry.Kind
            if host == unixHost {
                switch mode_t(truncatingIfNeeded: externalAttributes >> 16) & S_IFMT {
                case S_IFDIR: kind = .directory
                case S_IFLNK: kind = .symlink
                case S_IFREG: kind = .file
                case 0: kind = name.hasSuffix("/") ? .directory : .file
                default: kind = .other
                }
            } else {
                kind = name.hasSuffix("/") ? .directory : .file
            }
            if name.hasSuffix("/") { name.removeLast() }
            guard size <= UInt64(Int64.max) else { throw ReadError.malformed }
            entries.append(ZipDirectoryEntry(path: name, kind: kind, size: Int64(size)))
            index = next
        }
        guard UInt64(entries.count) == expectedCount else { throw ReadError.malformed }
        return entries
    }

    /// The uncompressed size from the Zip64 extra field: its first value when the 32-bit field is saturated.
    private static func zip64Size(_ extra: ArraySlice<UInt8>) -> UInt64? {
        let bytes = [UInt8](extra)
        var index = 0
        while bytes.count - index >= 4 {
            let id = bytes.uint16(at: index)
            let length = Int(bytes.uint16(at: index + 2))
            guard bytes.count - index - 4 >= length else { return nil }
            if id == zip64ExtraID, length >= 8 { return bytes.uint64(at: index + 4) }
            index += 4 + length
        }
        return nil
    }

    private static func lastIndex(of signature: UInt32, in bytes: [UInt8], minimumRemaining: Int) -> Int? {
        guard bytes.count >= minimumRemaining else { return nil }
        for index in stride(from: bytes.count - minimumRemaining, through: 0, by: -1) where bytes.uint32(at: index) == signature {
            return index
        }
        return nil
    }
}

private extension Array where Element == UInt8 {
    func uint16(at index: Int) -> UInt16 { UInt16(self[index]) | UInt16(self[index + 1]) << 8 }
    func uint32(at index: Int) -> UInt32 { UInt32(uint16(at: index)) | UInt32(uint16(at: index + 2)) << 16 }
    func uint64(at index: Int) -> UInt64 { UInt64(uint32(at: index)) | UInt64(uint32(at: index + 4)) << 32 }
}
