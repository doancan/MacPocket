import Foundation
import MacPocketTestSupport
import XCTest
@testable import MacPocketCore
@testable import MacPocketScreenshot

/// The list of past captures: a file that can't be read is kept, and one that can't be written is told.
@MainActor
final class ScreenshotHistoryFileTests: XCTestCase {
    private var folder: URL!
    private var notices: [String] = []

    override func setUp() async throws {
        try await super.setUp()
        folder = FileManager.default.temporaryDirectory.appendingPathComponent("MacPocketScreenshotTests-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
    }

    override func tearDown() async throws {
        try? FileManager.default.removeItem(at: folder)
        try await super.tearDown()
    }

    func testAnUnreadableHistoryIsKeptWhenANewCaptureIsSaved() throws {
        let file = folder.appendingPathComponent("history.json")
        let unreadable = Data(#"{"entries":[{"format":"from a newer version"}]}"#.utf8)
        try unreadable.write(to: file)
        let service = service(file)
        service.noteSaved(folder.appendingPathComponent("capture.png"), image: try testPicture(), mode: .area)
        XCTAssertNotNil(service.message)

        XCTAssertEqual(try JSONDecoder().decode(ScreenshotHistory.self, from: Data(contentsOf: file)).entries.count, 1)
        let kept = try FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil).filter { $0 != file }
        XCTAssertTrue(try kept.contains { try Data(contentsOf: $0) == unreadable }, "the unreadable history is still there")
    }

    func testEachUnreadableHistoryIsKept() throws {
        let file = folder.appendingPathComponent("history.json")
        let unreadable = ["first", "second", "third"].map { Data($0.utf8) }
        for data in unreadable {
            try data.write(to: file)
            _ = service(file)
        }
        let kept = try FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil).map { try Data(contentsOf: $0) }
        XCTAssertEqual(Set(kept), Set(unreadable))
    }

    func testAHistoryThatCannotBeSavedIsTold() throws {
        let service = service(folder.appendingPathComponent("missing/history.json"))
        service.noteSaved(folder.appendingPathComponent("capture.png"), image: try testPicture(), mode: .area)
        XCTAssertEqual(notices.count, 1)
        XCTAssertEqual(service.message, notices.first)
    }

    private func service(_ file: URL) -> ScreenshotService {
        let service = ScreenshotService(host: ScreenshotHost(notify: { [weak self] message, _ in self?.notices.append(message) },
                                                             makeHotKey: { _, _ in SilentHotKey() }, historyURL: file),
                                        defaults: temporaryDefaults())
        addTeardownBlock { @MainActor in _ = service }
        return service
    }
}
