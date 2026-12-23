import AppKit
import ImageIO
import SwiftUI
import XCTest
@testable import MacPocketCore
@testable import MacPocketScreenshot
import MacPocketTestSupport

/// Cropping in the editor: when a drawn area takes effect, and what undo, redo and further layers do with it.
@MainActor
final class ScreenshotEditorCropTests: XCTestCase {
    func testACropAppliesOnlyWhenConfirmed() throws {
        let model = try editor()
        model.selectCrop(from: CGPoint(x: 60, y: 50), to: CGPoint(x: 20, y: 10))
        XCTAssertEqual(model.cropSelection, CGRect(x: 20, y: 10, width: 40, height: 40))
        XCTAssertEqual(model.imageSize, CGSize(width: 100, height: 80))
        XCTAssertFalse(model.dirty)

        model.cancelCrop()
        model.applyCrop()
        XCTAssertEqual(model.imageSize, CGSize(width: 100, height: 80), "a cancelled area is not applied")

        model.selectCrop(from: CGPoint(x: 20, y: 10), to: CGPoint(x: 60, y: 50))
        model.applyCrop()
        XCTAssertEqual(size(model.rendered), CGSize(width: 40, height: 40), "the exported picture is cropped")
        XCTAssertNil(model.cropSelection)
        XCTAssertTrue(model.dirty)
    }

    func testLayersKeepTheirPlaceInTheCroppedPicture() throws {
        let model = try editor()
        model.add(.highlight(CGRect(x: 30, y: 20, width: 10, height: 10), color: .black))
        model.selectCrop(from: CGPoint(x: 20, y: 10), to: CGPoint(x: 60, y: 50))
        model.applyCrop()
        XCTAssertLessThan(try red(model.rendered, 15, 15), 200)
        XCTAssertGreaterThan(try red(model.rendered, 25, 25), 250)
    }

    func testUndoRestoresThePictureAndRedoCropsAgain() throws {
        let model = try editor()
        model.add(.highlight(CGRect(x: 70, y: 60, width: 20, height: 10), color: .black))
        model.selectCrop(from: .zero, to: CGPoint(x: 50, y: 40))
        model.applyCrop()
        model.selectCrop(from: .zero, to: CGPoint(x: 10, y: 10))

        model.undo()
        XCTAssertEqual(size(model.rendered), CGSize(width: 100, height: 80))
        XCTAssertLessThan(try red(model.rendered, 80, 65), 200, "a layer the crop had cut away is back")
        XCTAssertNil(model.cropSelection, "an area drawn on the cropped picture does not fit this one")

        model.redo()
        XCTAssertEqual(size(model.rendered), CGSize(width: 50, height: 40))
        XCTAssertFalse(model.canRedo)

        model.undo()
        model.undo()
        XCTAssertFalse(model.canUndo)
        XCTAssertGreaterThan(try red(model.rendered, 80, 65), 250)
    }

    /// Text keeps the position it was typed at, so undoing a crop first ends the typing.
    func testUndoWhileTypingTakesBackTheTextNotTheCrop() throws {
        let model = try editor()
        model.selectCrop(from: .zero, to: CGPoint(x: 50, y: 40))
        model.applyCrop()
        model.editingText = (CGPoint(x: 5, y: 5), "Note")
        model.undo()
        XCTAssertNil(model.editingText)
        XCTAssertEqual(model.imageSize, CGSize(width: 50, height: 40))
        XCTAssertTrue(model.canRedo)
    }

    /// What the canvas shows as cut away is not in the saved file.
    func testSavingAppliesADrawnCrop() async throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("MacPocketScreenshotTests-\(UUID().uuidString)")
        addTeardownBlock { try? FileManager.default.removeItem(at: folder) }
        let model = try editor(fileURL: folder.appendingPathComponent("capture.png"))
        model.selectCrop(from: CGPoint(x: 20, y: 10), to: CGPoint(x: 60, y: 50))
        model.save()
        await model.outputTask?.value
        let file = try XCTUnwrap(model.capture.fileURL)
        let source = try XCTUnwrap(CGImageSourceCreateWithURL(file as CFURL, nil))
        XCTAssertEqual(size(try XCTUnwrap(CGImageSourceCreateImageAtIndex(source, 0, nil))), CGSize(width: 40, height: 40))
        XCTAssertNil(model.cropSelection)
        XCTAssertFalse(model.dirty)
    }

    func testAClosedEditorIgnoresACrop() throws {
        let model = try editor()
        model.selectCrop(from: .zero, to: CGPoint(x: 50, y: 40))
        model.cancelOutput()
        model.applyCrop()
        XCTAssertEqual(model.imageSize, CGSize(width: 100, height: 80))
    }

    func testReturnAppliesAndEscCancelsTheDrawnArea() throws {
        let model = try editor()
        model.tool = .crop
        let host = NSHostingView(rootView: ScreenshotEditorView(model: model))
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 800, height: 560), styleMask: [.titled], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.contentView = host

        model.selectCrop(from: .zero, to: CGPoint(x: 50, y: 40))
        host.layoutSubtreeIfNeeded()
        XCTAssertTrue(host.performKeyEquivalent(with: try key("\u{1B}", code: 53, in: window)))
        XCTAssertNil(model.cropSelection)
        XCTAssertEqual(model.imageSize, CGSize(width: 100, height: 80))

        model.selectCrop(from: .zero, to: CGPoint(x: 50, y: 40))
        host.layoutSubtreeIfNeeded()
        XCTAssertTrue(host.performKeyEquivalent(with: try key("\r", code: 36, in: window)))
        XCTAssertEqual(model.imageSize, CGSize(width: 50, height: 40))
    }

    // MARK: Fixtures

    /// A key press handed straight to the view, never posted to the system.
    private func key(_ character: String, code: UInt16, in window: NSWindow) throws -> NSEvent {
        try XCTUnwrap(NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: [], timestamp: 0, windowNumber: window.windowNumber, context: nil,
                                       characters: character, charactersIgnoringModifiers: character, isARepeat: false, keyCode: code))
    }

    /// An editor over a white 100 × 80 picture.
    private func editor(fileURL: URL? = nil) throws -> ScreenshotEditorModel {
        let context = try XCTUnwrap(CGContext(data: nil, width: 100, height: 80, bitsPerComponent: 8, bytesPerRow: 0,
                                              space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue))
        context.setFillColor(CGColor(srgbRed: 1, green: 1, blue: 1, alpha: 1))
        context.fill(CGRect(x: 0, y: 0, width: 100, height: 80))
        let capture = ScreenshotCapture(image: try XCTUnwrap(context.makeImage()), scale: 1, fileURL: fileURL, date: Date(timeIntervalSince1970: 100), mode: .area)
        return ScreenshotEditorModel(capture: capture, service: testScreenshotService()) { _ in }
    }

    private func size(_ image: CGImage) -> CGSize { CGSize(width: image.width, height: image.height) }

    /// The red value at a pixel counted from the top left.
    private func red(_ image: CGImage, _ x: Int, _ y: Int) throws -> Int {
        let data = try XCTUnwrap(image.dataProvider?.data as Data?)
        return Int(data[y * image.bytesPerRow + x * image.bitsPerPixel / 8])
    }
}
