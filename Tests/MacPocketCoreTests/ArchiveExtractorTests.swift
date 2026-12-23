import Foundation
import Testing
@testable import MacPocketCore

/// Real archives through the system's own reader; only disk space and the clock are replaced.
@Suite struct ArchiveExtractorTests {
    private let extractor = ArchiveExtractor()

    @Test func severalItemsGoIntoAFolderNamedAfterTheArchive() async throws {
        let work = try ArchiveWorkspace()
        defer { work.remove() }
        let archive = try work.copy("rar4.rar", as: "Proje v1.2.rar")
        let first = try await extractor.extract(archive, into: work.destination)
        #expect(first.lastPathComponent == "Proje v1.2")
        #expect(try work.results() == ["Proje v1.2", "Proje v1.2/test.txt", "Proje v1.2/testlink", "Proje v1.2/testdir",
                                       "Proje v1.2/testdir/test.txt", "Proje v1.2/testemptydir"])
        #expect(try String(contentsOf: first.appendingPathComponent("testlink"), encoding: .utf8) == "test text document\r\n")
        // A second time nothing is overwritten, and the archive stays.
        #expect(try await extractor.extract(archive, into: work.destination).lastPathComponent == "Proje v1.2 2")
        #expect(FileManager.default.fileExists(atPath: archive.path))
    }

    @Test func oneItemIsPlacedAsItIs() async throws {
        let work = try ArchiveWorkspace()
        defer { work.remove() }
        let archive = try work.copy("rar5-stored.rar")
        #expect(try await extractor.extract(archive, into: work.destination).lastPathComponent == "helloworld.txt")
        #expect(try await extractor.extract(archive, into: work.destination).lastPathComponent == "helloworld 2.txt")
        #expect(try work.results() == ["helloworld.txt", "helloworld 2.txt"])
    }

    @Test(arguments: [("rar5-solid.rar", 7), ("rar5-symlink.rar", 4), ("rar5-hardlink.rar", 2), ("rar5-unicode.rar", 3),
                      ("rar5-read-only.rar", 8), ("rar4-no-end-block.rar", 0), ("rar4-unicode.rar", 6)])
    func otherKindsAreExtracted(name: String, itemsInFolder: Int) async throws {
        let work = try ArchiveWorkspace()
        defer { work.remove() }
        _ = try await extractor.extract(try work.copy(name), into: work.destination)
        #expect(try work.results().count == itemsInFolder + 1)
    }

    /// The end of the last RAR5 part is shorter than what the reader needs to find it.
    @Test(arguments: [("rar4-parts.part2.rar", "LibarchiveAddingTest.html", 20_111), ("rar5-parts.part02.rar", "test.txt", 8_895)])
    func multiPartArchivesAreJoined(opened: String, item: String, size: Int) async throws {
        let work = try ArchiveWorkspace()
        defer { work.remove() }
        let result = try await extractor.extract(ArchiveFixture.url(opened), into: work.destination)
        #expect(result.lastPathComponent == item)
        let contents = try Data(contentsOf: result)
        #expect(contents.count == size)
        #expect(contents.contains { $0 != 0 })
        #expect(try work.results() == [item])
    }

    /// Films and other compressed media are usually packed this way: stored, and split over parts.
    @Test(arguments: [nil, 0, 1, 2]) func aStoredFileSplitOverPartsIsJoinedAndChecked(damagedPart: Int?) async throws {
        let work = try ArchiveWorkspace()
        defer { work.remove() }
        let pieces = [Data(repeating: 1, count: 70_000), Data(repeating: 2, count: 70_000), Data(repeating: 3, count: 100)]
        for (index, part) in RAR5Writer.parts(name: "film.mkv", pieces: pieces).enumerated() {
            var part = part
            if index == damagedPart { part[part.count - 20] ^= 0xFF }
            try part.write(to: work.source.appendingPathComponent("film.part\(index + 1).rar"))
        }
        let archive = work.source.appendingPathComponent("film.part1.rar")
        guard damagedPart == nil else {
            await #expect(throws: ArchiveExtractionError.damaged) { try await extractor.extract(archive, into: work.destination) }
            return #expect(try work.results().isEmpty)
        }
        let film = try await extractor.extract(archive, into: work.destination)
        #expect(try Data(contentsOf: film) == pieces.reduce(Data(), +))
    }

    @Test func turkishNamesSurvive() async throws {
        let work = try ArchiveWorkspace()
        defer { work.remove() }
        let names = ["Çığ/İĞÜŞÖÇ ığüşöç.txt", "Çığ/$(touch x) `a` \"b\".txt"]
        let archive = try work.write(names.map { .init(name: $0, contents: Data("içerik".utf8)) }, as: "şifre 'x' $HOME.rar")
        #expect(try await extractor.extract(archive, into: work.destination).lastPathComponent == "Çığ")
        #expect(try work.results() == Set(["Çığ"] + names))
    }

    // MARK: Refusals

    @Test(arguments: [("rar4-encrypted-data.rar", ArchiveExtractionError.passwordProtected),
                      ("rar4-encrypted-names.rar", .passwordProtected)])
    func passwordProtectedArchivesAreExplained(name: String, expected: ArchiveExtractionError) async throws {
        try await expectRefusal(expected) { try $0.copy(name) }
    }

    @Test func anIncompleteSetIsExplained() async throws {
        try await expectRefusal(.missingVolume("rar5-parts.part02.rar")) { try $0.copy("rar5-parts.part01.rar") }
    }

    /// The reader itself extracts a changed stored file without a word.
    @Test func damageIsFoundByTheChecksum() async throws {
        try await expectRefusal(.damaged) { work in
            let archive = try work.copy("rar5-stored.rar")
            var bytes = try Data(contentsOf: archive)
            // A byte of the stored text, which ends 8 bytes (the end block) before the file does.
            bytes[bytes.count - 12] ^= 0xFF
            try bytes.write(to: archive)
            return archive
        }
    }

    @Test(arguments: ["../out.txt", "/tmp/macpocket-out.txt", "a/../../out.txt"])
    func pathsThatLeaveTheFolderAreRefused(path: String) async throws {
        try await expectRefusal(.unsafeContents) {
            try $0.write([.init(name: "ok.txt", contents: Data("ok".utf8)), .init(name: path, contents: Data("x".utf8))])
        }
    }

    @Test(arguments: ["/etc/hosts", "../out", "folder/../../out", "."])
    func linksThatLeaveTheFolderAreRefused(target: String) async throws {
        // A single item is placed on its own, so even a link to its own folder leads out of it.
        try await expectRefusal(.unsafeContents) {
            var items: [RAR5Writer.Item] = [.init(name: "link", redirection: (kind: 1, target: target))]
            if target != "." { items.append(.init(name: "ok.txt", contents: Data("ok".utf8))) }
            return try $0.write(items)
        }
    }

    @Test func aSuspiciousSizeIsRefused() async throws {
        try await expectRefusal(.suspiciousSize) {
            try $0.write([.init(name: "zeros", contents: Data("x".utf8), claimedSize: 60_000_000_000)])
        }
    }

    @Test func aFullDiskIsNoticedBeforeExtracting() async throws {
        let needed = ArchiveExtractor.reservedBytes + 8_192
        try await expectRefusal(.notEnoughSpace(needed: needed), extractor: ArchiveExtractor(freeBytes: { _ in needed - 1 })) {
            try $0.copy("rar5-stored.rar")
        }
    }

    /// An archive that writes more than it listed is stopped while it runs.
    @Test func writingMoreThanListedStopsTheReader() async throws {
        let written = AsyncStream<Void>.makeStream()
        let extractor = ArchiveExtractor(run: { path, arguments, timeout, environment in
            guard arguments.contains("-x"), let folder = arguments.firstIndex(of: "-C").map({ arguments[$0 + 1] }) else {
                return try await BoundedProcess.run(path, arguments, timeout: timeout, environment: environment)
            }
            let file = URL(fileURLWithPath: folder).appendingPathComponent("helloworld.txt")
            FileManager.default.createFile(atPath: file.path, contents: nil)
            let handle = try FileHandle(forWritingTo: file)
            try handle.truncate(atOffset: UInt64(ArchiveExtractor.sizeTolerance) + 1_000)
            try handle.close()
            written.continuation.finish()
            // Runs until it is cancelled, like a reader that keeps writing.
            for await _ in AsyncStream<Void>.makeStream().stream {}
            throw BoundedProcess.Failure.cancelled
        }, waitForNextReading: { for await _ in written.stream {} })
        try await expectRefusal(.suspiciousSize, extractor: extractor) { try $0.copy("rar5-stored.rar") }
    }

    @Test func cancellingLeavesNothingBehind() async throws {
        let started = AsyncStream<Void>.makeStream()
        let extractor = ArchiveExtractor(run: { path, arguments, timeout, environment in
            let result = try await BoundedProcess.run(path, arguments, timeout: timeout, environment: environment)
            guard arguments.contains("-x") else { return result }
            started.continuation.finish()
            for await _ in AsyncStream<Void>.makeStream().stream {}
            throw BoundedProcess.Failure.cancelled
        }, waitForNextReading: { for await _ in AsyncStream<Void>.makeStream().stream {}; try Task.checkCancellation() })
        let work = try ArchiveWorkspace()
        defer { work.remove() }
        let archive = try work.copy("rar5-solid.rar")
        let extraction = Task { try await extractor.extract(archive, into: work.destination) }
        for await _ in started.stream {}
        extraction.cancel()
        await #expect(throws: ArchiveExtractionError.cancelled) { try await extraction.value }
        #expect(try work.results().isEmpty)
    }

    @Test func aFolderThatCannotBeWrittenToIsReported() async throws {
        let work = try ArchiveWorkspace()
        defer {
            chmod(work.destination.path, 0o755)
            work.remove()
        }
        let archive = try work.copy("rar5-stored.rar")
        chmod(work.destination.path, 0o555)
        await #expect(throws: ArchiveExtractionError.destinationNotWritable) {
            try await extractor.extract(archive, into: work.destination)
        }
    }

    // MARK: Result

    @Test func theDownloadMarkIsPassedOn() async throws {
        let work = try ArchiveWorkspace()
        defer { work.remove() }
        let archive = try work.copy("rar5-read-only.rar")
        let mark = Array("0083;00000000;Safari;".utf8)
        try FileQuarantine.write(mark, to: archive.path)
        let folder = try await extractor.extract(archive, into: work.destination)
        for item in try [""] + work.results().map({ "/" + $0 }) {
            #expect(FileQuarantine.read(from: work.destination.path + item) == (item.isEmpty ? nil : mark), "\(item)")
        }
        #expect(folder.lastPathComponent == "rar5-read-only")
    }

    @Test func progressEndsAtTheListedSize() async throws {
        let work = try ArchiveWorkspace()
        defer { work.remove() }
        let readings = Recorder()
        _ = try await extractor.extract(try work.copy("rar5-solid.rar"), into: work.destination) { readings.append($0) }
        #expect(readings.values.last == .init(writtenBytes: 25_776, totalBytes: 25_776))
        #expect(readings.values.last?.fraction == 1)
    }

    /// Extracts what `archive` prepares, expects the error, and expects an untouched destination.
    private func expectRefusal(_ expected: ArchiveExtractionError, extractor: ArchiveExtractor? = nil,
                               archive: (ArchiveWorkspace) throws -> URL) async throws {
        let work = try ArchiveWorkspace()
        defer { work.remove() }
        let url = try archive(work)
        await #expect(throws: expected) { try await (extractor ?? self.extractor).extract(url, into: work.destination) }
        #expect(try work.results().isEmpty)
    }
}

private final class Recorder: @unchecked Sendable {
    // Guarded by `lock`.
    private let lock = NSLock()
    private var recorded: [ArchiveExtractor.Progress] = []
    var values: [ArchiveExtractor.Progress] { lock.withLock { recorded } }
    func append(_ value: ArchiveExtractor.Progress) { lock.withLock { recorded.append(value) } }
}

@Suite struct ArchiveListingTests {
    @Test func namesWithSeparatorsAndSpacesAreRead() throws {
        let listing = try ArchiveListing(output: """
        drwxr-xr-x  0 0      0           0 Jun 26  2011 a folder
        -rw-r--r--  0 9999   8888     5000 Dec 23 11:05  leading space.txt
        -rw-r--r--  0 0      0           0 Apr 17  2019 hard.txt link to file.txt
        lrwxr-xr-x  0 0      0           0 Apr 17  2019 link -> /anywhere

        """)
        #expect(listing.itemCount == 4 && listing.contentBytes == 5_000)
        #expect(listing.diskBytes == 6 * 4_096)
    }

    @Test(arguments: ["-rw-r--r--  0 0      0           0 Apr 17  2019 hard.txt link to ../../secret",
                      "-rw-r--r--  0 0      0           0 Apr 17  2019 hard.txt link to /etc/hosts",
                      "crw-r--r--  0 0      0           0 Apr 17  2019 device"])
    func unsafeItemsAreRefused(line: String) {
        #expect(throws: ArchiveExtractionError.unsafeContents) { try ArchiveListing(output: line) }
    }

    @Test(arguments: ["", "something else"])
    func anUnreadableListIsNotAnEmptyArchive(output: String) {
        #expect(throws: ArchiveExtractionError.damaged) { try ArchiveListing(output: output) }
    }

    @Test func linkTargets() {
        #expect(ArchivePathSafety.linkStaysInside(target: "Versions/Current/App", depth: 0))
        #expect(ArchivePathSafety.linkStaysInside(target: "../a.txt", depth: 1))
        #expect(!ArchivePathSafety.linkStaysInside(target: "../../a.txt", depth: 1))
        #expect(!ArchivePathSafety.linkStaysInside(target: "other/../../a", depth: 1), "another link could lead elsewhere")
        #expect(!ArchivePathSafety.linkStaysInside(target: "", depth: 1))
    }
}

@Suite struct ArchivePlacementTests {
    @Test func freeNames() {
        func free(_ name: String, folder: Bool = false, taken: Set<String>) -> String {
            ArchivePlacement.freeName(name, isFolder: folder, isTaken: taken.contains)
        }
        #expect(free("a.txt", taken: []) == "a.txt")
        #expect(free("a.txt", taken: ["a.txt", "a 2.txt"]) == "a 3.txt")
        #expect(free("v1.2", folder: true, taken: ["v1.2"]) == "v1.2 2")
        #expect(free("README", taken: ["README"]) == "README 2")
        #expect(ArchivePlacement.folderName(forArchive: "film.part01.rar") == "film")
    }
}
