import AppKit
import XCTest
@testable import MacPocketCore
@testable import MacPocketScreenshot

/// Closing the editor and quitting with edits that are not saved. The windows are never shown.
@MainActor
final class ScreenshotEditorCloseTests: XCTestCase {
    private var asked = 0

    // MARK: Unsaved work

    func testTypedTextAndADrawnCropCountAsUnsavedWork() throws {
        let model = try editor()
        XCTAssertFalse(model.hasUnsavedWork)
        model.editingText = (CGPoint(x: 5, y: 5), "  ")
        XCTAssertFalse(model.hasUnsavedWork, "an empty text field holds nothing to lose")
        model.editingText = (CGPoint(x: 5, y: 5), "Note")
        XCTAssertTrue(model.hasUnsavedWork)
        model.editingText = nil
        model.selectCrop(from: .zero, to: CGPoint(x: 50, y: 40))
        XCTAssertTrue(model.hasUnsavedWork)
    }

    // MARK: Closing the window

    func testAnEditorWithoutEditsClosesUnasked() throws {
        let window = window(try editor(), answer: .cancel)
        XCTAssertTrue(window.windowShouldClose(window))
        XCTAssertNil(window.closeTask)
    }

    func testCancellingKeepsTheWindowAndItsEdits() async throws {
        let window = window(try edited(), answer: .cancel)
        XCTAssertFalse(window.windowShouldClose(window))
        XCTAssertFalse(window.windowShouldClose(window), "a second ⌘W does not ask twice")
        await window.closeTask?.value
        XCTAssertEqual(asked, 1)
        XCTAssertTrue(isOpen(window))
        XCTAssertTrue(window.model.dirty)
    }

    func testClosingWithoutSavingDropsTheEditsAndWritesNothing() async throws {
        let file = temporaryFile()
        let window = window(try edited(fileURL: file), answer: .discard)
        XCTAssertFalse(window.windowShouldClose(window))
        await window.closeTask?.value
        XCTAssertFalse(isOpen(window))
        XCTAssertFalse(FileManager.default.fileExists(atPath: file.path))
        XCTAssertEqual(window.model.capture.fileURL, file, "no copy was made either")
    }

    func testSavingWritesTheTypedTextAndThenCloses() async throws {
        let file = temporaryFile()
        let model = try editor(fileURL: file)
        model.editingText = (CGPoint(x: 5, y: 5), "Note")
        let window = window(model, answer: .save)
        XCTAssertFalse(window.windowShouldClose(window))
        await window.closeTask?.value
        XCTAssertFalse(isOpen(window))
        let copy = try XCTUnwrap(model.capture.fileURL)
        addTeardownBlock { try? FileManager.default.removeItem(at: copy) }
        XCTAssertNotEqual(copy, file)
        XCTAssertTrue(FileManager.default.fileExists(atPath: copy.path))
    }

    func testAFailedSaveKeepsTheWindow() async throws {
        // The folder's place is taken by a file, so nothing can be written in it.
        let blocked = temporaryFile()
        try Data().write(to: blocked)
        let window = window(try edited(fileURL: blocked.appendingPathComponent("capture.png")), answer: .save)
        XCTAssertFalse(window.windowShouldClose(window))
        await window.closeTask?.value
        XCTAssertTrue(isOpen(window))
        XCTAssertTrue(window.model.hasUnsavedWork)
    }

    func testStoppingTheToolClosesEditorsWithoutAsking() throws {
        let window = window(try edited(), answer: .cancel)
        ScreenshotEditor.closeAll()
        XCTAssertEqual(asked, 0)
        XCTAssertFalse(isOpen(window))
    }

    // MARK: Quitting

    func testAPersonsQuitAsksOnceForAllEditors() throws {
        let first = window(try edited(), answer: .cancel), second = window(try edited(), answer: .cancel)
        let clean = window(try editor(), answer: .cancel)
        var questions = 0
        var shown: [ScreenshotEditorWindow] = []
        XCTAssertFalse(ScreenshotEditor.allowsQuit(.person, ask: { questions += 1; return false }, show: { shown = $0 }))
        XCTAssertEqual(questions, 1)
        XCTAssertEqual(shown, [first, second])
        XCTAssertFalse(shown.contains(clean))
        XCTAssertTrue(ScreenshotEditor.allowsQuit(.person, ask: { true }, show: { _ in XCTFail("the quit goes on") }))
    }

    func testAQuitWithoutEditsAndALogoutDoNotAsk() throws {
        let clean = window(try editor(), answer: .cancel)
        XCTAssertTrue(ScreenshotEditor.allowsQuit(.person, ask: { XCTFail("nothing to lose"); return false }, show: { _ in }))
        clean.model.add(.highlight(CGRect(x: 5, y: 5, width: 10, height: 10), color: .red))
        XCTAssertTrue(ScreenshotEditor.allowsQuit(.system, ask: { XCTFail("nobody may be there"); return false }, show: { _ in }))
    }

    // MARK: Fixtures

    private func window(_ model: ScreenshotEditorModel, answer: ScreenshotEditorWindow.CloseAnswer) -> ScreenshotEditorWindow {
        let window = ScreenshotEditor.makeWindow(for: model)
        window.askAboutUnsavedWork = { [weak self] _ in self?.asked += 1; return answer }
        addTeardownBlock { @MainActor in window.close() }
        return window
    }

    /// Closing runs `onClosed` once and lets go of it.
    private func isOpen(_ window: ScreenshotEditorWindow) -> Bool { window.onClosed != nil }

    private func edited(fileURL: URL? = nil) throws -> ScreenshotEditorModel {
        let model = try editor(fileURL: fileURL)
        model.add(.highlight(CGRect(x: 10, y: 10, width: 20, height: 20), color: .red))
        return model
    }

    private func editor(fileURL: URL? = nil) throws -> ScreenshotEditorModel {
        let capture = ScreenshotCapture(image: try testPicture(), scale: 1, fileURL: fileURL, date: Date(timeIntervalSince1970: 100), mode: .area)
        return ScreenshotEditorModel(capture: capture, service: testScreenshotService()) { _ in }
    }

    private func temporaryFile() -> URL {
        let file = FileManager.default.temporaryDirectory.appendingPathComponent("MacPocketScreenshotTests-\(UUID().uuidString).png")
        addTeardownBlock { try? FileManager.default.removeItem(at: file) }
        return file
    }
}
