import Foundation
import MacPocketCore
import XCTest
@testable import MacPocketApp
import MacPocketTestSupport

/// A Shrink that stops partway keeps what it already compressed: the row shows its new size and the page says
/// both what was saved and why the run stopped.
@MainActor
final class SystemDataShrinkPageTests: XCTestCase {
    func testAShrinkThatStopsPartwayShowsTheSavingAndTheReason() async throws {
        let base = try XCTUnwrap(realpath(FileManager.default.temporaryDirectory.path, nil).map { String(cString: $0) })
        let root = URL(fileURLWithPath: base).appending(path: "shrink-page-\(UUID().uuidString)", directoryHint: .isDirectory)
        defer { try? FileManager.default.removeItem(at: root) }
        let folder = root.appending(path: "DerivedData/App-abc", directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let line = "func shrink() { return compress(value) }\n"
        try Data(String(repeating: line, count: 8_000_000 / line.utf8.count).utf8).write(to: folder.appending(path: "first.o"))   // the largest goes first
        try Data(String(repeating: line, count: 4_000_000 / line.utf8.count).utf8).write(to: folder.appending(path: "second.o"))
        let sizeBefore: Int64 = 12_000_000

        let row = SystemDataItem(id: "xcode.derivedData.App", group: .xcode, title: "App", detail: "", safety: .review,
                                 regeneration: .rebuildsLocally, paths: [folder.path], sizeBytes: sizeBefore, action: .removeFolder)
        let store = SystemDataHistoryStore(url: root.appending(path: "history.json"))
        try await store.saveLastReport(SystemDataReport(scannedAt: Date(), items: [row], totalBytes: sizeBefore, freeBytes: 0, purgeableBytes: 0, complete: true))
        var environment = SystemDataEnvironment(home: root, systemRoot: root.appending(path: "system"), temporaryDirectory: root,
                                                toolSearchPaths: [], run: { _, _ in nil }, capacity: { nil })
        environment.keptOldCopies = { [] }
        let shrinker = SystemDataShrinker(run: { executable, arguments in
            if arguments.contains(where: { $0.hasSuffix("/second.o") }) { return (1, "disk on fire") }
            return await SystemDataShrinker.liveRunner(executable, arguments)
        }, availableBytes: { _ in 1_000_000_000_000 }, busyTools: { _ in [] }, now: { Date().addingTimeInterval(7_200) }, concurrency: 1)
        let defaults = temporaryDefaults()
        defaults.set(true, forKey: SystemDataViewModel.rememberChangesKey)
        let page = SystemDataViewModel(defaults: defaults, store: store, environment: environment,
                                       remover: SystemDataRemover(runCommand: { _, _ in (1, "unused") }, keptOldCopies: { [] }),
                                       archiver: SystemDataArchiver(manifest: root.appending(path: "archives.json")),
                                       shrinker: shrinker, summaryFile: nil, authenticate: { _ in .approved })
        await page.restoreLastReport()
        let restored = try XCTUnwrap(page.items.first { $0.id == row.id })
        XCTAssertTrue(restored.isShrinkable)

        await page.shrink([restored])

        let shown = try XCTUnwrap(page.items.first { $0.id == row.id })
        XCTAssertLessThan(shown.sizeBytes, sizeBefore - 4_000_000, "the compressed file's saving is shown")
        XCTAssertNotNil(page.statusMessage)
        let problem = try XCTUnwrap(page.errorMessage)
        XCTAssertTrue(problem.hasPrefix("App: ") && problem.contains("disk on fire"), problem)
    }
}
