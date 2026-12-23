import MacPocketTestSupport
import XCTest
@testable import MacPocketCore
@testable import MacPocketScreenshot

/// A capture started from a shortcut has no page to show its message on, so each failure is told once over the screen.
@MainActor
final class ScreenshotFailureNoticeTests: XCTestCase {
    private var notices: [String] = []

    func testAPreviousAreaCaptureWithoutAnEarlierAreaSaysSo() async {
        let service = startedService()
        XCTAssertTrue(service.beginCapture { await service.run(.previousArea, after: nil) })
        await service.waitForCaptureToEnd()
        assertOneNotice(service)
    }

    func testAFailedCaptureIsToldOnce() async {
        let service = startedService()
        service.freeze = { throw ScreenshotService.CaptureError.noDisplay }
        XCTAssertTrue(service.beginCapture { await service.run(.area, after: nil) })
        await service.waitForCaptureToEnd()
        assertOneNotice(service)
    }

    /// The folder's place is taken by a file. The shortened scrolling capture's own notice gives way to the failure.
    func testAFailedSaveIsToldOnceAndKeepsTheCapture() async throws {
        let blocked = FileManager.default.temporaryDirectory.appendingPathComponent("MacPocketScreenshotTests-\(UUID().uuidString)")
        try Data().write(to: blocked)
        addTeardownBlock { try? FileManager.default.removeItem(at: blocked) }
        let service = startedService()
        service.chooseSaveLocation = { _ in blocked.appendingPathComponent("capture.png") }
        await finish(try testPicture(), with: service, notice: "shortened")
        assertOneNotice(service)
        XCTAssertNotEqual(notices, ["shortened"])
        XCTAssertNotNil(service.latestCapture)
    }

    func testAShortenedScrollingCaptureIsTold() async throws {
        let service = startedService()
        service.chooseSaveLocation = { _ in nil }
        await finish(try testPicture(), with: service, notice: "shortened")
        XCTAssertEqual(notices, ["shortened"])
        XCTAssertEqual(service.message, "shortened")
    }

    func testCancelledCapturesStaySilent() async throws {
        let service = startedService()
        service.freeze = { throw CancellationError() }
        XCTAssertTrue(service.beginCapture { await service.run(.area, after: nil) })
        await service.waitForCaptureToEnd()
        service.chooseSaveLocation = { _ in throw CancellationError() }
        await finish(try testPicture(), with: service)
        service.chooseSaveLocation = { _ in nil }
        await finish(try testPicture(), with: service)
        XCTAssertEqual(notices, [])
        XCTAssertNil(service.message)
    }

    private func assertOneNotice(_ service: ScreenshotService, line: UInt = #line) {
        XCTAssertEqual(notices.count, 1, line: line)
        XCTAssertEqual(service.message, notices.first, line: line)
    }

    private func finish(_ picture: CGImage, with service: ScreenshotService, notice: String? = nil) async {
        XCTAssertTrue(service.beginCapture { try? await service.finish(picture, mode: .scrolling, scale: 1, notice: notice) })
        await service.waitForCaptureToEnd()
    }

    private func startedService() -> ScreenshotService {
        let service = testScreenshotService { [weak self] message, _ in self?.notices.append(message) }
        service.settings = quietScreenshotSettings()
        service.start()
        addTeardownBlock { @MainActor in service.stopForModule() }
        return service
    }
}
