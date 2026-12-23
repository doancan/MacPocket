import Foundation
import MacPocketCore
import XCTest
@testable import MacPocketApp
import MacPocketTestSupport

@MainActor
final class SystemDataConfirmationTests: XCTestCase {
    private final class ModeBox: @unchecked Sendable {
        private let lock = NSLock()
        private var stored = RemovalMode.deletePermanently
        var mode: RemovalMode {
            get { lock.withLock { stored } }
            set { lock.withLock { stored = newValue } }
        }
    }

    private struct Setup {
        let root: URL
        let page: SystemDataViewModel
        let item: SystemDataItem
    }

    /// A scanned page with one Homebrew cache row; `history` is where the page keeps its history and last report.
    private func scannedPage(mode: ModeBox = ModeBox(), history: ((URL) throws -> URL)? = nil) async throws -> Setup {
        let base = try XCTUnwrap(realpath(FileManager.default.temporaryDirectory.path, nil).map { String(cString: $0) })
        let root = URL(fileURLWithPath: base).appending(path: "system-data-confirm-\(UUID().uuidString)", directoryHint: .isDirectory)
        let home = root.appending(path: "home", directoryHint: .isDirectory)
        let cacheFile = home.appending(path: "Library/Caches/Homebrew/pkg.tar")
        try FileManager.default.createDirectory(at: cacheFile.deletingLastPathComponent(), withIntermediateDirectories: true)
        try FileManager.default.createDirectory(at: home.appending(path: "tmp"), withIntermediateDirectories: true)
        try Data(count: 1_000_000).write(to: cacheFile)
        let environment = SystemDataEnvironment(home: home, systemRoot: root.appending(path: "system"), temporaryDirectory: home.appending(path: "tmp"),
                                                toolSearchPaths: [], run: { _, _ in nil }, capacity: { nil })
        let defaults = temporaryDefaults()
        defaults.set(true, forKey: SystemDataViewModel.rememberChangesKey)
        let historyURL = try history?(root) ?? root.appending(path: "history.json")
        let page = SystemDataViewModel(defaults: defaults, store: SystemDataHistoryStore(url: historyURL),
                                       environment: environment, remover: SystemDataRemover(runCommand: { _, _ in (1, "unused") }, reprove: { [environment] in await SystemDataReproof.decide($0, env: environment) }),
                                       archiver: SystemDataArchiver(manifest: root.appending(path: "a.json")),
                                       removalMode: { mode.mode }, summaryFile: nil, authenticate: { _ in .approved })
        page.startScan()
        for _ in 0..<400 { if page.report != nil, !page.isScanning { break }; try await Task.sleep(for: .milliseconds(50)) }
        let item = try XCTUnwrap(page.items.first { $0.id == "pkg.homebrew" })
        return Setup(root: root, page: page, item: item)
    }

    /// A scan reads the hidden rows when it starts; one hidden while it runs must not come back when it ends or is
    /// stopped, where "select the safe ones" would pick it.
    func testARowHiddenDuringAScanStaysHidden() async throws {
        let s = try await scannedPage()
        defer { try? FileManager.default.removeItem(at: s.root) }
        s.page.startScan()
        s.page.hide(s.item)
        s.page.cancelScan()
        XCTAssertFalse(s.page.items.contains { $0.id == s.item.id }, "after a stopped scan")

        s.page.unhideAll()
        for _ in 0..<400 where s.page.isScanning { try await Task.sleep(for: .milliseconds(50)) }
        XCTAssertTrue(s.page.items.contains { $0.id == s.item.id })
        s.page.startScan()
        await Task.yield()  // the scan task starts with the lists as they are here
        s.page.hide(s.item)
        for _ in 0..<400 where s.page.isScanning { try await Task.sleep(for: .milliseconds(50)) }
        XCTAssertFalse(s.page.isScanning)
        XCTAssertFalse(s.page.items.contains { $0.id == s.item.id }, "after a finished scan")
        XCTAssertFalse(try XCTUnwrap(s.page.report).items.contains { $0.id == s.item.id })
    }

    /// The daily scan runs for minutes before it cleans.
    func testARowHiddenOrCleaningSwitchedOffDuringTheAutomaticScanIsRespected() async throws {
        let s = try await scannedPage()
        defer { try? FileManager.default.removeItem(at: s.root) }
        let report = try XCTUnwrap(s.page.report), defaults = temporaryDefaults()
        var settings = SystemDataAutomationSettings()
        settings.autoClean = true
        settings.save(to: defaults)
        XCTAssertTrue(SystemDataAutomationService.wanted(report, in: defaults).report.items.contains { $0.id == s.item.id })

        defaults.set([s.item.id], forKey: SystemDataViewModel.hiddenKey)
        settings.autoClean = false
        settings.save(to: defaults)
        let wanted = SystemDataAutomationService.wanted(report, in: defaults)
        XCTAssertFalse(wanted.report.items.contains { $0.id == s.item.id })
        XCTAssertFalse(wanted.settings.autoClean)
    }

    /// The picker in the open confirmation changes the mode the plan shows and the removal uses.
    func testChangingTheModeInTheOpenConfirmationChangesThePlan() async throws {
        let box = ModeBox()
        let s = try await scannedPage(mode: box)
        defer { try? FileManager.default.removeItem(at: s.root) }
        s.page.requestRemoval(of: [s.item])
        XCTAssertEqual(s.page.pendingPreview?.mode, .deletePermanently)

        box.mode = .moveToTrash
        s.page.removalModeChanged()
        XCTAssertEqual(s.page.pendingPreview?.mode, .moveToTrash)
        XCTAssertEqual(s.page.pendingPreview?.lines.map(\.id), ["pkg.homebrew"])
        XCTAssertTrue(s.page.pendingPreview?.movesToTrash == true)
    }

    /// Without the saved report the removed row would come back on the next launch; that must not pass quietly.
    func testAReportThatCannotBeSavedAfterARemovalIsReported() async throws {
        let s = try await scannedPage(history: { root in
            // A file where the store's folder should be: every write fails.
            let blocker = root.appending(path: "blocker")
            try Data().write(to: blocker)
            return blocker.appending(path: "history.json")
        })
        defer { try? FileManager.default.removeItem(at: s.root) }
        s.page.requestRemoval(of: [s.item])
        await s.page.confirmRemoval()
        XCTAssertFalse(s.page.items.contains { $0.id == "pkg.homebrew" }, "the removal itself went through")
        XCTAssertNotNil(s.page.errorMessage)
    }

    /// A rescan empties the list and refills it; a confirmation opened before it must not act on what is there so far.
    func testARescanClosesTheOpenConfirmation() async throws {
        let s = try await scannedPage()
        defer { try? FileManager.default.removeItem(at: s.root) }
        s.page.requestRemoval(of: [s.item])
        s.page.startScan()
        XCTAssertNil(s.page.pendingPreview)
        await s.page.confirmRemoval()
        XCTAssertTrue(FileManager.default.fileExists(atPath: s.item.paths[0]), "nothing is removed without a new confirmation")
    }

    /// A row hidden while the confirmation is open withdraws it instead of being dropped from the removal quietly.
    func testHidingAPreviewedRowClosesTheConfirmation() async throws {
        let s = try await scannedPage()
        defer { try? FileManager.default.removeItem(at: s.root) }
        s.page.requestRemoval(of: [s.item])
        s.page.hide(s.item)
        XCTAssertNil(s.page.pendingPreview)
    }
}
