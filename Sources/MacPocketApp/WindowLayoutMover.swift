import AppKit
import ApplicationServices
import MacPocketCore

/// What a press did, for the main actor to report.
enum WindowLayoutOutcome: Equatable, Sendable {
    case placed
    /// The preset size did not fit: the screen is smaller, or the app keeps its own minimum or maximum size.
    case placedAtOtherSize(CGSize)
    /// No focused window, nothing to restore, or no place to move to.
    case failed
    /// The app refused the change.
    case refused
    /// Window Layout was turned off before the window moved.
    case stopped
}

/// A display as Window Layout sees it, in AppKit coordinates.
struct WindowLayoutScreen: Equatable, Sendable {
    let frame: CGRect
    let visibleFrame: CGRect
}

/// The focused window, in Accessibility coordinates; read and moved off the main actor only.
struct LayoutWindowHandle {
    /// Equal for the same window: the window's AX element, which compares by identity rather than by pointer.
    let identity: AnyHashable
    let frame: () -> CGRect?
    let setFrame: (CGRect) -> Bool
}

/// What Window Layout reads and moves outside itself, so tests never read or move the person's windows.
struct WindowLayoutSystem: Sendable {
    var accessibilityTrusted: @MainActor @Sendable () -> Bool
    /// Connected displays, the primary first.
    var screens: @MainActor @Sendable () -> [WindowLayoutScreen]
    var beep: @MainActor @Sendable () -> Void
    /// The front app's focused window. Called off the main actor: a busy app may take its Accessibility timeout.
    var focusedWindow: @Sendable () -> LayoutWindowHandle?

    static let live = Self(
        accessibilityTrusted: { AXIsProcessTrusted() },
        screens: { NSScreen.screens.map { WindowLayoutScreen(frame: $0.frame, visibleFrame: $0.visibleFrame) } },
        beep: { NSSound.beep() },
        focusedWindow: {
            FocusedWindow.current().map { window in
                LayoutWindowHandle(identity: window.element, frame: { window.frame }, setFrame: { window.setFrame($0) })
            }
        })
}

/// Moves the focused window and remembers what cycling and Restore need. An actor, so its Accessibility calls run
/// off the main thread; a busy app then holds up only the press, not MacPocket.
actor WindowLayoutMover {
    private let focusedWindow: @Sendable () -> LayoutWindowHandle?
    private var lastPress: (action: WindowLayoutAction, step: Int, at: Date, window: LayoutWindowHandle)?
    /// Frames before each change, newest last, so Restore can step back. Bounded.
    private var undo: [(window: LayoutWindowHandle, frame: CGRect)] = []
    private static let undoLimit = 50

    init(focusedWindow: @escaping @Sendable () -> LayoutWindowHandle?) {
        self.focusedWindow = focusedWindow
    }

    func forgetLastPress() { lastPress = nil }

    /// `pressedAt` is when the shortcut was pressed, so a slow window does not break a cycle of quick presses.
    /// `startsNewCycle` is set when earlier presses were dropped: this one then counts as a first press.
    func place(_ action: WindowLayoutAction, pressedAt now: Date, settings: WindowLayoutSettings,
               screens: [WindowLayoutScreen], startsNewCycle: Bool = false) -> WindowLayoutOutcome {
        guard let window = focusedWindow(), let axFrame = window.frame(), let primaryHeight = screens.first?.frame.maxY else { return .failed }
        let frame = WindowLayoutGeometry.flip(axFrame, primaryHeight: primaryHeight)
        guard let screen = Self.screen(for: frame, among: screens) else { return .failed }

        if action == .restore {
            guard let index = undo.lastIndex(where: { $0.window.identity == window.identity }) else { return .failed }
            guard !Task.isCancelled else { return .stopped }
            var previous = undo.remove(at: index).frame
            // The display it was on may be gone; the window then keeps its size on the one it is on now.
            if !WindowArrangementPlan.isReachable(WindowLayoutGeometry.flip(previous, primaryHeight: primaryHeight),
                                                  on: screens.map { WindowLayoutGeometry.flip($0.frame, primaryHeight: primaryHeight) }) {
                previous = WindowLayoutGeometry.sized(previous.size, from: previous, in: screen.visibleFrame, centered: false)
            }
            _ = window.setFrame(WindowLayoutGeometry.flip(previous, primaryHeight: primaryHeight))
            lastPress = nil
            return .placed
        }

        let target: CGRect?
        /// Where the window has to stay: the display it goes to.
        var area = screen.visibleFrame
        switch action {
        case .nextDisplay, .previousDisplay:
            lastPress = nil
            let neighbour = Self.neighbour(of: screen, among: screens, forward: action == .nextDisplay)
            area = neighbour?.visibleFrame ?? area
            target = neighbour.map { WindowLayoutGeometry.move(frame, from: screen.visibleFrame, to: $0.visibleFrame) }
        default:
            let previous = startsNewCycle ? nil : lastPress.flatMap { $0.window.identity == window.identity ? ($0.action, $0.step, $0.at) : nil }
            let step = WindowLayoutGeometry.nextStep(previous: previous, action: action, now: now, cycling: settings.cycleOnRepeat)
            target = WindowLayoutGeometry.frame(for: action, in: screen.visibleFrame, gap: settings.gap, step: step, current: frame)
            // A press cancelled while the app answered must not leave cycle memory behind a module stop.
            guard !Task.isCancelled else { return .stopped }
            lastPress = (action, step, now, window)
        }
        guard let target else { return .failed }
        guard !Task.isCancelled else { return .stopped }
        guard window.setFrame(WindowLayoutGeometry.flip(target, primaryHeight: primaryHeight)) else { return .refused }
        remember(window, frame)
        keepOnScreen(window, target: target, area: area, primaryHeight: primaryHeight)
        return .placed
    }

    /// Gives the focused window `size` (in points), keeping its top-left corner or centring it.
    func resize(to size: CGSize, centered: Bool, screens: [WindowLayoutScreen]) -> WindowLayoutOutcome {
        guard let window = focusedWindow(), let axFrame = window.frame(), let primaryHeight = screens.first?.frame.maxY else { return .failed }
        let frame = WindowLayoutGeometry.flip(axFrame, primaryHeight: primaryHeight)
        guard let screen = Self.screen(for: frame, among: screens) else { return .failed }
        let area = screen.visibleFrame
        let target = WindowLayoutGeometry.sized(size, from: frame, in: area, centered: centered)
        lastPress = nil
        guard !Task.isCancelled else { return .stopped }
        guard window.setFrame(WindowLayoutGeometry.flip(target, primaryHeight: primaryHeight)) else { return .refused }
        remember(window, frame)
        keepOnScreen(window, target: target, area: area, primaryHeight: primaryHeight)
        guard let placed = window.frame().map({ WindowLayoutGeometry.flip($0, primaryHeight: primaryHeight).size }),
              abs(placed.width - size.width) > 1 || abs(placed.height - size.height) > 1 else { return .placed }
        return .placedAtOtherSize(placed)
    }

    /// An app with a minimum size keeps a larger window than the target; it is moved against the edge the target
    /// hugs, so no part of it ends up off the screen.
    private func keepOnScreen(_ window: LayoutWindowHandle, target: CGRect, area: CGRect, primaryHeight: CGFloat) {
        guard let placed = window.frame().map({ WindowLayoutGeometry.flip($0, primaryHeight: primaryHeight) }),
              placed.width > target.width + 1 || placed.height > target.height + 1 else { return }
        _ = window.setFrame(WindowLayoutGeometry.flip(WindowLayoutGeometry.fit(placed.size, toward: target, in: area), primaryHeight: primaryHeight))
    }

    private func remember(_ window: LayoutWindowHandle, _ frame: CGRect) {
        // A cycle of repeated presses counts as one change: keep only the frame before the first press.
        if let last = undo.last, last.window.identity == window.identity, lastPress.map({ $0.step > 0 }) == true { return }
        undo.append((window, frame))
        if undo.count > Self.undoLimit { undo.removeFirst(undo.count - Self.undoLimit) }
    }

    /// The screen holding most of the window.
    private static func screen(for frame: CGRect, among screens: [WindowLayoutScreen]) -> WindowLayoutScreen? {
        screens.max { $0.frame.intersection(frame).area < $1.frame.intersection(frame).area }
    }

    /// Screens ordered left to right (then top to bottom), wrapping around.
    private static func neighbour(of screen: WindowLayoutScreen, among screens: [WindowLayoutScreen], forward: Bool) -> WindowLayoutScreen? {
        let ordered = screens.sorted { ($0.frame.minX, -$0.frame.maxY) < ($1.frame.minX, -$1.frame.maxY) }
        guard ordered.count > 1, let index = ordered.firstIndex(of: screen) else { return nil }
        return ordered[(index + (forward ? 1 : ordered.count - 1)) % ordered.count]
    }
}

private extension CGRect {
    var area: CGFloat { isNull ? 0 : width * height }
}
