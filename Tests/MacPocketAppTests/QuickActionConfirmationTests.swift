import MacPocketCore
import MacPocketTestSupport
import XCTest
@testable import MacPocketApp

/// Which Quick Actions ask before they run. The page, Overview and the Command Bar all go through
/// `QuickActionService.request`, which asks this. Each test has its own preferences store (see
/// `PocketConfirmationTests`).
@MainActor
final class QuickActionConfirmationTests: XCTestCase {
    private let disk = MountedVolume(url: URL(fileURLWithPath: "/Volumes/USB"), name: "USB", isEjectable: true,
                                     isRemovable: true, isInternal: false, isRoot: false)

    func testEjectingAndSleepAskUntilTheUserTurnsTheQuestionOff() {
        let defaults = temporaryDefaults()
        XCTAssertTrue(QuickActionService.asksFirst(.ejectDisks, volumes: [disk], defaults: defaults))
        XCTAssertTrue(QuickActionService.asksFirst(.sleepMac, volumes: [], defaults: defaults))
        PocketConfirmation.ejectDisks.skip(in: defaults)
        XCTAssertFalse(QuickActionService.asksFirst(.ejectDisks, volumes: [disk], defaults: defaults), "“Don't ask again” is honoured")
        XCTAssertTrue(QuickActionService.asksFirst(.sleepMac, volumes: [], defaults: defaults), "each action has its own setting")
        PocketConfirmation.sleepMac.skip(in: defaults)
        XCTAssertFalse(QuickActionService.asksFirst(.sleepMac, volumes: [], defaults: defaults))
    }

    func testEmptyingTheTrashAlwaysAsksAndCannotBeTurnedOff() {
        let defaults = temporaryDefaults()
        for confirmation in PocketConfirmation.allCases { confirmation.skip(in: defaults) }
        XCTAssertNil(QuickActionService.confirmation(for: .emptyTrash))
        XCTAssertTrue(QuickActionService.asksFirst(.emptyTrash, volumes: [], defaults: defaults))
    }

    func testNothingToAskWithoutADiskOrForHarmlessActions() {
        let defaults = temporaryDefaults()
        XCTAssertFalse(QuickActionService.asksFirst(.ejectDisks, volumes: [], defaults: defaults))
        for action in [QuickAction.lockScreen, .sleepDisplay, .toggleDarkMode, .toggleDesktopIcons] {
            XCTAssertFalse(QuickActionService.asksFirst(action, volumes: [disk], defaults: defaults), action.id)
        }
    }

    /// Menus show "…" only when a question follows.
    func testMenusPromiseAQuestionOnlyWhileOneIsAsked() {
        let defaults = temporaryDefaults()
        XCTAssertTrue(QuickActionService.asksFirst(.ejectDisks, defaults: defaults))
        XCTAssertFalse(QuickActionService.asksFirst(.lockScreen, defaults: defaults))
        PocketConfirmation.ejectDisks.skip(in: defaults)
        XCTAssertFalse(QuickActionService.asksFirst(.ejectDisks, defaults: defaults))
        XCTAssertTrue(QuickActionService.asksFirst(.emptyTrash, defaults: defaults))
    }

    /// A refused unmount names the process that holds the disk instead of macOS's generic "could not be ejected".
    func testARefusedEjectNamesWhoHoldsTheDisk() {
        func refusal(pid: Int32?) -> NSError {
            var info: [String: Any] = [NSLocalizedDescriptionKey: "The disk “USB” could not be ejected."]
            if let pid { info[NSFileManagerUnmountDissentingProcessIdentifierErrorKey] = NSNumber(value: pid) }
            return NSError(domain: NSCocoaErrorDomain, code: 769, userInfo: info)
        }
        XCTAssertEqual(QuickActionService.ejectRefusal(refusal(pid: 42)) { $0 == 42 ? "Preview" : nil }.errorDescription,
                       "Preview kullanıyor")
        XCTAssertEqual(QuickActionService.ejectRefusal(refusal(pid: 75)) { _ in nil }.errorDescription,
                       "kullanımda, PID 75", "a background process without an app name")
        XCTAssertEqual(QuickActionService.ejectRefusal(refusal(pid: nil)) { _ in "Preview" }.errorDescription,
                       "The disk “USB” could not be ejected.", "no dissenter: macOS's own message")
    }

    func testConfirmFirstActionsHaveTheirOwnSetting() {
        XCTAssertEqual(QuickActionService.confirmation(for: .ejectDisks), .ejectDisks)
        XCTAssertEqual(QuickActionService.confirmation(for: .sleepMac), .sleepMac)
    }
}
