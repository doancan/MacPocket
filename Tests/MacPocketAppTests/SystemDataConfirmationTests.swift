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

    /// The picker in the open confirmation changes the mode the plan shows and the removal uses.
    func testChangingTheModeInTheOpenConfirmationChangesThePlanAndTheRemoval() async throws {
        let base = try XCTUnwrap(realpath(FileManager.default.temporaryDirectory.path, nil).map { String(cString: $0) })
        let root = URL(fileURLWithPath: base).appending(path: "sysdata-confirm-\(UUID().uuidString)", directoryHint: .isDirectory)
        defer { try? FileManager.default.removeItem(at: root) }
        let home = root.appending(path: "home", directoryHint: .isDirectory)
        let cacheFile = home.appending(path: "Library/Caches/Homebrew/pkg.tar")
        try FileManager.default.createDirectory(at: cacheFile.deletingLastPathComponent(), withIntermediateDirectories: true)
        try FileManager.default.createDirectory(at: home.appending(path: "tmp"), withIntermediateDirectories: true)
        try Data(count: 1_000_000).write(to: cacheFile)
        let environment = SystemDataEnvironment(home: home, systemRoot: root.appending(path: "system"), temporaryDirectory: home.appending(path: "tmp"),
                                                run: { _, _ in nil }, capacity: { nil })
        let box = ModeBox()
        let page = SystemDataViewModel(defaults: temporaryDefaults(), store: SystemDataHistoryStore(url: root.appending(path: "history.json")),
                                       environment: environment, remover: SystemDataRemover(runCommand: { _, _ in (1, "unused") }),
                                       archiver: SystemDataArchiver(manifest: root.appending(path: "a.json")),
                                       removalMode: { box.mode }, summaryFile: nil, authenticate: { _ in .approved })
        page.startScan()
        for _ in 0..<400 { if page.report != nil, !page.isScanning { break }; try await Task.sleep(for: .milliseconds(50)) }
        let item = try XCTUnwrap(page.items.first { $0.id == "pkg.homebrew" })
        page.requestRemoval(of: [item])
        XCTAssertEqual(page.pendingPreview?.mode, .deletePermanently)

        box.mode = .moveToTrash
        page.removalModeChanged()
        XCTAssertEqual(page.pendingPreview?.mode, .moveToTrash)
        XCTAssertEqual(page.pendingPreview?.lines.map(\.id), ["pkg.homebrew"])
        XCTAssertTrue(page.pendingPreview?.movesToTrash == true)
    }
}
