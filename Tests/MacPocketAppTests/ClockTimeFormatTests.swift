import XCTest
@testable import MacPocketApp
import MacPocketUI

final class ClockTimeFormatTests: XCTestCase {
    private var utc: Calendar { var c = Calendar(identifier: .gregorian); c.timeZone = TimeZone(identifier: "UTC")!; return c }
    private func date(_ hour: Int, _ minute: Int) -> Date {
        utc.date(from: DateComponents(year: 2026, month: 12, day: 9, hour: hour, minute: minute))!
    }

    func testMorningHourKeepsItsLeadingZero() {
        XCTAssertEqual(pocketClockTime(date(7, 5), calendar: utc, timeZone: utc.timeZone), "07:05")
    }

    func testAfternoonIsTwentyFourHour() {
        XCTAssertEqual(pocketClockTime(date(17, 5), calendar: utc, timeZone: utc.timeZone), "17:05")
    }

    func testMidnightIsZeroZero() {
        XCTAssertEqual(pocketClockTime(date(0, 0), calendar: utc, timeZone: utc.timeZone), "00:00")
    }

    func testADayWithATimeIsTwentyFourHourInEveryLanguage() {
        let afternoon = Calendar.current.date(from: DateComponents(year: 2026, month: 12, day: 9, hour: 17, minute: 5))!
        for identifier in ["en_US", "en_TR", "tr_TR"] {
            let text = afternoon.dayAndTime(date: .abbreviated, time: .shortened, locale: Locale(identifier: identifier))
            XCTAssertTrue(text.contains("17:05"), text)
            XCTAssertFalse(text.localizedCaseInsensitiveContains("PM"), text)
        }
    }

    /// `formatted(date:time:)` and an hour without a locale follow this Mac's 12-hour setting. The Stats Bar preview
    /// draws the system's own menu bar clock and is the one exception.
    func testNoScreenFormatsATimeWithTheSystemClockSetting() throws {
        let sources = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
            .appendingPathComponent("Sources")
        let files = try XCTUnwrap(FileManager.default.enumerator(at: sources, includingPropertiesForKeys: nil))
        var found: [String] = []
        for case let file as URL in files where file.pathExtension == "swift" && file.lastPathComponent != "MenuBarPreviewCanvas.swift" {
            let lines = try String(contentsOf: file, encoding: .utf8).components(separatedBy: "\n")
            for (index, line) in lines.enumerated() {
                let systemStyle = line.contains(".formatted(date:") && !line.contains("time: .omitted")
                let bareHour = line.contains(".hour()") && !line.localizedCaseInsensitiveContains("twentyFourHour")
                // `Text(_:format:)` and a picker take the clock of the environment, not the one of their style.
                let environmentText = line.contains("Text(") && line.contains(", format:") && line.contains(".hour()")
                let picker = line.contains("DatePicker(") && !lines[index..<min(index + 5, lines.count)].contains { $0.contains("AppLocale.twentyFourHour") }
                if systemStyle || bareHour || environmentText || picker { found.append("\(file.lastPathComponent):\(index + 1)") }
            }
        }
        XCTAssertEqual(found, [])
    }
}
