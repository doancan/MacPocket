import Foundation
import MacPocketCore
import MacPocketTestSupport
import XCTest
@testable import MacPocketApp

/// Deleting an archive gives the folder up for good, so it waits for the person's yes and the identity check.
@MainActor
final class SystemDataArchiveDeletionTests: XCTestCase {
    private var root: URL!
    private var archive: URL!

    override func setUp() async throws {
        try await super.setUp()
        root = FileManager.default.temporaryDirectory.appending(path: "archive-deletion-\(UUID().uuidString)", directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        archive = root.appending(path: "node_modules.zip")
        try Data("zip".utf8).write(to: archive)
        let record: [String: Any] = ["id": "one", "title": "node_modules", "originalPath": root.appending(path: "node_modules").path,
                                     "archivePath": archive.path, "originalBytes": 3_000, "archiveBytes": 3,
                                     "createdAt": "2026-01-02T03:04:05Z"]
        try JSONSerialization.data(withJSONObject: [record]).write(to: root.appending(path: "archives.json"))
    }

    override func tearDown() async throws {
        try? FileManager.default.removeItem(at: root)
        try await super.tearDown()
    }

    private func page(requireAuthentication: Bool = false,
                      outcome: RemovalAuthentication = .approved) async throws -> (SystemDataViewModel, SystemDataArchiveRecord) {
        let defaults = temporaryDefaults()
        defaults.set(requireAuthentication, forKey: SystemDataViewModel.confirmDeleteWithAuthenticationKey)
        let environment = SystemDataEnvironment(home: root, systemRoot: root.appending(path: "system"), temporaryDirectory: root,
                                                toolSearchPaths: [], run: { _, _ in nil }, capacity: { nil })
        let page = SystemDataViewModel(defaults: defaults, store: SystemDataHistoryStore(url: root.appending(path: "history.json")),
                                       environment: environment, archiver: SystemDataArchiver(manifest: root.appending(path: "archives.json")),
                                       summaryFile: nil, authenticate: { _ in outcome })
        await page.loadArchives()
        return (page, try XCTUnwrap(page.archives.first))
    }

    func testAskingToDeleteRemovesNothingUntilConfirmed() async throws {
        let (page, record) = try await page()
        page.requestArchiveDeletion(record)
        XCTAssertEqual(page.archiveAwaitingDeletion, record)
        XCTAssertTrue(FileManager.default.fileExists(atPath: archive.path))

        await page.deleteArchive(record)
        XCTAssertFalse(FileManager.default.fileExists(atPath: archive.path))
        XCTAssertTrue(page.archives.isEmpty)
        XCTAssertNotNil(page.statusMessage)
        XCTAssertNil(page.errorMessage)
    }

    func testFailedIdentityCheckKeepsArchiveAndRecordAndSaysSo() async throws {
        let (page, record) = try await page(requireAuthentication: true, outcome: .failed)
        await page.deleteArchive(record)
        XCTAssertTrue(FileManager.default.fileExists(atPath: archive.path))
        XCTAssertEqual(page.archives.map(\.id), ["one"])
        XCTAssertNotNil(page.errorMessage)
        XCTAssertNil(page.statusMessage)
    }

    func testDismissedIdentityCheckKeepsArchiveWithoutAnError() async throws {
        let (page, record) = try await page(requireAuthentication: true, outcome: .cancelled)
        await page.deleteArchive(record)
        XCTAssertTrue(FileManager.default.fileExists(atPath: archive.path))
        XCTAssertNil(page.errorMessage)
        XCTAssertNil(page.statusMessage)
    }

    /// The disk can come back after the list was drawn with "Listeden Kaldır".
    func testRemovingARecordNeverDeletesAnArchiveThatExists() async throws {
        let (page, record) = try await page()
        await page.removeArchiveRecord(record)
        XCTAssertTrue(FileManager.default.fileExists(atPath: archive.path))
        XCTAssertEqual(page.archives.map(\.id), ["one"])
        XCTAssertNotNil(page.errorMessage)
    }

    func testRemovingARecordWhoseArchiveIsGoneTakesItOffTheList() async throws {
        let (page, record) = try await page()
        try FileManager.default.removeItem(at: archive)
        await page.removeArchiveRecord(record)
        XCTAssertTrue(page.archives.isEmpty)
        XCTAssertNil(page.errorMessage)
    }
}
