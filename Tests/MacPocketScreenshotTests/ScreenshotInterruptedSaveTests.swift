import AppKit
import MacPocketTestSupport
import XCTest
@testable import MacPocketCore
@testable import MacPocketScreenshot

/// A capture whose saving is interrupted (a display change, sleep) after the picture was taken.
@MainActor
final class ScreenshotInterruptedSaveTests: XCTestCase {
    func testACaptureInterruptedWhileAskingWhereToSaveIsKept() async throws {
        let service = startedService()
        let picture = try testPicture()
        service.chooseSaveLocation = { [unowned service] _ in
            service.cancelCapture()
            try Task.checkCancellation()
            return nil
        }

        await capture(picture, with: service)

        XCTAssertTrue(service.latestCapture?.image === picture)
        XCTAssertNil(service.latestCapture?.fileURL)
        XCTAssertFalse(service.busy)
    }

    func testACaptureSavedInTheChosenPlaceIsReadFromItsFile() async throws {
        let service = startedService()
        let file = FileManager.default.temporaryDirectory.appendingPathComponent("MacPocketScreenshotTests-\(UUID().uuidString).png")
        addTeardownBlock { try? FileManager.default.removeItem(at: file) }
        service.chooseSaveLocation = { _ in file }

        await capture(try testPicture(), with: service)

        XCTAssertNil(service.latestCapture, "a saved capture is read from its file")
        XCTAssertEqual(service.latestSaved?.path, file.path)
    }

    func testStoppingTheToolWhileAskingDiscardsTheCapture() async throws {
        let service = startedService()
        service.chooseSaveLocation = { [unowned service] _ in
            service.stopForModule()
            try Task.checkCancellation()
            return nil
        }

        await capture(try testPicture(), with: service)

        XCTAssertNil(service.latestCapture)
        XCTAssertNil(service.latestSaved)
    }

    func testEditWhileACaptureRunsKeepsThePreviewCard() async throws {
        let service = startedService()
        let model = QuickAccessModel(capture: ScreenshotCapture(image: try testPicture(), scale: 1, fileURL: nil, date: Date(), mode: .area), service: service)
        var closed = false
        model.close = { closed = true }
        XCTAssertTrue(service.beginCapture { try? await Task.sleep(for: .seconds(60)) })

        model.edit()

        XCTAssertFalse(closed, "no editor opened, so the card is still the way to the picture")
        service.cancelCapture()
        await service.waitForCaptureToEnd()
    }

    private func capture(_ picture: CGImage, with service: ScreenshotService) async {
        XCTAssertTrue(service.beginCapture { try? await service.finish(picture, mode: .area, scale: 1) })
        await service.waitForCaptureToEnd()
    }

    private func startedService() -> ScreenshotService {
        let service = testScreenshotService()
        service.settings = quietScreenshotSettings()
        service.start()
        addTeardownBlock { @MainActor in service.stopForModule() }
        return service
    }
}
