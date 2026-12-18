import XCTest
@testable import MacPocketApp
@testable import MacPocketCore
import MacPocketTestSupport

@MainActor
final class AreaMapModelTests: XCTestCase {
    private var defaults: UserDefaults!

    override func setUp() async throws {
        try await super.setUp()
        defaults = temporaryDefaults()
    }

    private func fixture() throws -> URL {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("MacPocket-areamap-" + UUID().uuidString)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        addTeardownBlock { try? FileManager.default.removeItem(at: root) }
        return try canonicalFileURL(root)
    }

    @discardableResult
    private func write(_ url: URL, megabytes: Double, byte: UInt8 = 0x41) throws -> URL {
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try Data(repeating: byte, count: Int(megabytes * 1_048_576)).write(to: url)
        return url
    }

    private func age(_ url: URL, days: Double) throws {
        try FileManager.default.setAttributes([.modificationDate: Date().addingTimeInterval(-days * 86_400)], ofItemAtPath: url.path)
    }

    private func scanned(_ root: URL) async -> AreaMapModel {
        let model = AreaMapModel(defaults: defaults)
        model.scan(root)
        await model.waitUntilIdle()
        return model
    }

    /// Two identical 2 MB files in different folders, one distinct file and one old file.
    private func standardFixture() throws -> URL {
        let root = try fixture()
        let original = try write(root.appendingPathComponent("a/original.bin"), megabytes: 2)
        try write(root.appendingPathComponent("b/copy.bin"), megabytes: 2)
        try write(root.appendingPathComponent("b/other.bin"), megabytes: 3, byte: 0x42)
        try age(original, days: 400)
        return root
    }

    func testScanFeedsTheTreeTheListsAndTheDuplicateFinder() async throws {
        let root = try standardFixture()
        let model = await scanned(root)
        XCTAssertNotNil(model.tree)
        XCTAssertEqual(model.catalog.large.count, 3)
        XCTAssertEqual(model.duplicateStatus, .ready, "duplicates run on their own after the scan")
        XCTAssertEqual(model.duplicateCount, 1)
        XCTAssertEqual(model.duplicateGroups[0].defaultKeeper.name, "original.bin", "the oldest copy is kept")
        model.mode = .large
        XCTAssertEqual(model.rows.first?.name, "other.bin")
        model.mode = .stale
        XCTAssertEqual(model.rows.map(\.name), ["original.bin"])
        model.mode = .folders
        XCTAssertEqual(Set(model.rows.map(\.name)), ["a", "b"])
        model.mode = .duplicates
        XCTAssertEqual(model.rows.map(\.name), ["original.bin", "copy.bin"], "the kept copy comes first")
        XCTAssertEqual(model.rows.map(\.isKeeper), [true, false])
    }

    func testOpeningDoesNotScanAndTheLastRootAndViewAreRemembered() async throws {
        let root = try standardFixture()
        let first = AreaMapModel(defaults: defaults)
        first.use(root, mode: .duplicates)
        XCTAssertNil(first.tree, "choosing a location does not scan it")
        let second = AreaMapModel(defaults: defaults)
        XCTAssertEqual(second.rootURL, root)
        XCTAssertEqual(second.mode, .duplicates)
        XCTAssertNil(second.tree, "the tab does not scan on open")
    }

    func testStoppingKeepsAPartialResult() async throws {
        let root = try standardFixture()
        let model = AreaMapModel(defaults: defaults)
        model.scan(root)
        model.stop()
        await model.waitUntilIdle()
        XCTAssertNotNil(model.tree, "Stop shows what was measured instead of discarding it")
        XCTAssertTrue(model.isPartial)
        XCTAssertTrue(model.stoppedEarly)
        XCTAssertNil(model.failure)
        XCTAssertNil(model.lastScanBytes(for: root), "a stopped scan's size is not the location's size")
    }

    func testACompleteScanRemembersTheLocationSize() async throws {
        let root = try standardFixture()
        let model = await scanned(root)
        XCTAssertEqual(model.lastScanBytes(for: root), model.tree?.allocatedBytes)
    }

    func testFilterNarrowsTheLists() async throws {
        let model = await scanned(try standardFixture())
        model.mode = .large
        model.filter.minimumBytes = 2_500_000
        XCTAssertEqual(model.rows.map(\.name), ["other.bin"])
        model.filter = AreaMapFilter()
        model.filter.olderThanDays = 365
        XCTAssertEqual(model.rows.map(\.name), ["original.bin"])
        model.filter = AreaMapFilter()
        model.filter.kinds = [.video]
        XCTAssertTrue(model.rows.isEmpty)
    }

    func testSelectionDoesNotCountAFolderAndItsContentsTwice() async throws {
        let root = try standardFixture()
        let model = await scanned(root)
        let folder = root.appendingPathComponent("b").path
        let child = root.appendingPathComponent("b/other.bin").path
        model.add([child])
        let childBytes = model.selectedBytes
        model.add([folder])
        XCTAssertEqual(model.selectedEntries.map(\.path), [folder], "the folder covers what is selected inside it")
        XCTAssertGreaterThan(model.selectedBytes, childBytes)
        XCTAssertEqual(model.selectedBytes, model.tree?.node(at: folder)?.allocatedBytes)
        XCTAssertNil(model.entry(at: root.path), "the scanned root is never offered")
    }

    func testSelectionSurvivesViewsAndFolderNavigation() async throws {
        let root = try standardFixture()
        let model = await scanned(root)
        let copy = root.appendingPathComponent("b/copy.bin").path
        model.toggle(copy)
        model.mode = .large
        model.enter(root.appendingPathComponent("a").path)
        XCTAssertEqual(model.mode, .map)
        XCTAssertTrue(model.isSelected(copy))
        // A table reporting its own (empty) selection must not drop items it does not show.
        model.replaceSelection(among: [root.appendingPathComponent("a/original.bin").path], with: [])
        XCTAssertTrue(model.isSelected(copy))
    }

    func testRemovalUpdatesTreeCatalogAndDuplicatesTogether() async throws {
        let root = try standardFixture()
        let model = await scanned(root)
        let before = try XCTUnwrap(model.tree?.allocatedBytes)
        let copy = root.appendingPathComponent("b/copy.bin")
        let freed = try XCTUnwrap(model.entry(at: copy.path)).allocatedBytes
        model.toggle(copy.path)
        model.removeSelection(mode: .deletePermanently)
        await model.waitUntilIdle()
        XCTAssertFalse(FileManager.default.fileExists(atPath: copy.path))
        XCTAssertEqual(model.tree?.allocatedBytes, before - freed)
        XCTAssertNil(model.tree?.node(at: copy.path))
        XCTAssertFalse(model.catalog.large.contains { $0.path == copy.path })
        XCTAssertEqual(model.duplicateCount, 0, "a group with a single copy left is no group")
        XCTAssertTrue(model.selection.isEmpty)
        XCTAssertNil(model.failure)
        XCTAssertNotNil(model.resultMessage)
    }

    func testRemovingAFolderTogetherWithItsSelectedChildSucceeds() async throws {
        let root = try standardFixture()
        let model = await scanned(root)
        let folder = root.appendingPathComponent("b")
        model.add([root.appendingPathComponent("b/other.bin").path, folder.path])
        model.removeSelection(mode: .deletePermanently)
        await model.waitUntilIdle()
        XCTAssertFalse(FileManager.default.fileExists(atPath: folder.path))
        XCTAssertNil(model.failure, "the child of a removed folder is not removed (and failed) separately")
        XCTAssertTrue(model.catalog.large.allSatisfy { !$0.path.hasPrefix(folder.path + "/") })
        XCTAssertTrue(model.selection.isEmpty)
    }

    func testAtLeastOneCopyOfEveryDuplicateGroupStays() async throws {
        let root = try standardFixture()
        let model = await scanned(root)
        let original = root.appendingPathComponent("a/original.bin")
        let copy = root.appendingPathComponent("b/copy.bin")
        model.add([original.path, copy.path])
        XCTAssertEqual(model.groupsWithoutSurvivor.count, 1)
        model.removeSelection(mode: .deletePermanently)
        await model.waitUntilIdle()
        XCTAssertTrue(FileManager.default.fileExists(atPath: original.path))
        XCTAssertTrue(FileManager.default.fileExists(atPath: copy.path), "the removal was refused")
        XCTAssertNotNil(model.failure, "a refused removal says why instead of doing nothing")
        XCTAssertEqual(model.removalRefusal, model.failure)
    }

    /// The one-copy rule is checked against the disk, not only against the selection: when the kept copy was
    /// edited or deleted after the scan, deleting the "extra" copy would remove the last copy of the content.
    func testAnExtraCopyStaysWhenTheKeptCopyChangedAfterTheScan() async throws {
        let root = try standardFixture()
        let model = await scanned(root)
        let original = root.appendingPathComponent("a/original.bin")
        let copy = root.appendingPathComponent("b/copy.bin")
        model.selectExtraCopies()
        XCTAssertEqual(model.selection, [copy.path])
        try write(original, megabytes: 2, byte: 0x7A)
        model.removeSelection(mode: .deletePermanently)
        await model.waitUntilIdle()
        XCTAssertTrue(FileManager.default.fileExists(atPath: copy.path), "the only copy of the scanned content stays")
        XCTAssertTrue(try XCTUnwrap(model.failure).contains("original.bin"), "the message names the kept copy")
        XCTAssertNil(model.resultMessage)
    }

    func testAnExtraCopyStaysWhenTheKeptCopyWasDeletedAfterTheScan() async throws {
        let root = try standardFixture()
        let model = await scanned(root)
        let original = root.appendingPathComponent("a/original.bin")
        let copy = root.appendingPathComponent("b/copy.bin")
        model.selectExtraCopies()
        try FileManager.default.removeItem(at: original)
        model.removeSelection(mode: .deletePermanently)
        await model.waitUntilIdle()
        XCTAssertTrue(FileManager.default.fileExists(atPath: copy.path))
        XCTAssertTrue(try XCTUnwrap(model.failure).contains("original.bin"))
    }

    func testTheMessageNamesTheCopyMeantToStayWhenThePersonRemovesTheKeptOne() async throws {
        let root = try standardFixture()
        let model = await scanned(root)
        let original = root.appendingPathComponent("a/original.bin")
        let copy = root.appendingPathComponent("b/copy.bin")
        model.toggle(original.path)
        try write(copy, megabytes: 2, byte: 0x7A)
        model.removeSelection(mode: .deletePermanently)
        await model.waitUntilIdle()
        XCTAssertTrue(FileManager.default.fileExists(atPath: original.path))
        let failure = try XCTUnwrap(model.failure)
        XCTAssertTrue(failure.contains("copy.bin") && !failure.contains("original.bin"), failure)
    }

    /// Removing a folder is its own decision: duplicates living inside it must not make it undeletable.
    func testAFolderHoldingEveryCopyCanStillBeRemoved() async throws {
        let root = try fixture()
        try write(root.appendingPathComponent("pair/one.bin"), megabytes: 2)
        try write(root.appendingPathComponent("pair/two.bin"), megabytes: 2)
        try write(root.appendingPathComponent("keep/other.bin"), megabytes: 1.5, byte: 0x42)
        let model = await scanned(root)
        XCTAssertEqual(model.duplicateCount, 1)
        let folder = root.appendingPathComponent("pair")
        model.toggle(folder.path)
        XCTAssertNil(model.removalRefusal)
        model.removeSelection(mode: .deletePermanently)
        await model.waitUntilIdle()
        XCTAssertFalse(FileManager.default.fileExists(atPath: folder.path))
        XCTAssertEqual(model.duplicateCount, 0)
        XCTAssertNil(model.failure)
    }

    /// "Fazla Kopyaları Seç" picks the extra copy; selecting the folder that holds the kept one as well would
    /// remove every copy.
    func testSelectingTheFolderOfTheKeptCopyAlongWithTheExtraCopiesIsRefused() async throws {
        let root = try standardFixture()
        let model = await scanned(root)
        let original = root.appendingPathComponent("a/original.bin")
        model.selectExtraCopies()
        model.add([root.appendingPathComponent("a").path])
        XCTAssertEqual(model.groupsWithoutSurvivor.count, 1)
        model.removeSelection(mode: .deletePermanently)
        await model.waitUntilIdle()
        XCTAssertTrue(FileManager.default.fileExists(atPath: original.path))
        XCTAssertTrue(FileManager.default.fileExists(atPath: root.appendingPathComponent("b/copy.bin").path), "the removal was refused")
        XCTAssertEqual(model.failure, model.removalRefusal)
    }

    /// Files below the retained depth have no node of their own, yet every size above them has to shrink.
    func testRemovingAFileBelowTheRetainedDepthShrinksEveryAncestor() async throws {
        let root = try fixture()
        let deep = try write(root.appendingPathComponent("a/b/c/d/e/big.bin"), megabytes: 4)
        try write(root.appendingPathComponent("a/b/c/d/e/small.bin"), megabytes: 1.2, byte: 0x42)
        try write(root.appendingPathComponent("a/sibling.bin"), megabytes: 1.1, byte: 0x43)
        let model = await scanned(root)
        let tree = try XCTUnwrap(model.tree)
        XCTAssertNil(tree.node(at: deep.path), "the file lies below the retained levels")
        let freed = try XCTUnwrap(model.entry(at: deep.path)).allocatedBytes
        let before = ["a", "a/b", "a/b/c"].map { tree.node(at: root.appendingPathComponent($0).path) }
        model.toggle(deep.path)
        model.removeSelection(mode: .deletePermanently)
        await model.waitUntilIdle()
        XCTAssertFalse(FileManager.default.fileExists(atPath: deep.path))
        let after = try XCTUnwrap(model.tree)
        XCTAssertEqual(after.allocatedBytes, tree.allocatedBytes - freed)
        XCTAssertEqual(after.fileCount, tree.fileCount - 1)
        for (index, name) in ["a", "a/b", "a/b/c"].enumerated() {
            let node = try XCTUnwrap(after.node(at: root.appendingPathComponent(name).path))
            XCTAssertEqual(node.allocatedBytes, try XCTUnwrap(before[index]).allocatedBytes - freed, name)
            XCTAssertEqual(node.fileCount, try XCTUnwrap(before[index]).fileCount - 1, name)
        }
        XCTAssertFalse(model.catalog.large.contains { $0.path == deep.path })
        XCTAssertEqual(model.duplicateCount, 0)
    }

    func testKeeperChoiceDrivesTheExtraCopiesSelection() async throws {
        let root = try standardFixture()
        let model = await scanned(root)
        let original = root.appendingPathComponent("a/original.bin").path
        let copy = root.appendingPathComponent("b/copy.bin").path
        model.selectExtraCopies()
        XCTAssertEqual(model.selection, [copy])
        model.mode = .duplicates
        model.setKeeper(copy)
        XCTAssertEqual(model.rows.first?.path, copy, "the chosen copy leads its group")
        model.selectExtraCopies()
        XCTAssertEqual(model.selection, [original])
        XCTAssertTrue(model.groupsWithoutSurvivor.isEmpty)
    }

    // MARK: "Silmeden önce Touch ID veya parola iste"

    private final class Prompts: @unchecked Sendable {
        private let lock = NSLock()
        private var count = 0
        var asked: Int { lock.withLock { count } }
        func record() { lock.withLock { count += 1 } }
    }

    /// Scans the standard fixture with the setting as given, selects one file and confirms its removal.
    private func removeOneFile(requireAuthentication: Bool, outcome: RemovalAuthentication) async throws -> (model: AreaMapModel, file: URL, prompts: Prompts) {
        defaults.set(requireAuthentication, forKey: SystemDataViewModel.confirmDeleteWithAuthenticationKey)
        let prompts = Prompts()
        let model = AreaMapModel(defaults: defaults, authenticate: { _ in prompts.record(); return outcome })
        let root = try standardFixture()
        model.scan(root)
        await model.waitUntilIdle()
        let file = root.appendingPathComponent("b/other.bin")
        model.toggle(file.path)
        model.removeSelection(mode: .deletePermanently)
        await model.waitUntilIdle()
        return (model, file, prompts)
    }

    func testRemovalWithTheSettingOffNeverPrompts() async throws {
        let run = try await removeOneFile(requireAuthentication: false, outcome: .failed)
        XCTAssertEqual(run.prompts.asked, 0)
        XCTAssertFalse(FileManager.default.fileExists(atPath: run.file.path))
    }

    func testRemovalWithTheSettingOnAsksAndRemovesOnceApproved() async throws {
        let run = try await removeOneFile(requireAuthentication: true, outcome: .approved)
        XCTAssertEqual(run.prompts.asked, 1)
        XCTAssertFalse(FileManager.default.fileExists(atPath: run.file.path))
        XCTAssertNil(run.model.failure)
    }

    func testAFailedCheckRemovesNothingAndExplains() async throws {
        let run = try await removeOneFile(requireAuthentication: true, outcome: .failed)
        XCTAssertTrue(FileManager.default.fileExists(atPath: run.file.path))
        XCTAssertNotNil(run.model.failure)
        XCTAssertFalse(run.model.busy)
        XCTAssertTrue(run.model.isSelected(run.file.path), "the selection stays for another try")
    }

    func testADismissedCheckRemovesNothingWithoutAnError() async throws {
        let run = try await removeOneFile(requireAuthentication: true, outcome: .cancelled)
        XCTAssertTrue(FileManager.default.fileExists(atPath: run.file.path))
        XCTAssertNil(run.model.failure, "dismissing the prompt is a choice, not an error")
        XCTAssertFalse(run.model.busy)
    }

    func testTheMapIsBusyButNotRemovingWhileThePromptIsUp() async throws {
        defaults.set(true, forKey: SystemDataViewModel.confirmDeleteWithAuthenticationKey)
        let gate = AsyncStream<RemovalAuthentication>.makeStream()
        let model = AreaMapModel(defaults: defaults, authenticate: { _ in
            for await outcome in gate.stream { return outcome }
            return .cancelled
        })
        let root = try standardFixture()
        model.scan(root)
        await model.waitUntilIdle()
        let file = root.appendingPathComponent("b/other.bin")
        model.toggle(file.path)
        model.removeSelection(mode: .deletePermanently)
        XCTAssertTrue(model.busy, "a second removal cannot ask again")
        XCTAssertFalse(model.working, "nothing is being removed yet")
        gate.continuation.yield(.approved)
        await model.waitUntilIdle()
        XCTAssertFalse(FileManager.default.fileExists(atPath: file.path))
        XCTAssertFalse(model.busy)
    }

    func testChangingTheSelectionDuringThePromptWithdrawsTheRemoval() async throws {
        defaults.set(true, forKey: SystemDataViewModel.confirmDeleteWithAuthenticationKey)
        let gate = AsyncStream<RemovalAuthentication>.makeStream()
        let model = AreaMapModel(defaults: defaults, authenticate: { _ in
            for await outcome in gate.stream { return outcome }
            return .cancelled
        })
        let root = try standardFixture()
        model.scan(root)
        await model.waitUntilIdle()
        let file = root.appendingPathComponent("b/other.bin")
        model.toggle(file.path)
        model.removeSelection(mode: .deletePermanently)
        model.toggle(file.path)
        gate.continuation.yield(.approved)
        await model.waitUntilIdle()
        XCTAssertTrue(FileManager.default.fileExists(atPath: file.path))
    }

    /// A partial failure says how many items stayed and which, not only the first few reasons.
    func testAPartialFailureCountsAndNamesTheItemsThatStayed() async throws {
        let root = try fixture()
        var paths: Set<String> = []
        for (index, name) in ["bad-a", "bad-b", "bad-c", "bad-d", "bad-e", "ok-a", "ok-b", "ok-c"].enumerated() {
            paths.insert(try write(root.appendingPathComponent("files/\(name).bin"), megabytes: 0.2, byte: UInt8(index + 1)).path)
        }
        let trash = FileTrashService(move: { $0 }, delete: { url in
            if url.lastPathComponent.hasPrefix("bad") { throw POSIXError(.EACCES) }
            try FileManager.default.removeItem(at: url)
        })
        let model = AreaMapModel(defaults: defaults, trashService: trash)
        model.scan(root)
        await model.waitUntilIdle()
        model.select(paths)
        XCTAssertEqual(model.selection.count, 8)
        model.removeSelection(mode: .deletePermanently)
        await model.waitUntilIdle()
        let failure = try XCTUnwrap(model.failure)
        XCTAssertTrue(failure.contains("5 öğe kaldırılamadı"), failure)
        XCTAssertTrue(failure.contains("bad-a.bin: "), "the first item is named with its reason: \(failure)")
        XCTAssertTrue(failure.contains("2 öğe daha"), "the items not shown are counted: \(failure)")
        XCTAssertEqual(model.selection.count, 5, "the items that stayed are still selected")
    }

    func testChangingTheSelectionDuringThePromptSaysNothingWasRemoved() async throws {
        defaults.set(true, forKey: SystemDataViewModel.confirmDeleteWithAuthenticationKey)
        let gate = AsyncStream<RemovalAuthentication>.makeStream()
        let model = AreaMapModel(defaults: defaults, authenticate: { _ in
            for await outcome in gate.stream { return outcome }
            return .cancelled
        })
        let root = try standardFixture()
        model.scan(root)
        await model.waitUntilIdle()
        let file = root.appendingPathComponent("b/other.bin")
        model.toggle(file.path)
        model.removeSelection(mode: .deletePermanently)
        model.toggle(file.path)
        gate.continuation.yield(.approved)
        await model.waitUntilIdle()
        XCTAssertTrue(FileManager.default.fileExists(atPath: file.path))
        XCTAssertNotNil(model.failure, "an approved prompt that removes nothing says why")
    }

    func testACheckThatCannotRunDoesNotBlockRemoval() async throws {
        let run = try await removeOneFile(requireAuthentication: true, outcome: .unavailable)
        XCTAssertFalse(FileManager.default.fileExists(atPath: run.file.path))
        XCTAssertNil(run.model.failure)
    }

    /// A folder's own dates change only with its direct children, so its identity alone does not show work
    /// saved deeper inside after the scan; those files were never in the confirmed size and must not go.
    func testAFolderWithFilesAddedDeepInsideAfterTheScanIsKept() async throws {
        let root = try standardFixture()
        let deep = root.appendingPathComponent("b/sub/deep")
        try FileManager.default.createDirectory(at: deep, withIntermediateDirectories: true)
        let model = await scanned(root)
        let folder = root.appendingPathComponent("b")
        model.toggle(folder.path)
        // File dates have whole-second precision in the check; step past the scan's second.
        try await Task.sleep(for: .milliseconds(1_100))
        let fresh = try write(deep.appendingPathComponent("new.bin"), megabytes: 0.1)
        model.removeSelection(mode: .deletePermanently)
        await model.waitUntilIdle()
        XCTAssertTrue(FileManager.default.fileExists(atPath: fresh.path), "work saved after the scan stays")
        XCTAssertTrue(FileManager.default.fileExists(atPath: folder.path))
        XCTAssertNotNil(model.failure)
    }

    func testRemovalIsRefusedWhenTheFileChangedAfterTheScan() async throws {
        let root = try standardFixture()
        let model = await scanned(root)
        let other = root.appendingPathComponent("b/other.bin")
        model.toggle(other.path)
        try write(other, megabytes: 1, byte: 0x7A)
        model.removeSelection(mode: .deletePermanently)
        await model.waitUntilIdle()
        XCTAssertTrue(FileManager.default.fileExists(atPath: other.path), "validation still compares the identity captured at scan time")
        XCTAssertNotNil(model.failure)
    }
}
