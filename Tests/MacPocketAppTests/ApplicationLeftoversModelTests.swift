import XCTest
@testable import MacPocketCore
@testable import MacPocketApp

private actor RemovalLog {
    private(set) var modes: [RemovalMode] = []
    func record(_ mode: RemovalMode) { modes.append(mode) }
}

@MainActor
final class ApplicationLeftoversModelTests: XCTestCase {
    private var folder: URL!

    override func setUp() async throws {
        try await super.setUp()
        folder = FileManager.default.temporaryDirectory.appendingPathComponent("leftovers-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
    }

    override func tearDown() async throws {
        try? FileManager.default.removeItem(at: folder)
        try await super.tearDown()
    }

    private func leftover(_ bundleID: String) throws -> ApplicationLeftover {
        let url = folder.appendingPathComponent(bundleID)
        try Data("data".utf8).write(to: url)
        return ApplicationLeftover(bundleID: bundleID, category: "Application Support",
                                   request: FileTrashRequest(url: url, identity: try FileIdentity.read(url), root: folder))
    }

    private func model(_ rows: [ApplicationLeftover], log: RemovalLog, failing: Set<String> = []) -> ApplicationLeftoversModel {
        ApplicationLeftoversModel(installedIDs: { ["com.example.installed"] }, scanner: { _ in ApplicationLeftoverScan(candidates: rows) }, isRegistered: { _ in false },
                                  remove: { requests, mode in
                                      await log.record(mode)
                                      return requests.map { request in
                                          FileTrashResult(source: request.url, trashURL: nil,
                                                          error: failing.contains(request.url.lastPathComponent) ? "Permission denied" : nil,
                                                          mode: mode)
                                      }
                                  })
    }

    private func settle(_ model: ApplicationLeftoversModel) async {
        for _ in 0..<400 where model.busy { try? await Task.sleep(for: .milliseconds(5)) }
    }

    /// A leftover is a guess: Application Support can hold the only copy of someone's data, so it goes to the
    /// Trash, where it can be put back.
    func testLeftoversGoToTheTrash() async throws {
        let log = RemovalLog()
        let model = model([try leftover("com.example.gone")], log: log)
        model.scan()
        await settle(model)
        model.selection = Set(model.rows.map(\.id))
        model.trash()
        await settle(model)
        let modes = await log.modes
        XCTAssertEqual(modes, [.moveToTrash])
        XCTAssertTrue(model.rows.isEmpty)
    }

    /// A folder the scan could not read, or read only in part, can hold leftovers the list does not show.
    func testTheResultNamesTheFoldersTheScanDidNotRead() async throws {
        let row = try leftover("com.example.gone")
        let model = ApplicationLeftoversModel(installedIDs: { ["com.example.installed"] },
                                              scanner: { _ in
                                                  ApplicationLeftoverScan(candidates: [row], unreadableFolders: ["Logs", "WebKit"], truncatedFolders: ["Caches"])
                                              },
                                              isRegistered: { _ in false })
        model.scan()
        await settle(model)
        let message = try XCTUnwrap(model.message)
        for folder in ["Logs", "WebKit", "Caches"] { XCTAssertTrue(message.contains(folder), message) }
    }

    func testAFailedLeftoverIsNamed() async throws {
        let log = RemovalLog()
        let model = model([try leftover("com.example.gone"), try leftover("com.example.locked")], log: log, failing: ["com.example.locked"])
        model.scan()
        await settle(model)
        model.selection = Set(model.rows.map(\.id))
        model.trash()
        await settle(model)
        XCTAssertEqual(model.failure?.contains("com.example.locked"), true, model.failure ?? "no failure")
        XCTAssertEqual(model.rows.map(\.bundleID), ["com.example.locked"])
    }

    /// One item at a time, stopping when cancelled, like the real service.
    private func slowModel(_ rows: [ApplicationLeftover]) -> ApplicationLeftoversModel {
        ApplicationLeftoversModel(installedIDs: { ["com.example.installed"] }, scanner: { _ in ApplicationLeftoverScan(candidates: rows) }, isRegistered: { _ in false },
                                  remove: { requests, mode in
                                      var results: [FileTrashResult] = []
                                      for request in requests {
                                          try? await Task.sleep(for: .milliseconds(40))
                                          if Task.isCancelled { break }
                                          results.append(FileTrashResult(source: request.url, trashURL: nil, error: nil, mode: mode))
                                      }
                                      return results
                                  })
    }

    func testLeavingTheTabDoesNotStopARemoval() async throws {
        let model = slowModel(try (1...5).map { try leftover("com.example.gone\($0)") })
        model.scan()
        await settle(model)
        model.selection = Set(model.rows.map(\.id))
        model.trash()
        try await Task.sleep(for: .milliseconds(60))
        model.leave()
        await settle(model)
        XCTAssertTrue(model.rows.isEmpty, "\(model.rows.count) left")
    }

    func testAStoppedRemovalSaysWhatWasNotTriedAndKeepsItSelected() async throws {
        let model = slowModel(try (1...5).map { try leftover("com.example.gone\($0)") })
        model.scan()
        await settle(model)
        model.selection = Set(model.rows.map(\.id))
        model.trash()
        try await Task.sleep(for: .milliseconds(100))
        model.cancel()
        await settle(model)
        XCTAssertFalse(model.rows.isEmpty)
        XCTAssertEqual(model.selection, Set(model.rows.map(\.id)))
        XCTAssertEqual(model.message?.contains(String(localized: "\(model.rows.count) öğe durdurulduğu için taşınmadı.")), true, model.message ?? "nil")
    }
}
