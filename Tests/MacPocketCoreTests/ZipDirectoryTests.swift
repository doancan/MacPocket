import Foundation
import Testing
@testable import MacPocketCore

@Suite struct ZipDirectoryTests {
    private func le16(_ value: UInt16) -> [UInt8] { [UInt8(value & 0xFF), UInt8(value >> 8)] }
    private func le32(_ value: UInt32) -> [UInt8] { le16(UInt16(value & 0xFFFF)) + le16(UInt16(value >> 16)) }
    private func le64(_ value: UInt64) -> [UInt8] { le32(UInt32(value & 0xFFFF_FFFF)) + le32(UInt32(value >> 32)) }

    /// A central directory header made on Unix, with `mode` in the external attributes.
    private func header(_ name: String, mode: UInt32, size: UInt32, extra: [UInt8] = []) -> [UInt8] {
        let nameBytes = [UInt8](name.utf8)
        var bytes = le32(0x0201_4b50) + le16(0x0314) + le16(20) + le16(0x0800) + le16(8) + le32(0) + le32(0)
        bytes += le32(size) + le32(size)
        bytes += le16(UInt16(nameBytes.count)) + le16(UInt16(extra.count)) + le16(0) + le16(0) + le16(0)
        bytes += le32(mode << 16) + le32(0)
        return bytes + nameBytes + extra
    }

    private func write(_ bytes: [UInt8]) throws -> URL {
        let url = FileManager.default.temporaryDirectory.appending(path: "zipdir-\(UUID().uuidString).zip")
        try Data(bytes).write(to: url)
        return url
    }

    @Test func readsNamesKindsAndSizesExactlyFromADittoArchive() async throws {
        let root = FileManager.default.temporaryDirectory.appending(path: "zipdir-\(UUID().uuidString)", directoryHint: .isDirectory)
        defer { try? FileManager.default.removeItem(at: root) }
        let folder = root.appending(path: "Klasör", directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: folder.appending(path: "ğüş"), withIntermediateDirectories: true)
        try Data("şey".utf8).write(to: folder.appending(path: "ğüş/dosya ı.txt"))
        try FileManager.default.createSymbolicLink(atPath: folder.appending(path: "link").path, withDestinationPath: "ğüş")
        let archive = root.appending(path: "a.zip")
        let result = try await BoundedProcess.run("/usr/bin/ditto", ["-c", "-k", "--norsrc", "--noextattr", "--noacl", "--keepParent",
                                                                    folder.path, archive.path], timeout: 60)
        #expect(result.status == 0)

        let entries = try ZipDirectory.entries(of: archive)
        #expect(Set(entries.map(\.path)) == ["Klasör", "Klasör/ğüş", "Klasör/ğüş/dosya ı.txt", "Klasör/link"])
        // Sizes as the file system reports them (FileManager may store the link target decomposed).
        func size(_ path: String) -> Int64 { var info = stat(); return lstat(folder.appending(path: path).path, &info) == 0 ? info.st_size : -1 }
        #expect(entries.first { $0.path == "Klasör/ğüş/dosya ı.txt" } == ZipDirectoryEntry(path: "Klasör/ğüş/dosya ı.txt", kind: .file, size: 4))
        #expect(entries.first { $0.path == "Klasör/link" } == ZipDirectoryEntry(path: "Klasör/link", kind: .symlink, size: size("link")))
        #expect(entries.first { $0.path == "Klasör/ğüş" }?.kind == .directory)
    }

    @Test func readsZip64SizesAndCounts() throws {
        let fileMode: UInt32 = 0o100644
        let large: UInt64 = 5_000_000_000
        let extra = le16(0x0001) + le16(8) + le64(large)
        let directory = header("big.bin", mode: fileMode, size: 0xFFFF_FFFF, extra: extra) + header("dir/", mode: 0o040755, size: 0)
        let directoryOffset: UInt64 = 0   // no local entries needed to read the directory
        let end64Offset = UInt64(directory.count)
        var end64 = le32(0x0606_4b50) + le64(44) + le16(45) + le16(45) + le32(0) + le32(0)
        end64 += le64(2) + le64(2) + le64(UInt64(directory.count)) + le64(directoryOffset)
        let locator = le32(0x0706_4b50) + le32(0) + le64(end64Offset) + le32(1)
        let end = le32(0x0605_4b50) + le16(0) + le16(0) + le16(0xFFFF) + le16(0xFFFF) + le32(0xFFFF_FFFF) + le32(0xFFFF_FFFF) + le16(0)
        let url = try write(directory + end64 + locator + end)
        defer { try? FileManager.default.removeItem(at: url) }

        #expect(try ZipDirectory.entries(of: url) == [ZipDirectoryEntry(path: "big.bin", kind: .file, size: Int64(large)),
                                                      ZipDirectoryEntry(path: "dir", kind: .directory, size: 0)])
    }

    @Test func aTruncatedOrForeignFileIsReportedNotGuessed() throws {
        let notZip = try write([UInt8]("plain text, no zip here".utf8))
        defer { try? FileManager.default.removeItem(at: notZip) }
        #expect(throws: ZipDirectory.ReadError.notAZip) { try ZipDirectory.entries(of: notZip) }

        // The end record promises two entries but the directory holds one.
        let directory = header("a", mode: 0o100644, size: 1)
        let end = le32(0x0605_4b50) + le16(0) + le16(0) + le16(2) + le16(2) + le32(UInt32(directory.count)) + le32(0) + le16(0)
        let short = try write(directory + end)
        defer { try? FileManager.default.removeItem(at: short) }
        #expect(throws: ZipDirectory.ReadError.malformed) { try ZipDirectory.entries(of: short) }
    }
}
