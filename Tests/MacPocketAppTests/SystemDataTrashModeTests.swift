import Foundation
@testable import MacPocketCore
import XCTest
@testable import MacPocketApp
import MacPocketTestSupport

/// In "Çöp Sepeti’ne Taşı" mode, rows that run a command are still deleted for good; the page must say so before and
/// after, and never report them as moved to the Trash.
@MainActor
final class SystemDataTrashModeTests: XCTestCase {
    func testACommandRowInTrashModeIsReportedAsDeletedNotMovedToTheTrash() async throws {
        let base = try XCTUnwrap(realpath(FileManager.default.temporaryDirectory.path, nil).map { String(cString: $0) })
        let root = URL(fileURLWithPath: base).appending(path: "trash-mode-\(UUID().uuidString)", directoryHint: .isDirectory)
        defer { try? FileManager.default.removeItem(at: root) }
        let cache = root.appending(path: "Library/Caches/Homebrew", directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: cache, withIntermediateDirectories: true)
        try Data(repeating: 1, count: 4_096).write(to: cache.appending(path: "pkg.tar"))

        let cacheRow = SystemDataItem(id: "pkg.homebrew", group: .packages, title: "Homebrew", detail: "", safety: .review,
                                      regeneration: .downloadsAgain, paths: [cache.path], sizeBytes: 4_096, action: .removeFolder)
        let commandRow = SystemDataItem(id: "docker.images", group: .docker, title: "Etiketsiz imajlar", detail: "", safety: .review,
                                        regeneration: .downloadsAgain, paths: [], sizeBytes: 2_000_000,
                                        action: .run(SystemDataCommand("/usr/local/bin/docker", ["image", "prune", "--force"])))
        let store = SystemDataHistoryStore(url: root.appending(path: "history.json"))
        try await store.saveLastReport(SystemDataReport(scannedAt: Date(), items: [cacheRow, commandRow], totalBytes: 10_000_000,
                                                        freeBytes: 0, purgeableBytes: 0, complete: true))
        var environment = SystemDataEnvironment(home: root, systemRoot: root.appending(path: "system"), temporaryDirectory: root,
                                                toolSearchPaths: [], run: { _, _ in nil }, capacity: { nil })
        environment.keptOldCopies = { [] }
        let moved = Locked<[String]>([])
        let trash = FileTrashService(move: { url in moved.mutate { $0.append(url.lastPathComponent) }; return url })
        let defaults = temporaryDefaults()
        defaults.set(true, forKey: SystemDataViewModel.rememberChangesKey)
        let page = SystemDataViewModel(defaults: defaults, store: store, environment: environment,
                                       remover: SystemDataRemover(trash: trash, runCommand: { _, _ in (0, "") }, freeSpace: { nil },
                                                                  keptOldCopies: { [] }),
                                       archiver: SystemDataArchiver(manifest: root.appending(path: "archives.json")),
                                       removalMode: { .moveToTrash }, summaryFile: nil, authenticate: { _ in .approved })
        await page.restoreLastReport()
        XCTAssertEqual(Set(page.items.map(\.id)), ["pkg.homebrew", "docker.images"])

        page.requestRemoval(of: page.items)
        let preview = try XCTUnwrap(page.pendingPreview)
        XCTAssertTrue(preview.isPermanent, "Return must not confirm a plan that deletes a command row for good")
        await page.confirmRemoval()

        XCTAssertEqual(moved.value, ["Homebrew"], "only the folder went to the Trash")
        let status = try XCTUnwrap(page.statusMessage)
        XCTAssertTrue(status.contains(String(localized: "\(1) öğe Çöp Sepeti’ne taşındı")), status)
        XCTAssertFalse(status.contains("Çöp Sepeti boşaltıldı"), "no Trash row was emptied: \(status)")
        XCTAssertTrue(status.contains(String(localized: "\(1) öğe kalıcı olarak silindi")), status)
    }
}

/// Every access goes through the lock.
private final class Locked<Value>: @unchecked Sendable {
    private let lock = NSLock()
    private var stored: Value
    init(_ value: Value) { stored = value }
    var value: Value { lock.withLock { stored } }
    func mutate(_ change: (inout Value) -> Void) { lock.withLock { change(&stored) } }
}
