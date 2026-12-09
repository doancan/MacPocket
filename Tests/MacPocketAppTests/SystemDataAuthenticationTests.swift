import Foundation
import MacPocketCore
import XCTest
@testable import MacPocketApp
import MacPocketTestSupport

@MainActor
final class SystemDataAuthenticationTests: XCTestCase {
    private final class Prompts: @unchecked Sendable {
        private let lock = NSLock()
        private var reasons: [String] = []
        var asked: [String] { lock.withLock { reasons } }
        func record(_ reason: String) { lock.withLock { reasons.append(reason) } }
    }

    private struct Setup {
        let root: URL
        let cacheFile: URL
        let page: SystemDataViewModel
        let prompts: Prompts
    }

    private func setup(requireAuthentication: Bool, outcome: RemovalAuthentication) async throws -> Setup {
        let base = try XCTUnwrap(realpath(FileManager.default.temporaryDirectory.path, nil).map { String(cString: $0) })
        let root = URL(fileURLWithPath: base).appending(path: "system-data-auth-\(UUID().uuidString)", directoryHint: .isDirectory)
        let home = root.appending(path: "home", directoryHint: .isDirectory)
        let cacheFile = home.appending(path: "Library/Caches/Homebrew/pkg.tar")
        try FileManager.default.createDirectory(at: cacheFile.deletingLastPathComponent(), withIntermediateDirectories: true)
        try FileManager.default.createDirectory(at: home.appending(path: "tmp"), withIntermediateDirectories: true)
        try Data(count: 1_000_000).write(to: cacheFile)
        let environment = SystemDataEnvironment(home: home, systemRoot: root.appending(path: "system"), temporaryDirectory: home.appending(path: "tmp"),
                                                toolSearchPaths: [], run: { _, _ in nil }, capacity: { nil })
        let defaults = temporaryDefaults()
        defaults.set(requireAuthentication, forKey: SystemDataViewModel.confirmDeleteWithAuthenticationKey)
        let prompts = Prompts()
        let page = SystemDataViewModel(defaults: defaults, store: SystemDataHistoryStore(url: root.appending(path: "history.json")), environment: environment,
                                       remover: SystemDataRemover(runCommand: { _, _ in (1, "unused") }, reprove: { [environment] in await SystemDataReproof.decide($0, env: environment) }),
                                       archiver: SystemDataArchiver(manifest: root.appending(path: "a.json")),
                                       removalMode: { .deletePermanently }, summaryFile: nil,
                                       authenticate: { reason in prompts.record(reason); return outcome })
        page.startScan()
        for _ in 0..<400 { if page.report != nil, !page.isScanning { break }; try await Task.sleep(for: .milliseconds(50)) }
        let item = try XCTUnwrap(page.items.first { $0.id == "pkg.homebrew" }, "the scan finds the Homebrew cache")
        page.requestRemoval(of: [item])
        XCTAssertNotNil(page.pendingPreview)
        return Setup(root: root, cacheFile: cacheFile, page: page, prompts: prompts)
    }

    func testSettingOffNeverPromptsAndRemoves() async throws {
        let s = try await setup(requireAuthentication: false, outcome: .failed)
        defer { try? FileManager.default.removeItem(at: s.root) }
        await s.page.confirmRemoval()
        XCTAssertTrue(s.prompts.asked.isEmpty)
        XCTAssertFalse(FileManager.default.fileExists(atPath: s.cacheFile.path))
    }

    func testSettingOnAndApprovedRemoves() async throws {
        let s = try await setup(requireAuthentication: true, outcome: .approved)
        defer { try? FileManager.default.removeItem(at: s.root) }
        await s.page.confirmRemoval()
        XCTAssertEqual(s.prompts.asked.count, 1)
        XCTAssertFalse(FileManager.default.fileExists(atPath: s.cacheFile.path))
        XCTAssertNil(s.page.pendingPreview)
    }

    func testSettingOnAndFailureRemovesNothingKeepsConfirmationAndExplains() async throws {
        let s = try await setup(requireAuthentication: true, outcome: .failed)
        defer { try? FileManager.default.removeItem(at: s.root) }
        await s.page.confirmRemoval()
        XCTAssertTrue(FileManager.default.fileExists(atPath: s.cacheFile.path))
        XCTAssertNotNil(s.page.pendingPreview, "the confirmation stays so the person can retry or cancel")
        XCTAssertNotNil(s.page.confirmationProblem)
        XCTAssertFalse(s.page.removing)
    }

    func testSettingOnAndCancelRemovesNothingKeepsConfirmationWithoutAnError() async throws {
        let s = try await setup(requireAuthentication: true, outcome: .cancelled)
        defer { try? FileManager.default.removeItem(at: s.root) }
        await s.page.confirmRemoval()
        XCTAssertTrue(FileManager.default.fileExists(atPath: s.cacheFile.path))
        XCTAssertNotNil(s.page.pendingPreview)
        XCTAssertNil(s.page.confirmationProblem, "dismissing the prompt is a choice, not an error")
    }

    func testSettingOnButUnavailableDoesNotBlockRemoval() async throws {
        let s = try await setup(requireAuthentication: true, outcome: .unavailable)
        defer { try? FileManager.default.removeItem(at: s.root) }
        await s.page.confirmRemoval()
        XCTAssertFalse(FileManager.default.fileExists(atPath: s.cacheFile.path))
        XCTAssertNil(s.page.confirmationProblem)
    }
}
