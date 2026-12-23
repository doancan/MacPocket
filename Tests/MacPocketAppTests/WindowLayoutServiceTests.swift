import Foundation
import os
import XCTest
import MacPocketCore
@testable import MacPocketApp
import MacPocketTestSupport

/// A focused window behind a fake Accessibility layer: it records each frame it is given and every call made on
/// the main thread. The first read can be held at a gate, so a test sees what happens while a slow app answers.
private final class FakeWindow: Sendable {
    private struct State {
        var frame: CGRect
        var placed: [CGRect] = []
        var readsFinished = 0
        var calledOnMainThread = false
    }

    private let state: OSAllocatedUnfairLock<State>
    private let firstRead: BlockingGate

    init(frame: CGRect, firstRead: BlockingGate) {
        state = OSAllocatedUnfairLock(initialState: State(frame: frame))
        self.firstRead = firstRead
    }

    var placed: [CGRect] { state.withLock { $0.placed } }
    var readsFinished: Int { state.withLock { $0.readsFinished } }
    var calledOnMainThread: Bool { state.withLock { $0.calledOnMainThread } }

    func handle() -> LayoutWindowHandle {
        let onMainThread = Thread.isMainThread
        let isFirstRead = state.withLock {
            $0.calledOnMainThread = $0.calledOnMainThread || onMainThread
            return $0.readsFinished == 0
        }
        // Holding the main thread here would hang the test instead of failing it, so the gate opens first.
        if isFirstRead {
            if onMainThread { firstRead.open() }
            firstRead.pass()
        }
        state.withLock { $0.readsFinished += 1 }
        return LayoutWindowHandle(identity: AnyHashable(ObjectIdentifier(self)), frame: { [self] in currentFrame() },
                                  setFrame: { [self] in place($0) })
    }

    private func currentFrame() -> CGRect {
        let onMainThread = Thread.isMainThread
        return state.withLock {
            $0.calledOnMainThread = $0.calledOnMainThread || onMainThread
            return $0.frame
        }
    }

    private func place(_ frame: CGRect) -> Bool {
        let onMainThread = Thread.isMainThread
        state.withLock {
            $0.calledOnMainThread = $0.calledOnMainThread || onMainThread
            $0.frame = frame
            $0.placed.append(frame)
        }
        return true
    }
}

/// Window Layout's shortcuts with a fake window system: nothing here reads or moves a real window.
@MainActor final class WindowLayoutServiceTests: XCTestCase {
    private let screen = WindowLayoutScreen(frame: CGRect(x: 0, y: 0, width: 1_440, height: 900),
                                            visibleFrame: CGRect(x: 0, y: 0, width: 1_440, height: 875))
    /// Accessibility coordinates: top-left origin, y down.
    private let startFrame = CGRect(x: 300, y: 200, width: 600, height: 400)

    private func service(window: FakeWindow) -> WindowLayoutService {
        service(focusedWindow: { window.handle() })
    }

    private func service(focusedWindow: @escaping @Sendable () -> LayoutWindowHandle?,
                         beeps: OSAllocatedUnfairLock<Int> = OSAllocatedUnfairLock(initialState: 0)) -> WindowLayoutService {
        let screen = screen
        let system = WindowLayoutSystem(accessibilityTrusted: { true }, screens: { [screen] },
                                        beep: { beeps.withLock { $0 += 1 } }, focusedWindow: focusedWindow)
        let arrangementSystem = WindowArrangementSystem(accessibilityTrusted: { false }, displays: { [] }, applications: { [] },
                                                        windows: { _ in [] })
        let arrangements = WindowArrangementService(defaults: temporaryDefaults(), system: arrangementSystem)
        // Settings stay disabled, so no real global shortcut is registered; a press is performed directly.
        let layout = WindowLayoutService(defaults: temporaryDefaults(), system: system, arrangements: arrangements)
        layout.start()
        return layout
    }

    /// The left half for `step`, in Accessibility coordinates, from the window's frame before that press.
    private func leftHalf(step: Int, from axFrame: CGRect) -> CGRect {
        let height = screen.frame.maxY
        let current = WindowLayoutGeometry.flip(axFrame, primaryHeight: height)
        let target = WindowLayoutGeometry.frame(for: .leftHalf, in: screen.visibleFrame, gap: 0, step: step, current: current)
        return WindowLayoutGeometry.flip(target ?? .null, primaryHeight: height)
    }

    func testAPressReturnsBeforeTheWindowIsReadAndNeverReadsOnTheMainThread() async {
        let gate = BlockingGate()
        defer { gate.open() }
        let window = FakeWindow(frame: startFrame, firstRead: gate)
        let layout = service(window: window)

        let press = layout.perform(.leftHalf)
        await gate.reached()

        XCTAssertEqual(window.readsFinished, 0, "the shortcut returns while the app is still answering")
        gate.open()
        await press?.value
        XCTAssertEqual(window.placed, [leftHalf(step: 0, from: startFrame)])
        XCTAssertFalse(window.calledOnMainThread, "no Accessibility call runs on the main thread")
    }

    /// Two quick presses of Left Half while the first is still waiting for the app: both apply, in order, and the
    /// second steps the cycle on from the frame the first left; Restore then goes back to before the cycle.
    func testQuickRepeatedPressesApplyInOrderAndCycle() async {
        let gate = BlockingGate()
        defer { gate.open() }
        let window = FakeWindow(frame: startFrame, firstRead: gate)
        let layout = service(window: window)

        _ = layout.perform(.leftHalf)
        let second = layout.perform(.leftHalf)
        gate.open()
        await second?.value
        await layout.perform(.restore)?.value

        let first = leftHalf(step: 0, from: startFrame)
        XCTAssertNotEqual(leftHalf(step: 1, from: first), first, "the cycle's second width differs from the first")
        XCTAssertEqual(window.placed, [first, leftHalf(step: 1, from: first), startFrame])
        XCTAssertFalse(window.calledOnMainThread, "no Accessibility call runs on the main thread")
    }

    /// The front app stops answering and the shortcut is pressed again and again: only the press being carried out
    /// and the latest one apply, so the window does not replay every position once the app recovers.
    func testPressesWhileTheAppIsHungCoalesceToTheLatestOne() async {
        let gate = BlockingGate()
        defer { gate.open() }
        let window = FakeWindow(frame: startFrame, firstRead: gate)
        let layout = service(window: window)

        let first = layout.perform(.leftHalf)
        await gate.reached()
        let middle = [layout.perform(.rightHalf), layout.perform(.maximize), layout.perform(.rightHalf)]
        let last = layout.perform(.leftHalf)
        // A replaced press is released while the app is still hung, not when it answers.
        for press in middle.dropLast() { await press?.value }
        XCTAssertEqual(window.placed, [])
        gate.open()
        await first?.value
        await middle.last??.value
        await last?.value

        let firstFrame = leftHalf(step: 0, from: startFrame)
        XCTAssertEqual(window.placed, [firstFrame, leftHalf(step: 0, from: firstFrame)],
                       "the final state matches the last press, which counts as a first press once others were dropped")
    }

    /// Turned off and on again while a press is stuck: the press that was cancelled leaves no cycle behind, so the
    /// first press after the restart is a first press.
    func testRestartingWhileAPressIsHungStartsTheNextCycleFresh() async {
        let gate = BlockingGate()
        defer { gate.open() }
        let window = FakeWindow(frame: startFrame, firstRead: gate)
        let layout = service(window: window)

        let stuck = layout.perform(.leftHalf)
        await gate.reached()
        layout.stopForModule()
        layout.start()
        let next = layout.perform(.leftHalf)
        gate.open()
        await stuck?.value
        await next?.value

        XCTAssertEqual(window.placed, [leftHalf(step: 0, from: startFrame)])
    }

    /// Turned off while the first press waits for the app and a second press is queued behind it.
    func testTurningWindowLayoutOffDropsPressesThatHaveNotMovedTheWindowYet() async {
        let gate = BlockingGate()
        defer { gate.open() }
        let window = FakeWindow(frame: startFrame, firstRead: gate)
        let layout = service(window: window)

        let first = layout.perform(.leftHalf)
        await gate.reached()
        let second = layout.perform(.rightHalf)
        layout.stopForModule()
        gate.open()
        await first?.value
        await second?.value

        XCTAssertEqual(window.placed, [], "no window moves after the module is turned off")
    }

    func testASizePresetThatDoesNotFitIsReportedOnTheMainActor() async {
        let gate = BlockingGate()
        gate.open()
        let window = FakeWindow(frame: startFrame, firstRead: gate)
        let layout = service(window: window)
        let preset = WindowSizePreset(width: 2_000, height: 600)
        layout.settings.sizePresets = [preset]

        await layout.resize(to: preset.id)?.value

        XCTAssertEqual(window.placed.last?.size, CGSize(width: 1_440, height: 600))
        XCTAssertEqual(layout.message, String(localized: "Pencere \(preset.title) olamadı; \(1_440) × \(600) oldu."))
        XCTAssertFalse(window.calledOnMainThread, "no Accessibility call runs on the main thread")
    }

    func testAPressWithoutAFocusedWindowBeeps() async {
        let beeps = OSAllocatedUnfairLock(initialState: 0)
        let layout = service(focusedWindow: { nil }, beeps: beeps)

        await layout.perform(.maximize)?.value

        XCTAssertEqual(beeps.withLock { $0 }, 1)
    }
}

/// The mover on two displays, with an app that keeps its windows at a minimum size.
final class WindowLayoutMoverTests: XCTestCase {
    private let large = WindowLayoutScreen(frame: CGRect(x: 0, y: 0, width: 2_560, height: 1_440),
                                           visibleFrame: CGRect(x: 0, y: 0, width: 2_560, height: 1_415))
    private let small = WindowLayoutScreen(frame: CGRect(x: 2_560, y: 0, width: 1_280, height: 800),
                                           visibleFrame: CGRect(x: 2_560, y: 0, width: 1_280, height: 775))

    /// AppKit coordinates in and out.
    private func window(at frame: CGRect, minimum: CGSize = .zero) -> (mover: WindowLayoutMover, frame: () -> CGRect) {
        let height = large.frame.maxY
        let state = OSAllocatedUnfairLock(initialState: WindowLayoutGeometry.flip(frame, primaryHeight: height))
        let mover = WindowLayoutMover(focusedWindow: {
            LayoutWindowHandle(identity: "window", frame: { state.withLock { $0 } }, setFrame: { target in
                state.withLock {
                    $0 = CGRect(origin: target.origin, size: CGSize(width: max(target.width, minimum.width), height: max(target.height, minimum.height)))
                }
                return true
            })
        })
        return (mover, { WindowLayoutGeometry.flip(state.withLock { $0 }, primaryHeight: height) })
    }

    func testAWindowThatCannotShrinkStillMovesToASmallerDisplay() async {
        let size = CGSize(width: 1_000, height: 700)
        let window = window(at: CGRect(origin: CGPoint(x: 1_200, y: 500), size: size), minimum: size)
        let outcome = await window.mover.place(.nextDisplay, pressedAt: Date(), settings: WindowLayoutSettings(), screens: [large, small])
        XCTAssertEqual(outcome, .placed)
        XCTAssertEqual(window.frame().size, size)
        XCTAssertTrue(small.visibleFrame.contains(window.frame()), "\(window.frame())")
    }

    func testRestoreKeepsAWindowOnAConnectedDisplayAfterItsOwnWasUnplugged() async {
        let start = CGRect(x: 2_900, y: 200, width: 600, height: 400)
        let window = window(at: start)
        let settings = WindowLayoutSettings()
        _ = await window.mover.place(.previousDisplay, pressedAt: Date(), settings: settings, screens: [large, small])
        let outcome = await window.mover.place(.restore, pressedAt: Date(), settings: settings, screens: [large])
        XCTAssertEqual(outcome, .placed)
        XCTAssertEqual(window.frame().size, start.size)
        XCTAssertTrue(large.visibleFrame.contains(window.frame()), "\(window.frame())")
    }

    func testRestoreGoesBackToAnotherConnectedDisplay() async {
        let start = CGRect(x: 2_900, y: 200, width: 600, height: 400)
        let window = window(at: start)
        let settings = WindowLayoutSettings()
        _ = await window.mover.place(.previousDisplay, pressedAt: Date(), settings: settings, screens: [large, small])
        _ = await window.mover.place(.restore, pressedAt: Date(), settings: settings, screens: [large, small])
        XCTAssertEqual(window.frame(), start)
    }
}
