import XCTest
@testable import MacPocketApp
import MacPocketCore

@MainActor
final class QuitGuardSyntheticKeyTests: XCTestCase {
    func testKeystrokesMacPocketPostsPassTheGuard() {
        XCTAssertTrue(QuitGuardService.passesUntouched(source: PocketSyntheticKey.marker), "Command Bar keys")
        XCTAssertTrue(QuitGuardService.passesUntouched(source: SystemInputActions.marker), "mouse button and trackpad actions, e.g. ⌘W")
    }

    func testKeystrokesFromThePersonAreGuarded() {
        XCTAssertFalse(QuitGuardService.passesUntouched(source: 0))
    }

    func testArrowShortcutsCarryTheFlagsOfARealArrowKey() throws {
        let left = SystemInputActions.keyEvents(for: KeyCombo(keyCode: 123, modifiers: .control))
        XCTAssertEqual(left.count, 2)
        for event in left {
            XCTAssertTrue(event.flags.contains(.maskControl))
            XCTAssertTrue(event.flags.contains(.maskSecondaryFn), "Move left a space is stored with Fn")
            XCTAssertTrue(event.flags.contains(.maskNumericPad))
        }
        let close = SystemInputActions.keyEvents(for: KeyCombo(keyCode: 13, modifiers: .command))
        XCTAssertEqual(close.first?.flags, .maskCommand, "other keys keep exactly their modifiers")
    }
}

/// Close Protection's tap handler, fed key events built in memory; nothing is posted and no tap is created.
final class QuitGuardTapHandlerTests: XCTestCase {
    private final class Box: @unchecked Sendable {
        private let lock = NSLock()
        private var stored: [[QuitGuard.Effect]] = []
        var clock: TimeInterval = 10
        var effects: [[QuitGuard.Effect]] { lock.withLock { stored } }
        func record(_ effects: [QuitGuard.Effect]) { lock.withLock { stored.append(effects) } }
    }

    private func handler(_ box: Box, quit: QuitGuardMode = .hold, close: QuitGuardMode = .doublePress,
                         frontmost: String? = "com.apple.Safari") -> QuitGuardTapHandler {
        let handler = QuitGuardTapHandler(now: { box.clock }) { box.record($0) }
        var settings = QuitGuardSettings()
        settings.quitMode = quit
        settings.closeMode = close
        handler.publish(.init(settings: settings, keys: .ansi, frontmost: frontmost))
        return handler
    }

    private func key(_ code: CGKeyCode, down: Bool, flags: CGEventFlags = .maskCommand) throws -> CGEvent {
        let event = try XCTUnwrap(CGEvent(keyboardEventSource: nil, virtualKey: code, keyDown: down))
        event.flags = flags
        return event
    }

    /// Runs `body` on another thread while the main thread waits: a handler that needed the main thread would
    /// never finish.
    private final class Answer: @unchecked Sendable { var value: Bool? }
    /// Handed to the other thread while this one waits for it.
    private final class Lent: @unchecked Sendable {
        let event: CGEvent
        init(_ event: CGEvent) { self.event = event }
    }

    private func offMain(_ body: @escaping @Sendable () -> Bool) throws -> Bool {
        let result = Answer()
        let done = DispatchSemaphore(value: 0)
        DispatchQueue.global(qos: .userInteractive).async {
            result.value = body()
            done.signal()
        }
        XCTAssertEqual(done.wait(timeout: .now() + 2), .success, "the tap thread waited for the main thread")
        return try XCTUnwrap(result.value)
    }

    func testAGuardedPressIsDecidedWithoutTheMainThread() throws {
        let box = Box()
        let handler = handler(box)
        let down = Lent(try key(12, down: true))
        let swallowed = try offMain { handler.handle(.keyDown, down.event, proxy: nil) == nil }
        XCTAssertTrue(swallowed)
        XCTAssertEqual(box.effects, [[.swallow, .hint(.quit, mode: .hold, progress: 0)]])
        XCTAssertTrue(handler.isHolding)
        let up = Lent(try key(12, down: false))
        let passed = try offMain { handler.handle(.keyUp, up.event, proxy: nil) != nil }
        XCTAssertTrue(passed)
        XCTAssertEqual(box.effects.last, [.hideHint])
        XCTAssertFalse(handler.isHolding)
    }

    func testOrdinaryTypingPassesWithNoEffects() throws {
        let box = Box()
        let handler = handler(box)
        XCTAssertNotNil(handler.handle(.keyDown, try key(12, down: true, flags: []), proxy: nil), "q without ⌘")
        XCTAssertNotNil(handler.handle(.keyDown, try key(12, down: true, flags: [.maskCommand, .maskShift]), proxy: nil), "⇧⌘Q")
        XCTAssertNotNil(handler.handle(.keyDown, try key(0, down: true), proxy: nil), "⌘A")
        XCTAssertNotNil(handler.handle(.keyUp, try key(12, down: false), proxy: nil))
        XCTAssertTrue(box.effects.isEmpty)
    }

    func testMarkedAndUnprotectedPressesPass() throws {
        let box = Box()
        let marked = try key(12, down: true)
        marked.setIntegerValueField(.eventSourceUserData, value: SystemInputActions.marker)
        XCTAssertNotNil(handler(box).handle(.keyDown, marked, proxy: nil))
        XCTAssertNotNil(handler(box, frontmost: "com.apple.finder").handle(.keyDown, try key(12, down: true), proxy: nil),
                        "Finder is excluded by default")
        XCTAssertTrue(box.effects.isEmpty)
    }

    func testReleasingCommandEndsTheHold() throws {
        let box = Box()
        let handler = handler(box)
        XCTAssertNil(handler.handle(.keyDown, try key(12, down: true), proxy: nil))
        XCTAssertNotNil(handler.handle(.flagsChanged, try key(55, down: false, flags: []), proxy: nil))
        XCTAssertFalse(handler.isHolding)
    }

    func testATapTurnedOffDropsTheHoldSoItCannotQuitLater() throws {
        let box = Box()
        let handler = handler(box)
        XCTAssertNil(handler.handle(.keyDown, try key(12, down: true), proxy: nil))
        handler.reenable()
        XCTAssertFalse(handler.isHolding)
        XCTAssertEqual(box.effects.last, [.hideHint])
        box.clock += 5
        XCTAssertEqual(handler.tick { _ in true }, [], "nothing left to fire")
    }

    func testATapTurnedOffHidesThePressAgainHintOfADoublePress() throws {
        let box = Box()
        let handler = handler(box, quit: .doublePress)
        XCTAssertNil(handler.handle(.keyDown, try key(12, down: true), proxy: nil))
        XCTAssertEqual(box.effects.last, [.swallow, .hint(.quit, mode: .doublePress, progress: nil)])
        handler.reenable()
        XCTAssertEqual(box.effects.last, [.hideHint])
        box.clock += 0.2
        XCTAssertNil(handler.handle(.keyDown, try key(12, down: true), proxy: nil), "the first press is forgotten")
    }

    func testTheHoldFiresOnlyWhileTheKeyIsStillDown() throws {
        let box = Box()
        let handler = handler(box)
        XCTAssertNil(handler.handle(.keyDown, try key(12, down: true), proxy: nil))
        box.clock += 1
        XCTAssertEqual(handler.tick { $0 == 12 }, [.hideHint, .fire(.quit)])
        XCTAssertNil(handler.handle(.keyDown, try key(12, down: true), proxy: nil))
        box.clock += 1
        XCTAssertEqual(handler.tick { $0 != 12 }, [.hideHint])
    }

    /// The tap thread can end the ⌘Q hold and start a ⌘W hold while a tick reads the key state. The tick must
    /// apply that reading to the hold it was read for, never cancel the new hold with the old key's state.
    func testATickNeverAppliesTheOldKeyStateToANewHold() throws {
        let box = Box()
        let handler = handler(box, close: .hold)
        XCTAssertNil(handler.handle(.keyDown, try key(12, down: true), proxy: nil))
        let quitUp = Lent(try key(12, down: false))
        let closeDown = Lent(try key(13, down: true))
        let switched = DispatchGroup()
        var asked: [CGKeyCode] = []
        _ = handler.tick { key in
            asked.append(key)
            DispatchQueue.global(qos: .userInteractive).async(group: switched) {
                _ = handler.handle(.keyUp, quitUp.event, proxy: nil)
                _ = handler.handle(.keyDown, closeDown.event, proxy: nil)
            }
            // Gives the other thread the chance to slip in; a handler that holds its lock here makes it wait.
            _ = switched.wait(timeout: .now() + 0.5)
            return key == 13
        }
        XCTAssertEqual(switched.wait(timeout: .now() + 5), .success, "the key events were never handled")
        XCTAssertEqual(asked, [12], "asked about the ⌘Q key only")
        XCTAssertTrue(handler.isHolding, "the ⌘W hold must survive")
    }

    func testTheSecondPressOfADoublePressPasses() throws {
        let box = Box()
        let handler = handler(box)
        XCTAssertNil(handler.handle(.keyDown, try key(13, down: true), proxy: nil))
        box.clock += 0.2
        XCTAssertNotNil(handler.handle(.keyDown, try key(13, down: true), proxy: nil))
        XCTAssertEqual(box.effects.last, [.hideHint, .pass])
    }
}
