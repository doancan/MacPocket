import XCTest
@testable import MacPocketCore

/// `pmset -g` lists every holder of a sleep assertion, Apple's own services included ("sleep prevented by
/// bluetoothd, useractivityd, powerd, caffeinate, Claude, sharingd"). People can only act on the apps they chose to
/// run, so the system services are left out. The Keep Awake tile once said "Otomatik uyku normal çalışıyor" while
/// `caffeinate` was holding the Mac awake.
final class SleepHoldersTests: XCTestCase {
    private func assertion(_ type: String, name: String = "test", reason: String? = nil) -> [String: Any] {
        var item: [String: Any] = ["AssertType": type, "AssertName": name]
        if let reason { item["HumanReadableReason"] = reason }
        return item
    }

    private let paths: [Int32: String] = [
        100: "/usr/bin/caffeinate", 101: "/Applications/Claude.app/Contents/MacOS/Claude", 102: "/usr/sbin/bluetoothd",
        103: "/System/Library/CoreServices/powerd.bundle/powerd", 104: "/opt/homebrew/bin/node", 999: "/Applications/MacPocket.app/Contents/MacOS/MacPocket",
    ]

    private func holders(_ byPID: [Int32: [[String: Any]]], ownPID: Int32 = 999) -> [SleepHolder] {
        SleepHolders.holders(from: byPID, ownPID: ownPID, name: { URL(fileURLWithPath: self.paths[$0] ?? "").lastPathComponent },
                             path: { self.paths[$0] })
    }

    func testACommandLineToolAndAnAppAreHolders() {
        let found = holders([100: [assertion("PreventUserIdleSystemSleep")], 101: [assertion("NoIdleSleepAssertion")]])
        XCTAssertEqual(found.map(\.name), ["caffeinate", "Claude"])
        XCTAssertEqual(found.map(\.preventsDisplaySleep), [false, false])
    }

    func testAppleSystemServicesAreLeftOut() {
        XCTAssertTrue(holders([102: [assertion("PreventUserIdleSystemSleep")], 103: [assertion("PreventUserIdleSystemSleep")]]).isEmpty)
    }

    func testMacPocketsOwnAssertionIsNotAnotherApp() {
        XCTAssertTrue(holders([999: [assertion("PreventUserIdleSystemSleep")]]).isEmpty, "its own session is shown as such")
    }

    func testAssertionsThatDoNotStopSleepAreIgnored() {
        XCTAssertTrue(holders([100: [assertion("UserIsActive"), assertion("BackgroundTask"), assertion("InternalPreventDisplaySleep")]]).isEmpty)
    }

    func testADisplayAssertionIsRememberedAndOneProcessIsOneHolder() {
        let found = holders([100: [assertion("PreventUserIdleSystemSleep"), assertion("PreventUserIdleDisplaySleep", reason: "Presenting")]])
        XCTAssertEqual(found.count, 1)
        XCTAssertTrue(found[0].preventsDisplaySleep)
        XCTAssertEqual(found[0].reason, "Presenting")
    }

    func testHoldersAreSortedByNameWithoutRegardToCase() {
        let found = holders([104: [assertion("PreventSystemSleep")], 100: [assertion("PreventSystemSleep")], 101: [assertion("PreventSystemSleep")]])
        XCTAssertEqual(found.map(\.name), ["caffeinate", "Claude", "node"])
    }

    func testAProcessWithoutAPathIsStillListedByName() {
        // it may have exited while we looked, or be unreadable; it is not an Apple system path, so it stays
        let found = SleepHolders.holders(from: [500: [assertion("PreventUserIdleSystemSleep")]], ownPID: 999, name: { _ in "mystery" }, path: { _ in nil })
        XCTAssertEqual(found.map(\.name), ["mystery"])
    }
}
