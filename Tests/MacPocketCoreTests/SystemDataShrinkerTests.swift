import Darwin
import Foundation
import os
import Testing
@testable import MacPocketCore

@Suite(.serialized) struct SystemDataShrinkerTests {
    private func makeRoot() throws -> URL {
        let base = try #require(existingCanonicalPath(FileManager.default.temporaryDirectory))
        let root = URL(fileURLWithPath: base).appending(path: "system-data-shrink-\(UUID().uuidString)", directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        return root
    }

    private func text(_ megabytes: Double, _ seed: String = "func shrink() { return compress(value) }\n") -> Data {
        Data(String(repeating: seed, count: Int(megabytes * 1_000_000) / seed.utf8.count).utf8)
    }

    private func isCompressed(_ path: String) -> Bool { var info = stat(); return lstat(path, &info) == 0 && info.st_flags & UInt32(UF_COMPRESSED) != 0 }
    private func inode(_ path: String) -> UInt64 { var info = stat(); return lstat(path, &info) == 0 ? UInt64(info.st_ino) : 0 }
    private func blocks(_ path: String) -> Int64 { var info = stat(); return lstat(path, &info) == 0 ? Int64(info.st_blocks) * 512 : -1 }

    /// A shrinker whose clock is two hours ahead, so freshly written fixture files count as old (the real
    /// quiet period is ten minutes).
    private func shrinker(available: Int64? = 1_000_000_000_000, busy: [String] = [], concurrency: Int = 3,
                          run: SystemDataShrinker.CommandRunner? = nil,
                          swap: @escaping SystemDataShrinker.NameSwapper = SystemDataShrinker.liveSwap) -> SystemDataShrinker {
        SystemDataShrinker(run: run ?? SystemDataShrinker.liveRunner, availableBytes: { _ in available }, busyTools: { _ in busy },
                           now: { Date().addingTimeInterval(7_200) }, concurrency: concurrency, swapNames: swap)
    }

    private func leftovers(_ root: URL) -> [String] {
        var found: [String] = []
        let walker = FileManager.default.enumerator(atPath: root.path)
        while let path = walker?.nextObject() as? String { if path.contains(SystemDataShrinker.temporaryMarker) { found.append(path) } }
        return found
    }

    @Test func compressesInPlaceAndKeepsContentPermissionsLinksAndDates() async throws {
        let root = try makeRoot()
        defer { try? FileManager.default.removeItem(at: root) }
        let folder = root.appending(path: "target", directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: folder.appending(path: "deps/inner"), withIntermediateDirectories: true)
        let big = text(8), mid = text(2, "mid file with repeated source text\n")
        try big.write(to: folder.appending(path: "deps/big.rlib"))
        try mid.write(to: folder.appending(path: "deps/inner/mid.rmeta"))
        try text(3).write(to: folder.appending(path: "deps/pair-a.o"))
        try FileManager.default.linkItem(at: folder.appending(path: "deps/pair-a.o"), to: folder.appending(path: "deps/inner/pair-b.o"))
        try Data("#!/bin/sh\necho ok\n".utf8).write(to: folder.appending(path: "run.sh"))
        try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: folder.appending(path: "run.sh").path)
        try FileManager.default.createSymbolicLink(atPath: folder.appending(path: "link").path, withDestinationPath: "run.sh")
        let old = Date(timeIntervalSince1970: 1_700_000_000)
        try FileManager.default.setAttributes([.modificationDate: old], ofItemAtPath: folder.appending(path: "deps/big.rlib").path)
        let canonical = try #require(existingCanonicalPath(folder))
        let before = blocks(folder.appending(path: "deps/big.rlib").path)

        let result = try await shrinker().shrink(folder: canonical)

        #expect(result.filesCompressed == 3, "big, mid and the hard-linked pair (one inode)")
        #expect(result.savedBytes > 8_000_000, "text compresses by far more than that")
        #expect(isCompressed(folder.appending(path: "deps/big.rlib").path))
        #expect(blocks(folder.appending(path: "deps/big.rlib").path) < before / 3)
        #expect(try Data(contentsOf: folder.appending(path: "deps/big.rlib")) == big)
        #expect(try Data(contentsOf: folder.appending(path: "deps/inner/mid.rmeta")) == mid)
        let a = folder.appending(path: "deps/pair-a.o").path, b = folder.appending(path: "deps/inner/pair-b.o").path
        #expect(inode(a) == inode(b), "the hard link inside the folder survives, now pointing at the one compressed copy")
        #expect(isCompressed(a) && isCompressed(b))
        var info = stat()
        lstat(a, &info)
        #expect(info.st_nlink == 2)
        #expect(try FileManager.default.attributesOfItem(atPath: folder.appending(path: "run.sh").path)[.posixPermissions] as? Int == 0o755)
        #expect(try FileManager.default.destinationOfSymbolicLink(atPath: folder.appending(path: "link").path) == "run.sh")
        let modified = try #require(try FileManager.default.attributesOfItem(atPath: folder.appending(path: "deps/big.rlib").path)[.modificationDate] as? Date)
        #expect(Int(modified.timeIntervalSince1970) == 1_700_000_000, "dates survive")
        #expect(leftovers(root).isEmpty)
    }

    @Test func filesSharedWithTheOutsideClonesSmallFreshAndAlreadyCompressedAreLeftAlone() async throws {
        let root = try makeRoot()
        defer { try? FileManager.default.removeItem(at: root) }
        let folder = root.appending(path: "target", directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        try text(4).write(to: folder.appending(path: "ok.bin"))
        try text(4).write(to: folder.appending(path: "external.bin"))
        try FileManager.default.linkItem(at: folder.appending(path: "external.bin"), to: root.appending(path: "outside-link.bin"))
        try text(4).write(to: root.appending(path: "clone-source.bin"))
        try FileManager.default.copyItem(at: root.appending(path: "clone-source.bin"), to: folder.appending(path: "clone.bin"))   // APFS clone
        try Data(count: 1_000).write(to: folder.appending(path: "tiny.bin"))
        try text(4).write(to: folder.appending(path: "fresh.bin"))
        try FileManager.default.setAttributes([.modificationDate: Date().addingTimeInterval(7_300)], ofItemAtPath: folder.appending(path: "fresh.bin").path)
        try text(4).write(to: folder.appending(path: "already.bin"))
        _ = try await shrinker().shrink(folder: try #require(existingCanonicalPath(folder)))
        let already = blocks(folder.appending(path: "already.bin").path)
        let inodes = ["external.bin", "clone.bin", "tiny.bin", "fresh.bin"].map { inode(folder.appending(path: $0).path) }

        #expect(["external.bin", "clone.bin", "tiny.bin", "fresh.bin"].map { inode(folder.appending(path: $0).path) } == inodes)
        for name in ["external.bin", "clone.bin", "tiny.bin", "fresh.bin"] { #expect(!isCompressed(folder.appending(path: name).path), "\(name)") }
        #expect(isCompressed(folder.appending(path: "ok.bin").path))
        #expect(blocks(folder.appending(path: "already.bin").path) == already)
        #expect(try Data(contentsOf: root.appending(path: "outside-link.bin")) == text(4), "the outside link still reads fine")
    }

    @Test func aSecondRunHasNothingLeftToDo() async throws {
        let root = try makeRoot()
        defer { try? FileManager.default.removeItem(at: root) }
        let folder = root.appending(path: "target", directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        try text(4).write(to: folder.appending(path: "a.bin"))
        let canonical = try #require(existingCanonicalPath(folder))
        _ = try await shrinker().shrink(folder: canonical)
        await #expect(throws: SystemDataShrinkError.nothingToShrink) { try await shrinker().shrink(folder: canonical) }
    }

    @Test func incompressibleDataIsLeftExactlyAsItWas() async throws {
        let root = try makeRoot()
        defer { try? FileManager.default.removeItem(at: root) }
        let folder = root.appending(path: "target", directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        var bytes = [UInt8](repeating: 0, count: 3_000_000)
        for index in bytes.indices { bytes[index] = UInt8.random(in: 0...255) }
        try Data(bytes).write(to: folder.appending(path: "random.bin"))
        let before = inode(folder.appending(path: "random.bin").path)
        let result = try await shrinker().shrink(folder: try #require(existingCanonicalPath(folder)))
        #expect(result.filesCompressed == 0 && result.savedBytes == 0)
        #expect(inode(folder.appending(path: "random.bin").path) == before)
        #expect(leftovers(root).isEmpty)
    }

    @Test func aRunningBuildToolBlocksEverythingBeforeAnyFileIsTouched() async throws {
        let root = try makeRoot()
        defer { try? FileManager.default.removeItem(at: root) }
        let folder = root.appending(path: "target", directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        try text(4).write(to: folder.appending(path: "a.bin"))
        await #expect(throws: SystemDataShrinkError.busy(["cargo"])) { try await shrinker(busy: ["cargo"]).shrink(folder: try #require(existingCanonicalPath(folder))) }
        #expect(!isCompressed(folder.appending(path: "a.bin").path))
    }

    @Test func tooLittleSpaceForEvenOneCopyIsRefused() async throws {
        let root = try makeRoot()
        defer { try? FileManager.default.removeItem(at: root) }
        let folder = root.appending(path: "target", directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        try text(4).write(to: folder.appending(path: "a.bin"))
        await #expect(throws: SystemDataShrinkError.notEnoughSpace) { try await shrinker(available: 1_000).shrink(folder: try #require(existingCanonicalPath(folder))) }
    }

    @Test func aCorruptCopyStopsTheRunAndLeavesTheOriginalUntouched() async throws {
        let root = try makeRoot()
        defer { try? FileManager.default.removeItem(at: root) }
        let folder = root.appending(path: "target", directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let content = text(4)
        try content.write(to: folder.appending(path: "a.bin"))
        let original = inode(folder.appending(path: "a.bin").path)
        let source = folder.appending(path: "a.bin")
        let service = shrinker(concurrency: 1, run: { executable, arguments in
            let result = await SystemDataShrinker.liveRunner(executable, arguments)
            // A failing disk: the copy no longer matches the original, same size and dates.
            let mtime = (try? FileManager.default.attributesOfItem(atPath: source.path)[.modificationDate]) as? Date
            if let handle = try? FileHandle(forWritingTo: source) {
                try? handle.seek(toOffset: 2_000_000)
                try? handle.write(contentsOf: Data([0x00]))
                try? handle.close()
            }
            if let mtime { try? FileManager.default.setAttributes([.modificationDate: mtime], ofItemAtPath: source.path) }
            return result
        })
        await #expect { try await service.shrink(folder: try #require(existingCanonicalPath(folder))) } throws: { error in
            if case SystemDataShrinkError.verificationFailed = error { return true }
            return false
        }
        #expect(inode(folder.appending(path: "a.bin").path) == original)
        #expect(!isCompressed(source.path), "the original stays, uncompressed")
        #expect(leftovers(root).isEmpty)
        _ = content
    }

    @Test func aFileThatChangesWhileItIsBeingCompressedIsKept() async throws {
        let root = try makeRoot()
        defer { try? FileManager.default.removeItem(at: root) }
        let folder = root.appending(path: "target", directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        try text(4).write(to: folder.appending(path: "a.bin"))
        let source = folder.appending(path: "a.bin")
        let service = shrinker(concurrency: 1, run: { executable, arguments in
            let result = await SystemDataShrinker.liveRunner(executable, arguments)
            try? FileManager.default.setAttributes([.modificationDate: Date().addingTimeInterval(5)], ofItemAtPath: source.path)   // a build touches it
            return result
        })
        let result = try await service.shrink(folder: try #require(existingCanonicalPath(folder)))
        #expect(result.filesCompressed == 0)
        #expect(!isCompressed(source.path))
        #expect(leftovers(root).isEmpty)
    }

    @Test func estimateTellsTheSavingFromARealSampleWithoutChangingAnything() async throws {
        let root = try makeRoot()
        defer { try? FileManager.default.removeItem(at: root) }
        let folder = root.appending(path: "target", directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        for index in 0..<12 { try text(2, "line \(index) of repetitive compile output\n").write(to: folder.appending(path: "f\(index).rlib")) }
        let canonical = try #require(existingCanonicalPath(folder))
        let inodes = (0..<12).map { inode(folder.appending(path: "f\($0).rlib").path) }
        let estimate = try await shrinker().estimate(folder: canonical)
        #expect(estimate.candidateFiles == 12)
        #expect(estimate.sampleRatio > 0.5)
        #expect(estimate.estimatedSavedBytes > estimate.candidateBytes / 2)
        #expect(estimate.estimatedSeconds >= 0)
        #expect((0..<12).map { inode(folder.appending(path: "f\($0).rlib").path) } == inodes)
        #expect((0..<12).allSatisfy { !isCompressed(folder.appending(path: "f\($0).rlib").path) }, "estimating compresses nothing in the folder")
        let actual = try await shrinker().shrink(folder: canonical)
        let ratio = Double(estimate.estimatedSavedBytes) / Double(max(1, actual.savedBytes))
        #expect(ratio > 0.8 && ratio < 1.25, "the estimate (\(estimate.estimatedSavedBytes)) is close to what happened (\(actual.savedBytes))")
    }

    @Test func progressNeverGoesBackwardsAndEndsComplete() async throws {
        let root = try makeRoot()
        defer { try? FileManager.default.removeItem(at: root) }
        let folder = root.appending(path: "target", directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        for index in 0..<9 { try text(1, "progress \(index)\n").write(to: folder.appending(path: "f\(index).bin")) }
        let seen = Locked<[SystemDataShrinkProgress]>([])
        _ = try await shrinker().shrink(folder: try #require(existingCanonicalPath(folder)), progress: { reading in seen.mutate { $0.append(reading) } })
        let readings = seen.value
        #expect(readings.count == 9)
        #expect(readings.map(\.filesDone) == Array(1...9))
        #expect(readings.map(\.savedBytes) == readings.map(\.savedBytes).sorted())
        #expect(readings.last?.fraction == 1)
    }

    @Test func cancellingMidwayLeavesEveryFileEitherWholeOrCompressedAndNoTemporaries() async throws {
        let root = try makeRoot()
        defer { try? FileManager.default.removeItem(at: root) }
        let folder = root.appending(path: "target", directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        var contents: [String: Data] = [:]
        for index in 0..<40 { let data = text(1, "cancel \(index)\n"); contents["f\(index).bin"] = data; try data.write(to: folder.appending(path: "f\(index).bin")) }
        let canonical = try #require(existingCanonicalPath(folder))
        let task = Task { try await shrinker(concurrency: 2).shrink(folder: canonical) }
        try await Task.sleep(for: .milliseconds(120))
        task.cancel()
        _ = try? await task.value
        for (name, data) in contents { #expect(try Data(contentsOf: folder.appending(path: name)) == data, "\(name)") }
        #expect(leftovers(root).isEmpty)
    }

    @Test func staleTemporaryFilesFromACrashedRunAreCleanedUp() async throws {
        let root = try makeRoot()
        defer { try? FileManager.default.removeItem(at: root) }
        let folder = root.appending(path: "target", directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        try text(4).write(to: folder.appending(path: "a.bin"))
        let stale = folder.appending(path: ".a.bin\(SystemDataShrinker.temporaryMarker)deadbeef")
        try Data(count: 5_000).write(to: stale)
        try FileManager.default.setAttributes([.modificationDate: Date().addingTimeInterval(-86_400)], ofItemAtPath: stale.path)
        _ = try await shrinker().shrink(folder: try #require(existingCanonicalPath(folder)))
        #expect(!FileManager.default.fileExists(atPath: stale.path))
    }

    @Test func turkishAndEmojiNamesAreHandled() async throws {
        let root = try makeRoot()
        defer { try? FileManager.default.removeItem(at: root) }
        let folder = root.appending(path: "Proje Çalışması 📦", directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: folder.appending(path: "ığüşöç İĞÜŞÖÇ"), withIntermediateDirectories: true)
        let data = text(3, "çok tekrarlı içerik ığüşöç 📦\n")
        try data.write(to: folder.appending(path: "ığüşöç İĞÜŞÖÇ/büyük dosya 'tırnaklı'.txt"))
        let result = try await shrinker().shrink(folder: try #require(existingCanonicalPath(folder)))
        #expect(result.filesCompressed == 1)
        #expect(try Data(contentsOf: folder.appending(path: "ığüşöç İĞÜŞÖÇ/büyük dosya 'tırnaklı'.txt")) == data)
    }

    @Test func filesNamedLikeAppleDoubleMetadataAreCompressedAndKeepTheirAttributes() async throws {
        let root = try makeRoot()
        defer { try? FileManager.default.removeItem(at: root) }
        let folder = root.appending(path: "target", directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: folder.appending(path: "Model.mlmodelc"), withIntermediateDirectories: true)
        let lone = text(2, "unpaired dot-underscore file\n"), paired = text(2, "paired with weights.bin\n"), weights = text(2)
        try lone.write(to: folder.appending(path: "Model.mlmodelc/._metadata.json"))
        try paired.write(to: folder.appending(path: "Model.mlmodelc/._weights.bin"))
        try weights.write(to: folder.appending(path: "Model.mlmodelc/weights.bin"))
        let tagged = folder.appending(path: "Model.mlmodelc/weights.bin").path
        #expect(setxattr(tagged, "com.example.tag", "kept", 4, 0, 0) == 0)

        let result = try await shrinker().shrink(folder: try #require(existingCanonicalPath(folder)))

        #expect(result.filesCompressed == 3)
        #expect(isCompressed(folder.appending(path: "Model.mlmodelc/._metadata.json").path))
        #expect(try Data(contentsOf: folder.appending(path: "Model.mlmodelc/._metadata.json")) == lone)
        #expect(try Data(contentsOf: folder.appending(path: "Model.mlmodelc/._weights.bin")) == paired)
        #expect(try Data(contentsOf: folder.appending(path: "Model.mlmodelc/weights.bin")) == weights)
        var value = [CChar](repeating: 0, count: 8)
        #expect(getxattr(tagged, "com.example.tag", &value, value.count, 0, 0) == 4)
        #expect(leftovers(root).isEmpty)
    }

    @Test func aCopyMayGainAttributesButNeverLoseOne() {
        // Files written by build tools often carry no provenance attribute; the copy MacPocket writes gets one.
        #expect(SystemDataShrinker.copyKeepsAttributes(original: [], copy: ["com.apple.provenance"]))
        #expect(SystemDataShrinker.copyKeepsAttributes(original: ["com.example.tag"], copy: ["com.example.tag", "com.apple.provenance"]))
        #expect(!SystemDataShrinker.copyKeepsAttributes(original: [XATTR_RESOURCEFORK_NAME, "com.apple.provenance"], copy: ["com.apple.provenance"]))
        #expect(!SystemDataShrinker.copyKeepsAttributes(original: nil, copy: []))
        #expect(!SystemDataShrinker.copyKeepsAttributes(original: [], copy: nil))
    }

    @Test func aNamedPipeInTheFolderIsNeverOpened() async throws {
        let root = try makeRoot()
        defer { try? FileManager.default.removeItem(at: root) }
        let folder = root.appending(path: "target", directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let data = text(2)
        try data.write(to: folder.appending(path: "big.o"))
        let pipe = folder.appending(path: "daemon.pipe").path
        #expect(mkfifo(pipe, 0o600) == 0)
        // Only regular files are handed to ditto, so the pipe cannot make the run wait for a writer.
        let result = try await shrinker().shrink(folder: try #require(existingCanonicalPath(folder)))
        #expect(result.filesCompressed == 1)
        #expect(try Data(contentsOf: folder.appending(path: "big.o")) == data)
        var info = stat()
        #expect(lstat(pipe, &info) == 0 && info.st_mode & S_IFMT == S_IFIFO)
    }

    @Test func aFileWithAResourceForkIsLeftAlone() async throws {
        let root = try makeRoot()
        defer { try? FileManager.default.removeItem(at: root) }
        let folder = root.appending(path: "target", directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let file = folder.appending(path: "legacy.rsrc").path
        try text(2).write(to: URL(fileURLWithPath: file))
        #expect(setxattr(file, XATTR_RESOURCEFORK_NAME, "RSRC", 4, 0, 0) == 0)
        let before = inode(file)

        let result = try await shrinker().shrink(folder: try #require(existingCanonicalPath(folder)))

        #expect(result.filesCompressed == 0)
        #expect(inode(file) == before && !isCompressed(file))
        var fork = [CChar](repeating: 0, count: 8)
        #expect(getxattr(file, XATTR_RESOURCEFORK_NAME, &fork, fork.count, 0, 0) == 4, "the resource fork is still there")
        #expect(leftovers(root).isEmpty)
    }

    @Test func nonFoldersAndSymlinksAreRefused() async throws {
        let root = try makeRoot()
        defer { try? FileManager.default.removeItem(at: root) }
        let folder = root.appending(path: "target", directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        try text(1).write(to: folder.appending(path: "a.bin"))
        let link = root.appending(path: "link")
        try FileManager.default.createSymbolicLink(at: link, withDestinationURL: folder)
        await #expect(throws: SystemDataShrinkError.notAFolder) { try await shrinker().shrink(folder: link.path) }
        await #expect(throws: SystemDataShrinkError.notAFolder) { try await shrinker().shrink(folder: folder.appending(path: "a.bin").path) }
    }

    /// A name with a decomposed "ş" (two UTF-16 units, as Foundation stores it) padded to exactly this many
    /// UTF-16 units, the unit APFS and ditto limit a name in.
    private func name(units: Int) -> String {
        let suffix = ".bin", stem = String(repeating: "s\u{0327}", count: 20)
        return stem + String(repeating: "a", count: units - stem.utf16.count - suffix.utf16.count) + suffix
    }

    /// The compressed copy is written next to the file under a longer hidden name; a file whose name leaves no
    /// room for that is left alone instead of stopping the run.
    @Test func aFileWhoseNameIsTooLongForTheCopyIsSkipped() async throws {
        let root = try makeRoot()
        defer { try? FileManager.default.removeItem(at: root) }
        let folder = root.appending(path: "target", directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let fits = folder.appending(path: name(units: 235)), tooLong = folder.appending(path: name(units: 237))
        try text(4).write(to: fits)
        try text(4).write(to: tooLong)
        let canonical = try #require(existingCanonicalPath(folder))
        let original = inode(tooLong.path)

        let result = try await shrinker(concurrency: 1).shrink(folder: canonical)

        #expect(result.stoppedBy == nil)
        #expect(result.filesCompressed == 1)
        #expect(isCompressed(fits.path))
        #expect(!isCompressed(tooLong.path) && inode(tooLong.path) == original)
        #expect(leftovers(root).isEmpty)
    }

    /// Files already compressed stay compressed when a later one fails, so the run reports what it saved.
    @Test func aFailureAfterSomeFilesWereCompressedReportsThem() async throws {
        let root = try makeRoot()
        defer { try? FileManager.default.removeItem(at: root) }
        let folder = root.appending(path: "target", directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        try text(8).write(to: folder.appending(path: "first.bin"))   // the largest goes first
        try text(4).write(to: folder.appending(path: "second.bin"))
        let service = shrinker(concurrency: 1, run: { executable, arguments in
            if arguments.contains(where: { $0.hasSuffix("/second.bin") }) { return (1, "disk on fire") }
            return await SystemDataShrinker.liveRunner(executable, arguments)
        })

        let result = try await service.shrink(folder: try #require(existingCanonicalPath(folder)))

        #expect(result.stoppedBy == .toolFailed("disk on fire"))
        #expect(result.filesCompressed == 1)
        #expect(result.savedBytes > 4_000_000)
        #expect(isCompressed(folder.appending(path: "first.bin").path))
        #expect(!isCompressed(folder.appending(path: "second.bin").path))
        #expect(leftovers(root).isEmpty)
    }

    @Test func aFailingToolIsReportedAndLeavesNothingBehind() async throws {
        let root = try makeRoot()
        defer { try? FileManager.default.removeItem(at: root) }
        let folder = root.appending(path: "target", directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        try text(4).write(to: folder.appending(path: "a.bin"))
        await #expect(throws: SystemDataShrinkError.toolFailed("boom")) { try await shrinker(run: { _, _ in (1, "boom") }).shrink(folder: try #require(existingCanonicalPath(folder))) }
        #expect(leftovers(root).isEmpty)
    }

    @Test func largeFilesAreComparedOverTheirWholeLength() throws {
        let root = try makeRoot()
        defer { try? FileManager.default.removeItem(at: root) }
        let size = 150_000_000   // above the full-compare limit
        var bytes = Data(count: size)
        for index in stride(from: 0, to: size, by: 4_096) { bytes[index] = UInt8(truncatingIfNeeded: index / 4_096) }
        let a = root.appending(path: "a"), b = root.appending(path: "b"), c = root.appending(path: "c")
        try bytes.write(to: a)
        try bytes.write(to: b)
        var damaged = bytes
        damaged[size - 10] ^= 0xFF
        try damaged.write(to: c)
        #expect(try SystemDataShrinker.contentsMatch(a.path, b.path, size: Int64(size)))
        #expect(try !SystemDataShrinker.contentsMatch(a.path, c.path, size: Int64(size)), "tail damage is caught")
    }

    private func candidate(_ paths: [String]) throws -> SystemDataShrinker.Candidate {
        var info = stat()
        try #require(lstat(paths[0], &info) == 0)
        return .init(paths: paths, inode: UInt64(info.st_ino), size: Int64(info.st_size), blocksBytes: Int64(info.st_blocks) * 512,
                     modified: Int64(info.st_mtimespec.tv_sec))
    }

    @Test func theComparisonStopsWhenItsTaskIsCancelled() async throws {
        let root = try makeRoot()
        defer { try? FileManager.default.removeItem(at: root) }
        let first = root.appending(path: "a.bin"), second = root.appending(path: "b.bin")
        let content = text(1)
        for file in [first, second] { try content.write(to: file) }
        let comparison = Task {
            withUnsafeCurrentTask { $0?.cancel() }
            return try SystemDataShrinker.contentsMatch(first.path, second.path, size: Int64(content.count))
        }
        await #expect(throws: CancellationError.self) { try await comparison.value }
    }

    /// Stopping once the copy is made: the original stays, without an error.
    @Test func cancellingAfterTheCopyIsMadeKeepsTheOriginal() async throws {
        let root = try makeRoot()
        defer { try? FileManager.default.removeItem(at: root) }
        let file = root.appending(path: "a.bin").path
        try text(8).write(to: URL(fileURLWithPath: file))
        let original = inode(file)
        let service = shrinker(run: { executable, arguments in
            let result = await SystemDataShrinker.liveRunner(executable, arguments)
            withUnsafeCurrentTask { $0?.cancel() }
            return result
        })
        let candidate = try candidate([file])
        let outcome = await Task { await service.compress(candidate) }.value
        guard case .skipped = outcome else { Issue.record("not skipped: \(outcome)"); return }
        #expect(inode(file) == original && !isCompressed(file))
        #expect(leftovers(root).isEmpty)
    }

    /// Replacing only some names of a file would split it in two and free nothing.
    @Test func aFileWithANameInAReadOnlyFolderStaysWhole() async throws {
        let root = try makeRoot()
        let locked = root.appending(path: "read-only", directoryHint: .isDirectory)
        defer {
            chmod(locked.path, 0o755)
            try? FileManager.default.removeItem(at: root)
        }
        try FileManager.default.createDirectory(at: locked, withIntermediateDirectories: true)
        let first = root.appending(path: "a.js").path, second = locked.appending(path: "b.js").path
        try text(2).write(to: URL(fileURLWithPath: first))
        try FileManager.default.linkItem(atPath: first, toPath: second)
        var info = stat()
        try #require(lstat(first, &info) == 0)
        try #require(chmod(locked.path, 0o555) == 0)

        let outcome = await shrinker().compress(.init(paths: [first, second], inode: UInt64(info.st_ino), size: Int64(info.st_size),
                                                     blocksBytes: Int64(info.st_blocks) * 512, modified: Int64(info.st_mtimespec.tv_sec)))
        guard case .skipped = outcome else { Issue.record("not skipped: \(outcome)"); return }
        #expect(inode(first) == inode(second), "still one file")
        #expect(!isCompressed(first))
        #expect(leftovers(root).isEmpty)
    }

    /// One file under three names; `failing` are the swaps, counted from 0, that do not work.
    private func shrinkThreeNames(failing: Set<Int>, swap: @escaping SystemDataShrinker.NameSwapper = SystemDataShrinker.liveSwap) async throws -> (error: SystemDataShrinkError?, names: [String], original: UInt64, root: URL, content: Data) {
        let root = try makeRoot()
        let content = text(2)
        let names = ["a.js", "b.js", "c.js"].map { root.appending(path: $0).path }
        try content.write(to: URL(fileURLWithPath: names[0]))
        for name in names.dropFirst() { try FileManager.default.linkItem(atPath: names[0], toPath: name) }
        let original = inode(names[0])
        let calls = OSAllocatedUnfairLock(initialState: 0)
        let service = shrinker(swap: { first, second in
            let call = calls.withLock { count in defer { count += 1 }; return count }
            return failing.contains(call) ? EIO : swap(first, second)
        })
        do {
            _ = try await service.shrink(folder: root.path)
            return (nil, names, original, root, content)
        } catch let error as SystemDataShrinkError { return (error, names, original, root, content) }
    }

    @Test(arguments: [0, 1, 2]) func aNameThatCannotBeReplacedPutsTheWholeFileBack(step: Int) async throws {
        let run = try await shrinkThreeNames(failing: [step])
        defer { try? FileManager.default.removeItem(at: run.root) }
        #expect(run.error == .notReplaced(path: run.names[step], reason: String(cString: strerror(EIO))))
        for name in run.names {
            #expect(inode(name) == run.original)
            #expect(try Data(contentsOf: URL(fileURLWithPath: name)) == run.content)
        }
        #expect(leftovers(run.root).isEmpty)
    }

    /// The swaps go forward 0, 1, 2; after a failure they are undone from the last one back.
    @Test(arguments: [([1, 2], [0]), ([2, 3], [1]), ([2, 4], [0]), ([2, 3, 4], [0, 1])] as [(Set<Int>, [Int])])
    func aFailedUndoNamesTheFilesThatAreNowSeparate(failing: Set<Int>, split: [Int]) async throws {
        let run = try await shrinkThreeNames(failing: failing)
        defer { try? FileManager.default.removeItem(at: run.root) }
        #expect(run.error == .split(split.map { run.names[$0] }))
        for (index, name) in run.names.enumerated() {
            #expect((inode(name) == run.original) == !split.contains(index))
            #expect(try Data(contentsOf: URL(fileURLWithPath: name)) == run.content)
        }
        #expect(leftovers(run.root).isEmpty)
    }

    /// Another program saves a new file under one of the names just before its turn.
    @Test func aNameSavedAnewMeanwhileKeepsItsNewContent() async throws {
        let root = try makeRoot()
        defer { try? FileManager.default.removeItem(at: root) }
        let content = text(2), newer = Data("new version".utf8)
        let first = root.appending(path: "a.js"), second = root.appending(path: "b.js")
        try content.write(to: first)
        try FileManager.default.linkItem(at: first, to: second)
        let original = inode(first.path)
        let service = shrinker(swap: { hidden, name in
            if name == second.path, (try? Data(contentsOf: second)) == content { try? newer.write(to: second, options: .atomic) }
            return SystemDataShrinker.liveSwap(hidden, name)
        })
        await #expect(throws: SystemDataShrinkError.self) { try await service.shrink(folder: root.path) }
        #expect(try Data(contentsOf: second) == newer)
        #expect(try Data(contentsOf: first) == content && inode(first.path) == original)
        #expect(leftovers(root).isEmpty)
    }

    /// The new file came out in the swap and cannot go back: it stays on disk under a name the message gives.
    @Test(arguments: [0, 1]) func aNameSavedAnewMeanwhileIsNeverDeleted(position: Int) async throws {
        let root = try makeRoot()
        defer { try? FileManager.default.removeItem(at: root) }
        let content = text(2), newer = Data("new version".utf8)
        let names = ["a.js", "b.js"].map { root.appending(path: $0) }
        try content.write(to: names[0])
        try FileManager.default.linkItem(at: names[0], to: names[1])
        let calls = OSAllocatedUnfairLock(initialState: 0)
        let service = shrinker(swap: { hidden, name in
            let call = calls.withLock { count in defer { count += 1 }; return count }
            if call == position { try? newer.write(to: names[position], options: .atomic) }
            return call > position ? EIO : SystemDataShrinker.liveSwap(hidden, name)
        })
        var problem: SystemDataShrinkError?
        do { _ = try await service.shrink(folder: root.path) } catch let error as SystemDataShrinkError { problem = error }
        let kept = try FileManager.default.contentsOfDirectory(atPath: root.path)
            .first { try Data(contentsOf: root.appending(path: $0)) == newer }
        let keptName = try #require(kept, "the other program's file is still on disk")
        #expect(problem?.localizedDescription.contains(keptName) == true)
        for name in names { #expect(try Data(contentsOf: name) == content) }
        #expect(leftovers(root).isEmpty)
    }

    /// How a file with three names is changed by another program while its names are being put back.
    enum MeanwhileChange: CaseIterable { case savedAnewDuringTheUndo, appendedBeforeTheUndo }

    /// Putting the names back must not take another program's newer content with it.
    @Test(arguments: MeanwhileChange.allCases, [true, false])
    func contentSavedWhileTheNamesArePutBackIsKeptAndNamed(change: MeanwhileChange, volumeSwapsNames: Bool) async throws {
        let root = try makeRoot()
        defer { try? FileManager.default.removeItem(at: root) }
        let content = text(2), added = Data("newer version".utf8)
        let names = ["a.js", "b.js", "c.js"].map { root.appending(path: $0) }
        try content.write(to: names[0])
        for name in names.dropFirst() { try FileManager.default.linkItem(at: names[0], to: name) }
        let calls = OSAllocatedUnfairLock(initialState: 0)
        let service = shrinker(swap: { hidden, name in
            switch (calls.withLock { count in defer { count += 1 }; return count }, change) {
            case (1, .savedAnewDuringTheUndo): return EIO
            case (1, .appendedBeforeTheUndo):
                guard let file = try? FileHandle(forWritingTo: names[0]) else { return EIO }
                defer { try? file.close() }
                _ = try? file.seekToEnd()
                try? file.write(contentsOf: added)
                return EIO
            case (2, .savedAnewDuringTheUndo): try? added.write(to: names[0], options: .atomic)
            default: break
            }
            return volumeSwapsNames ? SystemDataShrinker.liveSwap(hidden, name) : Self.swapWithoutSupport(hidden, name)
        })
        var problem: SystemDataShrinkError?
        do { _ = try await service.shrink(folder: root.path) } catch let error as SystemDataShrinkError { problem = error }

        let newer = change == .savedAnewDuringTheUndo ? added : content + added
        let kept = try FileManager.default.contentsOfDirectory(atPath: root.path).first { try Data(contentsOf: root.appending(path: $0)) == newer }
        let keptName = try #require(kept, "the newer content is still on disk")
        #expect(problem?.localizedDescription.contains(keptName) == true, "\(String(describing: problem))")
        for name in names.dropFirst() { #expect(try Data(contentsOf: name) == content) }
        #expect(leftovers(root).isEmpty)
    }

    /// Mac OS Extended drives cannot exchange two names in one step.
    private static let swapWithoutSupport: SystemDataShrinker.NameSwapper = { first, second in
        SystemDataShrinker.exchangeNames(first, second) { _, _ in ENOTSUP }
    }

    @Test func filesShrinkOnADriveThatCannotSwapNames() async throws {
        let root = try makeRoot()
        defer { try? FileManager.default.removeItem(at: root) }
        let content = text(2)
        let names = ["a.js", "b.js", "c.js"].map { root.appending(path: $0) }, single = root.appending(path: "single.js")
        try content.write(to: names[0])
        for name in names.dropFirst() { try FileManager.default.linkItem(at: names[0], to: name) }
        try content.write(to: single)
        let result = try await shrinker(swap: Self.swapWithoutSupport).shrink(folder: root.path)
        #expect(result.filesCompressed == 2 && result.stoppedBy == nil)
        #expect(Set(names.map { inode($0.path) }).count == 1, "still one file")
        for name in names + [single] {
            #expect(isCompressed(name.path))
            #expect(try Data(contentsOf: name) == content)
        }
        #expect(leftovers(root).isEmpty)
    }

    @Test func aFileIsPutBackOnADriveThatCannotSwapNames() async throws {
        let run = try await shrinkThreeNames(failing: [2], swap: Self.swapWithoutSupport)
        defer { try? FileManager.default.removeItem(at: run.root) }
        #expect(run.error == .notReplaced(path: run.names[2], reason: String(cString: strerror(EIO))))
        for name in run.names { #expect(inode(name) == run.original) }
        #expect(leftovers(run.root).isEmpty)
    }

    /// A newer file no numbered name was free for must not look like a copy a stopped run left behind.
    @Test func aKeptFileIsNotTakenForALeftoverLater() async throws {
        let root = try makeRoot()
        defer { try? FileManager.default.removeItem(at: root) }
        let content = text(2), newer = Data("newer version".utf8)
        let names = ["a.js", "b.js"].map { root.appending(path: $0) }
        try content.write(to: names[0])
        try FileManager.default.linkItem(at: names[0], to: names[1])
        for number in 2...99 { try Data("x".utf8).write(to: root.appending(path: "a (\(number)).js")) }
        let calls = OSAllocatedUnfairLock(initialState: 0)
        let service = shrinker(swap: { hidden, name in
            guard calls.withLock({ count in defer { count += 1 }; return count }) == 0 else { return EIO }
            try? newer.write(to: names[0], options: .atomic)
            return SystemDataShrinker.liveSwap(hidden, name)
        })
        _ = try? await service.shrink(folder: root.path)
        #expect(leftovers(root).isEmpty)
        _ = try? await shrinker().shrink(folder: root.path)
        #expect(try FileManager.default.contentsOfDirectory(atPath: root.path).contains { try Data(contentsOf: root.appending(path: $0)) == newer })
    }

    /// A file left split is reported even when another problem came first.
    @Test func aSplitFileIsNamedAfterAnEarlierProblem() async throws {
        let root = try makeRoot()
        defer { try? FileManager.default.removeItem(at: root) }
        try text(8).write(to: root.appending(path: "large.bin"))
        let first = root.appending(path: "a.js").path
        try text(2).write(to: URL(fileURLWithPath: first))
        try FileManager.default.linkItem(atPath: first, toPath: root.appending(path: "b.js").path)
        let largeFailed = OSAllocatedUnfairLock(initialState: false)
        let calls = OSAllocatedUnfairLock(initialState: 0)
        let service = shrinker(concurrency: 2, run: { executable, arguments in
            if arguments.contains(where: { $0.hasSuffix("/large.bin") }) { largeFailed.withLock { $0 = true }; return (1, "disk on fire") }
            while !largeFailed.withLock({ $0 }) { await Task.yield() }
            try? await Task.sleep(for: .milliseconds(100))
            return await SystemDataShrinker.liveRunner(executable, arguments)
        }, swap: { hidden, name in
            calls.withLock { count in defer { count += 1 }; return count } == 0 ? SystemDataShrinker.liveSwap(hidden, name) : EIO
        })
        await #expect(throws: SystemDataShrinkError.split([first])) { try await service.shrink(folder: root.path) }
    }

    /// The original is replaced after this check, so content that cannot be read is never taken for the same.
    @Test func oneDifferentByteAnywhereInALargeFileCounts() throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("shrink-large-" + UUID().uuidString)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: false)
        defer { try? FileManager.default.removeItem(at: folder) }
        // Sparse, so neither file takes room on the disk.
        let size: Int64 = 130_000_000, original = folder.appendingPathComponent("a"), copy = folder.appendingPathComponent("b")
        for file in [original, copy] {
            #expect(FileManager.default.createFile(atPath: file.path, contents: nil))
            let handle = try FileHandle(forWritingTo: file)
            try handle.truncate(atOffset: UInt64(size))
            try handle.close()
        }
        #expect(try SystemDataShrinker.contentsMatch(original.path, copy.path, size: size))
        let handle = try FileHandle(forWritingTo: copy)
        try handle.seek(toOffset: 40_000_000)
        try handle.write(contentsOf: Data([1]))
        try handle.close()
        #expect(try !SystemDataShrinker.contentsMatch(original.path, copy.path, size: size))
    }

    @Test func contentThatCannotBeReadIsNotAMatch() throws {
        let folder = FileManager.default.temporaryDirectory.appending(path: "shrink-unreadable-\(UUID().uuidString)", directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        // Both reads past the end come back empty, which once made two unread parts look equal.
        let short = folder.appending(path: "short")
        try Data(count: 10).write(to: short)
        #expect(try !SystemDataShrinker.contentsMatch(short.path, short.path, size: 100_000))
    }
}

@Suite struct BuildActivityTests {
    @Test func aBuildToolRunningInsideAFolderIsFoundAndOneElsewhereIsNot() throws {
        let base = try #require(existingCanonicalPath(FileManager.default.temporaryDirectory))
        let root = URL(fileURLWithPath: base).appending(path: "system-data-busy-\(UUID().uuidString)", directoryHint: .isDirectory)
        let project = root.appending(path: "project/target", directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: project, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }
        // A copy of sleep that calls itself "cargo", started inside the project, stands in for a running
        // build.
        let fake = root.appending(path: "cargo")
        try FileManager.default.copyItem(at: URL(fileURLWithPath: "/bin/sleep"), to: fake)
        let signer = Process()   // a copied system binary only runs once it is signed again
        signer.executableURL = URL(fileURLWithPath: "/usr/bin/codesign")
        signer.arguments = ["--force", "-s", "-", fake.path]
        signer.standardError = FileHandle.nullDevice
        try signer.run()
        signer.waitUntilExit()
        let process = Process()
        process.executableURL = fake
        process.arguments = ["30"]
        process.currentDirectoryURL = project.deletingLastPathComponent()
        try process.run()
        defer { process.terminate(); process.waitUntilExit() }
        usleep(300_000)
        #expect(BuildActivity.runningTools(under: project.deletingLastPathComponent().path) == ["cargo"])
        #expect(BuildActivity.runningTools(under: project.path).isEmpty, "its working directory is the project, not the target below it")
        #expect(BuildActivity.runningTools(under: root.appending(path: "somewhere-else").path).isEmpty)
        #expect(BuildActivity.runningTools(under: root.path) == ["cargo"], "a parent folder covers it")
    }

    @Test func aProcessIsFoundWhenTheFolderIsSpelledInAnotherCase() throws {
        let base = try #require(existingCanonicalPath(FileManager.default.temporaryDirectory))
        let root = URL(fileURLWithPath: base).appending(path: "system-data-case-\(UUID().uuidString)", directoryHint: .isDirectory)
        let project = root.appending(path: "DevProject", directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: project, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/bin/sleep")
        process.arguments = ["30"]
        process.currentDirectoryURL = project
        try process.run()
        defer { process.terminate(); process.waitUntilExit() }
        usleep(300_000)
        // The disk ignores case, so a project root spelled `devproject` is the same folder the process works in.
        let spelledDifferently = root.appending(path: "devproject").path
        #expect(BuildActivity.listedTools(under: spelledDifferently, toolNames: nil)?.contains("sleep") == true)
    }
}
