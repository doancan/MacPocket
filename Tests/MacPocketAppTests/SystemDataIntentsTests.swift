import AppIntents
import Foundation
@testable import MacPocketCore
import XCTest
@testable import MacPocketApp
import MacPocketTestSupport

@MainActor
final class SystemDataIntentsTests: XCTestCase {
    private func fixture() throws -> (root: URL, environment: SystemDataEnvironment) {
        let base = try XCTUnwrap(realpath(FileManager.default.temporaryDirectory.path, nil).map { String(cString: $0) })
        let root = URL(fileURLWithPath: base).appending(path: "system-data-intent-\(UUID().uuidString)", directoryHint: .isDirectory)
        let home = root.appending(path: "home", directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: home.appending(path: "tmp"), withIntermediateDirectories: true)
        func write(_ relative: String, megabytes: Int) throws {
            let file = home.appending(path: relative)
            try FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
            try Data(count: megabytes * 1_000_000).write(to: file)
        }
        try write("Library/Caches/Homebrew/pkg.tar", megabytes: 10)          // Safe
        try write(".cargo/registry/crate.bin", megabytes: 8)                  // Review
        let environment = SystemDataEnvironment(home: home, systemRoot: root.appending(path: "system"),
                                                temporaryDirectory: home.appending(path: "tmp"), toolSearchPaths: [], run: { _, _ in nil }, capacity: { nil })
        return (root, environment)
    }

    func testFreeSafeItemsRemovesOnlySafePasswordFreeItemsAndLeavesReviewItems() async throws {
        let (root, environment) = try fixture()
        defer { try? FileManager.default.removeItem(at: root) }
        let result = await SystemDataIntentRunner.freeSafeItems(environment: environment, remover: SystemDataRemover(runCommand: { _, _ in (1, "unused") }, reprove: { [environment] in await SystemDataReproof.decide($0, env: environment) }),
                                                                 mode: .deletePermanently, runningBundleIDs: [], store: SystemDataHistoryStore(url: root.appending(path: "h.json")), remember: false, publish: { _ in })
        XCTAssertEqual(result.removedCount, 1)
        XCTAssertGreaterThanOrEqual(result.tally.freedBytes, 10_000_000)
        XCTAssertFalse(FileManager.default.fileExists(atPath: environment.home.appending(path: "Library/Caches/Homebrew/pkg.tar").path))
        XCTAssertTrue(FileManager.default.fileExists(atPath: environment.home.appending(path: ".cargo/registry/crate.bin").path), "Review items are never touched")
    }

    /// Shortcuts run with nobody watching: a permission error stays an error instead of popping a password
    /// dialog.
    func testFreeSafeItemsNeverAsksForAnAdministratorPassword() async throws {
        let (root, environment) = try fixture()
        defer { try? FileManager.default.removeItem(at: root) }
        let prompts = Locked(0)
        let denied = FileTrashService(move: { _ in throw CocoaError(.fileWriteNoPermission) },
                                      delete: { _ in throw CocoaError(.fileWriteNoPermission) },
                                      administrator: AdministratorRemover { _ in
            prompts.mutate { $0 += 1 }
            return .init(status: 0, output: "", errorOutput: "") })
        let result = await SystemDataIntentRunner.freeSafeItems(environment: environment, remover: SystemDataRemover(trash: denied, runCommand: { _, _ in (1, "unused") }, reprove: { [environment] in await SystemDataReproof.decide($0, env: environment) }),
                                                                 mode: .deletePermanently, runningBundleIDs: [], store: SystemDataHistoryStore(url: root.appending(path: "h.json")), remember: false, publish: { _ in })
        XCTAssertEqual(prompts.value, 0, "no password dialog")
        XCTAssertEqual(result.removedCount, 0)
    }

    func testFreeSafeItemsSkipsAnItemWhoseAppIsRunning() async throws {
        let (root, environment) = try fixture()
        defer { try? FileManager.default.removeItem(at: root) }
        let browsers = environment.home.appending(path: "Library/Caches/Google/Chrome/Default/data.bin")
        try FileManager.default.createDirectory(at: browsers.deletingLastPathComponent(), withIntermediateDirectories: true)
        try Data(count: 6_000_000).write(to: browsers)
        let result = await SystemDataIntentRunner.freeSafeItems(environment: environment, remover: SystemDataRemover(runCommand: { _, _ in (1, "unused") }, reprove: { [environment] in await SystemDataReproof.decide($0, env: environment) }),
                                                                 mode: .deletePermanently, runningBundleIDs: ["com.google.Chrome"], store: SystemDataHistoryStore(url: root.appending(path: "h.json")), remember: false, publish: { _ in })
        XCTAssertTrue(FileManager.default.fileExists(atPath: browsers.path), "Chrome is running, so its cache is left alone")
        XCTAssertEqual(result.removedCount, 1)
    }

    /// A Shortcut deletes with nobody watching: every attempt goes into the history, a failure is named in the
    /// answer, and space moved to the Trash is not called freed.
    func testTheShortcutCleanRecordsHistoryNamesFailuresAndKeepsTrashApart() async throws {
        let (root, environment) = try fixture()
        defer { try? FileManager.default.removeItem(at: root) }
        let temporary = environment.home.appending(path: "tmp/old/x.bin")
        try FileManager.default.createDirectory(at: temporary.deletingLastPathComponent(), withIntermediateDirectories: true)
        try Data(count: 2_000_000).write(to: temporary)
        let old = Date().addingTimeInterval(-10 * 86_400)
        for path in [temporary.path, temporary.deletingLastPathComponent().path] {
            try FileManager.default.setAttributes([.modificationDate: old], ofItemAtPath: path)
        }
        // The Homebrew cache goes to the Trash; the temporary files cannot be moved.
        let trash = FileTrashService(move: { url in
            if url.path.contains("/home/tmp/") { throw CocoaError(.fileWriteUnknown) }
            return url
        }, delete: { _ in throw CocoaError(.fileWriteUnknown) })
        let store = SystemDataHistoryStore(url: root.appending(path: "history.json"))
        let result = await SystemDataIntentRunner.freeSafeItems(environment: environment,
                                                                 remover: SystemDataRemover(trash: trash, runCommand: { _, _ in (1, "unused") }, reprove: { _ in true }),
                                                                 mode: .moveToTrash, runningBundleIDs: [], store: store, remember: true, publish: { _ in })
        XCTAssertEqual(result.removedCount, 1, "the failed row is not counted")
        XCTAssertEqual(result.tally.trashedCount, 1)
        XCTAssertEqual(result.tally.freedBytes, 0, "moved to the Trash is not freed")
        XCTAssertGreaterThan(result.tally.trashedBytes, 0)
        XCTAssertTrue(result.dialog.contains(String(localized: "Geçici dosyalar")), result.dialog)
        let records = await store.load().deletions
        XCTAssertEqual(Set(records.map(\.status)), [.removed, .failed], "\(records)")
    }

    func testAnIncompleteScanRemovesNothing() async throws {
        let (root, environment) = try fixture()
        defer { try? FileManager.default.removeItem(at: root) }
        let result = await SystemDataIntentRunner.clean(SystemDataReport(scannedAt: Date(), items: [], totalBytes: 0, freeBytes: 0, purgeableBytes: 0, complete: false),
                                                        environment: environment, remover: SystemDataRemover(runCommand: { _, _ in (1, "unused") }),
                                                        mode: .deletePermanently, runningBundleIDs: [], store: SystemDataHistoryStore(url: root.appending(path: "h.json")), remember: true, publish: { _ in })
        XCTAssertTrue(result.tally.isEmpty)
        XCTAssertEqual(result.dialog, String(localized: "Tarama tamamlanamadı; hiçbir şey silinmedi. Biraz sonra yeniden dene."))
    }

    func testTheScanBehindTheSizeIntentMeasuresTheFixture() async throws {
        let (root, environment) = try fixture()
        defer { try? FileManager.default.removeItem(at: root) }
        let report = await SystemDataIntentRunner.scan(environment: environment, hidden: [])
        XCTAssertTrue(report.complete)
        XCTAssertGreaterThanOrEqual(report.safeBytes, 10_000_000, "the Homebrew cache")
        XCTAssertLessThan(report.safeBytes, 18_000_000, "the Review item is not counted as safe")
    }

    /// Off by default: the actual intent reads this Mac's own folders, which takes minutes and can ask for access.
    func testSizeIntentReportsTheScannedTotalOnThisMac() async throws {
        try XCTSkipUnless(ProcessInfo.processInfo.environment["MACPOCKET_TEST_SYSTEM_DATA_SCAN"] == "1",
                          "Set MACPOCKET_TEST_SYSTEM_DATA_SCAN=1 to scan this Mac.")
        let outcome = try await SystemDataSizeIntent().perform()
        let bytes = try XCTUnwrap(outcome.value)
        XCTAssertGreaterThan(bytes, 0)
    }

    func testTheShortcutsProviderOffersEveryAction() {
        // Open page and diagnose connection, the two Sistem Verisi actions, pausing trackpad gestures and the
        // microphone mute, and starting and stopping Keep Awake; the system allows at most ten.
        XCTAssertEqual(SystemDataShortcuts.appShortcuts.count, 8)
    }
}

@MainActor
final class SystemDataMenuBarControllerTests: XCTestCase {
    private func defaults() -> UserDefaults { temporaryDefaults() }

    func testTheItemAppearsWithTheLastScanAndDisappearsWhenSwitchedOff() throws {
        let store = defaults()
        let controller = SystemDataMenuBarController(statusBar: .system, defaults: store, openTool: {})
        defer { controller.remove() }
        controller.refresh()
        XCTAssertNil(controller.statusItem, "off by default")

        SystemDataSummary(date: Date(), systemDataBytes: 41_000_000_000, safeBytes: 3_000_000_000, freeBytes: 167_000_000_000, purgeableBytes: 0).save(to: store)
        store.set(SystemDataMenuBarStyle.systemData.rawValue, forKey: SystemDataMenuBarStyle.key)
        controller.refresh()
        let item = try XCTUnwrap(controller.statusItem)
        XCTAssertEqual(item.button?.title.trimmingCharacters(in: .whitespaces), 41_000_000_000.formatted(.byteCount(style: .file, spellsOutZero: false)))
        let tooltip = try XCTUnwrap(item.button?.toolTip)
        XCTAssertTrue(tooltip.contains("41") && tooltip.contains("167"), tooltip)
        XCTAssertFalse(tooltip.contains("\\"), "the numbers are interpolated, not printed as code: \(tooltip)")
        XCTAssertNotNil(item.menu)
        XCTAssertEqual(item.menu?.items.first?.title, String(localized: "Disk Temizleyici’yi Aç"))

        store.set(SystemDataMenuBarStyle.icon.rawValue, forKey: SystemDataMenuBarStyle.key)
        controller.refresh()
        XCTAssertEqual(controller.statusItem?.button?.title, "", "icon only")

        store.set(SystemDataMenuBarStyle.off.rawValue, forKey: SystemDataMenuBarStyle.key)
        controller.refresh()
        XCTAssertNil(controller.statusItem)
    }

    func testChoosingTheMenuItemOpensTheTool() throws {
        let store = defaults()
        let opened = Locked<Int>(0)
        let controller = SystemDataMenuBarController(statusBar: .system, defaults: store, openTool: { opened.mutate { $0 += 1 } })
        defer { controller.remove() }
        store.set(SystemDataMenuBarStyle.icon.rawValue, forKey: SystemDataMenuBarStyle.key)
        controller.refresh()
        let open = try XCTUnwrap(controller.statusItem?.menu?.items.first)
        _ = open.target?.perform(open.action, with: open)
        XCTAssertEqual(opened.value, 1)
    }
}

private final class Locked<Value>: @unchecked Sendable {
    private let lock = NSLock()
    private var stored: Value
    init(_ value: Value) { stored = value }
    var value: Value { lock.withLock { stored } }
    func mutate(_ change: (inout Value) -> Void) { lock.withLock { change(&stored) } }
}

@MainActor
final class SystemDataExperienceTests: XCTestCase {
    private final class Capacity: @unchecked Sendable {
        private let lock = NSLock()
        private var freeBytes: Int64
        init(_ value: Int64) { freeBytes = value }
        func set(_ value: Int64) { lock.withLock { freeBytes = value } }
        func read() -> VolumeCapacity { lock.withLock { VolumeCapacity(name: "Test", totalBytes: 500_000_000_000, availableBytes: freeBytes, importantAvailableBytes: freeBytes) } }
    }

    private func fixture(extraSafeMegabytes: Int = 10) throws -> (root: URL, environment: SystemDataEnvironment, capacity: Capacity) {
        let base = try XCTUnwrap(realpath(FileManager.default.temporaryDirectory.path, nil).map { String(cString: $0) })
        let root = URL(fileURLWithPath: base).appending(path: "system-data-ux-\(UUID().uuidString)", directoryHint: .isDirectory)
        let home = root.appending(path: "home", directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: home.appending(path: "tmp"), withIntermediateDirectories: true)
        if extraSafeMegabytes > 0 {
            let file = home.appending(path: "Library/Caches/Homebrew/pkg.tar")
            try FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
            try Data(count: extraSafeMegabytes * 1_000_000).write(to: file)
        }
        let file = home.appending(path: ".cargo/registry/crate.bin")
        try FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
        try Data(count: 8_000_000).write(to: file)
        let capacity = Capacity(100_000_000_000)
        let environment = SystemDataEnvironment(home: home, systemRoot: root.appending(path: "system"), temporaryDirectory: home.appending(path: "tmp"),
                                                toolSearchPaths: [], run: { _, _ in nil }, capacity: { capacity.read() })
        return (root, environment, capacity)
    }

    private func model(_ environment: SystemDataEnvironment, defaults: UserDefaults, root: URL) -> SystemDataViewModel {
        SystemDataViewModel(defaults: defaults, store: SystemDataHistoryStore(url: root.appending(path: "history.json")), environment: environment,
                            remover: SystemDataRemover(runCommand: { _, _ in (1, "unused") }, reprove: { [environment] in await SystemDataReproof.decide($0, env: environment) }), archiver: SystemDataArchiver(manifest: root.appending(path: "a.json")),
                            removalMode: { .deletePermanently }, summaryFile: nil)
    }

    private func waitWhileScanning(_ model: SystemDataViewModel) async throws {
        for _ in 0..<400 where model.isScanning { try await Task.sleep(for: .milliseconds(20)) }
        XCTAssertFalse(model.isScanning, "the scan did not end")
    }

    private func addTrash(to environment: SystemDataEnvironment) throws {
        let trashed = environment.home.appending(path: ".Trash/old.bin")
        try FileManager.default.createDirectory(at: trashed.deletingLastPathComponent(), withIntermediateDirectories: true)
        try Data(count: 6_000_000).write(to: trashed)
    }

    // MARK: Fix list A

    /// The Trash is emptied for good even in "Çöp Sepeti’ne taşı" mode: it is not one of the items "moved to the Trash".
    func testEmptyingTheTrashWithOtherRowsInTrashModeIsNotCountedAsMovedToTheTrash() async throws {
        let (root, environment, _) = try fixture()
        defer { try? FileManager.default.removeItem(at: root) }
        try addTrash(to: environment)
        let moved = Locked<[URL]>([])
        let trash = FileTrashService(move: { url in moved.mutate { $0.append(url) }; return url })
        let page = SystemDataViewModel(defaults: temporaryDefaults(), store: SystemDataHistoryStore(url: root.appending(path: "history.json")),
                                       environment: environment, remover: SystemDataRemover(trash: trash, runCommand: { _, _ in (1, "unused") }, reprove: { [environment] in await SystemDataReproof.decide($0, env: environment) }),
                                       archiver: SystemDataArchiver(manifest: root.appending(path: "a.json")), removalMode: { .moveToTrash }, summaryFile: nil)
        try await scanned(page)
        page.requestRemoval(of: page.items.filter { ["pkg.homebrew", "trash.user"].contains($0.id) })
        let preview = try XCTUnwrap(page.pendingPreview)
        XCTAssertTrue(preview.isPermanent, "Return must not confirm a selection that empties the Trash")
        await page.confirmRemoval()
        XCTAssertEqual(moved.value.map(\.lastPathComponent), ["pkg.tar"], "only the cache went to the Trash")
        XCTAssertFalse(FileManager.default.fileExists(atPath: environment.home.appending(path: ".Trash/old.bin").path))
        let movedText = ByteCountFormatter.string(fromByteCount: try XCTUnwrap(preview.lines.first { $0.id == "pkg.homebrew" }).sizeBytes, countStyle: .file)
        XCTAssertTrue(try XCTUnwrap(page.statusMessage).hasPrefix(String(localized: "\(1) öğe Çöp Sepeti’ne taşındı (\(movedText)); alan Çöp Sepeti boşaltılınca geri gelir.")),
                      page.statusMessage ?? "")
    }

    func testStoppingAScanBringsBackThePreviousResultInsteadOfAPartialList() async throws {
        let (root, environment, _) = try fixture()
        defer { try? FileManager.default.removeItem(at: root) }
        let page = model(environment, defaults: temporaryDefaults(), root: root)
        try await scanned(page)
        let items = page.items, report = page.report
        page.startScan()
        page.cancelScan()
        try await waitWhileScanning(page)
        XCTAssertEqual(page.items, items)
        XCTAssertEqual(page.report, report)
    }

    func testStoppingTheFirstScanLeavesNothingToClean() async throws {
        let (root, environment, _) = try fixture()
        defer { try? FileManager.default.removeItem(at: root) }
        let page = model(environment, defaults: temporaryDefaults(), root: root)
        page.startScan()
        page.cancelScan()
        try await waitWhileScanning(page)
        XCTAssertNil(page.report)
        XCTAssertTrue(page.items.isEmpty)
        XCTAssertTrue(page.cleanableNow.isEmpty)
    }

    /// One tap acts on what a saved scan found; after a day the rows may be stale, so it asks for a rescan.
    func testAReportOlderThanADayAsksForARescanBeforeOneTapCleaning() async throws {
        let (root, environment, _) = try fixture()
        defer { try? FileManager.default.removeItem(at: root) }
        let clock = Locked(Date())
        var aging = environment
        aging.now = { clock.value }
        let page = model(aging, defaults: temporaryDefaults(), root: root)
        try await scanned(page)
        XCTAssertFalse(page.needsRescanBeforeCleaning)
        clock.mutate { $0 = $0.addingTimeInterval(25 * 3_600) }
        XCTAssertTrue(page.needsRescanBeforeCleaning)
        page.cleanSafeNow()
        XCTAssertNil(page.pendingPreview)
    }

    func testRestoringASavedReportHonoursPathsMarkedKeep() async throws {
        let (root, environment, _) = try fixture()
        defer { try? FileManager.default.removeItem(at: root) }
        let defaults = temporaryDefaults()
        try await scanned(model(environment, defaults: defaults, root: root))
        defaults.set([environment.home.appending(path: "Library/Caches/Homebrew/pkg.tar").path], forKey: SystemDataViewModel.keptPathsKey)
        let relaunched = model(environment, defaults: defaults, root: root)
        await relaunched.restoreLastReport()
        XCTAssertEqual(relaunched.items.map(\.id), ["pkg.cargo"])
    }

    /// The one-tap number counts what the button removes; the rest is named with its reason, not silently dropped.
    func testOneTapSaysWhatItSkipsAndWhy() async throws {
        let (root, environment, _) = try fixture()
        defer { try? FileManager.default.removeItem(at: root) }
        let appCache = environment.home.appending(path: "Library/Caches/com.example.Player/offline.bin")
        try FileManager.default.createDirectory(at: appCache.deletingLastPathComponent(), withIntermediateDirectories: true)
        try Data(count: 3_000_000).write(to: appCache)
        let page = model(environment, defaults: temporaryDefaults(), root: root)
        try await scanned(page)
        let player = try XCTUnwrap(page.items.first { $0.group == .appCaches })
        func block(_ item: SystemDataItem) -> SystemDataCleanBlock? {
            SystemDataAutoClean.block(for: item, runningBundleIDs: [], home: environment.home, temporaryDirectory: environment.temporaryDirectory)
        }
        XCTAssertEqual(block(player), .pickByHand)
        XCTAssertFalse(page.cleanableNow.contains { $0.id == player.id }, "an app's own cache is never part of one tap")
        XCTAssertNil(block(try XCTUnwrap(page.items.first { $0.id == "pkg.homebrew" })))
        XCTAssertEqual(page.skippedSafeItems.map(\.item.id), [player.id], "the headline's second line names what one tap leaves out")
        XCTAssertEqual(page.skippedSafeItems.first?.block, .pickByHand)
    }

    /// The reason names the open app as the person knows it.
    func testASkippedRowNamesItsOpenApp() async throws {
        let (root, environment, _) = try fixture()
        defer { try? FileManager.default.removeItem(at: root) }
        var running = environment
        running.runningApplications = { [RunningApplicationInfo(bundleID: "com.example.editor", name: "Editor")] }
        let page = model(running, defaults: temporaryDefaults(), root: root)
        XCTAssertEqual(page.skipReason(.appOpen(bundleID: "com.example.editor")), String(localized: "\("Editor") açık. Kapatınca temizlenir."))
        XCTAssertEqual(page.skipReason(.appOpen(bundleID: "com.example.gone")), String(localized: "\("com.example.gone") açık. Kapatınca temizlenir."))
    }

    private func scanned(_ model: SystemDataViewModel) async throws {
        model.startScan()
        for _ in 0..<400 { if model.report != nil, !model.isScanning { return }; try await Task.sleep(for: .milliseconds(50)) }
        XCTFail("the scan did not finish")
    }

    func testOneTapCleanSelectsOnlyCleanableSafeItemsShowsEveryCommandAndFreesSpaceAtOnce() async throws {
        let (root, environment, capacity) = try fixture()
        defer { try? FileManager.default.removeItem(at: root) }
        let defaults = temporaryDefaults()
        let page = model(environment, defaults: defaults, root: root)
        try await scanned(page)
        XCTAssertEqual(page.cleanableNow.map(\.id), ["pkg.homebrew"], "the Review item is never offered to the one-tap button")

        page.cleanSafeNow()
        let preview = try XCTUnwrap(page.pendingPreview, "one tap leads straight to the confirmation")
        XCTAssertEqual(preview.lines.map(\.id), ["pkg.homebrew"])
        XCTAssertTrue(preview.lines[0].operations[0].hasPrefix("rm -rf -- "))
        XCTAssertTrue(FileManager.default.fileExists(atPath: environment.home.appending(path: "Library/Caches/Homebrew/pkg.tar").path), "nothing is deleted before the confirmation")

        let freeBefore = try XCTUnwrap(page.report?.freeBytes)
        capacity.set(freeBefore + 10_000_000)   // the disk now has what the removal gave back
        await page.confirmRemoval()
        XCTAssertFalse(FileManager.default.fileExists(atPath: environment.home.appending(path: "Library/Caches/Homebrew/pkg.tar").path))
        XCTAssertEqual(page.report?.freeBytes, freeBefore + 10_000_000, "free space updates without a rescan")
        XCTAssertTrue(page.cleanableNow.isEmpty)
        XCTAssertNotNil(page.statusMessage)
    }

    func testTheNextLaunchShowsTheLastScanWithoutScanningAndWithoutWhatWasRemoved() async throws {
        let (root, environment, _) = try fixture()
        defer { try? FileManager.default.removeItem(at: root) }
        let defaults = temporaryDefaults()
        let page = model(environment, defaults: defaults, root: root)
        try await scanned(page)
        XCTAssertEqual(Set(page.items.map(\.id)), ["pkg.homebrew", "pkg.cargo"])
        page.requestRemoval(of: page.items.filter { $0.id == "pkg.homebrew" })
        await page.confirmRemoval()

        let summary = SystemDataSummary.load(from: defaults)
        let relaunched = model(environment, defaults: defaults, root: root)
        await relaunched.restoreLastReport()
        XCTAssertEqual(SystemDataSummary.load(from: defaults), summary, "restoring writes no summary")
        XCTAssertFalse(relaunched.isScanning, "opening the page never scans")
        XCTAssertEqual(relaunched.items.map(\.id), ["pkg.cargo"], "the removed row stays gone")
        // The file stores whole seconds.
        XCTAssertEqual(try XCTUnwrap(relaunched.report?.scannedAt).timeIntervalSince1970,
                       try XCTUnwrap(page.report?.scannedAt).timeIntervalSince1970, accuracy: 1)

        try FileManager.default.removeItem(at: environment.home.appending(path: ".cargo/registry"))
        let afterFolderWentAway = model(environment, defaults: defaults, root: root)
        await afterFolderWentAway.restoreLastReport()
        XCTAssertTrue(afterFolderWentAway.items.isEmpty, "a row whose folder is gone is not shown")
    }

    func testACancelledScanKeepsTheSavedReportAndRememberingOffKeepsNone() async throws {
        let (root, environment, _) = try fixture()
        defer { try? FileManager.default.removeItem(at: root) }
        let defaults = temporaryDefaults()
        try await scanned(model(environment, defaults: defaults, root: root))
        let cancelled = model(environment, defaults: defaults, root: root)
        cancelled.startScan()
        cancelled.cancelScan()
        for _ in 0..<200 where cancelled.isScanning { try await Task.sleep(for: .milliseconds(20)) }
        let next = model(environment, defaults: defaults, root: root)
        await next.restoreLastReport()
        XCTAssertEqual(Set(next.items.map(\.id)), ["pkg.homebrew", "pkg.cargo"])

        await next.setRememberChanges(false)
        let forgetting = model(environment, defaults: defaults, root: root)
        await forgetting.restoreLastReport()
        XCTAssertNil(forgetting.report, "with remembering off nothing is kept between launches")
    }

    func testSelectingTheSafeItemsNeverTicksTheTrashAndMatchesTheOneTapSet() async throws {
        let (root, environment, _) = try fixture()
        defer { try? FileManager.default.removeItem(at: root) }
        let trashed = environment.home.appending(path: ".Trash/old.bin")
        try FileManager.default.createDirectory(at: trashed.deletingLastPathComponent(), withIntermediateDirectories: true)
        try Data(count: 6_000_000).write(to: trashed)
        let page = model(environment, defaults: temporaryDefaults(), root: root)
        try await scanned(page)
        XCTAssertEqual(page.items.first { $0.id == "trash.user" }?.safety, .safe, "emptying the Trash is safe, just never automatic")
        page.toggleSafe()
        XCTAssertEqual(page.selection, ["pkg.homebrew"])
        XCTAssertEqual(page.selection, Set(page.cleanableNow.map(\.id)))
    }

    func testRowsKeptInTheOldCleanerStayHiddenUntilEverythingIsShownAgain() async throws {
        let (root, environment, _) = try fixture()
        defer { try? FileManager.default.removeItem(at: root) }
        let defaults = temporaryDefaults()
        defaults.set([environment.home.appending(path: "Library/Caches/Homebrew/pkg.tar").path], forKey: SystemDataViewModel.keptPathsKey)
        let page = model(environment, defaults: defaults, root: root)
        try await scanned(page)
        XCTAssertEqual(page.items.map(\.id), ["pkg.cargo"])
        XCTAssertEqual(page.hiddenCount, 1)
        page.unhideAll()
        for _ in 0..<400 where page.isScanning || !page.items.contains(where: { $0.id == "pkg.homebrew" }) {
            try await Task.sleep(for: .milliseconds(20))
        }
        XCTAssertNil(defaults.stringArray(forKey: SystemDataViewModel.keptPathsKey))
        XCTAssertTrue(page.items.contains { $0.id == "pkg.homebrew" })
    }

    func testTheCleanButtonDoesNothingWhenNothingIsCleanable() async throws {
        let (root, environment, _) = try fixture(extraSafeMegabytes: 0)
        defer { try? FileManager.default.removeItem(at: root) }
        let page = model(environment, defaults: temporaryDefaults(), root: root)
        try await scanned(page)
        XCTAssertTrue(page.cleanableNow.isEmpty)
        page.cleanSafeNow()
        XCTAssertNil(page.pendingPreview)
    }

    func testThePageRemembersTabSortAndOpenGroupsAcrossLaunches() async throws {
        let (root, environment, _) = try fixture()
        defer { try? FileManager.default.removeItem(at: root) }
        let defaults = temporaryDefaults()
        let first = model(environment, defaults: defaults, root: root)
        XCTAssertEqual(first.tab, .items)
        XCTAssertEqual(first.sort, .size)
        XCTAssertTrue(first.expandedGroups.isEmpty, "a fresh page starts as a folded map")
        first.tab = .history
        first.sort = .idle
        first.expandedGroups = [.packages, .xcode]
        let second = model(environment, defaults: defaults, root: root)
        XCTAssertEqual(second.tab, .history)
        XCTAssertEqual(second.sort, .idle)
        XCTAssertEqual(second.expandedGroups, [.packages, .xcode])
        defaults.set(Data("garbage".utf8), forKey: SystemDataViewModel.uiStateKey)
        let third = model(environment, defaults: defaults, root: root)
        XCTAssertEqual(third.tab, .items, "damaged saved state falls back to the defaults")
    }

    func testAnEmptyScanProducesAReportWithNoItemsSoThePageCanSayAllIsClean() async throws {
        let (root, environment, _) = try fixture(extraSafeMegabytes: 0)
        defer { try? FileManager.default.removeItem(at: root) }
        try FileManager.default.removeItem(at: environment.home.appending(path: ".cargo"))
        let page = model(environment, defaults: temporaryDefaults(), root: root)
        try await scanned(page)
        XCTAssertNotNil(page.report)
        XCTAssertTrue(page.items.isEmpty)
    }

    func testSearchIgnoresCaseAndDiacriticsSoTurkishNamesAreFoundByPlainLetters() async throws {
        let (root, environment, _) = try fixture()
        defer { try? FileManager.default.removeItem(at: root) }
        let page = model(environment, defaults: temporaryDefaults(), root: root)
        try await scanned(page)
        page.filter = "HOMEBREW"
        XCTAssertEqual(page.visibleItems.map(\.id), ["pkg.homebrew"])
        page.filter = "cargo kayit"   // the title is "Cargo kayıt defteri"
        XCTAssertEqual(page.visibleItems.map(\.id), ["pkg.cargo"], "ı matches i")
        page.filter = "xyz-nothing"
        XCTAssertTrue(page.visibleItems.isEmpty)
    }
}

@MainActor
final class SnapshotNoticeTests: XCTestCase {
    func testTheNoticeFiresOnlyWhenAPermanentRemovalGaveLittleBack() {
        typealias Page = SystemDataViewModel
        XCTAssertTrue(Page.spaceDidNotComeBack(mode: .deletePermanently, freedBytes: 5_000_000_000, freeBefore: 100_000_000_000, freeAfter: 100_200_000_000))
        XCTAssertFalse(Page.spaceDidNotComeBack(mode: .deletePermanently, freedBytes: 5_000_000_000, freeBefore: 100_000_000_000, freeAfter: 105_000_000_000), "all of it came back")
        XCTAssertFalse(Page.spaceDidNotComeBack(mode: .deletePermanently, freedBytes: 5_000_000_000, freeBefore: 100_000_000_000, freeAfter: 102_600_000_000), "just over half is fine")
        XCTAssertFalse(Page.spaceDidNotComeBack(mode: .moveToTrash, freedBytes: 5_000_000_000, freeBefore: 100_000_000_000, freeAfter: 100_000_000_000), "the Trash frees nothing by design")
        XCTAssertFalse(Page.spaceDidNotComeBack(mode: .deletePermanently, freedBytes: 50_000_000, freeBefore: 100_000_000_000, freeAfter: 100_000_000_000), "too small to judge")
        XCTAssertFalse(Page.spaceDidNotComeBack(mode: .deletePermanently, freedBytes: 5_000_000_000, freeBefore: nil, freeAfter: 1), "unknown capacity is never an accusation")
    }

    func testRemovingSnapshotsOpensTheNormalConfirmationWithTheirCommand() async throws {
        let base = try XCTUnwrap(realpath(FileManager.default.temporaryDirectory.path, nil).map { String(cString: $0) })
        let root = URL(fileURLWithPath: base).appending(path: "system-data-snap-\(UUID().uuidString)", directoryHint: .isDirectory)
        let home = root.appending(path: "home", directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: home.appending(path: "tmp"), withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }
        let environment = SystemDataEnvironment(home: home, systemRoot: root.appending(path: "system"), temporaryDirectory: home.appending(path: "tmp"),
                                                toolSearchPaths: [], run: { executable, _ in executable.hasSuffix("tmutil") ? "Snapshots for disk /:\ncom.apple.TimeMachine.2026-11-01-120000.local\n" : nil },
                                                capacity: { nil })
        let page = SystemDataViewModel(defaults: temporaryDefaults(), store: SystemDataHistoryStore(url: root.appending(path: "h.json")),
                                       environment: environment, remover: SystemDataRemover(runCommand: { _, _ in (0, "") }, reprove: { [environment] in await SystemDataReproof.decide($0, env: environment) }),
                                       archiver: SystemDataArchiver(manifest: root.appending(path: "a.json")), removalMode: { .deletePermanently }, summaryFile: nil)
        page.startScan()
        for _ in 0..<200 { if page.report != nil, !page.isScanning { break }; try await Task.sleep(for: .milliseconds(50)) }
        page.removeSnapshots()
        let preview = try XCTUnwrap(page.pendingPreview)
        XCTAssertEqual(preview.lines.map(\.id), ["snapshot.2026-11-01-120000"])
        XCTAssertTrue(preview.lines[0].operations[0].contains("tmutil deletelocalsnapshots 2026-11-01-120000"))
    }
}
