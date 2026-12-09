import Foundation
import MacPocketCore
import XCTest
@testable import MacPocketApp
import MacPocketTestSupport

/// A tool moved after the scan makes its old folder the Storage Location's (ADR 0016): archiving or compressing
/// a row that reaches it is refused at that moment, not only at the next scan.
@MainActor
final class SystemDataDeveloperManagedPageTests: XCTestCase {
    private final class OldCopies: @unchecked Sendable {
        private let lock = NSLock()
        private var stored: [String] = []
        var paths: [String] {
            get { lock.withLock { stored } }
            set { lock.withLock { stored = newValue } }
        }
    }

    func testArchivingARowThatBecameAnOldCopyIsRefused() async throws {
        let base = try XCTUnwrap(realpath(FileManager.default.temporaryDirectory.path, nil).map { String(cString: $0) })
        let root = URL(fileURLWithPath: base).appending(path: "developer-managed-page-\(UUID().uuidString)", directoryHint: .isDirectory)
        defer { try? FileManager.default.removeItem(at: root) }
        let folder = root.appending(path: "DerivedData/App-abc", directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        try Data(count: 100_000).write(to: folder.appending(path: "build.o"))

        let row = SystemDataItem(id: "xcode.derivedData.App", group: .xcode, title: "App", detail: "", safety: .review,
                                 regeneration: .rebuildsLocally, paths: [folder.path], sizeBytes: 100_000, action: .removeFolder)
        let store = SystemDataHistoryStore(url: root.appending(path: "history.json"))
        try await store.saveLastReport(SystemDataReport(scannedAt: Date(), items: [row], totalBytes: 100_000, freeBytes: 0, purgeableBytes: 0, complete: true))

        let oldCopies = OldCopies()
        var environment = SystemDataEnvironment(home: root, systemRoot: root.appending(path: "system"), temporaryDirectory: root,
                                                toolSearchPaths: [], run: { _, _ in nil }, capacity: { nil })
        environment.keptOldCopies = { oldCopies.paths }
        let defaults = temporaryDefaults()
        defaults.set(true, forKey: SystemDataViewModel.rememberChangesKey)
        let page = SystemDataViewModel(defaults: defaults, store: store, environment: environment,
                                       remover: SystemDataRemover(runCommand: { _, _ in (1, "unused") }, keptOldCopies: { oldCopies.paths }),
                                       archiver: SystemDataArchiver(manifest: root.appending(path: "archives.json")),
                                       summaryFile: nil, authenticate: { _ in .approved })
        await page.restoreLastReport()
        let restored = try XCTUnwrap(page.items.first { $0.id == row.id })
        XCTAssertTrue(restored.isArchivable)

        oldCopies.paths = [root.appending(path: "DerivedData").path]
        await page.archive([restored])

        XCTAssertTrue(FileManager.default.fileExists(atPath: folder.appending(path: "build.o").path), "the old copy is untouched")
        XCTAssertTrue(page.archives.isEmpty)
        XCTAssertEqual(page.errorMessage, "App: " + SystemDataRemovalError.managedByDeveloper.localizedDescription)
    }
}
