import XCTest
import MacPocketCore
@testable import MacPocketApp

final class AwakeCaptionTests: XCTestCase {
    private func holder(_ name: String) -> SleepHolder { SleepHolder(pid: 1, name: name, preventsDisplaySleep: false, reason: nil) }

    func testNoHolderKeepsTheUsualSentence() {
        XCTAssertEqual(AwakeCaption.make(holders: []), String(localized: "Otomatik uyku normal çalışıyor"))
    }

    func testOneAndTwoHoldersAreNamed() {
        XCTAssertTrue(AwakeCaption.make(holders: [holder("caffeinate")]).contains("caffeinate"))
        let two = AwakeCaption.make(holders: [holder("caffeinate"), holder("Claude")])
        XCTAssertTrue(two.contains("caffeinate") && two.contains("Claude"), two)
    }

    func testTwoNamesAreJoinedInTheAppsLanguageNotTheSystems() {
        let turkish = AwakeCaption.make(holders: [holder("caffeinate"), holder("Claude")], locale: Locale(identifier: "tr_TR"))
        XCTAssertTrue(turkish.contains("caffeinate ve Claude"), turkish)
        let english = AwakeCaption.make(holders: [holder("caffeinate"), holder("Claude")], locale: Locale(identifier: "en_US"))
        XCTAssertTrue(english.contains("caffeinate and Claude"), english)
    }

    func testTheSameNameIsListedOnce() {
        // two `caffeinate` processes are one thing to read, not "caffeinate, caffeinate"
        let caption = AwakeCaption.make(holders: [holder("caffeinate"), holder("caffeinate"), holder("Claude")], locale: Locale(identifier: "en_US"))
        XCTAssertTrue(caption.contains("caffeinate and Claude"), caption)
        XCTAssertFalse(caption.contains("caffeinate, caffeinate"), caption)
    }

    func testMoreThanTwoAreCounted() {
        let many = AwakeCaption.make(holders: [holder("a"), holder("b"), holder("c"), holder("d")])
        XCTAssertTrue(many.contains("a") && many.contains("b"), many)
        XCTAssertFalse(many.contains("c"), "the caption stays one line")
        XCTAssertTrue(many.contains("2"), "and says how many more there are: \(many)")
    }
}
