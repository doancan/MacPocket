import Foundation
@testable import MacPocketCore
import XCTest
@testable import MacPocketApp
import MacPocketTestSupport

/// "Remember what changed" off means no history is written, even by a scan or clean that started while it was on,
/// and a history that could not be erased is reported rather than shown as empty.
@MainActor
final class SystemDataHistoryErasingTests: XCTestCase {
    private func temporaryRoot() throws -> URL {
        let base = try XCTUnwrap(realpath(FileManager.default.temporaryDirectory.path, nil).map { String(cString: $0) })
        let root = URL(fileURLWithPath: base).appending(path: "history-erasing-\(UUID().uuidString)", directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        return root
    }

    private func record() -> SystemDataDeletionRecord {
        SystemDataDeletionRecord(date: Date(), itemID: "x", title: "x", bytes: 1, paths: [], status: .skipped, reason: "r")
    }

    func testAnAutomaticWriteAfterTheSettingWasSwitchedOffLeavesNoHistory() async throws {
        let root = try temporaryRoot()
        defer { try? FileManager.default.removeItem(at: root) }
        let file = root.appending(path: "history.json")
        let defaults = temporaryDefaults()
        defaults.set(true, forKey: SystemDataViewModel.rememberChangesKey)
        let service = SystemDataAutomationService(defaults: defaults, store: SystemDataHistoryStore(url: file))
        let entry = record()

        // A clean that started while the setting was on, and finishes after the person switched it off.
        defaults.set(false, forKey: SystemDataViewModel.rememberChangesKey)
        let written = await service.updateHistory("the removal history") { $0.recordDeletion(entry) }

        XCTAssertNil(written)
        XCTAssertFalse(FileManager.default.fileExists(atPath: file.path))

        defaults.set(true, forKey: SystemDataViewModel.rememberChangesKey)
        let remembered = await service.updateHistory("the removal history") { $0.recordDeletion(entry) }
        XCTAssertEqual(remembered?.deletions.count, 1)
        XCTAssertTrue(FileManager.default.fileExists(atPath: file.path))
    }

    func testAHistoryThatCannotBeErasedIsReportedAndKept() async throws {
        let root = try temporaryRoot()
        defer {
            try? FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: root.path)
            try? FileManager.default.removeItem(at: root)
        }
        let store = SystemDataHistoryStore(url: root.appending(path: "history.json"))
        let entry = record()
        _ = try await store.update { $0.recordDeletion(entry) }
        let defaults = temporaryDefaults()
        defaults.set(true, forKey: SystemDataViewModel.rememberChangesKey)
        let page = SystemDataViewModel(defaults: defaults, store: store, summaryFile: nil)
        await page.setRememberChanges(true)
        XCTAssertEqual(page.history.deletions.count, 1)

        // A read-only folder: the file cannot be removed.
        try FileManager.default.setAttributes([.posixPermissions: 0o555], ofItemAtPath: root.path)
        await page.eraseHistory()

        XCTAssertNotNil(page.errorMessage)
        XCTAssertEqual(page.history.deletions.count, 1, "the page must not show an empty history while the file is still there")
    }
}
