import Foundation
import Synchronization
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

    /// The temporary folder is on a volume that ignores case, as almost every Mac's is, and every Mac volume ignores
    /// the Unicode form.
    @Test(arguments: [("Readme.txt", "README.txt"), ("\u{E7}.txt", "c\u{327}.txt"), ("Klasör/a.txt", "KLASÖR/A.txt"), ("a.txt", "a.txt")])
    func namesTheVolumeDoesNotTellApartAreRefused(first: String, second: String) async throws {
        let work = try ArchiveWorkspace()
        defer { work.remove() }
        let archive = try work.write([first, second].map { .init(name: $0, contents: Data($0.utf8)) })
        let ignoresCase = try work.destination.resourceValues(forKeys: [.volumeSupportsCaseSensitiveNamesKey]).volumeSupportsCaseSensitiveNames == false
        guard ignoresCase || first == second else { return }
        await #expect(throws: ArchiveExtractionError.clashingNames(first, second)) { try await extractor.extract(archive, into: work.destination) }
        #expect(try work.results().isEmpty)
    }

    @Test func namesThatOnlyLookAlikeAreKept() async throws {
        let work = try ArchiveWorkspace()
        defer { work.remove() }
        let names = ["ı.txt", "i.txt", "o.txt", "ö.txt", "\u{301}accent first.txt", "Data/a.txt", "data/b.txt", "x link to y.txt", "back\\slash.txt"]
        let archive = try work.write(names.map { .init(name: $0, contents: Data($0.utf8)) })
        let folder = try await extractor.extract(archive, into: work.destination)
        for name in names {
            #expect(try String(contentsOf: folder.appendingPathComponent(name), encoding: .utf8) == name)
        }
    }

    /// A reader that leaves something out, or cuts it short, and still reports success.
    @Test(arguments: [nil, "hello"]) func whatCameOutIsComparedWithTheList(written: String?) async throws {
        let extractor = ArchiveExtractor(run: { path, arguments, timeout, environment in
            guard arguments.contains("-x"), let folder = arguments.firstIndex(of: "-C").map({ arguments[$0 + 1] }) else {
                return try await ArchiveReader.run(path, arguments, timeout, environment)
            }
            FileManager.default.createFile(atPath: folder + (written == nil ? "/other.txt" : "/helloworld.txt"), contents: Data((written ?? "").utf8))
            return .init(status: 0, output: "", errorOutput: "")
        })
        try await expectRefusal(.damaged, extractor: extractor) { try $0.copy("rar5-stored.rar") }
    }

    /// Hard links share their contents on disk, so they add nothing to the written size.
    @Test func hardLinksAreCountedOnce() async throws {
        let work = try ArchiveWorkspace()
        defer { work.remove() }
        let contents = Data(count: Int(ArchiveExtractor.sizeTolerance) + 1_000_000)
        let archive = try work.write([.init(name: "a", contents: contents), .init(name: "b", redirection: (kind: 4, target: "a")),
                                      .init(name: "c", redirection: (kind: 4, target: "a"))])
        _ = try await extractor.extract(archive, into: work.destination)
        #expect(try work.results().count == 4)
    }

    /// What went wrong around the reader says nothing about the archive.
    @Test(arguments: [(1, "bsdtar: could not chdir to '/tmp/contents'\n\n", "bsdtar: could not chdir to '/tmp/contents'."),
                      (1, "a.txt: Can't create 'a.txt': Permission denied\nbsdtar: Error exit delayed from previous errors.",
                       "a.txt: Can't create 'a.txt': Permission denied."),
                      (1, "cat: /Volumes/Disk/a.part2.rar: Device not configured\na.txt: File CRC error: Inappropriate file type or format",
                       "cat: /Volumes/Disk/a.part2.rar: Device not configured."),
                      (143, "", "bsdtar 143."), (254, "bash: fork: Resource temporarily unavailable", "bsdtar 254, bash: fork: Resource temporarily unavailable.")])
    func aProblemOutsideTheArchiveIsNotCalledDamage(status: Int32, message: String, reason: String) async throws {
        let extractor = ArchiveExtractor(run: { _, _, _, _ in .init(status: status, output: "", errorOutput: message) })
        try await expectRefusal(.unexpected(reason), extractor: extractor) { try $0.copy("rar5-stored.rar") }
    }

    /// A disk ejected on the way takes every part with it: bsdtar then reads an empty stream, and calls that a success.
    @Test(arguments: ["-t", "-x"]) func partsThatAllDisappearAreNotCalledDamage(step: String) async throws {
        let work = try ArchiveWorkspace()
        defer { work.remove() }
        let parts = ["rar5-parts.part01.rar", "rar5-parts.part02.rar"]
        let archive = try parts.map { try work.copy($0) }[0]
        let extractor = ArchiveExtractor(run: { path, arguments, timeout, environment in
            if arguments.contains(step) { for part in parts { try FileManager.default.removeItem(at: work.source.appendingPathComponent(part)) } }
            return try await ArchiveReader.run(path, arguments, timeout, environment)
        })
        await #expect(throws: ArchiveExtractionError.unexpected("cat: \(archive.path): No such file or directory.")) {
            try await extractor.extract(archive, into: work.destination)
        }
        #expect(try work.results().isEmpty)
    }

    @Test func anUnknownErrorIsNotCalledDamage() async throws {
        let error = POSIXError(.EAGAIN)
        let extractor = ArchiveExtractor(run: { _, _, _, _ in throw error })
        try await expectRefusal(.unexpected(error.localizedDescription), extractor: extractor) { try $0.copy("rar5-stored.rar") }
    }

    /// The reader's messages start with the name of the file they are about.
    @Test(arguments: [("encrypted unsupported notes.txt: Checksum error: CRC32: Inappropriate file type or format", ArchiveExtractionError.damaged),
                      ("cat: File CRC error: Inappropriate file type or format\ncat: stdout: Broken pipe", .damaged),
                      ("bsdtar: Declared dictionary size is not supported.", .unsupported),
                      ("a.txt: Parsing filters is unsupported.: Inappropriate file type or format", .unsupported)])
    func aFileNameDoesNotDecideTheReason(message: String, expected: ArchiveExtractionError) async throws {
        let extractor = ArchiveExtractor(run: { _, _, _, _ in .init(status: 1, output: "", errorOutput: message) })
        try await expectRefusal(expected, extractor: extractor) { try $0.copy("rar5-stored.rar") }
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
                return try await ArchiveReader.run(path, arguments, timeout, environment)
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
            let result = try await ArchiveReader.run(path, arguments, timeout, environment)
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

@Suite struct ArchiveReaderLifetimeTests {
    /// MacPocket holds the reader's standard input open; when it is gone, the reader has to end by itself.
    @Test(.timeLimit(.minutes(1)), arguments: [1, 2]) func theReaderEndsWithTheApp(parts: Int) async throws {
        let work = try ArchiveWorkspace()
        defer { work.remove() }
        // Opening a pipe nobody writes to never returns.
        let archive = work.source.appendingPathComponent("a.rar")
        #expect(mkfifo(archive.path, 0o600) == 0)
        let command = try ArchiveReader(volumes: Array(repeating: archive, count: parts), staging: work.root).command(["-t"])
        let process = Process(), lifeline = Pipe()
        process.executableURL = URL(fileURLWithPath: command.path)
        process.arguments = command.arguments
        process.standardInput = lifeline.fileHandleForReading
        process.standardOutput = FileHandle.nullDevice
        process.standardError = FileHandle.nullDevice
        let ended = AsyncStream<Void>.makeStream()
        process.terminationHandler = { _ in ended.continuation.finish() }
        try process.run()
        #expect(process.isRunning)
        try lifeline.fileHandleForWriting.close()
        for await _ in ended.stream {}
        // Its status says nothing: when `cat` ends first, bsdtar takes the end of its input for an empty archive and
        // succeeds. Nobody is left to read the result.
    }
}

@Suite struct StagingFolderTests {
    /// Folders whose lock is free were left by a crash; one that is locked, or not ours, stays.
    @Test func onlyAbandonedFoldersAreRemoved() throws {
        let work = try ArchiveWorkspace()
        defer { work.remove() }
        let files = FileManager.default
        func folder(_ name: String, marked: Bool) throws -> URL {
            let url = work.root.appendingPathComponent(name)
            try files.createDirectory(at: url.appendingPathComponent("contents/locked"), withIntermediateDirectories: true)
            if marked { try Data().write(to: url.appendingPathComponent(StagingFolder.ownerFileName)) }
            return url
        }
        let abandoned = try folder("NSIRD_MacPocket_a", marked: true), running = try folder(".MacPocket-b", marked: true)
        let foreign = try folder("NSIRD_Other_c", marked: false), named = try folder("Belgeler", marked: true)
        chmod(abandoned.path + "/contents/locked", 0)
        let lock = open(running.appendingPathComponent(StagingFolder.ownerFileName).path, O_RDWR | O_EXLOCK)
        defer { close(lock) }

        StagingFolder.removeAbandoned(in: work.root)
        #expect(!files.fileExists(atPath: abandoned.path))
        for kept in [running, foreign, named] { #expect(files.fileExists(atPath: kept.path)) }
    }

    /// Two MacPockets extract at the same time: one looks for abandoned folders while the other makes its own.
    @Test func aFolderIsNotTakenForAbandonedWhileItIsMade() throws {
        let work = try ArchiveWorkspace()
        defer { work.remove() }
        let made = Mutex(false)
        defer { made.withLock { $0 = true } }
        // Threads of their own: the search runs until the folders are made, which would keep Swift's tasks waiting.
        for _ in 0..<3 {
            Thread { while !made.withLock({ $0 }) { StagingFolder.removeAbandoned(in: work.root) } }.start()
        }
        var lost = 0
        for index in 0..<1_000 {
            let folder = work.root.appendingPathComponent("NSIRD_MacPocket_\(index)")
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: false)
            let owner = StagingFolder.markOwned(folder)
            defer { close(owner) }
            if (try? FileManager.default.removeItem(at: folder)) == nil { lost += 1 }
        }
        #expect(lost == 0)
    }

    @Test func aFolderInUseIsLockedUntilItIsRemoved() throws {
        let work = try ArchiveWorkspace()
        defer { work.remove() }
        let staging = try StagingFolder(for: work.destination)
        StagingFolder.removeAbandoned(in: staging.url.deletingLastPathComponent())
        #expect(FileManager.default.fileExists(atPath: staging.contents.path))
        staging.remove()
        #expect(!FileManager.default.fileExists(atPath: staging.url.path))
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
        #expect(listing.items.map(\.kind) == [.folder, .file, .file, .link] && listing.contentBytes == 5_000)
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

    /// A combining mark joins the character before it, which hides a slash from comparisons by character.
    @Test func combiningMarksHideNothing() throws {
        let line = "-rw-r--r--  0 0      0           1 Apr 17  2019 "
        #expect(throws: ArchiveExtractionError.unsafeContents) { try ArchiveListing(output: line + "../\u{301}out") }
        #expect(throws: ArchiveExtractionError.unsafeContents) { try ArchiveListing(output: line + "/\u{301}out") }
        #expect(try ArchiveListing(output: line + "\u{301}name").items.count == 1)
        #expect(!ArchivePathSafety.linkStaysInside(target: "../\u{301}x", depth: 0))
        #expect(!ArchivePathSafety.linkStaysInside(target: "/\u{301}x", depth: 3))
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
