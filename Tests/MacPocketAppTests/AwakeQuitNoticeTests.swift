import XCTest
import MacPocketCore
@testable import MacPocketApp
import MacPocketUI

final class AwakeQuitNoticeTests: XCTestCase {
    private let now = Date(timeIntervalSince1970: 1_000_000)
    private func session(endsIn seconds: Double?) -> AwakeSession {
        AwakeSession(startedAt: now, endsAt: seconds.map { now.addingTimeInterval($0) }, keepDisplayAwake: true)
    }
    private let endsText = String(localized: "MacPocket’tan çıkarsan uyanık tutma sona erer ve Mac yeniden normal şekilde uyuyabilir.")

    func testResumeOffSaysItEnds() {
        XCTAssertEqual(AwakeQuitNotice.message(session: session(endsIn: 3600), isAutomatic: false, resumeEnabled: false, now: now), endsText)
    }

    func testResumeOnTimedSaysItResumesWithTimeLeft() {
        let text = AwakeQuitNotice.message(session: session(endsIn: 3600), isAutomatic: false, resumeEnabled: true, now: now)
        XCTAssertNotEqual(text, endsText)
        XCTAssertTrue(text.contains(pocketDuration(3600)), text)
    }

    func testResumeOnUntilStoppedSaysItStartsAgain() {
        let text = AwakeQuitNotice.message(session: session(endsIn: nil), isAutomatic: false, resumeEnabled: true, now: now)
        XCTAssertNotEqual(text, endsText)
    }

    func testAutomaticSessionIsNeverResumed() {
        XCTAssertEqual(AwakeQuitNotice.message(session: session(endsIn: 3600), isAutomatic: true, resumeEnabled: true, now: now), endsText)
    }

    func testAlmostExpiredSessionSaysItEnds() {
        XCTAssertEqual(AwakeQuitNotice.message(session: session(endsIn: 0.2), isAutomatic: false, resumeEnabled: true, now: now), endsText)
    }
}
