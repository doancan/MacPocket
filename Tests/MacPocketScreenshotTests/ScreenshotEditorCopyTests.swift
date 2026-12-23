import AppKit
import XCTest
@testable import MacPocketCore
@testable import MacPocketScreenshot

/// Saving in the editor keeps the file it was opened with and writes one edited copy beside it.
@MainActor
final class ScreenshotEditorCopyTests: XCTestCase {
    private var folder: URL!
    private var original: URL!
    private var service: ScreenshotService!
    private var savedCaptures: [ScreenshotCapture] = []
    private var notices: [String] = []
    private let originalData = Data("the original".utf8)

    override func setUp() async throws {
        try await super.setUp()
        folder = FileManager.default.temporaryDirectory.appendingPathComponent("MacPocketScreenshotTests-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        original = folder.appendingPathComponent("capture.png")
        try originalData.write(to: original)
        service = testScreenshotService { [weak self] message, _ in self?.notices.append(message) }
    }

    override func tearDown() async throws {
        service = nil
        try? FileManager.default.removeItem(at: folder)
        try await super.tearDown()
    }

    func testSavingKeepsTheOriginalAndUpdatesOneCopy() async throws {
        let model = try editor(original)
        try await editAndSave(model)
        let copy = try XCTUnwrap(model.capture.fileURL)
        XCTAssertEqual(copy.lastPathComponent, "capture\(suffix).png")
        XCTAssertEqual(try Data(contentsOf: original), originalData)
        let first = try Data(contentsOf: copy)

        try await editAndSave(model, area: CGRect(x: 40, y: 40, width: 30, height: 30))
        XCTAssertEqual(try files(), ["capture.png", "capture\(suffix).png"].sorted())
        XCTAssertNotEqual(try Data(contentsOf: copy), first)

        model.undo()
        model.save()
        await model.outputTask?.value
        XCTAssertFalse(model.dirty)
        XCTAssertEqual(try files().count, 2, "undoing after a save updates the same copy")
        XCTAssertEqual(try Data(contentsOf: original), originalData)
    }

    /// The preview card, the history and Share follow the copy; the original stays in the history.
    func testTheCardTheHistoryAndSharePointToTheCopy() async throws {
        service.noteSaved(original, image: try testPicture(), mode: .area)
        let model = try editor(original)
        try await editAndSave(model)
        let copy = try XCTUnwrap(model.capture.fileURL)
        XCTAssertNotEqual(copy, original)
        XCTAssertEqual(savedCaptures.map(\.fileURL), [copy])
        XCTAssertEqual(service.history.entries.map(\.path), [copy.path, original.path])
        XCTAssertEqual(model.itemToShare() as? NSURL, copy as NSURL)
    }

    func testATakenNameGetsACounterAndTheOtherFileStays() async throws {
        let taken = folder.appendingPathComponent("capture\(suffix).png")
        try Data("mine".utf8).write(to: taken)
        let model = try editor(original)
        try await editAndSave(model)
        XCTAssertEqual(model.capture.fileURL?.lastPathComponent, "capture\(suffix) (2).png")
        XCTAssertEqual(try Data(contentsOf: taken), Data("mine".utf8))
    }

    func testEditingACopyAgainNumbersItInsteadOfRepeatingTheSuffix() async throws {
        let first = try editor(original)
        try await editAndSave(first)
        let second = try editor(first.capture.fileURL)
        try await editAndSave(second)
        XCTAssertEqual(second.capture.fileURL?.lastPathComponent, "capture\(suffix) (2).png")
        XCTAssertEqual(try editor(second.capture.fileURL).suggestedFileName, "capture\(suffix) (3).png")
    }

    func testSavingWithoutAnEditMakesNoCopy() async throws {
        let model = try editor(original)
        model.save()
        await model.outputTask?.value
        XCTAssertEqual(try files(), ["capture.png"])
        XCTAssertEqual(try Data(contentsOf: original), originalData)
        XCTAssertEqual(notices.count, 1)
    }

    func testAnOriginalDeletedMeanwhileStillGetsItsCopy() async throws {
        let model = try editor(original)
        try FileManager.default.removeItem(at: original)
        try await editAndSave(model)
        XCTAssertEqual(try files(), ["capture\(suffix).png"])
    }

    func testACaptureWithoutAFileIsSavedOnceAndThenUpdated() async throws {
        service.settings.folder = folder.path
        let model = try editor(nil)
        try await editAndSave(model)
        let file = try XCTUnwrap(model.capture.fileURL)
        XCTAssertEqual(file.deletingLastPathComponent().lastPathComponent, folder.lastPathComponent)
        try await editAndSave(model)
        XCTAssertEqual(model.capture.fileURL, file)
        XCTAssertEqual(try files().count, 2, "the fixture and the one capture")
    }

    /// The copy was moved away (Finder, Desktop tidy) and another editor of the same capture took its name.
    func testSavingAgainLeavesAnotherFileUnderTheCopysName() async throws {
        let first = try editor(original)
        try await editAndSave(first)
        let copy = try XCTUnwrap(first.capture.fileURL), moved = folder.appendingPathComponent("moved.png")
        try FileManager.default.moveItem(at: copy, to: moved)
        let movedData = try Data(contentsOf: moved)
        let second = try editor(original)
        try await editAndSave(second, area: CGRect(x: 25, y: 0, width: 30, height: 30))
        XCTAssertEqual(second.capture.fileURL, copy)
        let other = try Data(contentsOf: copy)

        try await editAndSave(first, area: CGRect(x: 40, y: 0, width: 30, height: 30))
        XCTAssertEqual(try Data(contentsOf: copy), other, "the other editor's copy stays")
        XCTAssertEqual(first.capture.fileURL?.lastPathComponent, "capture\(suffix) (2).png")
        XCTAssertEqual(try Data(contentsOf: moved), movedData)
    }

    func testAVeryLongNameStillGetsItsCopy() async throws {
        let long = folder.appendingPathComponent(String(repeating: "ş", count: 120) + ".png")
        try originalData.write(to: long)
        let model = try editor(long)
        try await editAndSave(model)
        XCTAssertEqual(try Data(contentsOf: long), originalData)
        XCTAssertEqual(model.capture.fileURL?.deletingPathExtension().lastPathComponent.hasSuffix(suffix), true)
    }

    func testTheCopyKeepsTheFormatOfItsOriginal() async throws {
        let photo = folder.appendingPathComponent("photo.\(ScreenshotFormat.jpg.fileExtension)")
        try originalData.write(to: photo)
        let model = try editor(photo)
        try await editAndSave(model)
        let copy = try XCTUnwrap(model.capture.fileURL)
        XCTAssertEqual(copy.pathExtension, photo.pathExtension)
        XCTAssertEqual(try Data(contentsOf: copy).prefix(2), Data([0xFF, 0xD8]))
    }

    // MARK: Fixture

    private var suffix: String { ScreenshotEditorModel.editedSuffix }

    private func files() throws -> [String] { try FileManager.default.contentsOfDirectory(atPath: folder.path).sorted() }

    private func editor(_ file: URL?) throws -> ScreenshotEditorModel {
        let capture = ScreenshotCapture(image: try testPicture(), scale: 1, fileURL: file, date: Date(timeIntervalSince1970: 100), mode: .area)
        return ScreenshotEditorModel(capture: capture, service: service) { [weak self] in self?.savedCaptures.append($0) }
    }

    private func editAndSave(_ model: ScreenshotEditorModel, area: CGRect = CGRect(x: 0, y: 0, width: 60, height: 60)) async throws {
        model.add(.highlight(area, color: .red))
        model.save()
        await model.outputTask?.value
        XCTAssertFalse(model.dirty)
    }
}
