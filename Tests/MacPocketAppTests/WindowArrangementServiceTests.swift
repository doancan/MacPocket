import Foundation
import os
import XCTest
import MacPocketCore
@testable import MacPocketApp
import MacPocketTestSupport

/// The window moves a fake window system was asked for, from whichever thread asked.
private final class Moves: Sendable {
    private let state = OSAllocatedUnfairLock(initialState: (frames: [CGRect](), onMainThread: false))

    /// Returns how many moves there have been, this one included.
    func record(_ frame: CGRect) -> Int {
        let onMainThread = Thread.isMainThread
        return state.withLock {
            $0.frames.append(frame)
            $0.onMainThread = $0.onMainThread || onMainThread
            return $0.frames.count
        }
    }

    var frames: [CGRect] { state.withLock { $0.frames } }
    var movedOnMainThread: Bool { state.withLock { $0.onMainThread } }
}

/// Restoring windows with a fake window system: nothing here reads or moves a real window.
@MainActor final class WindowArrangementServiceTests: XCTestCase {
    private let display = ArrangementDisplay(id: "display", frame: CGRect(x: 0, y: 0, width: 1_440, height: 900))
    private let app = WindowArrangementApp(processID: 4_242, bundleID: "org.example.Editor")

    /// Three windows of one app, each saved somewhere other than where it is now.
    private func service(trusted: OSAllocatedUnfairLock<Bool>, moves: Moves, firstMove gate: BlockingGate) -> WindowArrangementService {
        let defaults = temporaryDefaults()
        let titles = ["One", "Two", "Three"]
        var store = WindowArrangementStore()
        store.save(WindowArrangement(setup: WindowArrangementSetup.key([display]),
                                     windows: titles.enumerated().map { ArrangedWindow(bundleID: app.bundleID, title: $0.element,
                                                                                       frame: CGRect(x: 100 * ($0.offset + 1), y: 100, width: 600, height: 400)) },
                                     savedAt: Date()))
        store.save(to: defaults)
        let display = display, app = app
        let system = WindowArrangementSystem(
            accessibilityTrusted: { trusted.withLock { $0 } },
            displays: { [display] },
            applications: { [app] },
            windows: { app in
                titles.map { title in
                    ArrangementWindowHandle(window: ArrangedWindow(bundleID: app.bundleID, title: title, frame: CGRect(x: 700, y: 300, width: 500, height: 300)),
                                            move: { frame in
                                                if moves.record(frame) == 1 { gate.pass() }
                                                return true
                                            })
                }
            })
        return WindowArrangementService(defaults: defaults, system: system)
    }

    private func settings(restoresArrangement: Bool) -> WindowLayoutSettings {
        var settings = WindowLayoutSettings()
        settings.restoresArrangement = restoresArrangement
        return settings
    }

    /// Restore pressed with automatic restoring off; Window Layout is turned off while the first window moves.
    func testTurningWindowLayoutOffStopsARestoreStartedFromThePage() async {
        let moves = Moves()
        let trusted = OSAllocatedUnfairLock(initialState: true)
        let gate = BlockingGate()
        defer { gate.open() }
        let arrangements = service(trusted: trusted, moves: moves, firstMove: gate)
        arrangements.update(running: true, settings: settings(restoresArrangement: false))

        let restoring = Task { await arrangements.restoreNow() }
        await gate.reached()
        arrangements.update(running: false, settings: settings(restoresArrangement: false))
        gate.open()
        await restoring.value

        XCTAssertEqual(moves.frames.count, 1, "no window moves after the module is turned off")
        XCTAssertNil(arrangements.lastResult, "a stopped restore reports nothing")
        XCTAssertFalse(arrangements.busy)
        XCTAssertFalse(moves.movedOnMainThread)
    }

    /// The same with automatic restoring on, so turning the module off also stops watching the displays.
    func testTurningWindowLayoutOffStopsARestoreWhileRestoringAutomatically() async {
        let moves = Moves()
        // Untrusted while the module starts, so its first automatic snapshot does not run.
        let trusted = OSAllocatedUnfairLock(initialState: false)
        let gate = BlockingGate()
        defer { gate.open() }
        let arrangements = service(trusted: trusted, moves: moves, firstMove: gate)
        arrangements.update(running: true, settings: settings(restoresArrangement: true))
        trusted.withLock { $0 = true }

        let restoring = Task { await arrangements.restoreNow() }
        await gate.reached()
        arrangements.update(running: false, settings: settings(restoresArrangement: true))
        gate.open()
        await restoring.value

        XCTAssertEqual(moves.frames.count, 1, "no window moves after the module is turned off")
        XCTAssertNil(arrangements.lastResult, "a stopped restore reports nothing")
        XCTAssertFalse(arrangements.busy)
        XCTAssertFalse(moves.movedOnMainThread)
    }

    /// Turning automatic restoring off, or a new display change, cancels the run that restores; its moves stop too.
    func testCancellingTheRunThatRestoresStopsItsWindowMoves() async {
        let moves = Moves()
        let gate = BlockingGate()
        defer { gate.open() }
        let arrangements = service(trusted: OSAllocatedUnfairLock(initialState: true), moves: moves, firstMove: gate)

        let restoring = Task { await arrangements.restoreNow() }
        await gate.reached()
        restoring.cancel()
        gate.open()
        await restoring.value

        XCTAssertEqual(moves.frames.count, 1, "no window moves after the restore is cancelled")
        XCTAssertNil(arrangements.lastResult, "a stopped restore reports nothing")
        XCTAssertFalse(arrangements.busy)
    }

    func testARestoreThatIsNotStoppedMovesEveryWindowAndReportsIt() async {
        let moves = Moves()
        let gate = BlockingGate()
        gate.open()
        let arrangements = service(trusted: OSAllocatedUnfairLock(initialState: true), moves: moves, firstMove: gate)

        await arrangements.restoreNow()

        XCTAssertEqual(moves.frames, [CGRect(x: 100, y: 100, width: 600, height: 400), CGRect(x: 200, y: 100, width: 600, height: 400),
                                               CGRect(x: 300, y: 100, width: 600, height: 400)])
        XCTAssertEqual(arrangements.lastResult, String(localized: "Yerine kondu: \(WindowArrangementService.windows(3))."))
    }
}
