import Foundation
import MacPocketCore
import MacPocketTestSupport
import os
import XCTest
@testable import MacPocketApp

/// Shrinking, archiving and scanning asked for at the same time: a second tap before the first one shows, and a row
/// used while a scan refills the list.
@MainActor
final class SystemDataOverlapTests: XCTestCase {
    private var root: URL!
    private var folder: URL!
    private static let sizeBefore: Int64 = 12_000_000

    override func setUp() async throws {
        try await super.setUp()
        let base = try XCTUnwrap(realpath(FileManager.default.temporaryDirectory.path, nil).map { path in
            defer { free(path) }
            return String(cString: path)
        })
        root = URL(fileURLWithPath: base).appending(path: "overlap-\(UUID().uuidString)", directoryHint: .isDirectory)
        folder = root.appending(path: "DerivedData/App-abc", directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let line = "func shrink() { return compress(value) }\n"
        try Data(String(repeating: line, count: 4_000_000 / line.utf8.count).utf8).write(to: folder.appending(path: "first.o"))
    }

    override func tearDown() async throws {
        try? FileManager.default.removeItem(at: root)
        try await super.tearDown()
    }

    func testTwoQuickTapsShrinkOnce() async throws {
        let runs = OSAllocatedUnfairLock(initialState: 0)
        let (page, row) = try await page { executable, arguments in
            runs.withLock { $0 += 1 }
            return await SystemDataShrinker.liveRunner(executable, arguments)
        }
        async let first: Void = page.shrink([row])
        async let second: Void = page.shrink([row])
        _ = await (first, second)
        XCTAssertEqual(runs.withLock { $0 }, 1)
        XCTAssertNil(page.errorMessage)
    }

    func testTwoQuickTapsArchiveOnce() async throws {
        let (page, row) = try await page()
        async let first: Void = page.archive([row])
        async let second: Void = page.archive([row])
        _ = await (first, second)
        XCTAssertEqual(page.archives.count, 1)
        XCTAssertNil(page.errorMessage, "the folder was archived; nothing went wrong")
    }

    /// The list is refilled by the scan: what is found so far is incomplete, and the scan would bring the row back.
    func testNothingIsArchivedShrunkOrRemovedDuringAScan() async throws {
        let runs = OSAllocatedUnfairLock(initialState: 0)
        let (page, row) = try await page { _, _ in
            runs.withLock { $0 += 1 }
            return (1, "unused")
        }
        page.startScan()
        page.requestRemoval(of: [row])
        XCTAssertNil(page.pendingPreview)
        await page.archive([row])
        await page.shrink([row])
        XCTAssertEqual(runs.withLock { $0 }, 0, "no shrink either")
        XCTAssertTrue(FileManager.default.fileExists(atPath: folder.appending(path: "first.o").path))
        XCTAssertTrue(page.archives.isEmpty)
        page.cancelScan()
    }

    func testNoScanStartsWhileAFolderIsShrinking() async throws {
        let started = OSAllocatedUnfairLock(initialState: false)
        let model = OSAllocatedUnfairLock<SystemDataViewModel?>(initialState: nil)
        let (page, row) = try await page { executable, arguments in
            let page = model.withLock { $0 }
            await page?.startScan()
            let scanning = await page?.isScanning ?? false
            started.withLock { $0 = scanning }
            return await SystemDataShrinker.liveRunner(executable, arguments)
        }
        model.withLock { $0 = page }
        await page.shrink([row])
        XCTAssertFalse(started.withLock { $0 })
        XCTAssertLessThan(try XCTUnwrap(page.items.first).sizeBytes, Self.sizeBefore)
    }

    /// Stopping ends the tool with a failure code, which is not an error to show.
    func testStoppingAShrinkKeepsTheOriginalWithoutAnError() async throws {
        let model = OSAllocatedUnfairLock<SystemDataViewModel?>(initialState: nil)
        let stopped = OSAllocatedUnfairLock(initialState: false)
        let (page, row) = try await page { _, _ in
            await model.withLock { $0 }?.stopShrinking()
            stopped.withLock { $0 = true }
            return (SIGTERM, "terminated")
        }
        model.withLock { $0 = page }
        page.startShrinking([row])
        page.startShrinking([row])
        while !stopped.withLock({ $0 }) { try await Task.sleep(for: .milliseconds(5)) }
        while !page.canChangeList { try await Task.sleep(for: .milliseconds(5)) }
        XCTAssertNil(page.errorMessage)
        XCTAssertNil(page.statusMessage)
        XCTAssertEqual(page.items.first?.sizeBytes, Self.sizeBefore)
        XCTAssertEqual(try FileManager.default.contentsOfDirectory(atPath: folder.path), ["first.o"])
    }

    func testTheLargestEntriesAreReadAgainAfterAScan() async throws {
        let (page, row) = try await page()
        await page.loadBreakdown(for: row)
        XCTAssertNotNil(page.breakdowns[row.id])
        page.startScan()
        XCTAssertNil(page.breakdowns[row.id])
        page.cancelScan()
    }

    func testTheLargestEntriesAreReadAgainAfterAShrink() async throws {
        let (page, row) = try await page()
        await page.loadBreakdown(for: row)
        await page.shrink([row])
        XCTAssertNil(page.breakdowns[row.id])
    }

    // MARK: Fixture

    /// A page showing one folder from a saved scan; everything it can reach is inside the temporary folder.
    private func page(run: @escaping SystemDataShrinker.CommandRunner = SystemDataShrinker.liveRunner) async throws -> (SystemDataViewModel, SystemDataItem) {
        let row = SystemDataItem(id: "xcode.derivedData.App", group: .xcode, title: "App", detail: "", safety: .review,
                                 regeneration: .rebuildsLocally, paths: [folder.path], sizeBytes: Self.sizeBefore, action: .removeFolder)
        let store = SystemDataHistoryStore(url: root.appending(path: "history.json"))
        try await store.saveLastReport(SystemDataReport(scannedAt: Date(), items: [row], totalBytes: Self.sizeBefore, freeBytes: 0,
                                                        purgeableBytes: 0, complete: true))
        var environment = SystemDataEnvironment(home: root, systemRoot: root.appending(path: "system"), temporaryDirectory: root,
                                                toolSearchPaths: [], run: { _, _ in nil }, capacity: { nil })
        environment.keptOldCopies = { [] }
        let defaults = temporaryDefaults()
        defaults.set(true, forKey: SystemDataViewModel.rememberChangesKey)
        let page = SystemDataViewModel(defaults: defaults, store: store, environment: environment,
                                       remover: SystemDataRemover(runCommand: { _, _ in (1, "unused") }, keptOldCopies: { [] }),
                                       archiver: SystemDataArchiver(manifest: root.appending(path: "archives.json"), availableBytes: { _ in 1_000_000_000_000 }),
                                       shrinker: SystemDataShrinker(run: run, availableBytes: { _ in 1_000_000_000_000 }, busyTools: { _ in [] },
                                                                    now: { Date().addingTimeInterval(7_200) }, concurrency: 1),
                                       summaryFile: nil, authenticate: { _ in .approved })
        await page.restoreLastReport()
        return (page, try XCTUnwrap(page.items.first { $0.id == row.id }))
    }
}
