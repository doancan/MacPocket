import XCTest
@testable import MacPocketCore

final class QuitGuardStatusTests: XCTestCase {
    private func status(moduleRunning: Bool = true, isActive: Bool = true, trusted: Bool = true,
                        tapInstalled: Bool = false) -> QuitGuardStatus {
        QuitGuardStatus(moduleRunning: moduleRunning, isActive: isActive, trusted: trusted, tapInstalled: tapInstalled)
    }

    func testModuleOffWinsOverEverythingElse() {
        XCTAssertEqual(status(moduleRunning: false, trusted: false), .moduleOff)
        XCTAssertEqual(status(moduleRunning: false, trusted: true, tapInstalled: true), .moduleOff)
    }

    func testNoModeChosenIsOffWhetherOrNotPermissionIsGranted() {
        XCTAssertEqual(status(isActive: false, trusted: false), .off)
        XCTAssertEqual(status(isActive: false, trusted: true), .off)
    }

    func testMissingPermissionWaits() {
        XCTAssertEqual(status(trusted: false), .needsPermission)
    }

    func testRevokedPermissionIsNotReportedActiveWhileTheTapObjectIsStillThere() {
        XCTAssertEqual(status(trusted: false, tapInstalled: true), .needsPermission)
    }

    func testGrantedPermissionWithATapIsActive() {
        XCTAssertEqual(status(tapInstalled: true), .active)
    }

    func testGrantedPermissionWithoutATapIsAFailure() {
        XCTAssertEqual(status(), .tapFailed)
    }

    func testTheBadgeCoversTheCloseBehavior() {
        XCTAssertEqual(QuitGuardStatus.off.including(closeBehaviorActive: true, trusted: true), .active)
        XCTAssertEqual(QuitGuardStatus.off.including(closeBehaviorActive: true, trusted: false), .needsPermission)
        XCTAssertEqual(QuitGuardStatus.off.including(closeBehaviorActive: false, trusted: true), .off)
        XCTAssertEqual(QuitGuardStatus.moduleOff.including(closeBehaviorActive: true, trusted: true), .moduleOff)
        XCTAssertEqual(QuitGuardStatus.tapFailed.including(closeBehaviorActive: true, trusted: true), .tapFailed,
                       "a failed shortcut guard is still reported")
        XCTAssertEqual(QuitGuardStatus.active.including(closeBehaviorActive: false, trusted: true), .active)
    }
}
