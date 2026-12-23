import AppKit
import XCTest
@testable import MacPocketCore
@testable import MacPocketScreenshot

/// What the editor's Share button hands over. The share menu itself is never opened.
@MainActor
final class ScreenshotEditorShareTests: XCTestCase {
    private var notices: [String] = []

    func testASavedPictureWithoutEditsIsSharedAsItsFile() throws {
        let file = try savedFile()
        XCTAssertEqual(try editor(fileURL: file).itemToShare() as? NSURL, file as NSURL)
        XCTAssertEqual(notices, [])
    }

    func testAnEditedPictureIsSharedAsShownAndStaysUnsaved() throws {
        let model = try editor(fileURL: try savedFile())
        model.selectCrop(from: .zero, to: CGPoint(x: 50, y: 40))
        let picture = try XCTUnwrap(model.itemToShare() as? NSImage)
        XCTAssertEqual(picture.size, NSSize(width: 25, height: 20), "the drawn crop is applied, at the capture's scale")
        XCTAssertTrue(model.hasUnsavedWork)
    }

    func testAPictureThatWasNeverSavedIsSharedAsAPicture() throws {
        let model = try editor(fileURL: nil)
        XCTAssertTrue(model.itemToShare() is NSImage)
        XCTAssertNil(model.capture.fileURL)
    }

    func testAMissingFileIsToldInsteadOfShared() throws {
        let missing = FileManager.default.temporaryDirectory.appendingPathComponent("MacPocketScreenshotTests-\(UUID().uuidString).png")
        XCTAssertNil(try editor(fileURL: missing).itemToShare())
        XCTAssertEqual(notices.count, 1)
    }

    func testAClosedEditorSharesNothing() throws {
        let model = try editor(fileURL: nil)
        model.cancelOutput()
        XCTAssertNil(model.itemToShare())
    }

    private func savedFile() throws -> URL {
        let file = FileManager.default.temporaryDirectory.appendingPathComponent("MacPocketScreenshotTests-\(UUID().uuidString).png")
        try Data([0]).write(to: file)
        addTeardownBlock { try? FileManager.default.removeItem(at: file) }
        return file
    }

    private func editor(fileURL: URL?) throws -> ScreenshotEditorModel {
        let capture = ScreenshotCapture(image: try testPicture(), scale: 2, fileURL: fileURL, date: Date(timeIntervalSince1970: 100), mode: .area)
        return ScreenshotEditorModel(capture: capture, service: testScreenshotService { [weak self] message, _ in self?.notices.append(message) }) { _ in }
    }
}
