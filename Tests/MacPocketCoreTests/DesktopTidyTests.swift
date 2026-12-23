import Foundation
import XCTest
@testable import MacPocketCore

final class DesktopTidyTests: XCTestCase {
    private let prefixes = ["Ekran Resmi", "Ekran Kaydı", "Screenshot", "Screen Recording"]
    private var folder: URL!

    override func setUpWithError() throws {
        folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
    }

    override func tearDownWithError() throws { try? FileManager.default.removeItem(at: folder) }

    func testOnlyCaptureNamesMatch() {
        for name in ["Ekran Resmi 2026-12-18 09.41.07.png", "Ekran Kaydı 2026-12-18 09.41.07 (2).mov",
                     "Screenshot 2026-12-18 at 9.41.07\u{202F}AM.png", "Screenshot 2026-12-18 at 21.41.07.PNG",
                     "Screen Recording 2026-12-18 at 09.41.07.mov"] {
            XCTAssertTrue(DesktopTidy.isCaptureName(name, prefixes: prefixes), name)
        }
        for name in ["Ekran Resmi.png", "Screenshot of invoice.png", "Screenshot 2026-12-18 at 09.41.07.pdf",
                     "Ekran Resmi 2026-12-18 09.41.07 final.png", "Notes 2026-12-18 09.41.07.png", "Screenshot 2026-12-18.png"] {
            XCTAssertFalse(DesktopTidy.isCaptureName(name, prefixes: prefixes), name)
        }
    }

    func testCandidatesNeedAgeAndEvidence() throws {
        let now = Date(timeIntervalSince1970: 1_800_000_000)
        let identity = try FileIdentity.read(folder)
        func file(_ name: String, daysOld: Double, marked: Bool = false) -> DesktopTidyFile {
            DesktopTidyFile(url: folder.appendingPathComponent(name), created: now.addingTimeInterval(-daysOld * 86_400),
                            identity: identity, markedAsScreenCapture: marked)
        }
        let files = [file("Ekran Resmi 2026-12-01 10.00.00.png", daysOld: 8), file("Ekran Resmi 2026-12-17 10.00.00.png", daysOld: 2),
                     file("Renamed by me.png", daysOld: 30, marked: true), file("Report.png", daysOld: 30),
                     file("Marked.pdf", daysOld: 30, marked: true)]
        XCTAssertEqual(DesktopTidy.candidates(files, prefixes: prefixes, ageDays: 7, now: now).map(\.url.lastPathComponent),
                       ["Renamed by me.png", "Ekran Resmi 2026-12-01 10.00.00.png"])
        XCTAssertEqual(DesktopTidy.candidates(files, prefixes: prefixes, ageDays: 1, now: now).count, 3)
    }

    func testMonthFolderUsesThePersonsTimeZone() throws {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = try XCTUnwrap(TimeZone(identifier: "Europe/Istanbul"))
        // 2026-11-30 22:30 UTC is already December in Istanbul.
        let date = try XCTUnwrap(ISO8601DateFormatter().date(from: "2026-11-30T22:30:00Z"))
        XCTAssertEqual(DesktopTidy.monthFolderName(for: date, calendar: calendar), "2026-12")
    }

    func testMonthFolderIsGregorianInEveryRegionalCalendar() throws {
        let date = try XCTUnwrap(ISO8601DateFormatter().date(from: "2026-11-30T22:30:00Z"))
        for identifier in [Calendar.Identifier.japanese, .buddhist, .republicOfChina, .persian] {
            var calendar = Calendar(identifier: identifier)
            calendar.timeZone = try XCTUnwrap(TimeZone(identifier: "Europe/Istanbul"))
            XCTAssertEqual(DesktopTidy.monthFolderName(for: date, calendar: calendar), "2026-12", "\(identifier)")
        }
    }

    func testTidyMovesIntoMonthFoldersWithoutOverwritingAndUndoPutsFilesBack() throws {
        let desktop = folder.appendingPathComponent("Desktop", isDirectory: true)
        let target = folder.appendingPathComponent("Screenshots", isDirectory: true)
        try FileManager.default.createDirectory(at: desktop, withIntermediateDirectories: true)
        let name = "Ekran Resmi 2026-12-01 10.00.00.png"
        try Data("new".utf8).write(to: desktop.appendingPathComponent(name))
        try Data("other".utf8).write(to: desktop.appendingPathComponent("Report.png"))
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = .gmt
        let month = target.appendingPathComponent(DesktopTidy.monthFolderName(for: Date(), calendar: calendar), isDirectory: true)
        try FileManager.default.createDirectory(at: month, withIntermediateDirectories: true)
        try Data("older".utf8).write(to: month.appendingPathComponent(name))

        let files = try DesktopTidyRunner.files(in: desktop)
        let due = DesktopTidy.candidates(files, prefixes: prefixes, ageDays: 1, now: Date().addingTimeInterval(2 * 86_400))
        let report = DesktopTidyRunner().tidy(due, action: .moveToFolder, folder: target, calendar: calendar)
        XCTAssertTrue(report.failed.isEmpty)
        XCTAssertEqual(report.moved.map(\.to.lastPathComponent), ["Ekran Resmi 2026-12-01 10.00.00 (2).png"])
        XCTAssertEqual(try String(contentsOf: month.appendingPathComponent(name), encoding: .utf8), "older")
        XCTAssertTrue(FileManager.default.fileExists(atPath: desktop.appendingPathComponent("Report.png").path))

        let undo = DesktopTidyRunner().undo(report.moved)
        XCTAssertTrue(undo.failed.isEmpty)
        XCTAssertEqual(try String(contentsOf: desktop.appendingPathComponent(name), encoding: .utf8), "new")

        // The file Undo put back stays on the Desktop in later runs, the next capture does not.
        XCTAssertEqual(undo.restored.count, 1)
        try Data("later".utf8).write(to: desktop.appendingPathComponent("Ekran Resmi 2026-12-02 10.00.00.png"))
        let later = DesktopTidy.candidates(try DesktopTidyRunner.files(in: desktop), prefixes: prefixes, ageDays: 1,
                                           now: Date().addingTimeInterval(2 * 86_400), keptBack: Set(undo.restored))
        XCTAssertEqual(later.map(\.url.lastPathComponent), ["Ekran Resmi 2026-12-02 10.00.00.png"])
    }

    func testOnlyChangesThatMakeMoreFilesDueAskFirst() {
        XCTAssertTrue(DesktopTidy.changeCanMoveFiles(enabled: (false, true), ageDays: (7, 7)), "turning the rule on")
        XCTAssertTrue(DesktopTidy.changeCanMoveFiles(enabled: (true, true), ageDays: (7, 1)), "a shorter age")
        XCTAssertFalse(DesktopTidy.changeCanMoveFiles(enabled: (true, true), ageDays: (1, 7)), "a longer age moves nothing new")
        XCTAssertFalse(DesktopTidy.changeCanMoveFiles(enabled: (true, false), ageDays: (7, 7)), "turning it off")
        XCTAssertFalse(DesktopTidy.changeCanMoveFiles(enabled: (false, false), ageDays: (7, 1)), "a shorter age while off")
    }

    func testAFileChangedAfterListingIsLeftAlone() throws {
        let file = folder.appendingPathComponent("Screenshot 2026-12-01 at 10.00.00.png")
        try Data("a".utf8).write(to: file)
        let listed = try DesktopTidyRunner.files(in: folder)
        try Data("edited, longer".utf8).write(to: file)
        let report = DesktopTidyRunner(trash: { url in XCTFail("must not be trashed"); return url })
            .tidy(listed, action: .moveToTrash, folder: folder, calendar: .current)
        XCTAssertTrue(report.moved.isEmpty)
        XCTAssertEqual(report.failed.map(\.name), [file.lastPathComponent])
        XCTAssertTrue(FileManager.default.fileExists(atPath: file.path))
    }

    func testUndoKeepsAFileWhoseNameIsTakenAgain() throws {
        let original = folder.appendingPathComponent("Screenshot 2026-12-01 at 10.00.00.png")
        let moved = folder.appendingPathComponent("moved.png")
        try Data("moved".utf8).write(to: moved)
        try Data("new file".utf8).write(to: original)
        let report = DesktopTidyRunner().undo([DesktopTidyMove(from: original, to: moved)])
        XCTAssertEqual(report.failed.count, 1)
        XCTAssertEqual(try String(contentsOf: original, encoding: .utf8), "new file")
        XCTAssertTrue(FileManager.default.fileExists(atPath: moved.path))
    }

    func testUndoDropsMovesWhoseFileIsGoneButKeepsTheOnesThatCanBeRetried() throws {
        let takenOriginal = folder.appendingPathComponent("taken.png")
        let takenMoved = folder.appendingPathComponent("taken-moved.png")
        let goneOriginal = folder.appendingPathComponent("gone.png")
        let goneMoved = folder.appendingPathComponent("gone-moved.png")
        try Data("moved".utf8).write(to: takenMoved)
        try Data("new file".utf8).write(to: takenOriginal)
        let moves = [DesktopTidyMove(from: takenOriginal, to: takenMoved), DesktopTidyMove(from: goneOriginal, to: goneMoved)]
        let report = DesktopTidyRunner().undo(moves)
        XCTAssertEqual(report.failed.count, 2)
        XCTAssertEqual(report.remaining(of: moves), [moves[0]])
    }

    func testTrashActionReportsWhereTheFileWent() throws {
        let file = folder.appendingPathComponent("Ekran Kaydı 2026-12-01 10.00.00.mov")
        try Data("movie".utf8).write(to: file)
        let trashFolder = folder.appendingPathComponent("Trash", isDirectory: true)
        try FileManager.default.createDirectory(at: trashFolder, withIntermediateDirectories: true)
        let report = DesktopTidyRunner(trash: { url in
            let destination = trashFolder.appendingPathComponent(url.lastPathComponent)
            try FileManager.default.moveItem(at: url, to: destination)
            return destination
        }).tidy(try DesktopTidyRunner.files(in: folder), action: .moveToTrash, folder: folder, calendar: .current)
        XCTAssertEqual(report.moved.map { $0.to.deletingLastPathComponent().lastPathComponent }, ["Trash"])
    }

    func testTheAutomaticRunWaitsAFullInterval() {
        let last = ContinuousClock.now
        XCTAssertTrue(DesktopTidy.checkIsDue(last: nil))
        XCTAssertFalse(DesktopTidy.checkIsDue(last: last, now: last + .seconds(DesktopTidy.interval - 1)))
        XCTAssertTrue(DesktopTidy.checkIsDue(last: last, now: last + .seconds(DesktopTidy.interval)))
    }
}
