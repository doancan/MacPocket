import XCTest
@testable import MacPocketCore
import MacPocketTestSupport

final class QuitGuardTests: XCTestCase {
    private var guardState = QuitGuard()

    private func send(_ event: QuitGuard.Event, quit: QuitGuardMode = .hold, close: QuitGuardMode = .doublePress) -> [QuitGuard.Effect] {
        guardState.handle(event, mode: { $0 == .quit ? quit : close }, holdDuration: 0.6, doublePressInterval: 0.5)
    }

    func testHoldFiresOnlyAfterTheFullDuration() {
        XCTAssertEqual(send(.keyDown(.quit, isRepeat: false, at: 0, app: nil)), [.swallow, .hint(.quit, mode: .hold, progress: 0)])
        XCTAssertEqual(send(.keyDown(.quit, isRepeat: true, at: 0.1, app: nil)), [.swallow], "auto-repeat while held")
        XCTAssertEqual(send(.tick(at: 0.3, stillHeld: true)), [.hint(.quit, mode: .hold, progress: 0.5)])
        XCTAssertEqual(send(.tick(at: 0.61, stillHeld: true)), [.hideHint, .fire(.quit)])
        XCTAssertFalse(guardState.isHolding)
        XCTAssertEqual(send(.tick(at: 0.8, stillHeld: true)), [], "fires once")
    }

    func testReleasingEarlyCancels() {
        _ = send(.keyDown(.quit, isRepeat: false, at: 0, app: nil))
        XCTAssertEqual(send(.released(at: 0.2)), [.hideHint])
        XCTAssertEqual(send(.tick(at: 1, stillHeld: true)), [])
    }

    func testAHoldWhoseReleaseWasMissedNeverFires() {
        _ = send(.keyDown(.quit, isRepeat: false, at: 0, app: nil))
        // The key-up never reached the tap, and the next tick comes after the full hold time.
        XCTAssertEqual(send(.tick(at: 1, stillHeld: false)), [.hideHint])
        XCTAssertFalse(guardState.isHolding)
        XCTAssertEqual(send(.tick(at: 1.1, stillHeld: true)), [], "nothing left to fire")
    }

    func testDoublePressPassesTheSecondPressWithinTheInterval() {
        XCTAssertEqual(send(.keyDown(.closeWindow, isRepeat: false, at: 0, app: nil)), [.swallow, .hint(.closeWindow, mode: .doublePress, progress: nil)])
        XCTAssertEqual(send(.keyDown(.closeWindow, isRepeat: false, at: 0.4, app: nil)), [.hideHint, .pass])
    }

    func testDoublePressCountsOnlyForTheSameApp() {
        XCTAssertEqual(send(.keyDown(.quit, isRepeat: false, at: 0, app: "com.apple.Safari"), quit: .doublePress),
                       [.swallow, .hint(.quit, mode: .doublePress, progress: nil)])
        XCTAssertEqual(send(.keyDown(.quit, isRepeat: false, at: 0.2, app: "com.apple.Notes"), quit: .doublePress),
                       [.swallow, .hint(.quit, mode: .doublePress, progress: nil)], "another app starts its own first press")
        XCTAssertEqual(send(.keyDown(.quit, isRepeat: false, at: 0.4, app: "com.apple.Notes"), quit: .doublePress), [.hideHint, .pass])
    }

    func testDoublePressTooSlowStartsOverAndHintExpires() {
        _ = send(.keyDown(.closeWindow, isRepeat: false, at: 0, app: nil))
        XCTAssertEqual(send(.tick(at: 0.6, stillHeld: false)), [.hideHint])
        XCTAssertEqual(send(.keyDown(.closeWindow, isRepeat: false, at: 0.7, app: nil)), [.swallow, .hint(.closeWindow, mode: .doublePress, progress: nil)])
    }

    func testDoublePressNeedsTheSameShortcut() {
        _ = send(.keyDown(.closeWindow, isRepeat: false, at: 0, app: nil), quit: .doublePress)
        XCTAssertEqual(send(.keyDown(.quit, isRepeat: false, at: 0.2, app: nil), quit: .doublePress),
                       [.swallow, .hint(.quit, mode: .doublePress, progress: nil)])
    }

    func testOffPassesThrough() {
        XCTAssertEqual(send(.keyDown(.closeWindow, isRepeat: false, at: 0, app: nil), close: .off), [.pass])
    }

    func testOffByDefault() {
        XCTAssertFalse(QuitGuardSettings().isActive)
    }

    func testScope() {
        var settings = QuitGuardSettings()
        XCTAssertTrue(settings.protects("com.apple.Safari"))
        XCTAssertFalse(settings.protects("com.apple.finder"))
        settings.scope = .only
        settings.apps = ["com.apple.Safari"]
        XCTAssertTrue(settings.protects("com.apple.Safari"))
        XCTAssertFalse(settings.protects("com.apple.Terminal"))
        XCTAssertFalse(settings.protects(nil))
    }

    func testSettingsRoundTripClampsDurations() throws {
        let defaults = temporaryDefaults()
        var settings = QuitGuardSettings()
        settings.holdDuration = 9
        settings.closeMode = .hold
        settings.save(to: defaults)
        let loaded = QuitGuardSettings.load(from: defaults)
        XCTAssertEqual(loaded.holdDuration, 2)
        XCTAssertEqual(loaded.closeMode, .hold)
        XCTAssertTrue(loaded.isActive)
    }
}

final class QuitGuardAppAddingTests: XCTestCase {
    func testPickingTheSameAppTwiceListsItOnce() {
        var settings = QuitGuardSettings()
        settings.apps = []
        settings.addApps(["com.example.foo", "com.example.foo", "com.example.bar"])
        XCTAssertEqual(settings.apps, ["com.example.foo", "com.example.bar"])
    }

    func testListedAppsAreNotAddedAgain() {
        var settings = QuitGuardSettings()
        settings.addApps(["com.apple.finder", "com.example.foo"])
        XCTAssertEqual(settings.apps, ["com.apple.finder", "com.example.foo"])
    }
}
