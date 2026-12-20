import XCTest
@testable import MacPocketCore

final class DuplicateFinderTests: StorageFixtureCase {
    private func catalogFiles(_ root: URL) async throws -> [CatalogFile] {
        var options = SpaceLensOptions()
        options.largeFileThreshold = 1
        return try await SpaceLensScanner().scan(root, options: options, control: control()).catalog.large
    }

    private func age(_ url: URL, days: Double) throws {
        try FileManager.default.setAttributes([.modificationDate: Date().addingTimeInterval(-days * 86_400)], ofItemAtPath: url.path)
    }

    /// A "copy" inside a project's dependencies or build output belongs to the tool that put it there;
    /// deleting it breaks the project, so it is never offered as a duplicate.
    func testFilesInsideDeveloperAndPackageInternalsAreNeverDuplicates() async throws {
        let root = try fixture()
        let internals = [".git/objects/pack/a.pack", "app/node_modules/lib/a.js", "ios/Pods/Lib/a.a", ".venv/lib/a.so", "venv/lib/a.so",
                         ".build/debug/a.o", "DerivedData/App/a.o", "Carthage/Build/a.framework", "web/vendor/bundle/ruby/a.gem"]
        for path in internals { try write(root.appendingPathComponent(path), bytes: 30_000, byte: 0x41) }
        try write(root.appendingPathComponent("Documents/a.bin"), bytes: 30_000, byte: 0x41)
        let none = try await DuplicateFinder().groups(in: try await catalogFiles(root))
        XCTAssertTrue(none.isEmpty)

        // Whole components only: a folder merely named like one is an ordinary folder.
        try write(root.appendingPathComponent("my.git-notes/a.bin"), bytes: 30_000, byte: 0x41)
        try write(root.appendingPathComponent("vendor/a.bin"), bytes: 30_000, byte: 0x41)
        let groups = try await DuplicateFinder().groups(in: try await catalogFiles(root))
        XCTAssertEqual(groups.first.map { Set($0.files.map(\.path)) },
                       Set(["Documents/a.bin", "my.git-notes/a.bin", "vendor/a.bin"].map { root.appendingPathComponent($0).path }))
    }

    /// Finder keeps the modification date when it moves a file to the Trash, and the Trash path is often the
    /// shorter one. A copy in the Trash is no copy to keep: keeping it and deleting the real one loses the file
    /// once the Trash is emptied.
    func testCopiesInTheTrashAreNeverDuplicates() async throws {
        let root = try fixture()
        let stamp = Date(timeIntervalSince1970: Date().addingTimeInterval(-30 * 86_400).timeIntervalSince1970.rounded(.down))
        let copies = [".Trash/f.bin", "Downloads/f.bin", "Volume/.Trashes/501/f.bin"].map { root.appendingPathComponent($0) }
        for url in copies {
            try write(url, bytes: 30_000, byte: 0x41)
            try FileManager.default.setAttributes([.modificationDate: stamp], ofItemAtPath: url.path)
        }
        try write(root.appendingPathComponent("Documents/f.bin"), bytes: 30_000, byte: 0x41)
        try FileManager.default.setAttributes([.modificationDate: stamp],
                                              ofItemAtPath: root.appendingPathComponent("Documents/f.bin").path)
        let groups = try await DuplicateFinder().groups(in: try await catalogFiles(root))
        XCTAssertEqual(groups.first.map { Set($0.files.map(\.path)) },
                       Set(["Downloads/f.bin", "Documents/f.bin"].map { root.appendingPathComponent($0).path }))
    }

    /// A copy in a cache or temporary folder can vanish with the next clean; the copy kept by default is one the
    /// person put somewhere on purpose, even when the cached copy is older or has the shorter path.
    func testTheDefaultKeeperIsNeverACachedCopyWhenAnotherExists() async throws {
        let root = try fixture()
        let cached = try write(root.appendingPathComponent("Library/Caches/a.bin"), bytes: 30_000)
        let kept = try write(root.appendingPathComponent("Documents/Projects/a.bin"), bytes: 30_000)
        try age(cached, days: 10)
        try age(kept, days: 1)
        let groups = try await DuplicateFinder().groups(in: try await catalogFiles(root))
        XCTAssertEqual(groups.first?.defaultKeeper.path, kept.path)
    }

    func testGroupsIdenticalContentAndSeparatesSameSizeDifferentContent() async throws {
        let root = try fixture()
        try write(root.appendingPathComponent("a"), bytes: 30_000, byte: 0x41)
        try write(root.appendingPathComponent("b"), bytes: 30_000, byte: 0x41)
        try write(root.appendingPathComponent("c"), bytes: 30_000, byte: 0x42)
        try write(root.appendingPathComponent("unique"), bytes: 31_000, byte: 0x41)
        let groups = try await DuplicateFinder().groups(in: try await catalogFiles(root))
        XCTAssertEqual(groups.count, 1)
        XCTAssertEqual(Set(groups[0].files.map(\.name)), ["a", "b"])
        XCTAssertEqual(groups[0].reclaimableBytes, groups[0].files[1].allocatedBytes)
    }

    func testFilesThatOnlyDifferAfterThePrefixAreNotGrouped() async throws {
        let root = try fixture()
        let first = Data(repeating: 0x41, count: 200_000)
        var second = first
        second[199_999] = 0x42
        try first.write(to: root.appendingPathComponent("first"))
        try second.write(to: root.appendingPathComponent("second"))
        let groups = try await DuplicateFinder().groups(in: try await catalogFiles(root))
        XCTAssertTrue(groups.isEmpty, "Equal 64 KB prefixes must not be mistaken for equal files")
    }

    func testDefaultKeeperIsTheOldestThenTheShortestPath() async throws {
        let root = try fixture()
        let newest = try write(root.appendingPathComponent("a-newest"), bytes: 20_000)
        let oldLong = try write(root.appendingPathComponent("folder/deep/old-long"), bytes: 20_000)
        let oldShort = try write(root.appendingPathComponent("old"), bytes: 20_000)
        try age(newest, days: 1)
        // Exactly the same age: the tie goes to the shortest path.
        let stamp = Date(timeIntervalSince1970: Date().addingTimeInterval(-30 * 86_400).timeIntervalSince1970.rounded(.down))
        for url in [oldLong, oldShort] {
            try FileManager.default.setAttributes([.modificationDate: stamp], ofItemAtPath: url.path)
        }
        let groups = try await DuplicateFinder().groups(in: try await catalogFiles(root))
        XCTAssertEqual(groups.first?.files.map(\.path), [oldShort.path, oldLong.path, newest.path])
        XCTAssertEqual(groups.first?.defaultKeeper.path, oldShort.path)
    }

    func testProgressIsMonotonicAndReachesTheTotalInBytes() async throws {
        let root = try fixture()
        try write(root.appendingPathComponent("a"), bytes: 150_000, byte: 1)
        try write(root.appendingPathComponent("b"), bytes: 150_000, byte: 1)
        try write(root.appendingPathComponent("c"), bytes: 150_000, byte: 2)
        let recorder = ProgressRecorder()
        _ = try await DuplicateFinder().groups(in: try await catalogFiles(root)) { recorder.add($0) }
        let values = recorder.values
        XCTAssertEqual(values.first?.completedBytes, 0)
        XCTAssertEqual(values.last?.completedBytes, 450_000)
        XCTAssertEqual(Set(values.map(\.totalBytes)), [450_000])
        XCTAssertEqual(values.map(\.completedBytes), values.map(\.completedBytes).sorted())
    }

    func testUnreadableFileIsSkippedAndProgressStillCompletes() async throws {
        let root = try fixture()
        for name in ["a", "b", "locked"] { try write(root.appendingPathComponent(name), bytes: 40_000) }
        let files = try await catalogFiles(root)
        let locked = root.appendingPathComponent("locked")
        try FileManager.default.setAttributes([.posixPermissions: 0o000], ofItemAtPath: locked.path)
        addTeardownBlock { _ = try? FileManager.default.setAttributes([.posixPermissions: 0o644], ofItemAtPath: locked.path) }
        let recorder = ProgressRecorder()
        let groups = try await DuplicateFinder().groups(in: files) { recorder.add($0) }
        XCTAssertEqual(groups.count, 1)
        XCTAssertEqual(Set(groups[0].files.map(\.name)), ["a", "b"])
        XCTAssertEqual(recorder.values.last?.completedBytes, 120_000)
    }

    func testFileChangedAfterTheScanIsLeftOut() async throws {
        let root = try fixture()
        try write(root.appendingPathComponent("a"), bytes: 40_000)
        let b = try write(root.appendingPathComponent("b"), bytes: 40_000)
        let files = try await catalogFiles(root)
        try write(b, bytes: 40_000, byte: 0x7A)
        let groups = try await DuplicateFinder().groups(in: files)
        XCTAssertTrue(groups.isEmpty)
    }

    /// Files are hashed side by side and finish in any order, yet the progress bar must only move forward: a
    /// report worked out earlier must never land after a later one.
    func testProgressNeverStepsBack() throws {
        let recorder = ProgressRecorder()
        let slot = TrackerSlot()
        let secondFile = DispatchGroup()
        let tracker = ProgressTracker(total: 300) { progress in
            if progress.completedBytes == 100 {
                // Another file finishes while the first one is being reported; a tracker that reports under its
                // lock makes it wait, so this wait runs out.
                DispatchQueue.global().async(group: secondFile) { slot.tracker?.add(200) }
                _ = secondFile.wait(timeout: .now() + 0.5)
            }
            recorder.add(progress)
        }
        slot.tracker = tracker
        tracker.add(100)
        XCTAssertEqual(secondFile.wait(timeout: .now() + 5), .success, "the second file was never counted")
        XCTAssertEqual(recorder.values.map(\.completedBytes), [100, 300])
    }

    func testCancellationThrows() async throws {
        let root = try fixture()
        for index in 0..<12 { try write(root.appendingPathComponent("f\(index)"), bytes: 500_000) }
        let files = try await catalogFiles(root)
        let task = Task { try await DuplicateFinder().groups(in: files) }
        task.cancel()
        do {
            _ = try await task.value
            XCTFail("Expected cancellation")
        } catch is CancellationError {}
    }
}

private final class ProgressRecorder: @unchecked Sendable {
    private let lock = NSLock()
    private var storage: [DuplicateProgress] = []
    func add(_ progress: DuplicateProgress) { lock.withLock { storage.append(progress) } }
    var values: [DuplicateProgress] { lock.withLock { storage } }
}

/// Lets the tracker's own report reach the tracker. Set once before the first `add`, read only afterwards.
private final class TrackerSlot: @unchecked Sendable {
    var tracker: ProgressTracker?
}
