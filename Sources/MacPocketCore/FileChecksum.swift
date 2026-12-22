import CryptoKit
import Foundation

/// The digests a download page publishes. MD5 and SHA-1 are only here to check a file against an old
/// published value; they prove nothing about who made it.
public enum ChecksumAlgorithm: String, CaseIterable, Identifiable, Sendable {
    case md5, sha1, sha256, sha512
    public var id: String { rawValue }

    public var title: String {
        switch self {
        case .md5: "MD5"
        case .sha1: "SHA-1"
        case .sha256: "SHA-256"
        case .sha512: "SHA-512"
        }
    }

    /// Number of hexadecimal characters in a digest.
    public var hexLength: Int {
        switch self {
        case .md5: 32
        case .sha1: 40
        case .sha256: 64
        case .sha512: 128
        }
    }

    public var isLegacy: Bool { self == .md5 || self == .sha1 }
}

public struct FileChecksumResult: Sendable, Equatable {
    /// Lower-case hexadecimal digest per algorithm; every algorithm is always present.
    public let digests: [ChecksumAlgorithm: String]
    public let byteCount: Int64
    /// The path was a symbolic link; the digests are those of the file it points to.
    public let followedSymlink: Bool
    /// Size or modification date differ before and after reading, so the digests may describe no real version.
    public let changedWhileReading: Bool
}

public struct ExpectedChecksum: Sendable, Equatable {
    /// Lower-case hexadecimal digest.
    public let hex: String
    public let algorithm: ChecksumAlgorithm
}

public enum ChecksumVerdict: Sendable, Equatable {
    case match(ChecksumAlgorithm)
    case mismatch(ChecksumAlgorithm)
}

public enum FileChecksumError: LocalizedError, Equatable, Sendable {
    case folder, package, notRegularFile, unreadable(String), removedWhileReading
    case expectedNotHex, expectedLength(Int)

    public var errorDescription: String? {
        switch self {
        case .folder: String(localized: "Bu bir klasör. Özet için tek bir dosya seç.")
        case .package: String(localized: "Bu bir paket (örneğin bir uygulama) ve içinde birçok dosya var. Özet için tek bir dosya seç.")
        case .notRegularFile: String(localized: "Bu öğe sıradan bir dosya değil; özeti hesaplanamaz.")
        case let .unreadable(reason): String(localized: "Dosya okunamadı: \(reason)")
        case .removedWhileReading: String(localized: "Dosya okunurken silindi veya taşındı. Sonuç güvenilir değil; dosyayı yeniden seç.")
        case .expectedNotHex: String(localized: "Beklenen değer yalnız onaltılık rakamlardan (0-9, a-f) oluşmalı.")
        case let .expectedLength(count):
            String(localized: "Beklenen değer \(count) karakter; MD5 (32), SHA-1 (40), SHA-256 (64) ve SHA-512 (128) uzunluklarından biri olmalı.")
        }
    }
}

/// Streaming file digests and the comparison with a pasted value. Pure apart from reading the file.
public enum FileChecksum {
    public static let chunkSize = 1 << 20

    /// Hashes the file in `chunkSize` pieces, so memory stays flat for any size. Synchronous: call it from a worker
    /// task. It checks for cancellation after every chunk and reports the bytes read so far and the size at the start.
    public static func digests(of url: URL, chunkSize: Int = FileChecksum.chunkSize,
                               progress: (_ bytesRead: Int64, _ totalBytes: Int64) -> Void = { _, _ in }) throws -> FileChecksumResult {
        precondition(chunkSize > 0, "chunkSize must be positive")
        let resolved = url.resolvingSymlinksInPath()
        let followedSymlink = isSymlink(url)
        let before = try inspect(resolved)
        let handle: FileHandle
        do { handle = try FileHandle(forReadingFrom: resolved) } catch { throw FileChecksumError.unreadable(error.localizedDescription) }
        defer { try? handle.close() }

        var hashers = Hashers()
        var bytesRead: Int64 = 0
        while true {
            try Task.checkCancellation()
            let finished: Bool = try autoreleasepool {
                let chunk: Data?
                do { chunk = try handle.read(upToCount: chunkSize) } catch { throw FileChecksumError.unreadable(error.localizedDescription) }
                guard let chunk, !chunk.isEmpty else { return true }
                hashers.update(chunk)
                bytesRead += Int64(chunk.count)
                progress(bytesRead, before.size)
                return false
            }
            if finished { break }
        }
        try Task.checkCancellation()
        // A file deleted while open stays readable, so only a look at the path afterwards notices it.
        let after: FileState
        do { after = try inspect(resolved) } catch FileChecksumError.unreadable(_) { throw FileChecksumError.removedWhileReading }
        let changed = after != before || bytesRead != before.size
        return FileChecksumResult(digests: hashers.finalize(), byteCount: bytesRead,
                                  followedSymlink: followedSymlink, changedWhileReading: changed)
    }

    /// Reads a pasted checksum: surrounding whitespace, upper case, the `shasum` line (`<hex>  name` or `<hex> *name`)
    /// the BSD line (`SHA256 (name) = <hex>`) and OpenSSL's (`SHA2-256(name)= <hex>`). The algorithm follows from the
    /// length. Blank input is `nil`.
    public static func expected(from pasted: String) throws -> ExpectedChecksum? {
        let line = pasted.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !line.isEmpty else { return nil }
        let token: String
        if line.contains("("), let separator = line.range(of: ") = ", options: .backwards) ?? line.range(of: ")= ", options: .backwards) {
            token = String(line[separator.upperBound...])
        } else {
            token = line.split(whereSeparator: \.isWhitespace).first.map(String.init) ?? line
        }
        let hex = token.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        guard hex.utf8.allSatisfy({ ($0 >= 0x30 && $0 <= 0x39) || ($0 >= 0x61 && $0 <= 0x66) }) else { throw FileChecksumError.expectedNotHex }
        guard let algorithm = ChecksumAlgorithm.allCases.first(where: { $0.hexLength == hex.count }) else {
            throw FileChecksumError.expectedLength(hex.count)
        }
        return ExpectedChecksum(hex: hex, algorithm: algorithm)
    }

    public static func verdict(_ expected: ExpectedChecksum, for result: FileChecksumResult) -> ChecksumVerdict {
        result.digests[expected.algorithm] == expected.hex ? .match(expected.algorithm) : .mismatch(expected.algorithm)
    }

    // MARK: Internals

    private struct FileState: Equatable {
        let size: Int64
        let modified: Date?
    }

    private static func isSymlink(_ url: URL) -> Bool {
        (try? url.resourceValues(forKeys: [.isSymbolicLinkKey]).isSymbolicLink) == true
    }

    /// Refuses everything but a regular file, so a folder or a device never reaches the read loop.
    private static func inspect(_ url: URL) throws -> FileState {
        let keys: Set<URLResourceKey> = [.isDirectoryKey, .isPackageKey, .isRegularFileKey, .fileSizeKey, .contentModificationDateKey]
        let values: URLResourceValues
        // `URL` caches what it read, so the second look would repeat the first.
        var fresh = url
        fresh.removeAllCachedResourceValues()
        do { values = try fresh.resourceValues(forKeys: keys) } catch { throw FileChecksumError.unreadable(error.localizedDescription) }
        if values.isPackage == true { throw FileChecksumError.package }
        if values.isDirectory == true { throw FileChecksumError.folder }
        guard values.isRegularFile == true else { throw FileChecksumError.notRegularFile }
        return FileState(size: Int64(values.fileSize ?? 0), modified: values.contentModificationDate)
    }

    private struct Hashers {
        var md5 = Insecure.MD5()
        var sha1 = Insecure.SHA1()
        var sha256 = SHA256()
        var sha512 = SHA512()

        mutating func update(_ data: Data) {
            md5.update(data: data)
            sha1.update(data: data)
            sha256.update(data: data)
            sha512.update(data: data)
        }

        func finalize() -> [ChecksumAlgorithm: String] {
            func hex<D: Sequence>(_ digest: D) -> String where D.Element == UInt8 { digest.map { String(format: "%02x", $0) }.joined() }
            return [.md5: hex(md5.finalize()), .sha1: hex(sha1.finalize()),
                    .sha256: hex(sha256.finalize()), .sha512: hex(sha512.finalize())]
        }
    }
}
