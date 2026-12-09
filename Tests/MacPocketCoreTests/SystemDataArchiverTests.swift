import Foundation
import Testing
@testable import MacPocketCore

@Suite struct SystemDataArchiverTests {
    private func makeRoot() throws -> URL {
        let base = try #require(existingCanonicalPath(FileManager.default.temporaryDirectory))
        let root = URL(fileURLWithPath: base).appending(path: "system-data-arc-\(UUID().uuidString)", directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        return root
    }

    private func makeFolder(in root: URL, named name: String = "node_modules") throws -> URL {
        let folder = root.appending(path: "project/\(name)", directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: folder.appending(path: "dep/bin"), withIntermediateDirectories: true)
        let text = String(repeating: "const value = require('module');\n", count: 60_000)   // compresses well
        try Data(text.utf8).write(to: folder.appending(path: "dep/index.js"))
        try Data("#!/bin/sh\necho ok\n".utf8).write(to: folder.appending(path: "dep/bin/run.sh"))
        try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: folder.appending(path: "dep/bin/run.sh").path)
        try FileManager.default.createSymbolicLink(atPath: folder.appending(path: "dep/link").path, withDestinationPath: "bin/run.sh")
        return folder
    }

    private func archiver(_ root: URL, available: Int64? = 1_000_000_000_000, run: SystemDataArchiver.CommandRunner? = nil) -> SystemDataArchiver {
        SystemDataArchiver(manifest: root.appending(path: "archives.json"), run: run ?? SystemDataArchiver.liveRunner,
                           availableBytes: { _ in available })
    }

    @Test func archiveThenRestoreGivesBackTheSameFilesSymlinksAndPermissions() async throws {
        let root = try makeRoot()
        defer { try? FileManager.default.removeItem(at: root) }
        let folder = try makeFolder(in: root)
        let original = try Data(contentsOf: folder.appending(path: "dep/index.js"))
        let service = archiver(root)

        let record = try await service.archive(folder: folder.path, title: "node_modules — project")
        #expect(!FileManager.default.fileExists(atPath: folder.path), "the folder is gone once the archive is verified")
        #expect(FileManager.default.fileExists(atPath: record.archivePath))
        #expect(record.archiveBytes < record.originalBytes, "text must compress")
        #expect(try await service.records().map(\.id) == [record.id])

        try await service.restore(record)
        #expect(try Data(contentsOf: folder.appending(path: "dep/index.js")) == original)
        let mode = try FileManager.default.attributesOfItem(atPath: folder.appending(path: "dep/bin/run.sh").path)[.posixPermissions] as? Int
        #expect(mode == 0o755)
        #expect(try FileManager.default.destinationOfSymbolicLink(atPath: folder.appending(path: "dep/link").path) == "bin/run.sh")
        #expect(!FileManager.default.fileExists(atPath: record.archivePath))
        #expect(try await service.records().isEmpty)
    }

    @Test func aFailedPackingLeavesTheFolderAndNoPartialFile() async throws {
        let root = try makeRoot()
        defer { try? FileManager.default.removeItem(at: root) }
        let folder = try makeFolder(in: root)
        let service = archiver(root, run: { _, _ in (1, "disk on fire") })
        await #expect(throws: SystemDataArchiveError.toolFailed("disk on fire")) { try await service.archive(folder: folder.path, title: "x") }
        #expect(FileManager.default.fileExists(atPath: folder.appending(path: "dep/index.js").path))
        let archives = root.appending(path: "project/\(SystemDataArchiver.folderName)")
        #expect(((try? FileManager.default.contentsOfDirectory(atPath: archives.path)) ?? []).isEmpty)
    }

    @Test func anArchiveThatFailsVerificationNeverRemovesTheFolder() async throws {
        let root = try makeRoot()
        defer { try? FileManager.default.removeItem(at: root) }
        let folder = try makeFolder(in: root)
        let service = archiver(root, run: { executable, arguments in
            executable.hasSuffix("unzip") ? (1, "bad CRC") : await SystemDataArchiver.liveRunner(executable, arguments)
        })
        await #expect(throws: SystemDataArchiveError.verificationFailed("bad CRC")) { try await service.archive(folder: folder.path, title: "x") }
        #expect(FileManager.default.fileExists(atPath: folder.appending(path: "dep/index.js").path))
    }

    @Test func aFolderThatChangesWhileBeingPackedIsKept() async throws {
        let root = try makeRoot()
        defer { try? FileManager.default.removeItem(at: root) }
        let folder = try makeFolder(in: root)
        let service = archiver(root, run: { executable, arguments in
            let result = await SystemDataArchiver.liveRunner(executable, arguments)
            if executable.hasSuffix("unzip") { try? Data("new".utf8).write(to: folder.appending(path: "dep/added.js")) }   // a build starts meanwhile
            return result
        })
        await #expect(throws: SystemDataArchiveError.changedWhileArchiving) { try await service.archive(folder: folder.path, title: "x") }
        #expect(FileManager.default.fileExists(atPath: folder.appending(path: "dep/added.js").path))
    }

    @Test func hardLinkedFoldersAndTooLittleSpaceAreRefused() async throws {
        let root = try makeRoot()
        defer { try? FileManager.default.removeItem(at: root) }
        let folder = try makeFolder(in: root)
        try FileManager.default.linkItem(at: folder.appending(path: "dep/index.js"), to: root.appending(path: "store-copy.js"))
        await #expect(throws: SystemDataArchiveError.sharedFiles) { try await archiver(root).archive(folder: folder.path, title: "x") }
        try FileManager.default.removeItem(at: root.appending(path: "store-copy.js"))
        await #expect(throws: SystemDataArchiveError.notEnoughSpace) { try await archiver(root, available: 1_000).archive(folder: folder.path, title: "x") }
        #expect(FileManager.default.fileExists(atPath: folder.appending(path: "dep/index.js").path))
    }

    @Test func notAFolderOrASymlinkIsRefused() async throws {
        let root = try makeRoot()
        defer { try? FileManager.default.removeItem(at: root) }
        let folder = try makeFolder(in: root)
        let link = root.appending(path: "link")
        try FileManager.default.createSymbolicLink(at: link, withDestinationURL: folder)
        await #expect(throws: SystemDataArchiveError.notAFolder) { try await archiver(root).archive(folder: link.path, title: "x") }
        await #expect(throws: SystemDataArchiveError.notAFolder) { try await archiver(root).archive(folder: folder.appending(path: "dep/index.js").path, title: "x") }
    }

    @Test func restoreRefusesToOverwriteAndDeleteGivesTheSpaceUp() async throws {
        let root = try makeRoot()
        defer { try? FileManager.default.removeItem(at: root) }
        let folder = try makeFolder(in: root)
        let service = archiver(root)
        let record = try await service.archive(folder: folder.path, title: "x")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        await #expect(throws: SystemDataArchiveError.targetExists) { try await service.restore(record) }
        try await service.deleteArchive(record)
        #expect(!FileManager.default.fileExists(atPath: record.archivePath))
        #expect(try await service.records().isEmpty)
    }

    // MARK: Exact names

    /// Real files whose names ditto's default format reads as AppleDouble metadata, next to and apart from a
    /// file of the same base name, in a nested bundle, plus symlinks, Turkish names and an empty folder.
    private func makeAppleDoubleNamedFolder(in root: URL) throws -> (folder: URL, files: [String: Data]) {
        let folder = root.appending(path: "project/Ollama Models", directoryHint: .isDirectory)
        let files: [String: Data] = [
            "model.mlmodelc/x": Data("model".utf8),
            "model.mlmodelc/._x": Data("paired, not metadata".utf8),
            "model.mlmodelc/._lone": Data("unpaired".utf8),
            "model.mlmodelc/Contents/._metadata.json": Data(#"{"k":1}"#.utf8),
            "._root": Data("top level".utf8),
            "__MACOSX/._f": Data("not ditto's".utf8),
            "Türkçe ğüş/dosya ı.txt": Data("ğ".utf8),
        ]
        for (path, data) in files {
            let url = folder.appending(path: path)
            try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
            try data.write(to: url)
        }
        try FileManager.default.createDirectory(at: folder.appending(path: "empty"), withIntermediateDirectories: true)
        try FileManager.default.createSymbolicLink(atPath: folder.appending(path: "model.mlmodelc/link").path, withDestinationPath: "._x")
        try FileManager.default.createSymbolicLink(atPath: folder.appending(path: "dangling").path, withDestinationPath: "../missing")
        return (folder, files)
    }

    @Test func filesNamedLikeAppleDoubleMetadataSurviveArchiveAndRestore() async throws {
        let root = try makeRoot()
        defer { try? FileManager.default.removeItem(at: root) }
        let (folder, files) = try makeAppleDoubleNamedFolder(in: root)
        let before = SystemDataArchiver.survey(of: folder.path)
        let service = archiver(root)

        let record = try await service.archive(folder: folder.path, title: "models")
        #expect(record.format == .exactNames)
        #expect(!FileManager.default.fileExists(atPath: folder.path))
        try await service.restore(record)

        for (path, data) in files { #expect(try Data(contentsOf: folder.appending(path: path)) == data, "\(path)") }
        #expect(try FileManager.default.destinationOfSymbolicLink(atPath: folder.appending(path: "model.mlmodelc/link").path) == "._x")
        #expect(try FileManager.default.destinationOfSymbolicLink(atPath: folder.appending(path: "dangling").path) == "../missing")
        #expect(SystemDataArchiver.survey(of: folder.path).entries == before.entries, "same paths, kinds and sizes")
        #expect(try FileManager.default.contentsOfDirectory(atPath: root.appending(path: "project").path).sorted() == [SystemDataArchiver.folderName, "Ollama Models"],
                "nothing left next to the restored folder")
        #expect(!FileManager.default.fileExists(atPath: record.archivePath))
    }

    @Test func aFolderWithoutSuchNamesKeepsItsExtendedAttributes() async throws {
        let root = try makeRoot()
        defer { try? FileManager.default.removeItem(at: root) }
        let folder = try makeFolder(in: root)
        let file = folder.appending(path: "dep/index.js").path
        #expect(setxattr(file, "com.example.tag", "kept", 4, 0, 0) == 0)
        let service = archiver(root)

        let record = try await service.archive(folder: folder.path, title: "x")
        #expect(record.format == .appleDouble)
        try await service.restore(record)
        var value = [CChar](repeating: 0, count: 8)
        #expect(getxattr(file, "com.example.tag", &value, value.count, 0, 0) == 4)
        #expect(!FileManager.default.fileExists(atPath: root.appending(path: "project/__MACOSX").path))
    }

    @Test func suchNamesWithExtendedAttributesAreRefusedRatherThanLosingThem() async throws {
        let root = try makeRoot()
        defer { try? FileManager.default.removeItem(at: root) }
        let (folder, _) = try makeAppleDoubleNamedFolder(in: root)
        let tagged = folder.appending(path: "model.mlmodelc/x").path
        #expect(setxattr(tagged, "com.apple.quarantine", "0081;0;x;", 9, 0, 0) == 0)
        await #expect(throws: SystemDataArchiveError.metadataWouldBeLost(tagged)) { try await archiver(root).archive(folder: folder.path, title: "x") }
        #expect(FileManager.default.fileExists(atPath: tagged))
    }

    @Test func anArchiveMissingAnEntryNeverRemovesTheFolder() async throws {
        let root = try makeRoot()
        defer { try? FileManager.default.removeItem(at: root) }
        let (folder, _) = try makeAppleDoubleNamedFolder(in: root)
        // ditto's default format: what 1.3.5 used, which drops `._lone` and merges `._x` away.
        let service = archiver(root, run: { executable, arguments in
            let stripped = arguments.filter { !["--norsrc", "--noextattr", "--noacl"].contains($0) }
            return await SystemDataArchiver.liveRunner(executable, executable.hasSuffix("ditto") ? stripped : arguments)
        })
        do {
            _ = try await service.archive(folder: folder.path, title: "x")
            Issue.record("a lossy archive must not be accepted")
        } catch let SystemDataArchiveError.verificationFailed(detail) {
            #expect(detail.contains("._"), "names the missing entry: \(detail)")
        }
        #expect(FileManager.default.fileExists(atPath: folder.appending(path: "model.mlmodelc/._lone").path))
        let archives = root.appending(path: "project/\(SystemDataArchiver.folderName)")
        #expect(((try? FileManager.default.contentsOfDirectory(atPath: archives.path)) ?? []).isEmpty, "the partial archive is gone")
    }

    @Test func aRestoreThatDoesNotMatchTheArchiveKeepsTheArchiveAndLeavesNothingBehind() async throws {
        let root = try makeRoot()
        defer { try? FileManager.default.removeItem(at: root) }
        let (folder, _) = try makeAppleDoubleNamedFolder(in: root)
        let record = try await archiver(root).archive(folder: folder.path, title: "x")
        // Unpacking with ditto's default merges `._x` into `x`: the listing check must catch it.
        let lossy = archiver(root, run: { executable, arguments in
            await SystemDataArchiver.liveRunner(executable, arguments.filter { !["--norsrc", "--noextattr", "--noacl"].contains($0) })
        })
        await #expect(throws: SystemDataArchiveError.self) { try await lossy.restore(record) }
        #expect(!FileManager.default.fileExists(atPath: folder.path))
        #expect(FileManager.default.fileExists(atPath: record.archivePath))
        #expect(try await lossy.records().map(\.id) == [record.id])
        let archives = root.appending(path: "project/\(SystemDataArchiver.folderName)").path
        #expect(try FileManager.default.contentsOfDirectory(atPath: archives) == [(record.archivePath as NSString).lastPathComponent])

        try await archiver(root).restore(record)
        #expect(FileManager.default.fileExists(atPath: folder.appending(path: "model.mlmodelc/._x").path))
    }

    @Test func recordsWrittenBeforeFormatsRestoreTheOldWay() async throws {
        let root = try makeRoot()
        defer { try? FileManager.default.removeItem(at: root) }
        let folder = try makeFolder(in: root)
        #expect(setxattr(folder.appending(path: "dep/index.js").path, "com.example.tag", "kept", 4, 0, 0) == 0)
        let service = archiver(root)
        _ = try await service.archive(folder: folder.path, title: "x")
        // Rewrite the manifest the way 1.3.5 stored it: no format key.
        let manifest = root.appending(path: "archives.json")
        var objects = try #require(try JSONSerialization.jsonObject(with: Data(contentsOf: manifest)) as? [[String: Any]])
        objects[0].removeValue(forKey: "format")
        try JSONSerialization.data(withJSONObject: objects).write(to: manifest)
        let old = try #require(try await service.records().first)
        #expect(old.format == nil)

        try await service.restore(old)
        #expect(!FileManager.default.fileExists(atPath: root.appending(path: "project/__MACOSX").path), "ditto's metadata folder is consumed, not unpacked")
        var value = [CChar](repeating: 0, count: 8)
        #expect(getxattr(folder.appending(path: "dep/index.js").path, "com.example.tag", &value, value.count, 0, 0) == 4)
    }

    @Test func aCorruptedArchiveIsNeverRestoredOrRemoved() async throws {
        let root = try makeRoot()
        defer { try? FileManager.default.removeItem(at: root) }
        let folder = try makeFolder(in: root)
        let service = archiver(root)
        let record = try await service.archive(folder: folder.path, title: "x")
        // Flip bytes inside the compressed data: the listing still matches, only the checksum can tell.
        let handle = try FileHandle(forUpdating: URL(fileURLWithPath: record.archivePath))
        let size = try handle.seekToEnd()
        try handle.seek(toOffset: size / 3)
        try handle.write(contentsOf: Data([0xDE, 0xAD, 0xBE, 0xEF]))
        try handle.close()

        await #expect(throws: SystemDataArchiveError.self) { try await service.restore(record) }
        #expect(!FileManager.default.fileExists(atPath: folder.path))
        #expect(FileManager.default.fileExists(atPath: record.archivePath))
        #expect(try await service.records().map(\.id) == [record.id])
    }

    @Test func aFolderThatCannotBeFullyRemovedKeepsItsArchive() async throws {
        let root = try makeRoot()
        let folder = try makeFolder(in: root)
        // A read-only folder no longer stops removal (its owner is given write access back), but a file with the
        // user immutable flag does: nothing short of clearing the flag removes it.
        let locked = folder.appending(path: "zz-locked/inside.txt")
        try FileManager.default.createDirectory(at: locked.deletingLastPathComponent(), withIntermediateDirectories: true)
        try Data("kept".utf8).write(to: locked)
        try #require(chflags(locked.path, UInt32(UF_IMMUTABLE)) == 0)
        defer {
            chflags(locked.path, 0)
            try? FileManager.default.removeItem(at: root)
        }
        let service = archiver(root)

        do {
            _ = try await service.archive(folder: folder.path, title: "x")
            Issue.record("a partial removal must be reported")
        } catch let SystemDataArchiveError.folderNotFullyRemoved(reason) {
            #expect(!reason.isEmpty)
        }
        let record = try #require(try await service.records().first, "the verified archive is the complete copy and stays listed")
        #expect(FileManager.default.fileExists(atPath: record.archivePath))
    }

    @Test func aRecordThatCannotBeSavedLeavesTheFolderAndNoArchive() async throws {
        let root = try makeRoot()
        let state = root.appending(path: "state", directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: state, withIntermediateDirectories: true)
        defer {
            try? FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: state.path)
            try? FileManager.default.removeItem(at: root)
        }
        let manifest = state.appending(path: "archives.json")
        let service = SystemDataArchiver(manifest: manifest, availableBytes: { _ in 1_000_000_000_000 })
        let earlier = try await service.archive(folder: try makeFolder(in: root, named: "dist").path, title: "dist")
        let savedManifest = try Data(contentsOf: manifest)
        let folder = try makeFolder(in: root)
        let before = SystemDataArchiver.survey(of: folder.path)
        // The record's folder refuses new files, as a full disk refuses the write.
        try FileManager.default.setAttributes([.posixPermissions: 0o555], ofItemAtPath: state.path)

        do {
            _ = try await service.archive(folder: folder.path, title: "x")
            Issue.record("an archive without a record must not replace the folder")
        } catch let SystemDataArchiveError.recordNotSaved(reason, leftover) {
            #expect(!reason.isEmpty)
            #expect(leftover == nil, "the unrecorded archive is discarded")
        }
        #expect(SystemDataArchiver.survey(of: folder.path) == before, "the folder is untouched")
        let archives = root.appending(path: "project/\(SystemDataArchiver.folderName)")
        #expect(try FileManager.default.contentsOfDirectory(atPath: archives.path) == [URL(fileURLWithPath: earlier.archivePath).lastPathComponent])
        #expect(try Data(contentsOf: manifest) == savedManifest)
        #expect(try FileManager.default.contentsOfDirectory(atPath: state.path) == ["archives.json"], "no temporary file is left")
    }

    // The limit only guards against a hang: packing and verifying the archive with ditto and unzip takes over a
    // minute on a loaded CI runner that runs the whole suite in parallel.
    @Test(.timeLimit(.minutes(5))) func theRecordIsSavedBeforeRemovalAndStaysBusyUntilItEnds() async throws {
        let root = try makeRoot()
        defer { try? FileManager.default.removeItem(at: root) }
        let folder = try makeFolder(in: root)
        // Removal waits until the checks below are done, as a large folder takes a while to remove.
        let removalMayFinish = DispatchSemaphore(value: 0)
        let (removalStarted, removalStarts) = AsyncStream<Void>.makeStream()
        let trash = FileTrashService(move: { _ in throw CocoaError(.featureUnsupported) }, delete: { url in
            removalStarts.yield()
            removalMayFinish.wait()
            try OwnedTreeAccess.deleteOwned(url)
        })
        let service = SystemDataArchiver(manifest: root.appending(path: "archives.json"), availableBytes: { _ in 1_000_000_000_000 }, trash: trash)

        // Ends the stream if archiving stops before removal, so the wait below cannot hang on a failed archive.
        @Sendable func archive() async throws -> SystemDataArchiveRecord {
            defer { removalStarts.finish() }
            return try await service.archive(folder: folder.path, title: "x")
        }
        async let archived = archive()
        defer { removalMayFinish.signal() }   // declared after the archive call, so a failed check never leaves it waiting
        var removalBegan = false
        for await _ in removalStarted { removalBegan = true; break }
        guard removalBegan else {
            _ = try await archived
            Issue.record("the archive finished without removing the folder")
            return
        }
        let record = try #require(try await service.records().first, "the record is written before the folder is removed")
        await #expect(throws: SystemDataArchiveError.inProgress) { try await service.deleteArchive(record) }
        await #expect(throws: SystemDataArchiveError.inProgress) { try await service.restore(record) }
        #expect(FileManager.default.fileExists(atPath: folder.appending(path: "dep/index.js").path))
        removalMayFinish.signal()
        #expect(try await archived.id == record.id)
        #expect(!FileManager.default.fileExists(atPath: folder.path))
        #expect(FileManager.default.fileExists(atPath: record.archivePath))
        #expect(try await service.records().map(\.id) == [record.id])
    }

    private func storedRecord(archivePath: String, id: String = UUID().uuidString) -> SystemDataArchiveRecord {
        SystemDataArchiveRecord(id: id, title: "elsewhere", originalPath: "/Users/nobody/project/node_modules", archivePath: archivePath,
                                originalBytes: 10_000, archiveBytes: 1_000, createdAt: Date(timeIntervalSince1970: 1_800_000_000), format: .appleDouble)
    }

    private func writeManifest(_ records: [SystemDataArchiveRecord], to manifest: URL) throws {
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        try encoder.encode(records).write(to: manifest)
    }

    @Test func anUnreadableListStopsEveryChangeAndIsLeftAsItIs() async throws {
        let root = try makeRoot()
        defer { try? FileManager.default.removeItem(at: root) }
        let folder = try makeFolder(in: root)
        let manifest = root.appending(path: "archives.json")
        let damaged = Data("[{\"id\": \"cut off".utf8)
        try damaged.write(to: manifest)
        let service = archiver(root, run: { _, _ in Issue.record("nothing may be packed"); return (1, "") })
        let elsewhere = storedRecord(archivePath: root.appending(path: "other.zip").path)
        try Data("zip".utf8).write(to: URL(fileURLWithPath: elsewhere.archivePath))

        await #expect(throws: SystemDataArchiveError.self) { try await service.records() }
        for attempt in 0..<3 {
            do {
                switch attempt {
                case 0: _ = try await service.archive(folder: folder.path, title: "x")
                case 1: try await service.restore(elsewhere)
                default: try await service.deleteArchive(elsewhere)
                }
                Issue.record("attempt \(attempt) must stop")
            } catch let SystemDataArchiveError.manifestUnreadable(path, reason) {
                #expect(path == manifest.path)
                #expect(!reason.isEmpty)
            }
        }
        #expect(try Data(contentsOf: manifest) == damaged)
        #expect(FileManager.default.fileExists(atPath: folder.appending(path: "dep/index.js").path))
        #expect(FileManager.default.fileExists(atPath: elsewhere.archivePath), "no archive is deleted")
        #expect(!FileManager.default.fileExists(atPath: root.appending(path: "project/\(SystemDataArchiver.folderName)").path))
    }

    @Test func aListDamagedWhilePackingLeavesTheFolderAndNoArchive() async throws {
        let root = try makeRoot()
        defer { try? FileManager.default.removeItem(at: root) }
        let folder = try makeFolder(in: root)
        let before = SystemDataArchiver.survey(of: folder.path)
        let manifest = root.appending(path: "archives.json")
        let damaged = Data("not a list".utf8)
        let service = archiver(root, run: { executable, arguments in
            let result = await SystemDataArchiver.liveRunner(executable, arguments)
            if executable.hasSuffix("unzip") { try? damaged.write(to: manifest) }   // after the first read, before the record is written
            return result
        })

        do {
            _ = try await service.archive(folder: folder.path, title: "x")
            Issue.record("an archive whose record cannot be written must not replace the folder")
        } catch let SystemDataArchiveError.recordNotSaved(_, leftover) {
            #expect(leftover == nil)
        }
        #expect(SystemDataArchiver.survey(of: folder.path) == before)
        #expect(try FileManager.default.contentsOfDirectory(atPath: root.appending(path: "project/\(SystemDataArchiver.folderName)").path).isEmpty)
        #expect(try Data(contentsOf: manifest) == damaged)
    }

    @Test func aRecordWhoseDiskIsNotConnectedIsKeptThroughLaterChanges() async throws {
        let root = try makeRoot()
        defer { try? FileManager.default.removeItem(at: root) }
        let manifest = root.appending(path: "archives.json")
        let offline = storedRecord(archivePath: "/Volumes/MacPocket-Test-\(UUID().uuidString)/project/\(SystemDataArchiver.folderName)/node_modules.zip")
        try writeManifest([offline], to: manifest)
        let service = archiver(root)

        let listed = try await service.records()
        #expect(listed.map(\.id) == [offline.id])
        #expect(listed.first?.isAvailable == false)
        await #expect(throws: SystemDataArchiveError.archiveUnavailable(offline.archivePath)) { try await service.restore(offline) }
        await #expect(throws: SystemDataArchiveError.archiveUnavailable(offline.archivePath)) { try await service.deleteArchive(offline) }

        let record = try await service.archive(folder: try makeFolder(in: root).path, title: "x")
        #expect(try await service.records().map(\.id) == [offline.id, record.id])
        try await service.restore(record)
        let stored = try JSONDecoder.iso8601.decode([SystemDataArchiveRecord].self, from: Data(contentsOf: manifest))
        #expect(stored.map(\.id) == [offline.id], "the stored list still has the record whose disk is away")
    }

    @Test func aRecordWhoseArchiveWasDeletedByHandCanBeTakenOffTheList() async throws {
        let root = try makeRoot()
        defer { try? FileManager.default.removeItem(at: root) }
        let service = archiver(root)
        let record = try await service.archive(folder: try makeFolder(in: root).path, title: "x")
        try FileManager.default.removeItem(atPath: record.archivePath)

        let listed = try #require(try await service.records().first)
        #expect(!listed.isAvailable)
        try await service.deleteArchive(listed)
        #expect(try await service.records().isEmpty)
    }

    @Test func aRecordIsNotTakenOffTheListWhenItsFolderCannotBeRead() async throws {
        let root = try makeRoot()
        let locked = root.appending(path: "locked", directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: locked, withIntermediateDirectories: true)
        let record = storedRecord(archivePath: locked.appending(path: "node_modules.zip").path)
        try Data("zip".utf8).write(to: URL(fileURLWithPath: record.archivePath))
        let manifest = root.appending(path: "archives.json")
        try writeManifest([record], to: manifest)
        try FileManager.default.setAttributes([.posixPermissions: 0o000], ofItemAtPath: locked.path)
        defer {
            try? FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: locked.path)
            try? FileManager.default.removeItem(at: root)
        }
        let service = archiver(root)

        #expect(try await service.records().first?.isAvailable == false)
        // Not finding the archive is no proof that it is gone.
        await #expect(throws: SystemDataArchiveError.archiveUnavailable(record.archivePath)) { try await service.deleteArchive(record) }
        #expect(try await service.records().map(\.id) == [record.id])
    }

    @Test func onlyAMountedDiskCountsAsConnected() {
        #expect(!SystemDataArchiver.volumeIsConnected("/Volumes/MacPocket-Test-\(UUID().uuidString)/project/a.zip"))
        #expect(SystemDataArchiver.volumeIsConnected("/Users/nobody/project/a.zip"))
    }

    @Test func aMissingListReadsAsEmpty() async throws {
        let root = try makeRoot()
        defer { try? FileManager.default.removeItem(at: root) }
        #expect(try await archiver(root).records().isEmpty)
    }

    @Test func eachWriteKeepsTheListItReplaces() async throws {
        let root = try makeRoot()
        defer { try? FileManager.default.removeItem(at: root) }
        let manifest = root.appending(path: "archives.json")
        let service = archiver(root)
        let first = try await service.archive(folder: try makeFolder(in: root, named: "dist").path, title: "dist")
        let afterFirst = try Data(contentsOf: manifest)
        _ = try await service.archive(folder: try makeFolder(in: root).path, title: "node_modules")

        #expect(try Data(contentsOf: SystemDataArchiver.previousManifest(of: manifest)) == afterFirst)
        #expect(SystemDataArchiver.previousManifest(of: manifest).lastPathComponent == "archives.previous.json")
        #expect(try await service.records().count == 2)
        #expect(try await service.records().first?.id == first.id)
    }

    @Test func aListWithFieldsFromANewerVersionIsStillRead() async throws {
        let root = try makeRoot()
        defer { try? FileManager.default.removeItem(at: root) }
        let manifest = root.appending(path: "archives.json")
        try writeManifest([storedRecord(archivePath: root.appending(path: "a.zip").path)], to: manifest)
        var objects = try #require(try JSONSerialization.jsonObject(with: Data(contentsOf: manifest)) as? [[String: Any]])
        objects[0]["addedLater"] = true
        try JSONSerialization.data(withJSONObject: objects).write(to: manifest)
        #expect(try await archiver(root).records().count == 1)
    }

    @Test func aSecondRestoreOfTheSameArchiveWaitsItsTurn() async throws {
        let root = try makeRoot()
        defer { try? FileManager.default.removeItem(at: root) }
        let folder = try makeFolder(in: root)
        let record = try await archiver(root).archive(folder: folder.path, title: "x")
        let slow = archiver(root, run: { executable, arguments in
            if executable.hasSuffix("unzip") { try? await Task.sleep(for: .milliseconds(300)) }
            return await SystemDataArchiver.liveRunner(executable, arguments)
        })
        async let first: Void = slow.restore(record)
        try await Task.sleep(for: .milliseconds(50))
        await #expect(throws: SystemDataArchiveError.inProgress) { try await slow.restore(record) }
        await #expect(throws: SystemDataArchiveError.inProgress) { try await slow.deleteArchive(record) }
        try await first
        #expect(FileManager.default.fileExists(atPath: folder.appending(path: "dep/index.js").path))
        #expect(!FileManager.default.fileExists(atPath: record.archivePath))
    }

    @Test func aNamedPipeIsRefusedBeforePacking() async throws {
        let root = try makeRoot()
        defer { try? FileManager.default.removeItem(at: root) }
        let folder = try makeFolder(in: root)
        let pipe = folder.appending(path: "dep/build.pipe").path
        #expect(mkfifo(pipe, 0o600) == 0)
        // ditto would wait on the pipe for a writer until the one-hour limit; it must never be started.
        let service = archiver(root, run: { _, _ in Issue.record("no tool may run"); return (1, "") })
        await #expect(throws: SystemDataArchiveError.specialFile(pipe)) { try await service.archive(folder: folder.path, title: "x") }
        #expect(FileManager.default.fileExists(atPath: folder.appending(path: "dep/index.js").path))
        #expect(!FileManager.default.fileExists(atPath: root.appending(path: "project/\(SystemDataArchiver.folderName)").path))
    }

    @Test func aSocketIsRefusedBeforePacking() async throws {
        // A socket path must fit in sockaddr_un (104 bytes), so this folder sits right under the temporary folder.
        let base = try #require(existingCanonicalPath(FileManager.default.temporaryDirectory))
        let root = URL(fileURLWithPath: base).appending(path: "sk-\(UUID().uuidString.prefix(8))", directoryHint: .isDirectory)
        defer { try? FileManager.default.removeItem(at: root) }
        let folder = root.appending(path: "f", directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        try Data("x".utf8).write(to: folder.appending(path: "a.txt"))
        let socketPath = folder.appending(path: "s").path
        let descriptor = socket(AF_UNIX, SOCK_STREAM, 0)
        defer { close(descriptor) }
        var address = sockaddr_un()
        address.sun_family = sa_family_t(AF_UNIX)
        withUnsafeMutableBytes(of: &address.sun_path) { buffer in for (index, byte) in socketPath.utf8.enumerated() { buffer[index] = byte } }
        let bound = withUnsafePointer(to: &address) { $0.withMemoryRebound(to: sockaddr.self, capacity: 1) { bind(descriptor, $0, socklen_t(MemoryLayout<sockaddr_un>.size)) } }
        #expect(bound == 0)
        let service = SystemDataArchiver(manifest: root.appending(path: "archives.json"),
                                         run: { _, _ in Issue.record("no tool may run"); return (1, "") }, availableBytes: { _ in 1_000_000_000_000 })
        await #expect(throws: SystemDataArchiveError.specialFile(socketPath)) { try await service.archive(folder: folder.path, title: "x") }
        #expect(FileManager.default.fileExists(atPath: folder.appending(path: "a.txt").path))
    }
}

private extension JSONDecoder {
    static var iso8601: JSONDecoder {
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        return decoder
    }
}
