import Foundation
import zlib

/// Every part of the archive a file belongs to, in order. One file for an ordinary archive.
public enum RARVolumeSet {
    struct Part {
        let url: URL
        let volume: RARVolume
    }

    /// Keeps the reader's argument list within what macOS accepts.
    private static let mostVolumes = 2_000

    /// Opening any part finds the others beside it. Throws what keeps the archive from being extracted.
    static func resolve(_ archive: URL) throws -> [Part] {
        let opened = try RARVolume.read(archive)
        guard opened.isVolume else {
            try check(opened)
            return [Part(url: archive, volume: opened)]
        }
        let name = RARVolumeName(fileName: archive.lastPathComponent)
        let folder = archive.deletingLastPathComponent()
        var parts: [Part] = []
        for index in 0..<mostVolumes {
            let url: URL
            let volume: RARVolume
            if index == name.index {
                (url, volume) = (archive, opened)
            } else {
                let candidates = name.fileNames(at: index).map { folder.appendingPathComponent($0, isDirectory: false) }
                guard let found = candidates.first(where: { (try? $0.checkResourceIsReachable()) == true }) else {
                    throw ArchiveExtractionError.missingVolume(name.fileName(at: index))
                }
                url = found
                volume = try RARVolume.read(found)
            }
            try check(volume)
            // A renamed or foreign part: the one that belongs here is missing.
            guard volume.isVolume, volume.generation == opened.generation, volume.index ?? index == index else {
                throw ArchiveExtractionError.missingVolume(url.lastPathComponent)
            }
            parts.append(Part(url: url, volume: volume))
            if !volume.continuesInNext { return parts }
        }
        throw ArchiveExtractionError.unsupported
    }

    private static func check(_ volume: RARVolume) throws {
        if volume.isEncrypted { throw ArchiveExtractionError.passwordProtected }
        if volume.isTruncated { throw ArchiveExtractionError.truncated }
        if volume.isUnsupported { throw ArchiveExtractionError.unsupported }
    }
}

extension RARVolumeSet {
    /// The first of the given files for each archive they belong to, in their order.
    public static func onePerArchive(_ urls: [URL]) -> [URL] {
        var seenFiles: Set<String> = []
        var parts: [String: Set<Int>] = [:]
        return urls.filter { url in
            guard seenFiles.insert(url.standardizedFileURL.path).inserted else { return false }
            let name = RARVolumeName(fileName: url.lastPathComponent)
            let archive = url.deletingLastPathComponent().appendingPathComponent(name.archiveName).standardizedFileURL.path
            // `a.part1.rar` and `a.part01.rar` are both a first part, so of two archives.
            let isFurtherPart = parts[archive].map { !$0.contains(name.index) } ?? false
            parts[archive, default: []].insert(name.index)
            return !isFurtherPart
        }
    }
}

extension RARVolumeSet {
    private static let checksumChunk = 1 << 20

    /// Compares the checksums of files stored without compression. The system's reader does it for all others.
    static func verifyStoredFiles(_ parts: [Part]) throws {
        // The checksum of a file so far, carried from part to part.
        var whole: UInt32 = 0
        for part in parts where !part.volume.storedFiles.isEmpty {
            let handle = try FileHandle(forReadingFrom: part.url)
            defer { try? handle.close() }
            for file in part.volume.storedFiles {
                if !file.continuesFromPrevious { whole = 0 }
                var piece: UInt32 = 0
                try handle.seek(toOffset: file.offset)
                var remaining = file.byteCount
                while remaining > 0 {
                    try Task.checkCancellation()
                    let count = try autoreleasepool {
                        let data = try handle.read(upToCount: Int(min(remaining, UInt64(checksumChunk)))) ?? Data()
                        piece = data.withUnsafeBytes { UInt32(zlib.crc32(uLong(piece), $0.bindMemory(to: UInt8.self).baseAddress, uInt($0.count))) }
                        if file.continuesFromPrevious || file.continuesInNext {
                            whole = data.withUnsafeBytes { UInt32(zlib.crc32(uLong(whole), $0.bindMemory(to: UInt8.self).baseAddress, uInt($0.count))) }
                        }
                        return data.count
                    }
                    guard count > 0 else { throw ArchiveExtractionError.truncated }
                    remaining -= UInt64(count)
                }
                let isLastPiece = file.continuesFromPrevious && !file.continuesInNext
                if let expected = file.checksum, expected != (isLastPiece ? whole : piece) { throw ArchiveExtractionError.damaged }
            }
        }
    }
}
