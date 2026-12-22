import XCTest
@testable import MacPocketCore

final class FileChecksumTests: XCTestCase {
    private var directory: URL!

    override func setUpWithError() throws {
        directory = FileManager.default.temporaryDirectory.appendingPathComponent("FileChecksumTests-" + UUID().uuidString)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
    }

    override func tearDownWithError() throws { try? FileManager.default.removeItem(at: directory) }

    private func file(_ name: String, _ data: Data) throws -> URL {
        let url = directory.appendingPathComponent(name)
        try data.write(to: url)
        return url
    }

    private func file(_ data: Data) throws -> URL { try file("dosya.bin", data) }

    /// Computed with Python hashlib over the bytes `(i * 7 + 3) % 256`, 3 MiB plus 17 bytes.
    private var fixture: Data {
        let count = 3 * 1024 * 1024 + 17
        return Data((0..<count).map { (index: Int) -> UInt8 in UInt8(truncatingIfNeeded: index &* 7 &+ 3) })
    }

    // MARK: Digests

    func testKnownVectorsForEmptyAndShortFiles() throws {
        let empty = try FileChecksum.digests(of: try file("bos", Data()))
        XCTAssertEqual(empty.digests, [
            .md5: "d41d8cd98f00b204e9800998ecf8427e", .sha1: "da39a3ee5e6b4b0d3255bfef95601890afd80709",
            .sha256: "e3b0c44298fc1c149afbf4c8996fb92427ae41e4649b934ca495991b7852b855",
            .sha512: "cf83e1357eefb8bdf1542850d66d8007d620e4050b5715dc83f4a921d36ce9ce47d0d13c5d85f2b0ff8318d2877eec2f63b931bd47417a81a538327af927da3e"])
        XCTAssertEqual(empty.byteCount, 0)
        let abc = try FileChecksum.digests(of: try file("abc", Data("abc".utf8)))
        XCTAssertEqual(abc.digests, [
            .md5: "900150983cd24fb0d6963f7d28e17f72", .sha1: "a9993e364706816aba3e25717850c26c9cd0d89d",
            .sha256: "ba7816bf8f01cfea414140de5dae2223b00361a396177a9cb410ff61f20015ad",
            .sha512: "ddaf35a193617abacc417349ae20413112e6fa4e89a97ea20a9eeee64b55d39a2192992a274fc1a836ba3c23a3feebbd454d4423643ce80e2a9ac94fa54ca49f"])
        XCTAssertFalse(abc.changedWhileReading)
        XCTAssertFalse(abc.followedSymlink)
    }

    func testChunkBoundariesDoNotChangeTheDigests() throws {
        let url = try file(fixture)
        let expected: [ChecksumAlgorithm: String] = [
            .md5: "a9a3d18cac8c95d4bdeae2d821be2e00", .sha1: "61889c7cfef045a8caf53e696db34a5054f2f168",
            .sha256: "af0420698203db612d2363019e5daab6c288a059aad9a9ee0270be2cd0f5bd4d",
            .sha512: "e77e7faa32f0410634ecb91445140958bf0a5c33d254b6a0b5048fdcc473d2728a865d10b9f5cf259f8c08ce1b26fe03ce32675cc8133a879d32e035e53d7542"]
        // The default 1 MiB chunk, an uneven split, a small prime size, and one chunk bigger than the file.
        for size in [FileChecksum.chunkSize, 1_000_003, 65_521, 8 * 1024 * 1024] {
            XCTAssertEqual(try FileChecksum.digests(of: url, chunkSize: size).digests, expected, "chunk size \(size)")
        }
    }

    func testProgressReportsEveryChunkAndEndsAtTheFileSize() throws {
        let url = try file(Data(repeating: 1, count: 2500))
        var seen: [Int64] = []
        let result = try FileChecksum.digests(of: url, chunkSize: 1000) { read, total in
            XCTAssertEqual(total, 2500)
            seen.append(read)
        }
        XCTAssertEqual(seen, [1000, 2000, 2500])
        XCTAssertEqual(result.byteCount, 2500)
    }

    func testTurkishFileNameIsHashedLikeAnyOther() throws {
        let url = try file("Şişli İçerik.bin", Data("abc".utf8))
        XCTAssertEqual(try FileChecksum.digests(of: url).digests[.sha1], "a9993e364706816aba3e25717850c26c9cd0d89d")
    }

    // MARK: Cancellation and changes, driven from the progress hook

    func testCancellationStopsAfterTheCurrentChunk() async throws {
        let url = try file(Data(repeating: 7, count: 10_000))
        let task = Task.detached { () throws -> Int in
            var chunks = 0
            _ = try FileChecksum.digests(of: url, chunkSize: 1000) { _, _ in
                chunks += 1
                if chunks == 3 { withUnsafeCurrentTask { $0?.cancel() } }
            }
            return chunks
        }
        do {
            _ = try await task.value
            XCTFail("the read should have been cancelled")
        } catch is CancellationError {}
    }

    func testAFileGrowingWhileReadIsFlagged() throws {
        let url = try file(Data(repeating: 1, count: 3000))
        var appended = false
        let result = try FileChecksum.digests(of: url, chunkSize: 1000) { _, _ in
            guard !appended, let handle = try? FileHandle(forWritingTo: url) else { return }
            appended = true
            _ = try? handle.seekToEnd()
            try? handle.write(contentsOf: Data([9]))
            try? handle.close()
        }
        XCTAssertTrue(result.changedWhileReading)
    }

    func testAFileRemovedWhileReadIsAnError() throws {
        let url = try file(Data(repeating: 1, count: 3000))
        XCTAssertThrowsError(try FileChecksum.digests(of: url, chunkSize: 1000) { _, _ in try? FileManager.default.removeItem(at: url) }) {
            XCTAssertEqual($0 as? FileChecksumError, .removedWhileReading)
        }
    }

    // MARK: Refused inputs

    func testFolderPackageAndMissingFileAreRefusedWithASpecificError() throws {
        XCTAssertThrowsError(try FileChecksum.digests(of: directory)) { XCTAssertEqual($0 as? FileChecksumError, .folder) }
        let package = directory.appendingPathComponent("Demo.app")
        try FileManager.default.createDirectory(at: package.appendingPathComponent("Contents"), withIntermediateDirectories: true)
        try Data("<plist/>".utf8).write(to: package.appendingPathComponent("Contents/Info.plist"))
        XCTAssertThrowsError(try FileChecksum.digests(of: package)) { XCTAssertEqual($0 as? FileChecksumError, .package) }
        XCTAssertThrowsError(try FileChecksum.digests(of: directory.appendingPathComponent("yok"))) {
            guard case .unreadable = $0 as? FileChecksumError else { return XCTFail("\($0)") }
        }
    }

    func testAnUnreadableFileSaysSo() throws {
        let url = try file(Data("x".utf8))
        try FileManager.default.setAttributes([.posixPermissions: 0o000], ofItemAtPath: url.path)
        defer { try? FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: url.path) }
        try XCTSkipIf(getuid() == 0, "root reads everything")
        XCTAssertThrowsError(try FileChecksum.digests(of: url)) {
            guard case .unreadable = $0 as? FileChecksumError else { return XCTFail("\($0)") }
        }
    }

    func testASymlinkIsFollowedAndReported() throws {
        let target = try file("hedef", Data("abc".utf8))
        let link = directory.appendingPathComponent("baglanti")
        try FileManager.default.createSymbolicLink(at: link, withDestinationURL: target)
        let result = try FileChecksum.digests(of: link)
        XCTAssertTrue(result.followedSymlink)
        XCTAssertEqual(result.digests[.md5], "900150983cd24fb0d6963f7d28e17f72")
    }

    // MARK: Expected value

    private let abcSHA256 = "ba7816bf8f01cfea414140de5dae2223b00361a396177a9cb410ff61f20015ad"

    func testExpectedValueAcceptsPlainTrimmedAndUppercaseHex() throws {
        let plain = try XCTUnwrap(FileChecksum.expected(from: abcSHA256))
        XCTAssertEqual(plain, ExpectedChecksum(hex: abcSHA256, algorithm: .sha256))
        XCTAssertEqual(try FileChecksum.expected(from: "  \n" + abcSHA256.uppercased() + " \t\n"), plain)
    }

    func testExpectedValueAcceptsShasumAndBSDLines() throws {
        let want = ExpectedChecksum(hex: abcSHA256, algorithm: .sha256)
        XCTAssertEqual(try FileChecksum.expected(from: abcSHA256 + "  şablon dosya.dmg\n"), want)
        XCTAssertEqual(try FileChecksum.expected(from: abcSHA256 + " *dosya.dmg"), want)
        XCTAssertEqual(try FileChecksum.expected(from: "SHA256 (dosya (1).dmg) = " + abcSHA256), want)
        XCTAssertEqual(try FileChecksum.expected(from: "MD5 (a) = 900150983CD24FB0D6963F7D28E17F72")?.algorithm, .md5)
        XCTAssertEqual(try FileChecksum.expected(from: "SHA2-256(dosya.dmg)= " + abcSHA256), want)
    }

    func testExpectedValueAlgorithmFollowsTheLength() throws {
        for algorithm in ChecksumAlgorithm.allCases {
            let hex = String(repeating: "a", count: algorithm.hexLength)
            XCTAssertEqual(try FileChecksum.expected(from: hex)?.algorithm, algorithm)
        }
    }

    func testExpectedValueRejectsBlankNonHexAndOddLengths() throws {
        XCTAssertNil(try FileChecksum.expected(from: " \n "))
        XCTAssertThrowsError(try FileChecksum.expected(from: String(repeating: "g", count: 64))) {
            XCTAssertEqual($0 as? FileChecksumError, .expectedNotHex)
        }
        XCTAssertThrowsError(try FileChecksum.expected(from: String(repeating: "a", count: 63))) {
            XCTAssertEqual($0 as? FileChecksumError, .expectedLength(63))
        }
    }

    func testVerdictComparesAgainstTheAlgorithmOfTheExpectedLength() throws {
        let result = try FileChecksum.digests(of: try file(Data("abc".utf8)))
        let right = try XCTUnwrap(FileChecksum.expected(from: abcSHA256))
        XCTAssertEqual(FileChecksum.verdict(right, for: result), .match(.sha256))
        let flipped = try XCTUnwrap(FileChecksum.expected(from: "0" + abcSHA256.dropFirst()))
        XCTAssertEqual(FileChecksum.verdict(flipped, for: result), .mismatch(.sha256))
        let md5 = try XCTUnwrap(FileChecksum.expected(from: "900150983cd24fb0d6963f7d28e17f72"))
        XCTAssertEqual(FileChecksum.verdict(md5, for: result), .match(.md5))
    }
}
