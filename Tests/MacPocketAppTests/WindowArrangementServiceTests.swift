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

    /// A monitor is plugged in while Save reads the windows: nothing is saved, and the page says so.
    func testSavingWhileTheDisplaysChangeSaysNothingWasSaved() async {
        let laptop = display, monitor = ArrangementDisplay(id: "monitor", frame: CGRect(x: 1_440, y: 0, width: 2_560, height: 1_440))
        let displays = OSAllocatedUnfairLock(initialState: [laptop])
        let app = app
        let system = WindowArrangementSystem(
            accessibilityTrusted: { true }, displays: { displays.withLock { $0 } }, applications: { [app] },
            windows: { app in
                displays.withLock { $0 = [laptop, monitor] }
                return [ArrangementWindowHandle(window: ArrangedWindow(bundleID: app.bundleID, title: "One", frame: CGRect(x: 0, y: 0, width: 600, height: 400)),
                                                move: { _ in true })]
            })
        let arrangements = WindowArrangementService(defaults: temporaryDefaults(), system: system)

        await arrangements.saveNow()

        XCTAssertEqual(arrangements.lastResult, String(localized: "Ekranlar değişti, kaydedilmedi. Yeniden dene."))
        XCTAssertNil(arrangements.saved)
        XCTAssertEqual(arrangements.currentSetup, WindowArrangementSetup.key([laptop, monitor]))

        await arrangements.saveNow()
        XCTAssertEqual(arrangements.lastResult, String(localized: "Kaydedildi: \(WindowArrangementService.windows(1))."))
        XCTAssertEqual(arrangements.saved?.windows.count, 1)
    }

    /// The same while no window could be read: it is still the displays that kept Save from working.
    func testSavingWithoutWindowsWhileTheDisplaysChangeSaysSo() async {
        let laptop = display, monitor = ArrangementDisplay(id: "monitor", frame: CGRect(x: 1_440, y: 0, width: 2_560, height: 1_440))
        let displays = OSAllocatedUnfairLock(initialState: [laptop])
        let app = app
        let system = WindowArrangementSystem(accessibilityTrusted: { true }, displays: { displays.withLock { $0 } }, applications: { [app] },
                                             windows: { _ in displays.withLock { $0 = [laptop, monitor] }; return [] })
        let arrangements = WindowArrangementService(defaults: temporaryDefaults(), system: system)

        await arrangements.saveNow()

        XCTAssertEqual(arrangements.lastResult, String(localized: "Ekranlar değişti, kaydedilmedi. Yeniden dene."))
    }

    /// A monitor is unplugged and, right after the windows were put back for the remaining display, plugged in again:
    /// they go back to where they were with both displays, and that arrangement is not lost.
    func testDisplaysThatReturnRightAfterARestoreGetTheirWindowsBack() async {
        let laptop = display, monitor = ArrangementDisplay(id: "monitor", frame: CGRect(x: 1_440, y: 0, width: 2_560, height: 1_440))
        let places = [WindowArrangementSetup.key([laptop]): CGRect(x: 100, y: 100, width: 600, height: 400),
                      WindowArrangementSetup.key([laptop, monitor]): CGRect(x: 2_000, y: 200, width: 900, height: 700)]
        let defaults = temporaryDefaults()
        var store = WindowArrangementStore()
        for (setup, frame) in places {
            store.save(WindowArrangement(setup: setup, windows: [ArrangedWindow(bundleID: app.bundleID, title: "One", frame: frame)], savedAt: Date()))
        }
        store.save(to: defaults)

        let displays = OSAllocatedUnfairLock(initialState: [laptop, monitor])
        let position = OSAllocatedUnfairLock(initialState: CGRect(x: 2_000, y: 200, width: 900, height: 700))
        let app = app
        let system = WindowArrangementSystem(
            accessibilityTrusted: { true }, displays: { displays.withLock { $0 } }, applications: { [app] },
            windows: { app in
                [ArrangementWindowHandle(window: ArrangedWindow(bundleID: app.bundleID, title: "One", frame: position.withLock { $0 }),
                                         move: { frame in position.withLock { $0 = frame }; return true })]
            })
        // The second wait is the pause after the first restore; it lasts until the next change cancels it.
        let waits = OSAllocatedUnfairLock(initialState: 0)
        let restored = AsyncStream<Void>.makeStream()
        let arrangements = WindowArrangementService(defaults: defaults, system: system, sleep: { _ in
            guard waits.withLock({ $0 += 1; return $0 }) == 2 else { return }
            restored.continuation.finish()
            try await Task.sleep(for: .seconds(60))
        })

        displays.withLock { $0 = [laptop] }
        arrangements.displaysChanged(wokeFromSleep: false)
        for await _ in restored.stream {}
        XCTAssertEqual(position.withLock { $0 }, places[WindowArrangementSetup.key([laptop])])

        displays.withLock { $0 = [laptop, monitor] }
        arrangements.displaysChanged(wokeFromSleep: false)
        await arrangements.waitUntilSettled()
        XCTAssertEqual(position.withLock { $0 }, places[WindowArrangementSetup.key([laptop, monitor])])
    }
}
