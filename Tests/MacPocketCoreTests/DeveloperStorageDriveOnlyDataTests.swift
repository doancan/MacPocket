import Foundation
import Testing
@testable import MacPocketCore

@Suite struct DeveloperStorageDriveOnlyDataTests {
    private static let movedAt = Date(timeIntervalSince1970: 1_700_000_000)

    @Test func anUnchangedDriveCopyHasNothingOnlyOnTheDrive() throws {
        let trees = try Trees()
        defer { trees.cleanUp() }
        try trees.write("models--a/blobs/one", bytes: 4_096, in: [trees.drive, trees.kept])
        try trees.age()
        #expect(trees.find() == .checked([]))
    }

    @Test func entriesTheKeptCopyLacksAreListedLargestFirstWithSizes() throws {
        let trees = try Trees()
        defer { trees.cleanUp() }
        try trees.write("Shared/file", bytes: 100, in: [trees.drive, trees.kept])
        try trees.write("2026-12-01/Small.xcarchive/dSYMs/a", bytes: 1_000, in: [trees.drive])
        try trees.write("2026-12-02/Large.xcarchive/dSYMs/b", bytes: 200_000, in: [trees.drive])
        try trees.write(".DS_Store", bytes: 10, in: [trees.drive])
        try trees.age()
        guard case .checked(let items) = trees.find() else {
            Issue.record("expected a completed comparison")
            return
        }
        #expect(items.map(\.name) == ["2026-12-02", "2026-12-01"], "Finder's view file is not the tool's data")
        #expect(items[0].bytes >= 200_000)
        #expect(items[1].bytes >= 1_000 && items[1].bytes < items[0].bytes)
    }

    @Test func aChangeDeepInsideAnEntryBothCopiesHaveCounts() throws {
        let trees = try Trees()
        defer { trees.cleanUp() }
        try trees.write("models--org--model/snapshots/old/config.json", bytes: 100, in: [trees.drive, trees.kept])
        try trees.write("models--org--other/blobs/x", bytes: 100, in: [trees.drive, trees.kept])
        try trees.age()
        // Written after the move, with its own (new) modification date, four levels down.
        try trees.write("models--org--model/snapshots/new/weights.bin", bytes: 50_000, in: [trees.drive])
        guard case .checked(let items) = trees.find() else {
            Issue.record("expected a completed comparison")
            return
        }
        #expect(items.map(\.name) == ["models--org--model"])
    }

    @Test func partsTheUndoCopiesBackAreLeftOut() throws {
        let trees = try Trees()
        defer { trees.cleanUp() }
        try trees.write("caches/modules-2/file", bytes: 10, in: [trees.drive])
        try trees.write("gradle.properties", bytes: 10, in: [trees.drive])
        let result = DeveloperStorageDriveOnlyData.find(driveFolder: trees.drive.path, keptFolder: trees.kept.path,
                                                        movedAt: Self.movedAt, deadline: .distantFuture, ignoring: ["caches"])
        #expect(result.itemNames == ["gradle.properties"])
    }

    @Test func aMissingKeptCopyListsEverythingOnTheDrive() throws {
        let trees = try Trees()
        defer { trees.cleanUp() }
        try trees.write("a/file", bytes: 10, in: [trees.drive])
        try trees.age()
        try FileManager.default.removeItem(at: trees.kept)
        #expect(trees.find().itemNames == ["a"])
    }

    @Test func aMissingDriveFolderIsUnknownNotEmpty() throws {
        let trees = try Trees()
        defer { trees.cleanUp() }
        try FileManager.default.removeItem(at: trees.drive)
        #expect(trees.find() == .unknown(.unreadable(trees.drive.path)))
    }

    @Test func runningOutOfTimeIsUnknown() throws {
        let trees = try Trees()
        defer { trees.cleanUp() }
        try trees.write("a/file", bytes: 10, in: [trees.drive])
        let deadline = Date(timeIntervalSince1970: 10)
        let result = DeveloperStorageDriveOnlyData.find(driveFolder: trees.drive.path, keptFolder: trees.kept.path, movedAt: Self.movedAt,
                                                        deadline: deadline, now: { Date(timeIntervalSince1970: 11) })
        #expect(result == .unknown(.timedOut))
    }

    @Test func anUnreadableFolderInsideTheDriveCopyIsUnknown() throws {
        let trees = try Trees()
        defer { trees.cleanUp() }
        try trees.write("a/locked/file", bytes: 10, in: [trees.drive, trees.kept])
        try trees.age()
        let locked = trees.drive.appending(path: "a/locked").path
        try FileManager.default.setAttributes([.posixPermissions: 0], ofItemAtPath: locked)
        defer { try? FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: locked) }
        guard case .unknown(.unreadable(let path)) = trees.find() else {
            Issue.record("an unreadable folder must make the result unknown")
            return
        }
        #expect(path.hasSuffix("/drive/a/locked"))
    }

    @Test func aFileWhoseSizeCannotBeReadIsNeverCountedAsEmpty() throws {
        #expect(throws: DeveloperStorageDriveOnlyData.UnknownReason.unreadable("/d/f")) {
            try DeveloperStorageDriveOnlyData.allocatedBytes(isRegularFile: true, allocated: nil, path: "/d/f")
        }
        #expect(try DeveloperStorageDriveOnlyData.allocatedBytes(isRegularFile: false, allocated: nil, path: "/d") == 0)
        #expect(try DeveloperStorageDriveOnlyData.allocatedBytes(isRegularFile: true, allocated: 4_096, path: "/d/f") == 4_096)
    }

    @Test func theEngineSaysUnknownWhileTheRecordedDriveIsAwayOrAnotherDiskIsAtItsPath() throws {
        let trees = try Trees()
        defer { trees.cleanUp() }
        let volumeRoot = trees.root.appending(path: "Volumes/Work")
        try trees.write("Hugging Face Hub/models--a/blob", bytes: 10, in: [volumeRoot])
        let volumePath = volumeRoot.path
        let uuid = UUIDBox("VOL")
        let engine = DeveloperStorageEngine(store: DeveloperStorageRecordStore(url: trees.root.appending(path: "record.json")),
                                            history: DeveloperStorageHistoryStore(url: trees.root.appending(path: "history.json")),
                                            volumeUUID: { $0 == volumePath ? uuid.value : nil })
        let entry = DeveloperStorageEntry(tool: .huggingFaceHub, originalValue: nil, originalLocation: trees.kept.path,
                                          relativePath: "Hugging Face Hub", appliedValue: volumePath + "/Hugging Face Hub", phase: .active,
                                          dataCopied: true, movedAt: Self.movedAt)
        var record = DeveloperStorageRecord(volumeUUID: "VOL", volumeName: "Work")
        record.upsert(entry)
        let volume = SystemDataExternalVolumes.Volume(url: volumeRoot, isLocal: true, isInternal: false, isReadOnly: false, isRootFileSystem: false,
                                                      isTimeMachineDestination: false, uuid: "VOL", name: "Work", availableBytes: nil)
        #expect(engine.driveOnlyData(of: entry, in: record, mounted: [volume]).itemNames == ["models--a"])
        #expect(engine.driveOnlyData(of: entry, in: record, mounted: []) == .unknown(.driveAway))
        uuid.value = "OTHER"
        #expect(engine.driveOnlyData(of: entry, in: record, mounted: [volume]) == .unknown(.driveAway), "the path must confirm the drive's UUID")
    }
}

private final class UUIDBox: @unchecked Sendable {
    var value: String
    init(_ value: String) { self.value = value }
}

private extension DeveloperStorageDriveOnlyData {
    var itemNames: [String]? {
        if case .checked(let items) = self { items.map(\.name) } else { nil }
    }
}

/// A drive copy and a kept copy in a temporary folder.
private struct Trees {
    let root: URL
    let drive: URL
    let kept: URL

    init() throws {
        root = FileManager.default.temporaryDirectory.appending(path: "drive-only-\(UUID().uuidString)", directoryHint: .isDirectory)
        drive = root.appending(path: "drive")
        kept = root.appending(path: "kept")
        try FileManager.default.createDirectory(at: drive, withIntermediateDirectories: true)
        try FileManager.default.createDirectory(at: kept, withIntermediateDirectories: true)
    }

    func write(_ relativePath: String, bytes: Int, in folders: [URL]) throws {
        for folder in folders {
            let file = folder.appending(path: relativePath)
            try FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
            try Data(count: bytes).write(to: file)
        }
    }

    /// Dates everything before the move, as a copy made at the move would be.
    func age() throws {
        for folder in [drive, kept] {
            guard let walk = FileManager.default.enumerator(at: folder, includingPropertiesForKeys: nil) else { continue }
            let paths = walk.compactMap { ($0 as? URL)?.path }
            // Children first, so setting a folder's date is the last change inside it.
            for path in paths.sorted(by: { $0.count > $1.count }) {
                try FileManager.default.setAttributes([.modificationDate: Date(timeIntervalSince1970: 1_600_000_000)], ofItemAtPath: path)
            }
        }
    }

    func find() -> DeveloperStorageDriveOnlyData {
        DeveloperStorageDriveOnlyData.find(driveFolder: drive.path, keptFolder: kept.path, movedAt: Date(timeIntervalSince1970: 1_700_000_000),
                                           deadline: .distantFuture)
    }

    func cleanUp() {
        try? FileManager.default.removeItem(at: root)
    }
}
