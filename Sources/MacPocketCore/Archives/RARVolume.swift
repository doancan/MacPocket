import Foundation

/// What the block headers of one RAR file say about it. The system's reader stops quietly at the end of a part whose
/// successor is missing and extracts a "same as that file" reference as an empty file, so these facts are read here
/// instead of being guessed from its messages.
public struct RARVolume: Equatable, Sendable {
    public enum Generation: Equatable, Sendable { case rar4, rar5 }

    public var generation: Generation
    /// One part of a multi-part archive.
    public var isVolume = false
    /// Zero for the first part; nil when the file does not say.
    public var index: Int?
    public var continuesInNext = false
    /// File names or contents are encrypted.
    public var isEncrypted = false
    /// Uses something the system's reader cannot read or would extract wrongly.
    public var isUnsupported = false
    /// The headers point past the end of the file.
    public var isTruncated = false
    /// Files a RAR5 archive holds without compression, whose checksum the system's reader does not compare.
    var storedFiles: [StoredFile] = []

    /// One file's contents, or the piece of them in this part.
    struct StoredFile: Equatable, Sendable {
        var offset: UInt64
        var byteCount: UInt64
        /// Of the whole file in its last piece, of the piece itself in the ones before; nil when the archive has none.
        var checksum: UInt32?
        var continuesFromPrevious: Bool
        var continuesInNext: Bool
    }

    static let rar4Signature: [UInt8] = [0x52, 0x61, 0x72, 0x21, 0x1A, 0x07, 0x00]
    static let rar5Signature: [UInt8] = [0x52, 0x61, 0x72, 0x21, 0x1A, 0x07, 0x01, 0x00]

    public static func read(_ url: URL) throws -> RARVolume {
        let handle: FileHandle
        do { handle = try FileHandle(forReadingFrom: url) } catch { throw ArchiveExtractionError.unreadable }
        defer { try? handle.close() }
        do {
            var walker = BlockWalker(size: try handle.seekToEnd()) { offset, count in
                try handle.seek(toOffset: offset)
                return [UInt8](try handle.read(upToCount: count) ?? Data())
            }
            return try walker.walk()
        } catch let error as ArchiveExtractionError {
            throw error
        } catch is CancellationError {
            throw ArchiveExtractionError.cancelled
        } catch {
            throw ArchiveExtractionError.unreadable
        }
    }

    static func read(_ bytes: [UInt8]) throws -> RARVolume {
        var walker = BlockWalker(size: UInt64(bytes.count)) { offset, count in
            Array(bytes.dropFirst(Int(offset)).prefix(count))
        }
        return try walker.walk()
    }
}

/// Goes from block header to block header without reading the packed data between them.
private struct BlockWalker {
    let size: UInt64
    let read: (_ offset: UInt64, _ count: Int) throws -> [UInt8]

    /// Long enough for almost every header; a longer one is read again in full.
    private static let headerGuess = 512
    /// RAR's own limit for a RAR5 header; a RAR4 header's size has 16 bits.
    private static let longestHeader: UInt64 = 2 << 20

    init(size: UInt64, read: @escaping (UInt64, Int) throws -> [UInt8]) {
        self.size = size
        self.read = read
    }

    mutating func walk() throws -> RARVolume {
        let start = try read(0, RARVolume.rar5Signature.count)
        if start == RARVolume.rar5Signature { return try walkRAR5() }
        if Array(start.prefix(RARVolume.rar4Signature.count)) == RARVolume.rar4Signature { return try walkRAR4() }
        throw ArchiveExtractionError.notRAR
    }

    /// The header at `offset`, or nil when the file ends inside it.
    private func header(at offset: UInt64, length: (ByteCursor) -> UInt64?) throws -> ByteCursor? {
        try Task.checkCancellation()
        let guess = ByteCursor(try read(offset, Self.headerGuess))
        guard let length = length(guess), length <= Self.longestHeader, offset + length <= size else { return nil }
        guard length > UInt64(guess.bytes.count) else { return ByteCursor(Array(guess.bytes.prefix(Int(length)))) }
        let whole = try read(offset, Int(length))
        return whole.count == Int(length) ? ByteCursor(whole) : nil
    }

    /// The offset after a block, or nil when it lies past the end of the file.
    private func end(_ offset: UInt64, _ header: ByteCursor, data: UInt64) -> UInt64? {
        let (end, overflow) = (offset + UInt64(header.bytes.count)).addingReportingOverflow(data)
        return overflow || end > size ? nil : end
    }

    // MARK: RAR 5 and 7

    private func walkRAR5() throws -> RARVolume {
        var volume = RARVolume(generation: .rar5)
        var offset = UInt64(RARVolume.rar5Signature.count)
        while true {
            // CRC32, then the size of everything after the size field.
            guard var block = try header(at: offset, length: { cursor in
                var cursor = cursor
                guard cursor.skip(4), let size = cursor.variable(), size > 0, size <= Self.longestHeader else { return nil }
                return size + UInt64(cursor.position)
            }) else { volume.isTruncated = true; return volume }
            _ = block.skip(4)
            _ = block.variable()
            guard let type = block.variable(), let flags = block.variable(),
                  let extraSize = flags & 0x1 != 0 ? block.variable() : 0,
                  let dataSize = flags & 0x2 != 0 ? block.variable() : 0,
                  extraSize <= UInt64(block.bytes.count) else { throw ArchiveExtractionError.damaged }
            switch type {
            case 1:
                guard let archive = block.variable() else { throw ArchiveExtractionError.damaged }
                volume.isVolume = archive & 0x1 != 0
                guard let index = archive & 0x2 != 0 ? block.variable() : 0 else { throw ArchiveExtractionError.damaged }
                volume.index = Int(clamping: index)
            case 2:
                volume.continuesInNext = flags & 0x10 != 0
                let contents = RARVolume.StoredFile(offset: offset + UInt64(block.bytes.count), byteCount: dataSize, checksum: nil,
                                                    continuesFromPrevious: flags & 0x8 != 0, continuesInNext: volume.continuesInNext)
                try readRAR5File(&block, extraSize: Int(extraSize), contents: contents, into: &volume)
            case 4:
                // Everything after this header is encrypted, names included.
                volume.isEncrypted = true
                return volume
            case 5:
                guard let end = block.variable() else { throw ArchiveExtractionError.damaged }
                volume.continuesInNext = end & 0x1 != 0
                return volume
            default:
                break
            }
            guard let next = end(offset, block, data: dataSize) else { volume.isTruncated = true; return volume }
            offset = next
        }
    }

    private func readRAR5File(_ block: inout ByteCursor, extraSize: Int, contents: RARVolume.StoredFile,
                              into volume: inout RARVolume) throws {
        guard let flags = block.variable(), block.variable() != nil, block.variable() != nil,
              block.skip(flags & 0x2 != 0 ? 4 : 0), let checksum = flags & 0x4 != 0 ? block.integer(bytes: 4) : .some(0),
              let compression = block.variable() else { throw ArchiveExtractionError.damaged }
        let isFolder = flags & 0x1 != 0
        // Algorithm versions after 0 came with RAR 7.
        if !isFolder, compression & 0x3F != 0 { volume.isUnsupported = true }
        // Compression method 0 stores the contents as they are.
        if !isFolder, compression >> 7 & 0x7 == 0, contents.byteCount > 0 {
            var contents = contents
            contents.checksum = flags & 0x4 != 0 ? UInt32(truncatingIfNeeded: checksum) : nil
            volume.storedFiles.append(contents)
        }
        var extra = ByteCursor(Array(block.bytes.suffix(extraSize)))
        // Each record ends after its size field, so the position only grows.
        while let size = extra.variable(), size > 0 {
            guard size <= UInt64(extra.bytes.count - extra.position), case let recordEnd = extra.position + Int(size),
                  let type = extra.variable() else { throw ArchiveExtractionError.damaged }
            if type == 0x1 { volume.isEncrypted = true }
            // Redirections: junctions (3) and references to an identical file (5) come out as empty files.
            if type == 0x5, let kind = extra.variable(), kind == 3 || kind == 5 { volume.isUnsupported = true }
            extra.position = recordEnd
        }
    }

    // MARK: RAR 2.9 to 4

    private func walkRAR4() throws -> RARVolume {
        var volume = RARVolume(generation: .rar4)
        var offset = UInt64(RARVolume.rar4Signature.count)
        // Older versions wrote no end block: the archive then ends with the file.
        while offset < size {
            guard var block = try header(at: offset, length: { cursor in
                var cursor = cursor
                guard cursor.skip(5), let size = cursor.integer(bytes: 2), size >= 7 else { return nil }
                return size
            }) else { volume.isTruncated = true; return volume }
            guard block.skip(2), let type = block.integer(bytes: 1), let flags = block.integer(bytes: 2), block.skip(2) else {
                throw ArchiveExtractionError.damaged
            }
            var dataSize: UInt64 = 0
            switch type {
            case 0x73:
                volume.isVolume = flags & 0x1 != 0
                if flags & 0x100 != 0 { volume.index = 0 }
                if flags & 0x80 != 0 {
                    volume.isEncrypted = true
                    return volume
                }
            case 0x74, 0x7A:
                guard let packed = block.integer(bytes: 4) else { throw ArchiveExtractionError.damaged }
                dataSize = packed
                if flags & 0x100 != 0 {
                    // Past the unpacked size, system, CRC, time, version, method, name length and attributes.
                    guard block.skip(21), let high = block.integer(bytes: 4) else { throw ArchiveExtractionError.damaged }
                    dataSize |= high << 32
                }
                guard type == 0x74 else { break }
                volume.continuesInNext = flags & 0x2 != 0
                if flags & 0x4 != 0 { volume.isEncrypted = true }
                // The system's reader has no support for solid RAR4 archives.
                if flags & 0x10 != 0, flags & 0xE0 != 0xE0 { volume.isUnsupported = true }
            case 0x7B:
                volume.continuesInNext = flags & 0x1 != 0
                if flags & 0x8 != 0 {
                    guard block.skip(flags & 0x2 != 0 ? 4 : 0), let index = block.integer(bytes: 2) else { throw ArchiveExtractionError.damaged }
                    volume.index = Int(index)
                }
                return volume
            default:
                if flags & 0x8000 != 0 {
                    guard let added = block.integer(bytes: 4) else { throw ArchiveExtractionError.damaged }
                    dataSize = added
                }
            }
            guard let next = end(offset, block, data: dataSize) else { volume.isTruncated = true; return volume }
            offset = next
        }
        return volume
    }
}

private struct ByteCursor {
    let bytes: [UInt8]
    var position = 0

    init(_ bytes: [UInt8]) { self.bytes = bytes }

    mutating func skip(_ count: Int) -> Bool {
        guard position + count <= bytes.count else { return false }
        position += count
        return true
    }

    /// A little-endian number of a fixed length.
    mutating func integer(bytes count: Int) -> UInt64? {
        guard position + count <= bytes.count else { return nil }
        defer { position += count }
        return bytes[position..<position + count].reversed().reduce(0) { $0 << 8 | UInt64($1) }
    }

    /// RAR5's variable-length number: seven bits per byte, lowest first, the high bit set while more follow.
    mutating func variable() -> UInt64? {
        var value: UInt64 = 0
        for shift in stride(from: UInt64(0), to: 64, by: 7) {
            guard position < bytes.count else { return nil }
            let byte = bytes[position]
            position += 1
            value |= UInt64(byte & 0x7F) << shift
            if byte & 0x80 == 0 { return value }
        }
        return nil
    }
}
