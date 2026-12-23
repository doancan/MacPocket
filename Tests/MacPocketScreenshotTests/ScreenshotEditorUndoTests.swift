import AppKit
import XCTest
@testable import MacPocketCore
@testable import MacPocketScreenshot

/// Undo across a save: the file is written, and the picture without the marks can still be brought back.
@MainActor
final class ScreenshotEditorUndoTests: XCTestCase {
    func testEditsStayUndoableAfterASave() async throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("MacPocketScreenshotTests-\(UUID().uuidString)")
        addTeardownBlock { try? FileManager.default.removeItem(at: folder) }
        let model = try editor(fileURL: folder.appendingPathComponent("capture.png"))
        let clean = try pixel(of: model.rendered)
        model.add(.highlight(CGRect(x: 0, y: 0, width: 60, height: 60), color: .red))
        let marked = try pixel(of: model.rendered)
        XCTAssertNotEqual(marked, clean)
        try await save(model)
        XCTAssertFalse(model.dirty)
        let file = try XCTUnwrap(model.capture.fileURL)
        XCTAssertEqual(try pixel(of: saved(file)), marked)

        XCTAssertTrue(model.canUndo)
        model.undo()
        XCTAssertEqual(try pixel(of: model.rendered), clean)
        XCTAssertTrue(model.hasUnsavedWork, "the file still holds the mark")
        model.redo()
        XCTAssertFalse(model.dirty, "the canvas shows what the file holds")

        model.undo()
        try await save(model)
        XCTAssertFalse(model.dirty)
        XCTAssertEqual(try pixel(of: saved(file)), clean)
    }

    func testUndoingEveryEditLeavesNothingToSave() throws {
        let model = try editor()
        model.add(.highlight(CGRect(x: 0, y: 0, width: 60, height: 60), color: .red))
        XCTAssertTrue(model.dirty)
        model.undo()
        XCTAssertFalse(model.hasUnsavedWork)
        // Another edit in its place is not the one that was saved.
        model.redo()
        XCTAssertTrue(model.dirty)
    }

    private func save(_ model: ScreenshotEditorModel) async throws {
        model.save()
        await model.outputTask?.value
    }

    private func saved(_ file: URL) throws -> CGImage {
        let source = try XCTUnwrap(CGImageSourceCreateWithURL(file as CFURL, nil))
        return try XCTUnwrap(CGImageSourceCreateImageAtIndex(source, 0, nil))
    }

    /// The color inside the highlighted corner, in sRGB so a file and a picture in memory compare.
    private func pixel(of image: CGImage) throws -> [UInt8] {
        var bytes = [UInt8](repeating: 0, count: 4)
        let context = try XCTUnwrap(CGContext(data: &bytes, width: 1, height: 1, bitsPerComponent: 8, bytesPerRow: 4,
                                              space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue))
        context.draw(image, in: CGRect(x: -30, y: 30 - image.height + 1, width: image.width, height: image.height))
        return bytes
    }

    private func editor(fileURL: URL? = nil) throws -> ScreenshotEditorModel {
        let capture = ScreenshotCapture(image: try testPicture(), scale: 1, fileURL: fileURL, date: Date(timeIntervalSince1970: 100), mode: .area)
        return ScreenshotEditorModel(capture: capture, service: testScreenshotService()) { _ in }
    }
}
