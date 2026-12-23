import Foundation
import Testing
@testable import MacPocketCore

@Suite struct RARVolumeTests {
    @Test func headersTellWhatAnArchiveNeeds() throws {
        let rar5 = try RARVolume.read(ArchiveFixture.url("rar5-stored.rar"))
        #expect(rar5.generation == .rar5 && !rar5.isVolume && rar5.index == 0 && !rar5.isEncrypted && !rar5.isTruncated)
        #expect(rar5.storedFiles.map(\.byteCount) == [29])
        let rar4 = try RARVolume.read(ArchiveFixture.url("rar4.rar"))
        #expect(rar4.generation == .rar4 && !rar4.isVolume && !rar4.isEncrypted && !rar4.isTruncated)
        let last = try RARVolume.read(ArchiveFixture.url("rar4-parts.part3.rar"))
        #expect(last.isVolume && last.index == 2 && !last.continuesInNext)
        let first = try RARVolume.read(ArchiveFixture.url("rar5-parts.part01.rar"))
        #expect(first.isVolume && first.index == 0 && first.continuesInNext)
    }

    @Test(arguments: ["rar4-encrypted-data.rar", "rar4-encrypted-names.rar"])
    func encryptionIsRecognized(name: String) throws {
        #expect(try RARVolume.read(ArchiveFixture.url(name)).isEncrypted)
    }

    @Test func encryptedRAR5ContentsAreRecognized() throws {
        let archive = RAR5Writer.archive([.init(name: "a.txt", contents: Data("a".utf8), isEncrypted: true)])
        #expect(try RARVolume.read([UInt8](archive)).isEncrypted)
        // An encryption header hides everything after it.
        let hidden = RARVolume.rar5Signature + [0, 0, 0, 0, 2, 4, 0]
        #expect(try RARVolume.read(hidden).isEncrypted)
    }

    /// The system's reader extracts these wrongly or not at all.
    @Test func featuresTheReaderLacksAreRecognized() throws {
        let copy = RAR5Writer.archive([.init(name: "b.txt", redirection: (kind: 5, target: "a.txt"))])
        #expect(try RARVolume.read([UInt8](copy)).isUnsupported)
        let newer = RAR5Writer.archive([.init(name: "a.txt", contents: Data("a".utf8), compression: 1)])
        #expect(try RARVolume.read([UInt8](newer)).isUnsupported)
        // RAR4 fixture with the solid flag set on its first file (block after the 7-byte marker and 13-byte main header).
        var solid = [UInt8](try Data(contentsOf: ArchiveFixture.url("rar4.rar")))
        #expect(solid[22] == 0x74)
        solid[23] |= 0x10
        #expect(try RARVolume.read(solid).isUnsupported)
    }

    @Test func aFileCutShortIsTruncated() throws {
        let whole = [UInt8](try Data(contentsOf: ArchiveFixture.url("rar5-stored.rar")))
        for length in [9, 30, whole.count / 2, whole.count - 9] {
            #expect(try RARVolume.read(Array(whole.prefix(length))).isTruncated, "cut to \(length) bytes")
        }
        #expect(try !RARVolume.read(ArchiveFixture.url("rar4-no-end-block.rar")).isTruncated, "old archives have no end block")
    }

    /// The record's size wraps around to the start of the extra area, which once made the reader go in circles.
    @Test(.timeLimit(.minutes(1))) func aRecordSizeThatWrapsIsDamage() {
        let archive = RAR5Writer.archive(extra: RAR5Writer.number(UInt64.max - 9) + Data([2]))
        #expect(throws: ArchiveExtractionError.damaged) { try RARVolume.read([UInt8](archive)) }
    }

    /// Whatever is cut off or changed, reading ends with an answer or an extraction error.
    @Test(.timeLimit(.minutes(1))) func changedArchivesAlwaysEnd() throws {
        let names = try FileManager.default.contentsOfDirectory(atPath: ArchiveFixture.folder.path).filter { $0.hasSuffix(".rar") }.sorted()
        #expect(names.count > 10)
        for name in names {
            let original = [UInt8](try Data(contentsOf: ArchiveFixture.url(name)))
            // Headers sit at the ends of the larger fixtures; packed data is never read here.
            let positions = original.indices.filter { $0 < 400 || $0 >= original.count - 64 }
            for position in positions {
                try readExpectingAnEnd(Array(original.prefix(position)))
                for value in [0x00, 0x7F, 0x80, 0xFF, original[position] ^ 0x01] as [UInt8] {
                    var changed = original
                    changed[position] = value
                    try readExpectingAnEnd(changed)
                }
                // Longest variable-length numbers, for sizes near the integer limits.
                var overflowing = original
                for offset in position..<min(position + 9, original.count) { overflowing[offset] = 0xFF }
                try readExpectingAnEnd(overflowing)
            }
        }
    }

    private func readExpectingAnEnd(_ bytes: [UInt8]) throws {
        do { _ = try RARVolume.read(bytes) } catch is ArchiveExtractionError {}
    }

    @Test func otherFilesAreNotRAR() {
        for bytes in [[], [UInt8]("PK\u{3}\u{4}".utf8), [UInt8](repeating: 0, count: 600)] {
            #expect(throws: ArchiveExtractionError.notRAR) { try RARVolume.read(bytes) }
        }
    }
}

@Suite struct RARVolumeNameTests {
    @Test func partNumbersKeepTheirWidthAndCase() {
        let name = RARVolumeName(fileName: "Tatil Görüntüleri.part09.rar")
        #expect(name.base == "Tatil Görüntüleri" && name.index == 8)
        #expect(name.fileName(at: 0) == "Tatil Görüntüleri.part01.rar")
        #expect(name.fileName(at: 9) == "Tatil Görüntüleri.part10.rar")
        #expect(RARVolumeName(fileName: "A.PART1.RAR").fileName(at: 10) == "A.PART11.RAR")
    }

    @Test func olderArchivesNumberTheExtension() {
        let name = RARVolumeName(fileName: "film.rar")
        #expect(name.base == "film")
        #expect([0, 1, 100, 101].map(name.fileName(at:)) == ["film.rar", "film.r00", "film.r99", "film.s00"])
        #expect(RARVolumeName(fileName: "film.s00").index == 101)
        #expect(RARVolumeName(fileName: "film.r05").fileName(at: 0) == "film.rar")
    }
}

@Suite struct RARVolumeSetTests {
    @Test(arguments: ["rar4-parts.part1.rar", "rar4-parts.part2.rar", "rar4-parts.part3.rar"])
    func openingAnyPartFindsAll(name: String) throws {
        let volumes = try RARVolumeSet.resolve(ArchiveFixture.url(name))
        #expect(volumes.map(\.url.lastPathComponent) == ["rar4-parts.part1.rar", "rar4-parts.part2.rar", "rar4-parts.part3.rar"])
    }

    @Test func aMissingPartIsNamed() throws {
        let work = try ArchiveWorkspace()
        defer { work.remove() }
        try work.copy("rar4-parts.part1.rar")
        try work.copy("rar4-parts.part2.rar")
        #expect(throws: ArchiveExtractionError.missingVolume("rar4-parts.part3.rar")) {
            try RARVolumeSet.resolve(work.source.appendingPathComponent("rar4-parts.part2.rar"))
        }
        try FileManager.default.removeItem(at: work.source.appendingPathComponent("rar4-parts.part1.rar"))
        #expect(throws: ArchiveExtractionError.missingVolume("rar4-parts.part1.rar")) {
            try RARVolumeSet.resolve(work.source.appendingPathComponent("rar4-parts.part2.rar"))
        }
    }

    /// Some tools count part1 … part9, part10 without leading zeros.
    @Test func partNumbersMayGrowAndPadDifferently() throws {
        for (first, opened) in [("film.part1.rar", "film.part10.rar"), ("film.part01.rar", "film.part10.rar"), ("film.part001.rar", "film.part10.rar")] {
            let work = try ArchiveWorkspace()
            defer { work.remove() }
            let digits = first.filter(\.isNumber).count
            let parts = RAR5Writer.parts(name: "film.mkv", pieces: (0..<10).map { Data([UInt8($0)]) })
            var names: [String] = []
            for (index, part) in parts.enumerated() {
                let number = String(index + 1)
                let name = index == 9 ? opened : "film.part" + String(repeating: "0", count: max(0, digits - number.count)) + number + ".rar"
                names.append(name)
                try part.write(to: work.source.appendingPathComponent(name))
            }
            for name in [first, opened] {
                #expect(try RARVolumeSet.resolve(work.source.appendingPathComponent(name)).map(\.url.lastPathComponent) == names)
            }
            let urls = names.sorted().map(work.source.appendingPathComponent)
            #expect(RARVolumeSet.onePerArchive(urls) == [urls[0]], "all parts together are one archive")
        }
    }

    @Test func onlyPartsOfTheSameArchiveAreLeftOut() {
        let urls = ["a.rar", "a.part1.rar", "a.part2.rar", "a.part01.rar", "a.rar", "b.rar"].map { URL(fileURLWithPath: "/x/" + $0) }
        #expect(RARVolumeSet.onePerArchive(urls).map(\.lastPathComponent) == ["a.rar", "a.part1.rar", "a.part01.rar", "b.rar"])
    }

    @Test func aPartUnderAnotherPartsNameIsNotUsed() throws {
        let work = try ArchiveWorkspace()
        defer { work.remove() }
        try work.copy("rar4-parts.part1.rar")
        try work.copy("rar4-parts.part3.rar", as: "rar4-parts.part2.rar")
        #expect(throws: ArchiveExtractionError.missingVolume("rar4-parts.part2.rar")) {
            try RARVolumeSet.resolve(work.source.appendingPathComponent("rar4-parts.part1.rar"))
        }
    }
}

enum ArchiveFixture {
    static let folder = URL(fileURLWithPath: #filePath).deletingLastPathComponent().appendingPathComponent("Fixtures/Archives")
    static func url(_ name: String) -> URL { folder.appendingPathComponent(name) }
}

/// A folder with archives and an empty destination.
struct ArchiveWorkspace {
    let root: URL
    let source: URL
    let destination: URL

    init() throws {
        root = FileManager.default.temporaryDirectory.appendingPathComponent("ArchiveTests-\(UUID().uuidString)")
        source = root.appendingPathComponent("source")
        destination = root.appendingPathComponent("destination")
        for folder in [source, destination] { try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true) }
    }

    @discardableResult func copy(_ fixture: String, as name: String? = nil) throws -> URL {
        let url = source.appendingPathComponent(name ?? fixture)
        try FileManager.default.copyItem(at: ArchiveFixture.url(fixture), to: url)
        return url
    }

    func write(_ items: [RAR5Writer.Item], as name: String = "arşiv.rar") throws -> URL {
        let url = source.appendingPathComponent(name)
        try RAR5Writer.archive(items).write(to: url)
        return url
    }

    /// Everything below the destination, hidden items included.
    func results() throws -> Set<String> {
        Set(try FileManager.default.subpathsOfDirectory(atPath: destination.path).map(\.precomposedStringWithCanonicalMapping))
    }

    func remove() { try? FileManager.default.removeItem(at: root) }
}
